import CSMBTransport
import Foundation
import ModelShelfCore

/// Real SMB share-mode verification. The caller starts the isolated service;
/// this function opens only the supplied, marker-validated synthetic session.
/// The exclusive synthetic file is retained as evidence, never deleted here.
func smbSharingProof(session: SMBSyntheticSession) throws -> [String: Bool] {
  try session.endpoint.validate()
  let project = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .resolvingSymlinksInPath().path
  let fixtureURL = URL(fileURLWithPath: session.fixtureRoot).standardizedFileURL
  guard fixtureURL.path.hasPrefix(project + "/.test-data/smb-loopback-v3/run-"),
    fixtureURL.path == session.fixtureRoot,
    fixtureURL.resolvingSymlinksInPath() == fixtureURL,
    session.endpoint.user == "fixture", session.endpoint.domain == "WORKGROUP",
    session.endpoint.share == "modelshelf_fixture", session.endpoint.rootPath.isEmpty
  else { throw ShelfError.message("Sharing proof requires the isolated synthetic session") }
  let root = try SafeRoot(path: session.fixtureRoot)
  guard try root.volume().type == "apfs",
    try root.read("SYNTHETIC_SESSION", limit: 128)
      == Data("ModelShelf synthetic SMB production v3\n".utf8)
  else { throw ShelfError.message("Synthetic sharing session marker missing") }

  func failure(_ operation: String, _ error: ms_smb_error) -> Error {
    ShelfError.message("SMB sharing proof \(operation) failed: code=\(error.code), status=\(String(format: "%08x", error.nt_status)), reply=\(error.response_received)")
  }
  let endpoint = session.endpoint
  var error = ms_smb_error()
  guard let first = ms_smb_connect("\(endpoint.host):\(endpoint.port)", endpoint.share,
    "fixture", "fixture-only-password", "WORKGROUP", nil, &error)
  else { throw failure("first-connect", error) }
  defer { ms_smb_disconnect(first) }
  var guid = [UInt8](repeating: 0, count: 16)
  guard ms_smb_server_guid(first, &guid, &error) == 0 else { throw failure("server-guid", error) }
  let secondOptional = guid.withUnsafeBufferPointer {
    ms_smb_connect("\(endpoint.host):\(endpoint.port)", endpoint.share,
      "fixture", "fixture-only-password", "WORKGROUP", $0.baseAddress, &error)
  }
  guard let second = secondOptional else { throw failure("second-connect", error) }
  defer { ms_smb_disconnect(second) }
  var firstHandle: OpaquePointer?
  var secondHandle: OpaquePointer?
  defer {
    if let handle = secondHandle { _ = ms_smb_close(handle, nil) }
    if let handle = firstHandle { _ = ms_smb_close(handle, nil) }
  }
  let filename = "SyntheticSharingProof-\(UUID().uuidString).bin"
  var entry = ms_smb_entry()
  firstHandle = ms_smb_open(first, filename,
    UInt32(MS_SMB_OPEN_WRITE | MS_SMB_OPEN_CREATE_EXCLUSIVE), &entry, &error)
  guard let writer = firstHandle else { throw failure("exclusive-create", error) }
  let bytes = [UInt8](repeating: 0x53, count: 65_537)
  var written = 0
  var writeLimitObserved = false
  while written < bytes.count {
    let remaining = bytes.count - written
    let count = bytes.withUnsafeBufferPointer {
      ms_smb_write(writer, UInt64(written), $0.baseAddress!.advanced(by: written), UInt32(remaining), &error)
    }
    guard count > 0, count <= remaining else { throw failure("write", error) }
    if written == 0 { writeLimitObserved = count == 65_536 }
    written += Int(count)
  }
  guard ms_smb_flush(writer, &error) == 0 else { throw failure("flush", error) }
  guard ms_smb_handle_entry(writer, &entry, &error) == 0, entry.size == UInt64(bytes.count)
  else { throw failure("created-entry", error) }
  let originalID = entry.identity.file_id
  let originalVolume = entry.identity.volume_serial

  let blockedDelete = ms_smb_open(second, filename, UInt32(MS_SMB_OPEN_DELETE), &entry, &error)
  if let unexpected = blockedDelete {
    _ = ms_smb_close(unexpected, nil)
    throw ShelfError.message("Existing writer did not block deny-write DELETE open")
  }
  guard error.response_received == 1, error.nt_status == 0xC0000043
  else { throw failure("writer-must-block-delete", error) }
  firstHandle = nil
  guard ms_smb_close(writer, &error) == 0 else { throw failure("writer-close", error) }

  secondHandle = ms_smb_open(second, filename, UInt32(MS_SMB_OPEN_DELETE), &entry, &error)
  guard let deletion = secondHandle, entry.identity.file_id == originalID,
    entry.identity.volume_serial == originalVolume
  else { throw failure("delete-open-after-writer-close", error) }
  let blockedWriter = ms_smb_open(first, filename, UInt32(MS_SMB_OPEN_WRITE), &entry, &error)
  if let unexpected = blockedWriter {
    _ = ms_smb_close(unexpected, nil)
    throw ShelfError.message("Existing deny-write DELETE handle did not block new writer")
  }
  guard error.response_received == 1, error.nt_status == 0xC0000043
  else { throw failure("delete-must-block-writer", error) }

  // READ is performed through the same DELETE handle, as source cleanup does.
  var read = [UInt8](repeating: 0, count: bytes.count)
  var offset = 0
  var readLimitObserved = false
  while offset < read.count {
    let remaining = read.count - offset
    let count = read.withUnsafeMutableBufferPointer {
      ms_smb_read(deletion, UInt64(offset), $0.baseAddress!.advanced(by: offset), UInt32(remaining), &error)
    }
    guard count > 0, count <= remaining else { throw failure("read-through-delete-handle", error) }
    if offset == 0 { readLimitObserved = count == 65_536 }
    offset += Int(count)
  }
  guard read == bytes else { throw ShelfError.message("Synthetic sharing bytes changed") }
  secondHandle = nil
  guard ms_smb_close(deletion, &error) == 0 else { throw failure("delete-handle-close", error) }

  firstHandle = ms_smb_open(first, filename, UInt32(MS_SMB_OPEN_WRITE), &entry, &error)
  guard let reopened = firstHandle, entry.identity.file_id == originalID,
    entry.identity.volume_serial == originalVolume, entry.size == UInt64(bytes.count)
  else { throw failure("writer-after-release", error) }
  let one: [UInt8] = [0x53]
  let count = one.withUnsafeBufferPointer { ms_smb_write(reopened, 0, $0.baseAddress!, 1, &error) }
  guard count == 1, ms_smb_flush(reopened, &error) == 0 else { throw failure("write-after-release", error) }
  firstHandle = nil
  guard ms_smb_close(reopened, &error) == 0 else { throw failure("final-close", error) }

  let result = [
    "two_independent_connections": true,
    "server_guid_matched": true,
    "existing_writer_blocks_delete_deny_write": true,
    "delete_deny_write_blocks_new_writer": true,
    "same_delete_handle_reads_original_content": true,
    "writer_succeeds_after_delete_handle_closes": true,
    "negotiated_write_limit_65536_observed": writeLimitObserved,
    "negotiated_read_limit_65536_observed": readLimitObserved,
    "synthetic_file_retained": true,
  ]
  guard writeLimitObserved, readLimitObserved else {
    throw ShelfError.message("Negotiated 64 KiB request clamp was not observed")
  }
  struct Evidence: Encodable {
    let syntheticOnly: Bool
    let remoteFile: String
    let size: Int
    let result: [String: Bool]
  }
  let evidence = try JSONEncoder().encode(Evidence(syntheticOnly: true,
    remoteFile: filename, size: bytes.count, result: result))
  let evidencePath = "state/" + filename + ".json"
  let fd = try root.file(evidencePath, write: true, exclusive: true)
  let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
  try output.write(contentsOf: evidence)
  try output.synchronize()
  try output.close()
  return result
}
