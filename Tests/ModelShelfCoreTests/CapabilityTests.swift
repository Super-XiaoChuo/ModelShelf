import Darwin
import Foundation
import XCTest

@testable import ModelShelfCore

// All files are small, newly created project fixtures, retained for inspection.
// No SMB, system Trash, mount changes, chmod, or permanent deletion is used.
final class CapabilityTests: XCTestCase {
  private struct Fixture {
    let source: LibraryRoot
    let destination: LibraryRoot
    let package: ModelPackage
    let store: JournalStore
  }

  private func fixture() throws -> Fixture {
    let base = FileManager.default.currentDirectoryPath
      + "/.test-data/capability-v015/" + UUID().uuidString
    for name in ["source", "destination", "state"] {
      try FileManager.default.createDirectory(
        atPath: join(base, name), withIntermediateDirectories: true)
    }
    let source = try LibraryRoot.capture(join(base, "source"))
    let destination = try LibraryRoot.capture(join(base, "destination"))
    let fs = try source.openVerified()
    try fs.mkdir("Model/empty")
    try fs.write("Model/weights.bin", data: Data("SYNTHETIC capability fixture".utf8))
    try fs.write("Model/config.json", data: Data("{}".utf8))
    try destination.openVerified().write("existing-sentinel.txt", data: Data("Keep unchanged".utf8))
    let package = try XCTUnwrap(Scanner.scan(source).first { $0.name == "Model" })
    XCTAssertTrue(package.issues.isEmpty)
    return Fixture(source: source, destination: destination, package: package,
      store: try JournalStore(path: join(base, "state")))
  }

  private func hashes(_ root: LibraryRoot, _ package: ModelPackage) throws -> [String: String] {
    let fs = try root.openVerified()
    return try Dictionary(uniqueKeysWithValues: package.members.map {
      ($0.relative, try fs.hash($0.source))
    })
  }

  func testA08_OnlyAffirmativeQueryValueAllowsMutationGate() throws {
    let supported = ExclusiveRenameSupport.fromQueryResult(1, errorCode: EACCES)
    XCTAssertEqual(supported.status, .supported)
    XCTAssertNil(supported.errorCode, "Successful queries must not expose stale errno")
    XCTAssertNoThrow(try supported.requireSupported(role: "目标", path: "/synthetic"))

    let unsupported = ExclusiveRenameSupport.fromQueryResult(0, errorCode: EACCES)
    XCTAssertEqual(unsupported.status, .unsupported)
    XCTAssertNil(unsupported.errorCode)
    XCTAssertThrowsError(try unsupported.requireSupported(role: "目标", path: "/synthetic"))

    for (value, code) in [(Int32(-1), EACCES), (-1, ENOTSUP), (-1, Int32(0)),
      (2, Int32(0)), (Int32.min, Int32(0))]
    {
      let unknown = ExclusiveRenameSupport.fromQueryResult(value, errorCode: code)
      XCTAssertEqual(unknown.status, .unknown)
      XCTAssertNotNil(unknown.errorCode)
      XCTAssertThrowsError(try unknown.requireSupported(role: "源", path: "/synthetic"))
    }
  }

  func testA08_CapabilityReportKeepsLegacyJSONStatusAndTypedErrors() throws {
    for status in [ExclusiveRenameStatus.supported, .unsupported, .unknown] {
      let support = ExclusiveRenameSupport(status: status, errorCode: EACCES)
      let encoded = try JSONEncoder().encode(support)
      let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
      XCTAssertEqual(object["status"] as? String, status.rawValue)
      let decoded = try JSONDecoder().decode(ExclusiveRenameSupport.self, from: encoded)
      XCTAssertEqual(decoded.status, status)
      XCTAssertEqual(decoded.errorCode, status == .unknown ? EACCES : nil)
    }
    let legacy = Data(#"{"status":"unknown","errorCode":13}"#.utf8)
    let decoded = try JSONDecoder().decode(ExclusiveRenameSupport.self, from: legacy)
    XCTAssertEqual(decoded.status, .unknown)
    XCTAssertEqual(decoded.errorCode, EACCES)
    XCTAssertThrowsError(try JSONDecoder().decode(ExclusiveRenameSupport.self,
      from: Data(#"{"status":"unrecognized-future-capability"}"#.utf8)))
  }

  func testA08_UnsupportedAndPermissionUnknownOfferDifferentActions() throws {
    let unsupported = ExclusiveRenameSupport(status: .unsupported)
    XCTAssertThrowsError(try unsupported.requireSupported(role: "目标", path: "/synthetic")) {
      let failure = $0 as? ExclusiveRenameCapabilityError
      XCTAssertEqual(failure?.code, "exclusive_rename_unsupported")
      XCTAssertTrue(failure?.errorDescription?.contains("重新登录或普通重试不能补齐") == true)
      XCTAssertEqual(failure?.role, "目标")
    }
    let denied = ExclusiveRenameSupport(status: .unknown, errorCode: EACCES)
    XCTAssertThrowsError(try denied.requireSupported(role: "源", path: "/synthetic")) {
      let failure = $0 as? ExclusiveRenameCapabilityError
      XCTAssertEqual(failure?.code, "exclusive_rename_unknown")
      XCTAssertTrue(failure?.errorDescription?.contains("权限阻止") == true)
      XCTAssertTrue(failure?.errorDescription?.contains("(13)") == true)
    }
  }

  func testA08_ActualCapabilityQueryIsReadOnly() throws {
    let f = try fixture()
    let fs = try f.source.openVerified()
    let before = try hashes(f.source, f.package)
    let rootBefore = try fs.stamp("")
    let namesBefore = try fs.names()
    let observed = fs.exclusiveRenameSupport()
    // Actual local volume query, not a claim about any network volume.
    XCTAssertEqual(observed.status, .supported)
    XCTAssertNil(observed.errorCode)
    try fs.requireExclusiveRename("合成本地测试")
    XCTAssertEqual(before, try hashes(f.source, f.package))
    XCTAssertTrue(rootBefore.sameFile(try fs.stamp("")))
    XCTAssertEqual(namesBefore, try fs.names())
  }

  func testA08_UnsupportedAndUnknownStopTransferBeforeStaging_SIMULATED() throws {
    let f = try fixture()
    let before = try hashes(f.source, f.package)
    let destination = try f.destination.openVerified()
    let sentinel = try destination.hash("existing-sentinel.txt")
    let injected = [ExclusiveRenameSupport(status: .unsupported),
      ExclusiveRenameSupport(status: .unknown, errorCode: EACCES),
      ExclusiveRenameSupport(status: .unknown, errorCode: ENOTSUP),
      ExclusiveRenameSupport.fromQueryResult(2, errorCode: 0)]
    for capability in injected {
      for event in [TransferEvent.beforeDestinationCapabilityCheck, .beforeSourceCapabilityCheck] {
        let engine = TransferEngine(store: f.store)
        engine.hook = { observed, _ in
          if observed == event {
            try capability.requireSupported(role: event == .beforeSourceCapabilityCheck ? "源" : "目标",
              path: event == .beforeSourceCapabilityCheck ? f.source.path : f.destination.path)
          }
          if observed == .preflight || observed == .beforeCleanup {
            XCTFail("Non-affirmative capability must stop before any staging or cleanup")
            throw ShelfError.message("SYNTHETIC test safety stop")
          }
        }
        let result = engine.run(TransferJob(source: f.source, destination: f.destination, package: f.package))
        XCTAssertEqual(result.state, .failed)
        XCTAssertEqual(result.completedBytes, 0)
        XCTAssertTrue(result.cleaned.isEmpty)
        XCTAssertTrue(result.error?.contains("exclusive_rename_") == true)
        XCTAssertFalse(try destination.exists(".modelshelf-incoming"))
        XCTAssertFalse(try destination.exists(result.targetName))
        XCTAssertFalse(try f.source.openVerified().exists(".modelshelf-cleanup"))
        XCTAssertEqual(before, try hashes(f.source, f.package))
        XCTAssertEqual(sentinel, try destination.hash("existing-sentinel.txt"))
      }
    }
  }

  func testA16_UnknownSourceCapabilityPreservesAlreadyPublishedCopies_SIMULATED() throws {
    let f = try fixture()
    // Construct a synthetic already-published state by copying to a fresh path.
    // This test never runs the successful source-cleanup path.
    try FileManager.default.copyItem(atPath: join(f.source.path, "Model"),
      toPath: join(f.destination.path, "Model"))
    let before = try hashes(f.source, f.package)
    var job = TransferJob(source: f.source, destination: f.destination, package: f.package)
    job.hashes = before
    job.published = true
    job.publishIntent = true
    job.payloadStamp = try f.destination.openVerified().stamp("Model")
    job.state = .cleanupPending
    let engine = TransferEngine(store: f.store)
    engine.hook = { event, _ in
      if event == .beforeSourceCapabilityCheck {
        try ExclusiveRenameSupport(status: .unknown, errorCode: EIO)
          .requireSupported(role: "源", path: f.source.path)
      }
      if event == .beforeCleanup {
        XCTFail("Unknown source capability must not enter cleanup")
        throw ShelfError.message("SYNTHETIC test safety stop")
      }
    }
    let result = engine.run(job)
    XCTAssertTrue(result.published)
    XCTAssertEqual(result.state, .cleanupPending)
    XCTAssertTrue(result.cleaned.isEmpty)
    XCTAssertTrue(result.error?.contains("exclusive_rename_unknown") == true)
    XCTAssertEqual(before, try hashes(f.source, f.package))
    XCTAssertEqual(before, try hashes(f.destination, f.package))
    XCTAssertFalse(try f.source.openVerified().exists(".modelshelf-cleanup"))
  }
}
