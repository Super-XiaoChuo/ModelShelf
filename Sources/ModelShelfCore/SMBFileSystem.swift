import Foundation

/// The implementation must use actual SMB operations. Names, file contents and
/// local instrumentation are never implementations of identity validation.
public protocol SMBRemoteFileSystem: AnyObject {
  var endpoint: SMBEndpoint { get }
  var namespace: SMBNamespaceIdentity { get }
  var availableBytes: UInt64 { get throws }
  func validateNamespace(_ expected: SMBNamespaceIdentity) throws
  func stat(_ path: String) throws -> SMBEntry?
  /// Complete enumeration. A protocol error must throw, never look like EOF.
  func list(_ path: String) throws -> [SMBEntry]
  /// Open, validate expected identity, read complete contents on that same handle.
  /// The adapter checks size/identity again before closing; chunks are bounded.
  @discardableResult
  func readFile(_ path: String, expected: SMBIdentity?,
                consume: (Data) throws -> Void) throws -> SMBEntry
  /// Exclusive CREATE; keep the handle through all writes, flush and close.
  @discardableResult
  func createFileExclusive(_ path: String,
                           didCreate: (SMBEntry) throws -> Void,
                           produce: (_ append: (Data) throws -> Void) throws -> Void) throws -> SMBEntry
  @discardableResult
  func createDirectoryExclusive(_ path: String) throws -> SMBEntry
  /// Open and verify the original object, then SET_INFO on that same handle.
  /// Rejected requires an authoritative non-commit result. Transport/close
  /// errors with uncertain finality MUST return unknown, not rejected.
  func renameNoReplace(_ from: String, to: String, expected: SMBIdentity) throws -> SMBMutationResult
  /// Verify identity and SET_DISPOSITION on the same open handle, no path unlink.
  func removeExpected(_ path: String, expected: SMBIdentity, directory: Bool,
                      content: SMBDeleteProof?) throws -> SMBMutationResult
}

public typealias SMBTransportFactory = (SMBEndpoint) throws -> any SMBRemoteFileSystem

public enum SMBTransferEvent: String {
  case afterPrepared, afterMember, beforePublish, afterPublishBeforePersist,
       beforeReconcile, afterReconcile, beforeSourceCleanup, afterSourceMemberCleanup
}

public extension SMBRemoteFileSystem {
  func removeExpected(_ path: String, expected: SMBIdentity, directory: Bool) throws -> SMBMutationResult {
    try removeExpected(path, expected: expected, directory: directory, content: nil)
  }
  @discardableResult
  func createFileExclusive(_ path: String,
                          produce: (_ append: (Data) throws -> Void) throws -> Void) throws -> SMBEntry {
    try createFileExclusive(path, didCreate: { _ in }, produce: produce)
  }
  func requireIdentity(_ path: String, expected: SMBIdentity? = nil) throws -> SMBEntry {
    guard let value = try stat(path), value.kind != .unsafe, value.identity.isUsable,
      value.identity.serverGUID == namespace.serverGUID,
      value.identity.volumeID == namespace.volumeID,
      expected == nil || value.identity == expected
    else { throw ShelfError.message("SMB 对象身份不可用或已变化：\(path)；保留两端") }
    return value
  }
}
