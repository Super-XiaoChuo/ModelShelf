import CSafeFS
import CryptoKit
import Darwin
import Foundation

public enum ExclusiveRenameStatus: String, Codable {
  case supported, unsupported, unknown
}

public struct ExclusiveRenameSupport: Codable {
  public let status: ExclusiveRenameStatus
  public let errorCode: Int32?

  public init(status: ExclusiveRenameStatus, errorCode: Int32? = nil) {
    self.status = status
    self.errorCode = status == .unknown ? errorCode : nil
  }

  // Only the documented affirmative result permits the mutation gate. Neither
  // an unreported capability nor an unexpected result is affirmative support.
  static func fromQueryResult(_ value: Int32, errorCode: Int32) -> ExclusiveRenameSupport {
    switch value {
    case 1: return ExclusiveRenameSupport(status: .supported)
    case 0: return ExclusiveRenameSupport(status: .unsupported)
    case -1:
      return ExclusiveRenameSupport(status: .unknown, errorCode: errorCode > 0 ? errorCode : EIO)
    default: return ExclusiveRenameSupport(status: .unknown, errorCode: EPROTO)
    }
  }

  public func requireSupported(role: String, path: String) throws {
    guard status == .supported else {
      throw ExclusiveRenameCapabilityError(role: role, path: path, capability: self)
    }
  }
}

// A capability query failure is distinct from a volume explicitly declaring
// that it cannot provide exclusive rename. Both stop new filesystem mutations.
public struct ExclusiveRenameCapabilityError: Error, LocalizedError {
  public let role: String
  public let path: String
  public let capability: ExclusiveRenameSupport
  public var code: String {
    capability.status == .unsupported ? "exclusive_rename_unsupported" : "exclusive_rename_unknown"
  }
  public var errorDescription: String? {
    let detail: String
    if capability.status == .unsupported {
      detail = "不支持安全的不覆盖改名。整包发布与源清理需要此能力；请使用已验证支持此能力的卷。重新登录或普通重试不能补齐此能力。"
    } else if capability.errorCode == EACCES || capability.errorCode == EPERM {
      detail = "权限阻止了不覆盖改名能力查询，请核对当前目录的访问授权。能力确认前保持现状。"
    } else {
      detail = "无法确认安全的不覆盖改名能力：查询失败或卷未声明支持。请检查目录是否仍可访问，待能力查询明确成功后再继续。"
    }
    let systemError = capability.errorCode.map {
      " 系统查询：\(String(cString: strerror($0))) (\($0))。"
    } ?? ""
    return "[\(code)] \(role)卷\(detail)\(systemError) 目录：\(path)。已停止新的文件变更，保留现有源和目标。"
  }
}

public enum PublishStrategy: String, Codable {
  case exclusiveRename, claimedDirectory
}
public final class SafeRoot {
  public let fd: Int32, path: String
  /// Test-only: roots under these path prefixes behave like a volume without
  /// exclusive rename, so the claimed-directory path can run on local APFS.
  /// Also settable through MODELSHELF_SIMULATE_NO_EXCL (colon-separated) for
  /// the acceptance probe. Never set by the application itself.
  public static var noExclusiveRenamePrefixes: [String] = {
    (ProcessInfo.processInfo.environment["MODELSHELF_SIMULATE_NO_EXCL"] ?? "")
      .split(separator: ":").map(String.init)
  }()
  static func simulatesNoExclusiveRename(_ path: String) -> Bool {
    noExclusiveRenamePrefixes.contains { path == $0 || path.hasPrefix($0 + "/") }
  }
  public init(path: String) throws {
    self.path = path
    fd = ms_root(path)
    if fd < 0 { throw ShelfError.posix("无法打开目录 \(path)", errno) }
  }
  init(fd: Int32, path: String) {
    self.fd = fd
    self.path = path
  }
  deinit { close(fd) }
  func check(_ value: Int32, _ op: String) throws {
    if value < 0 { throw ShelfError.posix(op, errno) }
  }
  public func stamp(_ relative: String) throws -> Stamp {
    var s = MSStat()
    try check(ms_stat(fd, relative, &s), "读取状态 \(relative)")
    return convert(s)
  }
  public func exists(_ relative: String) throws -> Bool {
    var s = MSStat()
    if ms_stat(fd, relative, &s) == 0 { return true }
    if errno == ENOENT { return false }
    throw ShelfError.posix("检查路径 \(relative)", errno)
  }
  public func volume() throws -> VolumeInfo {
    var v = MSVolume()
    try check(ms_volume(fd, &v), "读取卷信息")
    func str<T>(_ x: inout T) -> String {
      withUnsafePointer(to: &x) {
        $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) }
      }
    }
    var source = str(&v.source)
    if source.hasPrefix("//"), let at = source.firstIndex(of: "@") {
      source = "//" + source[source.index(after: at)...]
    }
    let type = str(&v.type)
    var uuid: String? = nil
    if type != "smbfs" {
      var bytes = [UInt8](repeating: 0, count: 16)
      if ms_volume_uuid(fd, &bytes) == 0 {
        uuid = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
          bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15])).uuidString
      }
    }
    return VolumeInfo(
      type: type, source: source, mount: str(&v.mount), available: v.available,
      total: v.total, uuid: uuid)
  }
  public func names(_ relative: String = "") throws -> [String] {
    let d = ms_directory(fd, relative, 0)
    try check(d, "打开目录 \(relative)")
    guard let stream = fdopendir(d) else {
      close(d)
      throw ShelfError.posix("读取目录", errno)
    }
    defer { closedir(stream) }
    var names = [String]()
    errno = 0
    while let e = readdir(stream) {
      let n = withUnsafePointer(to: &e.pointee.d_name) { p in
        p.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) }
      }
      if n != "." && n != ".." { names.append(n) }
      errno = 0
    }
    if errno != 0 { throw ShelfError.posix("列举目录 \(relative)", errno) }
    return names.sorted()
  }
  public func mkdir(_ relative: String) throws {
    guard relativeSafe(relative) else { throw ShelfError.message("不安全路径") }
    try check(ms_mkdir(fd, relative), "建立目录 \(relative)")
  }
  public func file(_ relative: String, write: Bool = false, exclusive: Bool = false) throws -> Int32
  {
    guard relativeSafe(relative) else { throw ShelfError.message("不安全文件路径 \(relative)") }
    let f = ms_open(fd, relative, write ? 1 : 0, exclusive ? 1 : 0)
    try check(f, "打开文件 \(relative)")
    return f
  }
  public func rename(_ from: String, toRoot: SafeRoot, to: String) throws {
    try check(ms_rename(fd, from, toRoot.fd, to), "不覆盖发布/改名 \(to)")
  }
  public func requireExclusiveRename(_ role: String) throws {
    try exclusiveRenameSupport().requireSupported(role: role, path: path)
  }
  /// How a complete package can be published on this volume without overwriting.
  /// A volume that lacks exclusive rename (macOS smbfs) uses an exclusively
  /// created package directory instead. Permission or I/O failures of the
  /// capability query still stop new mutations.
  public func publishStrategy(_ role: String) throws -> PublishStrategy {
    let support = exclusiveRenameSupport()
    switch support.status {
    case .supported: return .exclusiveRename
    case .unsupported: return .claimedDirectory
    case .unknown:
      if support.errorCode == ENOTSUP { return .claimedDirectory }
      throw ExclusiveRenameCapabilityError(role: role, path: path, capability: support)
    }
  }
  var allowExclusive: Int32 { SafeRoot.simulatesNoExclusiveRename(path) ? 0 : 1 }
  /// Exclusive creation of one directory; an existing name is an error.
  public func mkdirExclusive(_ relative: String) throws {
    guard relativeSafe(relative) else { throw ShelfError.message("不安全路径") }
    try check(ms_mkdir_exclusive(fd, relative), "独占建立目录 \(relative)")
  }
  /// Rename whose destination parent is a directory owned by the calling task
  /// (staging, quarantine or a claimed package directory).
  public func renameOwned(_ from: String, toRoot: SafeRoot, to: String) throws {
    try check(
      ms_rename_owned(fd, from, toRoot.fd, to, min(allowExclusive, toRoot.allowExclusive)),
      "任务目录内改名 \(to)")
  }
  /// Non-overwriting move of one regular file to a name outside task-owned
  /// directories. Without exclusive rename the name is claimed first.
  public func renameClaimingFile(_ from: String, toRoot: SafeRoot, to: String) throws {
    try check(
      ms_rename_claiming_file(fd, from, toRoot.fd, to, min(allowExclusive, toRoot.allowExclusive)),
      "不覆盖放回 \(to)")
  }
  // Read-only diagnostic of the opened volume. Unknown is never treated as support.
  // This is not a claim that a real SMB transfer or server durability has been tested.
  public func exclusiveRenameSupport() -> ExclusiveRenameSupport {
    if SafeRoot.simulatesNoExclusiveRename(path) { return ExclusiveRenameSupport(status: .unsupported) }
    let value = ms_exclusive_rename_capability(fd)
    let code = errno
    return ExclusiveRenameSupport.fromQueryResult(value, errorCode: code)
  }
  public func setModified(_ relative: String, seconds: Int64, nanos: Int64) throws {
    try check(ms_time_path(fd, relative, seconds, nanos), "保留修改时间 \(relative)")
  }
  public func unlink(_ relative: String, directory: Bool = false) throws {
    try check(ms_unlink(fd, relative, directory ? 1 : 0), "移除 \(relative)")
  }
  public func read(_ relative: String, limit: Int = 16 * 1024 * 1024) throws -> Data {
    let f = try file(relative)
    defer { close(f) }
    var s = MSStat()
    try check(ms_fstat(f, &s), "文件状态")
    guard s.size <= UInt64(limit) else { throw ShelfError.message("元数据超过读取上限：\(relative)") }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
      let n = Darwin.read(f, &buffer, buffer.count)
      if n < 0 { throw ShelfError.posix("读取 \(relative)", errno) }
      if n == 0 { break }
      guard data.count + n <= limit else { throw ShelfError.message("元数据读取期间超过安全上限：\(relative)") }
      data.append(contentsOf: buffer[0..<n])
    }
    return data
  }
  public func write(_ relative: String, data: Data, exclusive: Bool = true) throws {
    let f = try file(relative, write: true, exclusive: exclusive)
    defer { close(f) }
    try data.withUnsafeBytes { p in
      var offset = 0
      while offset < p.count {
        let n = Darwin.write(f, p.baseAddress!.advanced(by: offset), p.count - offset)
        if n <= 0 { throw ShelfError.posix("写入 \(relative)", errno) }
        offset += n
      }
    }
    try check(ms_sync(f), "同步 \(relative)")
  }
  /// `read` is told the size of each piece as it is hashed, for progress.
  public func hash(_ relative: String, checkpoint: () throws -> Void = {}, read: (Int) -> Void = { _ in }) throws -> String {
    let f = try file(relative)
    defer { close(f) }
    // Verification must read what the volume actually stores. Without this a
    // file that was just written is served from the local cache (measured on
    // a mounted SMB share: the read-back never reached the server).
    guard fcntl(f, F_NOCACHE, 1) == 0 else { throw ShelfError.posix("关闭读缓存 \(relative)", errno) }
    return try streamHash(f, checkpoint: checkpoint, read: read)
  }
  public func removeOwnedTree(_ relative: String) throws {  // Only callers that validated the per-job ownership token may call this.
    let s = try stamp(relative)
    // Both read just now, so the device numbers can be compared: whatever is
    // mounted inside a task's folder is not the task's and is never deleted.
    guard s.device == (try stamp("")).device else {
      throw ShelfError.message("临时目录里挂载了别的磁盘或共享：\(relative)；保留")
    }
    guard s.directory else {
      try unlink(relative)
      return
    }
    let childFD = ms_directory(fd, relative, 0)
    try check(childFD, "打开临时目录")
    let child = SafeRoot(fd: childFD, path: join(path, relative))
    guard s.sameIdentity(try child.stamp("")) else { throw ShelfError.message("临时目录身份变化") }
    for name in try child.names() { try child.removeOwnedTree(name) }
    guard s.sameIdentity(try stamp(relative)) else { throw ShelfError.message("临时目录已被替换；保留替代目录") }
    try unlink(relative, directory: true)
  }
}
func convert(_ s: MSStat) -> Stamp {
  Stamp(
    device: s.device, inode: s.inode, size: s.size, seconds: s.seconds, nanos: s.nanos,
    mode: s.mode, links: s.links)
}
func stampFD(_ fd: Int32) throws -> Stamp {
  var s = MSStat()
  guard ms_fstat(fd, &s) == 0 else { throw ShelfError.posix("文件描述符状态", errno) }
  return convert(s)
}
func streamHash(_ fd: Int32, checkpoint: () throws -> Void = {}, read: (Int) -> Void = { _ in }) throws -> String {
  // Reading runs ahead on its own thread while this thread hashes.
  let reader = ReadAhead(fd: fd, operation: "SHA-256 读取")
  defer { reader.close() }
  var hasher = SHA256()
  while true {
    try checkpoint()
    guard let (buffer, n) = try reader.next() else { break }
    hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: n))
    reader.recycle(buffer)
    read(n)
  }
  return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}
