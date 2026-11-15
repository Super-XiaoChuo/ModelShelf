import Foundation
import XCTest
@testable import ModelShelfCore

/// Pure journal/identity contract checks. These do not simulate SMB, and are not
/// evidence of network behavior; production protocol cases run in the loopback harness.
final class SMBIdentityStateTests: XCTestCase {
  private func identity(_ file: String = "0000000000000042") -> SMBIdentity {
    SMBIdentity(serverGUID: "1234567890abcdef1234567890abcdef", volumeID: "00abcdef",
      fileID: file, creationTime: 134_000_000_000_000_000)
  }
  func testNamespaceBindsServerEpochVolumeAndRootObject() {
    let original = identity()
    let namespace = SMBNamespaceIdentity(serverGUID: original.serverGUID, volumeID: original.volumeID, root: original)
    XCTAssertTrue(namespace.isUsable)
    var restarted = namespace
    restarted.serverGUID = "abcdef1234567890abcdef1234567890"
    XCTAssertFalse(restarted.isUsable)
    var wrongVolume = namespace
    wrongVolume.volumeID = "00000001"
    XCTAssertFalse(wrongVolume.isUsable)
    var reusedFile = original
    reusedFile.creationTime += 1
    XCTAssertNotEqual(original, reusedFile)
    XCTAssertNotEqual(original, identity("0000000000000043"))
  }
  func testUnknownOrSyntheticIdentityDoesNotQualify() {
    var value = identity()
    value.fileID = "nonce-or-same-sha256"
    XCTAssertFalse(value.isUsable)
    value = identity(); value.serverGUID = String(repeating: "0", count: 32)
    XCTAssertFalse(value.isUsable)
    value = identity(); value.creationTime = 0
    XCTAssertFalse(value.isUsable)
    value = identity(); value.volumeID = "abcdef"
    XCTAssertFalse(value.isUsable)
  }
  func testOnlyExplicitIsolatedLoopbackProfileCanConnect() throws {
    var endpoint = SMBEndpoint(host: "127.0.0.1", port: 14450, share: "models", rootPath: "synthetic/run", user: "synthetic")
    XCTAssertNoThrow(try endpoint.validate())
    for host in ["my-nas.local", "localhost", "192.0.2.10", "127.0.0.1@real-host"] {
      endpoint.host = host; XCTAssertThrowsError(try endpoint.validate())
    }
    endpoint.host = "127.0.0.1"; endpoint.identityProfile = "generic-nas"
    XCTAssertThrowsError(try endpoint.validate())
    endpoint.identityProfile = "modelshelf-isolated-v3"; endpoint.rootPath = "../models"
    XCTAssertThrowsError(try endpoint.validate())
  }
  func testPublicationUnknownJournalPreservesIntentProofAndRawFailure() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/smb-contract/" + UUID().uuidString
    for path in ["local/Model", "virtual-target", "state"] {
      try FileManager.default.createDirectory(atPath: join(base, path), withIntermediateDirectories: true)
    }
    defer { try? FileManager.default.removeItem(atPath: base) }
    try Data("SYNTHETIC journal-only fixture, no protocol claim".utf8)
      .write(to: URL(fileURLWithPath: join(base, "local/Model/file")))
    let source = try LibraryRoot.capture(join(base, "local"))
    let destination = try LibraryRoot.capture(join(base, "virtual-target"))
    let package = try XCTUnwrap(Scanner.scan(source).first)
    var job = TransferJob(source: source, destination: destination, package: package)
    let proof = identity()
    let endpoint = SMBEndpoint(host: "127.0.0.1", port: 14450, share: "models", rootPath: "synthetic", user: "synthetic")
    job.smb = SMBTransferBinding(endpoint: endpoint, namespace: SMBNamespaceIdentity(serverGUID: proof.serverGUID, volumeID: proof.volumeID, root: proof))
    job.smb?.payloadIdentity = proof; job.smb?.phase = .unknown; job.smb?.publishAttempts = 1
    var failure = SMBErrorRecord(operation: "SET_INFO", phase: "response", code: -104, message: "connection reset; finality unknown")
    failure.recorded = Date(timeIntervalSince1970: 1_700_000_000)
    job.smb?.rawErrors = [failure]
    job.publishIntent = true; job.state = .publicationUnknown; job.sourceSide = 0
    let store = try JournalStore(path: join(base, "state"))
    try store.saveJob(job)
    let decoded = try XCTUnwrap(store.jobs().first)
    XCTAssertEqual(decoded.smb, job.smb)
    XCTAssertTrue(decoded.publishIntent)
    XCTAssertFalse(decoded.published)
    XCTAssertFalse(decoded.state.terminal)
    XCTAssertTrue(decoded.blocks(package))
    XCTAssertEqual(decoded.smb?.publishAttempts, 1)
    XCTAssertEqual(decoded.smb?.rawErrors.first?.code, -104)
    XCTAssertTrue(FileManager.default.fileExists(atPath: join(base, "local/Model/file")))
  }
}
