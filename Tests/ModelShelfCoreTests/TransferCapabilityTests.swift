import Foundation
import XCTest
@testable import ModelShelfCore

// Fault injection on real APFS synthetic files; this does not certify SMB.
extension CoreTests {
  func testA08_UnsupportedCapabilityStopsBeforeStaging_SIMULATED() throws {
    let p = try directory()
    let before = try manifest(local, "Model")
    for unavailable in [TransferEvent.beforeDestinationCapabilityCheck, .beforeSourceCapabilityCheck] {
    engine.hook = { event, _ in
      if event == unavailable {
        throw ShelfError.message("SIMULATED unsupported exclusive rename")
      }
    }
    let result = engine.run(job(p))
    XCTAssertEqual(result.state, .failed)
    XCTAssertEqual(result.completedBytes, 0)
    XCTAssertFalse(try exists(remote, result.incoming))
    XCTAssertFalse(try exists(remote, result.targetName))
    XCTAssertEqual(before, try manifest(local, "Model"))
    }
  }

  func testA16_ReconcilePublishedBeforeLostSourceCapability_SIMULATED() throws {
    let p = try directory()
    let before = try manifest(local, "Model")
    var durable: TransferJob!
    engine.hook = { event, _ in
      if event == .afterPublishBeforePersist {
        durable = try self.store.jobs()[0]
        throw ShelfError.message("SIMULATED process termination after rename")
      }
    }
    _ = engine.run(job(p))
    XCTAssertFalse(durable.published)
    let target = try manifest(remote, "Model")
    engine.hook = { event, _ in
      if event == .beforeSourceCapabilityCheck {
        throw ShelfError.message("SIMULATED source capability lost after remount")
      }
    }
    let result = engine.run(durable)
    XCTAssertTrue(result.published)
    XCTAssertEqual(result.state, .cleanupPending)
    XCTAssertTrue(result.cleaned.isEmpty)
    XCTAssertEqual(before, try manifest(local, "Model"))
    XCTAssertEqual(target, try manifest(remote, "Model"))
    XCTAssertTrue(try store.jobs()[0].published)
    XCTAssertThrowsError(try engine.cancelTemporary(result))
    engine.hook = nil
    XCTAssertEqual(engine.run(result).state, .completed)
  }

  func testA16_PublishedRecoveryDoesNotNeedAnotherTargetRename() throws {
    let p = try directory()
    engine.hook = { event, _ in
      if event == .afterPublish { throw ShelfError.message("SIMULATED interrupted cleanup") }
    }
    let published = engine.run(job(p))
    let before = try manifest(remote, "Model")
    engine.hook = { event, _ in
      if event == .beforeDestinationCapabilityCheck {
        XCTFail("Already published target must not be renamed again")
        throw ShelfError.message("SIMULATED destination capability unavailable")
      }
    }
    let result = engine.run(published)
    XCTAssertEqual(result.state, .completed, result.error ?? "")
    XCTAssertEqual(before, try manifest(remote, "Model"))
    XCTAssertFalse(try exists(local, "Model"))
  }

  func testA16_DamagedPublishedTargetStillStopsBeforeCleanup() throws {
    let p = try directory()
    let source = try manifest(local, "Model")
    engine.hook = { event, _ in
      if event == .afterPublish { throw ShelfError.message("SIMULATED interrupted cleanup") }
    }
    let published = engine.run(job(p))
    try remote.openVerified().write("Model/config.json", data: Data("xx".utf8), exclusive: false)
    engine.hook = { event, _ in
      if event == .beforeSourceCapabilityCheck { XCTFail("Damaged target must fail before cleanup capability check") }
    }
    let result = engine.run(published)
    XCTAssertEqual(result.state, .cleanupPending)
    XCTAssertTrue(result.error?.contains("SHA-256") == true)
    XCTAssertEqual(source, try manifest(local, "Model"))
  }
}
