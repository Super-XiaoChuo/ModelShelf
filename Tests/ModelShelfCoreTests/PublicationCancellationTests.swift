import Foundation
import XCTest
@testable import ModelShelfCore
@testable import ModelShelfDesktop

extension QueueTests {
  func testRestoreActionFindsIntentOnlyRecordAfterRestart() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/queue/" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: base + "/library/Model", withIntermediateDirectories: true)
    let data = Data("SYNTHETIC deletion intent; system Trash was not invoked".utf8)
    try data.write(to: URL(fileURLWithPath: base + "/library/Model/file"))
    let root = try LibraryRoot.capture(base + "/library")
    let store = try JournalStore(path: base + "/state")
    let package = try Scanner.scan(root)[0]
    var record = DeletionRecord(root: root, package: package, permanent: false)
    record.recoveryHashes = ["Model/file": try root.openVerified().hash("Model/file")]
    let reference = try XCTUnwrap(NSURL(fileURLWithPath: root.path + "/Model").fileReferenceURL())
    record.trashIntents = ["Model": DeletionTrashIntent(bookmark: try SystemDeletionTrashBackend().bookmark(for: reference))]
    try store.save(record, name: "deletion-\(record.id).json")
    let coordinator = try Coordinator(store: store)
    let restored = expectation(description: "Intent-only recovery is reachable from desktop action")
    coordinator.errorHandler = { reason in XCTFail(reason); restored.fulfill() }
    coordinator.onChange = {
      if !coordinator.operationBusy {
        coordinator.onChange = nil
        restored.fulfill()
      }
    }
    coordinator.restoreLast()
    wait(for: [restored], timeout: 5)
    XCTAssertTrue(try store.read(DeletionRecord.self, name: "deletion-\(record.id).json").restored)
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: root.path + "/Model/file")), data)
  }

  func testCancellationReconcilesPublishGapWithoutCleaningOfflineSource() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/queue/" + UUID().uuidString
    for path in ["source/Model", "target", "state"] {
      try FileManager.default.createDirectory(atPath: join(base, path), withIntermediateDirectories: true)
    }
    let data = Data("SYNTHETIC publication cancellation; not an inference model".utf8)
    try data.write(to: URL(fileURLWithPath: base + "/source/Model/file"))
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let store = try JournalStore(path: base + "/state")
    let engine = TransferEngine(store: store)
    var durable: TransferJob?
    engine.hook = { event, _ in
      if event == .afterPublishBeforePersist {
        durable = try store.jobs().first
        throw ShelfError.message("SIMULATED crash after rename")
      }
    }
    _ = engine.run(TransferJob(source: source, destination: target, package: try Scanner.scan(source)[0]))
    let intent = try XCTUnwrap(durable)
    try store.saveJob(intent)  // Reproduce the actual durable record at the crash point.
    try FileManager.default.moveItem(atPath: source.path, toPath: base + "/offline-source")
    let coordinator = try Coordinator(store: store)
    let stopped = expectation(description: "Cancellation identifies target without source cleanup")
    coordinator.onChange = {
      if coordinator.jobs.first?.published == true && coordinator.finishingJobs.isEmpty {
        coordinator.onChange = nil
        stopped.fulfill()
      }
    }
    coordinator.cancel(coordinator.jobs[0])
    wait(for: [stopped], timeout: 5)
    let result = try XCTUnwrap(store.jobs().first)
    XCTAssertTrue(result.published)
    XCTAssertEqual(result.state, .cleanupPending)
    XCTAssertTrue(result.cleaned.isEmpty)
    XCTAssertNil(coordinator.activeID)
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: base + "/offline-source/Model/file")), data)
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: base + "/target/Model/file")), data)
  }

  func testRenameCannotOrphanAnUnreconciledPublishedTarget() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/queue/" + UUID().uuidString
    for path in ["source/Model", "target", "state"] {
      try FileManager.default.createDirectory(atPath: join(base, path), withIntermediateDirectories: true)
    }
    try Data("SYNTHETIC unresolved target name".utf8).write(to: URL(fileURLWithPath: base + "/source/Model/file"))
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let store = try JournalStore(path: base + "/state")
    var job = TransferJob(source: source, destination: target, package: try Scanner.scan(source)[0])
    job.publishIntent = true
    job.state = .paused
    try store.saveJob(job)
    let coordinator = try Coordinator(store: store)
    var reason: String?
    let rejected = expectation(description: "Unresolved publication keeps its recorded name")
    coordinator.errorHandler = { reason = $0; rejected.fulfill() }
    coordinator.resume(job, targetName: "Another")
    wait(for: [rejected], timeout: 5)
    XCTAssertNotNil(reason)
    XCTAssertEqual(coordinator.jobs[0].targetName, "Model")
    XCTAssertEqual(try store.jobs()[0].targetName, "Model")
    XCTAssertNil(coordinator.activeID)
  }
}
