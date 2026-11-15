import CSMBTransport
import CryptoKit
import Darwin
import Foundation

/// Real wire transport. Credentials are supplied explicitly in memory; neither
/// the journal nor this adapter discovers or persists authentication secrets.
public final class SMBTransportAdapter: SMBRemoteFileSystem {
  public let endpoint: SMBEndpoint
  public private(set) var namespace: SMBNamespaceIdentity
  private var connection: OpaquePointer?
  public init(endpoint: SMBEndpoint, password: String,
              expectedNamespace: SMBNamespaceIdentity? = nil) throws {
    try endpoint.validate()
    self.endpoint = endpoint
    namespace = SMBNamespaceIdentity(serverGUID: "", volumeID: "",
      root: SMBIdentity(serverGUID: "", volumeID: "", fileID: "", creationTime: 0))
    var error = ms_smb_error()
    if let expectedNamespace {
      guard expectedNamespace.isUsable else { throw ShelfError.message("持久化 SMB 身份无效") }
      connection = Self.guidBytes(expectedNamespace.serverGUID).withUnsafeBufferPointer { bytes in
        ms_smb_connect("\(endpoint.host):\(endpoint.port)", endpoint.share, endpoint.user,
          password, endpoint.domain, bytes.baseAddress, &error)
      }
    } else {
      connection = ms_smb_connect("\(endpoint.host):\(endpoint.port)", endpoint.share, endpoint.user,
        password, endpoint.domain, nil, &error)
    }
    guard connection != nil else { throw Self.failure(error, "connect") }
    do {
      guard let root = try stat(""), root.kind == .directory, root.identity.isUsable else {
        throw ShelfError.message("SMB 根目录身份不可用")
      }
      namespace = SMBNamespaceIdentity(serverGUID: root.identity.serverGUID,
        volumeID: root.identity.volumeID, root: root.identity)
      if let expectedNamespace { try validateNamespace(expectedNamespace) }
    } catch {
      ms_smb_disconnect(connection); connection = nil; throw error
    }
  }
  deinit { ms_smb_disconnect(connection) }
  private static func guidBytes(_ hex: String) -> [UInt8] {
    stride(from: 0, to: hex.count, by: 2).compactMap { offset in
      let a = hex.index(hex.startIndex, offsetBy: offset)
      let b = hex.index(a, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
      return UInt8(hex[a..<b], radix: 16)
    }
  }
  private static func identity(_ raw: ms_smb_identity) -> SMBIdentity {
    var raw = raw
    let guid = withUnsafeBytes(of: &raw.server_guid) { $0.map { String(format: "%02x", $0) }.joined() }
    return SMBIdentity(serverGUID: guid, volumeID: String(format: "%08x", raw.volume_serial),
      fileID: String(format: "%016llx", raw.file_id), creationTime: raw.creation_time)
  }
  private static func rawIdentity(_ value: SMBIdentity) throws -> ms_smb_identity {
    guard value.isUsable else { throw ShelfError.message("SMB 身份不完整；禁止修改") }
    var raw = ms_smb_identity()
    withUnsafeMutableBytes(of: &raw.server_guid) { $0.copyBytes(from: guidBytes(value.serverGUID)) }
    raw.volume_serial = UInt32(value.volumeID, radix: 16)!
    raw.file_id = UInt64(value.fileID, radix: 16)!
    raw.creation_time = value.creationTime
    return raw
  }
  private static func entry(_ raw: ms_smb_entry, _ path: String) -> SMBEntry {
    SMBEntry(name: path.split(separator: "/").last.map(String.init) ?? "",
      kind: raw.kind == 0 ? .file : raw.kind == 1 ? .directory : .unsafe,
      size: raw.size, modificationTime: raw.modification_time, identity: identity(raw.identity),
      links: UInt64(raw.link_count))
  }
  private static func message(_ raw: ms_smb_error) -> String {
    var raw = raw
    return withUnsafePointer(to: &raw.message) {
      $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
    }
  }
  private static func failure(_ raw: ms_smb_error, _ operation: String) -> Error {
    NSError(domain: "ModelShelf.SMB.\(operation)", code: Int(raw.code), userInfo: [
      NSLocalizedDescriptionKey: "SMB \(operation): \(message(raw)) [status=\(String(format: "%08x", raw.nt_status)), reply=\(raw.response_received)]"])
  }
  private func wirePath(_ path: String) throws -> String {
    guard path.isEmpty || relativeSafe(path) else { throw ShelfError.message("SMB 相对路径无效") }
    return join(endpoint.rootPath, path)
  }
  private func open(_ path: String, flags: UInt32 = 0) throws -> (OpaquePointer, SMBEntry) {
    var raw = ms_smb_entry(), error = ms_smb_error()
    guard let handle = ms_smb_open(connection, try wirePath(path), flags, &raw, &error) else {
      throw Self.failure(error, "open")
    }
    return (handle, Self.entry(raw, path))
  }
  private func close(_ handle: OpaquePointer) throws {
    var error = ms_smb_error()
    guard ms_smb_close(handle, &error) == 0 else { throw Self.failure(error, "close") }
  }
  public var availableBytes: UInt64 {
    get throws {
      var count: UInt64 = 0, error = ms_smb_error()
      guard ms_smb_available_bytes(connection, try wirePath(""), &count, &error) == 0 else {
        throw Self.failure(error, "available-space")
      }
      return count
    }
  }
  public func validateNamespace(_ expected: SMBNamespaceIdentity) throws {
    guard expected.isUsable, namespace == expected, let current = try stat(""),
      current.identity == expected.root else {
      throw ShelfError.message("SMB 服务器、卷或根目录身份已变化；保留两端并停止操作")
    }
  }
  public func stat(_ path: String) throws -> SMBEntry? {
    var raw = ms_smb_entry(), error = ms_smb_error()
    guard let handle = ms_smb_open(connection, try wirePath(path), 0, &raw, &error) else {
      // Only authoritative SMB not-found responses can establish absence.
      if error.response_received != 0 && [UInt32(0xc0000034), UInt32(0xc000003a), UInt32(0xc000000f)].contains(error.nt_status) { return nil }
      throw Self.failure(error, "stat")
    }
    try close(handle)
    return Self.entry(raw, path)
  }
  public func list(_ path: String) throws -> [SMBEntry] {
    var names: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?, count = 0
    var error = ms_smb_error()
    guard ms_smb_list(connection, try wirePath(path), &names, &count, &error) == 0 else {
      throw Self.failure(error, "list")
    }
    defer { ms_smb_free_names(names, count) }
    var entries = [SMBEntry]()
    for i in 0..<count {
      guard let namePointer = names?[i] else { throw ShelfError.message("SMB 枚举返回空成员") }
      let name = String(cString: namePointer)
      guard relativeSafe(name), !name.contains("/"), !name.contains("\\"),
        let entry = try stat(join(path, name)) else {
        throw ShelfError.message("SMB 枚举期间成员变化或路径无效")
      }
      entries.append(entry)
    }
    return entries
  }
  @discardableResult public func readFile(_ path: String, expected: SMBIdentity?,
    consume: (Data) throws -> Void) throws -> SMBEntry {
    let (handle, initial) = try open(path)
    var closed = false
    defer { if !closed { _ = ms_smb_close(handle, nil) } }
    guard initial.kind == .file, expected == nil || expected == initial.identity else {
      throw ShelfError.message("SMB 源文件身份已变化：\(path)")
    }
    var bytes = [UInt8](repeating: 0, count: 65536), offset: UInt64 = 0
    var error = ms_smb_error()
    while true {
      let count = ms_smb_read(handle, offset, &bytes, UInt32(bytes.count), &error)
      guard count >= 0 else { throw Self.failure(error, "read") }
      if count == 0 { break }
      offset += UInt64(count)
      guard offset <= initial.size else { throw ShelfError.message("SMB 源文件在读取期间增长") }
      try consume(Data(bytes[0..<Int(count)]))
    }
    var raw = ms_smb_entry()
    guard ms_smb_handle_entry(handle, &raw, &error) == 0 else { throw Self.failure(error, "read-proof") }
    guard offset == initial.size, initial.sameObjectAndContentMetadata(Self.entry(raw, path)) else {
      throw ShelfError.message("SMB 源文件在读取期间变化")
    }
    closed = true; try close(handle)
    guard let named = try stat(path), initial.sameObjectAndContentMetadata(named) else {
      throw ShelfError.message("SMB 源文件路径在读取期间变化")
    }
    return initial
  }
  @discardableResult public func createFileExclusive(_ path: String,
    didCreate: (SMBEntry) throws -> Void,
    produce: (_ append: (Data) throws -> Void) throws -> Void) throws -> SMBEntry {
    let (handle, initial) = try open(path, flags: UInt32(MS_SMB_OPEN_WRITE | MS_SMB_OPEN_CREATE_EXCLUSIVE))
    var closed = false
    defer { if !closed { _ = ms_smb_close(handle, nil) } }
    guard initial.kind == .file else { throw ShelfError.message("SMB 新建对象类型不符") }
    try didCreate(initial)
    var offset: UInt64 = 0, error = ms_smb_error()
    try produce { data in
      try data.withUnsafeBytes { bytes in
        var consumed = 0
        while consumed < bytes.count {
          let count = ms_smb_write(handle, offset, bytes.baseAddress!.advanced(by: consumed).assumingMemoryBound(to: UInt8.self),
            UInt32(min(65536, bytes.count - consumed)), &error)
          guard count > 0 else { throw Self.failure(error, "write") }
          consumed += Int(count); offset += UInt64(count)
        }
      }
    }
    guard ms_smb_flush(handle, &error) == 0 else { throw Self.failure(error, "flush") }
    var raw = ms_smb_entry()
    guard ms_smb_handle_entry(handle, &raw, &error) == 0 else { throw Self.failure(error, "write-proof") }
    let final = Self.entry(raw, path)
    guard final.identity == initial.identity, final.size == offset else { throw ShelfError.message("SMB 写入完成身份或长度不符") }
    closed = true; try close(handle)
    guard let named = try stat(path), named.sameObjectAndContentMetadata(final) else { throw ShelfError.message("SMB 目标路径已变化") }
    return final
  }
  @discardableResult public func createDirectoryExclusive(_ path: String) throws -> SMBEntry {
    let (handle, entry) = try open(path, flags: UInt32(MS_SMB_OPEN_DIRECTORY | MS_SMB_OPEN_CREATE_EXCLUSIVE))
    try close(handle)
    guard entry.kind == .directory else { throw ShelfError.message("SMB 创建目录类型不符") }
    return entry
  }
  private func mutationResult(_ code: Int32, _ error: ms_smb_error, _ operation: String) -> SMBMutationResult {
    SMBMutationResult(code == MS_SMB_MUTATION_APPLIED ? .applied : code == MS_SMB_MUTATION_REJECTED ? .rejected : .unknown,
      errors: error.code == 0 ? [] : [SMBErrorRecord(operation: operation,
        phase: "SMB response_received=\(error.response_received)", code: Int64(error.nt_status != 0 ? error.nt_status : UInt32(bitPattern: error.code)), message: Self.message(error))])
  }
  public func renameNoReplace(_ from: String, to: String, expected: SMBIdentity) throws -> SMBMutationResult {
    let (handle, _) = try open(from, flags: UInt32(MS_SMB_OPEN_DELETE))
    var identity = try Self.rawIdentity(expected), error = ms_smb_error()
    let result = ms_smb_rename_no_replace(handle, try wirePath(to), &identity, &error)
    var answer = mutationResult(result, error, "rename-no-replace")
    var closeError = ms_smb_error()
    if ms_smb_close(handle, &closeError) != 0 {
      answer.errors += mutationResult(Int32(MS_SMB_MUTATION_UNKNOWN), closeError, "close-after-rename").errors
      if answer.state == .applied { answer.state = .unknown }
    }
    return answer
  }
  public func removeExpected(_ path: String, expected: SMBIdentity, directory: Bool,
    content: SMBDeleteProof?) throws -> SMBMutationResult {
    var identity = try Self.rawIdentity(expected)
    let (handle, entry) = try open(path, flags: UInt32(MS_SMB_OPEN_DELETE))
    var consumed = false
    defer { if !consumed { _ = ms_smb_close(handle, nil) } }
    guard entry.identity == expected, entry.kind == (directory ? .directory : .file) else {
      throw ShelfError.message("SMB 删除对象身份或类型变化；保留对象")
    }
    var error = ms_smb_error()
    if let content {
      guard !directory, content.entry.sameObjectAndContentMetadata(entry), entry.links == 1 else {
        throw ShelfError.message("SMB 源变化：删除前元数据不符；保留源")
      }
      // DELETE opens deny FILE_SHARE_WRITE; read, proof and disposition all use
      // this one handle. A write-capable competing open must be rejected.
      var hasher = SHA256(), offset: UInt64 = 0
      var bytes = [UInt8](repeating: 0, count: 65536)
      while true {
        let n = ms_smb_read(handle, offset, &bytes, UInt32(bytes.count), &error)
        guard n >= 0 else { throw Self.failure(error, "delete-content-proof") }
        if n == 0 { break }
        offset += UInt64(n)
        guard offset <= entry.size else { throw ShelfError.message("SMB 源变化：清理期间文件增长") }
        hasher.update(data: Data(bytes[0..<Int(n)]))
      }
      var raw = ms_smb_entry()
      guard ms_smb_handle_entry(handle, &raw, &error) == 0 else { throw Self.failure(error, "delete-metadata-proof") }
      guard offset == entry.size, entry.sameObjectAndContentMetadata(Self.entry(raw, path)),
        hasher.finalize().map({ String(format: "%02x", $0) }).joined() == content.sha256 else {
        throw ShelfError.message("SMB 源变化：清理前内容校验失败；保留源")
      }
    }
    consumed = true
    let result = ms_smb_remove_expected(handle, &identity, &error)
    return mutationResult(result, error, "remove-expected")
  }
}
