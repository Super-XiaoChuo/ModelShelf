import Foundation
import XCTest

@testable import ModelShelfCore
@testable import ModelShelfDesktop

// Actual APFS publication conflicts and desktop entry points. This does not
// claim a live SMB rename, disconnection, or server-side durability result.
extension QueueTests {
  private struct PublicationFixture {
    let base: String
    let store: JournalStore
    let source: LibraryRoot
    let target: LibraryRoot
    let intent: TransferJob
    let data: Data
    let foreign: Data
  }

  private func publicationFixture(published: Bool = false) throws -> PublicationFixture {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/queue/" + UUID().uuidString
    for path in ["source/Model", "target", "state"] {
      try FileManager.default.createDirectory(atPath: join(base, path), withIntermediateDirectories: true)
    }
    let data = Data("SYNTHETIC desktop conflict recovery payload".utf8)
    let foreign = Data("SYNTHETIC unrelated winning destination".utf8)
    try data.write(to: URL(fileURLWithPath: base + "/source/Model/file"))
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let store = try JournalStore(path: base + "/state")
    let engine = TransferEngine(store: store)
    var durable: TransferJob?
    engine.hook = { event, _ in
      if !published && event == .beforePublish {
        durable = try store.jobs().first
        let fs = try target.openVerified()
        try fs.mkdir("Model")
        try fs.write("Model/foreign", data: foreign)
      }
      if published && event == .afterPublishBeforePersist {
        durable = try store.jobs().first
        throw ShelfError.message("SIMULATED process exit after exclusive rename")
      }
    }
    let result = engine.run(TransferJob(source: source, destination: target, package: try Scanner.scan(source)[0]))
    let intent = try XCTUnwrap(durable)
    XCTAssertTrue(intent.publishIntent)
    XCTAssertFalse(intent.published)
    if !published {
      XCTAssertEqual(result.state, .failed)
      XCTAssertEqual(try target.openVerified().read(intent.payload + "/file"), data)
      XCTAssertEqual(try target.openVerified().read("Model/foreign"), foreign)
    }
    // Reproduce a restart from the actual before-publish or after-rename log,
    // even if the still-running engine subsequently reconciles its own error.
    try store.saveJob(intent)
    return PublicationFixture(base: base, store: store, source: source, target: target, intent: intent, data: data, foreign: foreign)
  }

  func testDesktopRenameResolvesLatePublicationConflictWithoutChangingWinner() throws {
    let fixture = try publicationFixture()
    let fs = try fixture.target.openVerified()
    let winner = try fs.stamp("Model")
    let model = try Coordinator(store: fixture.store)
    let finished = expectation(description: "Verified unpublished intent is renamed through desktop entry point")
    model.errorHandler = { reason in XCTFail(reason) }
    model.onChange = {
      if model.jobs.first?.state == .completed {
        model.onChange = nil
        finished.fulfill()
      }
    }
    model.resume(model.jobs[0], targetName: "Renamed")
    wait(for: [finished], timeout: 10)
    let result = try XCTUnwrap(fixture.store.jobs().first)
    XCTAssertEqual(result.targetName, "Renamed")
    XCTAssertEqual(result.state, .completed, result.error ?? "")
    XCTAssertTrue(result.published)
    XCTAssertEqual(try fs.read("Renamed/file"), fixture.data)
    XCTAssertEqual(try fs.read("Model/foreign"), fixture.foreign)
    XCTAssertTrue(winner.sameIdentity(try fs.stamp("Model")))
    XCTAssertFalse(try fixture.source.openVerified().exists("Model"))
  }

  func testDesktopCancelResolvesLatePublicationConflictAndOnlyRemovesOwnedTemporary() throws {
    let fixture = try publicationFixture()
    let fs = try fixture.target.openVerified()
    let winner = try fs.stamp("Model")
    let model = try Coordinator(store: fixture.store)
    let finished = expectation(description: "Late conflict can be cancelled without touching the winning target")
    model.onChange = {
      if model.jobs.first?.state == .cancelled && model.finishingJobs.isEmpty {
        model.onChange = nil
        finished.fulfill()
      }
    }
    model.cancel(model.jobs[0])
    wait(for: [finished], timeout: 10)
    let result = try XCTUnwrap(fixture.store.jobs().first)
    XCTAssertEqual(result.state, .cancelled, result.error ?? "")
    XCTAssertFalse(result.published)
    XCTAssertFalse(result.publishIntent)
    XCTAssertNil(result.payloadStamp)
    XCTAssertTrue(result.cleaned.isEmpty)
    XCTAssertFalse(try fs.exists(result.incoming))
    XCTAssertEqual(try fixture.source.openVerified().read("Model/file"), fixture.data)
    XCTAssertEqual(try fs.read("Model/foreign"), fixture.foreign)
    XCTAssertTrue(winner.sameIdentity(try fs.stamp("Model")))
  }

  func testDesktopRenameReconcilesPublishedTargetAndKeepsOriginalName() throws {
    let fixture = try publicationFixture(published: true)
    let model = try Coordinator(store: fixture.store)
    let rejected = expectation(description: "Published rename request is rejected after background verification")
    model.errorHandler = { reason in
      XCTAssertTrue(reason.contains("目标已发布"), reason)
      rejected.fulfill()
    }
    model.resume(model.jobs[0], targetName: "Forbidden")
    wait(for: [rejected], timeout: 10)
    let result = try XCTUnwrap(fixture.store.jobs().first)
    XCTAssertEqual(result.targetName, "Model")
    XCTAssertTrue(result.published)
    XCTAssertEqual(result.state, .cleanupPending)
    XCTAssertTrue(result.cleaned.isEmpty)
    XCTAssertFalse(try fixture.target.openVerified().exists("Forbidden"))
    XCTAssertEqual(try fixture.target.openVerified().read("Model/file"), fixture.data)
    XCTAssertEqual(try fixture.source.openVerified().read("Model/file"), fixture.data)
    XCTAssertNil(model.activeID)
    XCTAssertTrue(model.finishingJobs.isEmpty)
    var knownPublishedReason: String?
    model.errorHandler = { knownPublishedReason = $0 }
    model.resume(result, targetName: "AlsoForbidden")
    XCTAssertTrue(knownPublishedReason?.contains("目标已发布") == true)
    XCTAssertEqual(model.jobs[0].targetName, "Model")
    XCTAssertFalse(try fixture.target.openVerified().exists("AlsoForbidden"))
  }

  func testDesktopRenameKeepsUnresolvedIntentAndLocksRepeatedButtons() throws {
    let fixture = try publicationFixture()
    let fs = try fixture.target.openVerified()
    // Removing the identity anchor makes the existing foreign destination
    // insufficient evidence to determine what happened to the original payload.
    try fs.rename(fixture.intent.payload, toRoot: fs, to: "unresolved-payload")
    let model = try Coordinator(store: fixture.store)
    let started = DispatchSemaphore(value: 0)
    let gate = DispatchSemaphore(value: 0)
    model.work.async { started.signal(); gate.wait() }
    started.wait()
    let rejected = expectation(description: "Unknown publication remains at the original target")
    model.errorHandler = { reason in
      XCTAssertTrue(reason.contains("发布状态"), reason)
      rejected.fulfill()
    }
    model.resume(model.jobs[0], targetName: "Forbidden")
    XCTAssertTrue(model.finishingJobs.contains(fixture.intent.id))
    model.resume(model.jobs[0], targetName: "Another")
    model.cancel(model.jobs[0])
    XCTAssertEqual(model.jobs[0].targetName, "Model")
    XCTAssertNil(model.activeID)
    gate.signal()
    wait(for: [rejected], timeout: 10)
    let result = try XCTUnwrap(fixture.store.jobs().first)
    XCTAssertEqual(result.targetName, "Model")
    XCTAssertTrue(result.publishIntent)
    XCTAssertFalse(result.published)
    XCTAssertFalse(try fs.exists("Forbidden"))
    XCTAssertFalse(try fs.exists("Another"))
    XCTAssertEqual(try fs.read("unresolved-payload/file"), fixture.data)
    XCTAssertEqual(try fs.read("Model/foreign"), fixture.foreign)
    XCTAssertEqual(try fixture.source.openVerified().read("Model/file"), fixture.data)
    XCTAssertTrue(model.finishingJobs.isEmpty)
  }
}
