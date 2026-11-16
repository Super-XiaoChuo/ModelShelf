import Foundation
import XCTest

@testable import ModelShelfCore
@testable import ModelShelfDesktop

final class QueueTests: XCTestCase {
  func testQueuedCancellationCannotStartAfterActiveJobEnds() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/queue/" + UUID().uuidString
    try FileManager.default.createDirectory(
      atPath: base + "/source/Model", withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      atPath: base + "/target", withIntermediateDirectories: true)
    try Data("synthetic queue test".utf8).write(
      to: URL(fileURLWithPath: base + "/source/Model/file"))
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let store = try JournalStore(path: base + "/state")
    let package = try Scanner.scan(source)[0]
    let job = TransferJob(source: source, destination: target, package: package)
    let model = try Coordinator(store: store)
    model.jobs = [job]
    model.config.local = source
    model.config.remote = target
    let serialGate = DispatchSemaphore(value: 0)
    let started = DispatchSemaphore(value: 0)
    model.work.async {
      started.signal()
      serialGate.wait()
    }
    started.wait()
    model.cancel(job)
    XCTAssertNotEqual(model.jobs[0].state, .queued)
    model.schedule()
    XCTAssertNil(model.activeID, "Cancelled queued task must not be captured by schedule")
    model.resume(job)
    XCTAssertNil(model.activeID, "Resume while cancellation cleanup is pending must not race")
    let finished = expectation(description: "Cancellation persists")
    model.onChange = {
      if model.jobs.first?.state == .cancelled {
        finished.fulfill()
        model.onChange = nil
      }
    }
    serialGate.signal()
    wait(for: [finished], timeout: 5)
    XCTAssertTrue(FileManager.default.fileExists(atPath: base + "/source/Model/file"))
    XCTAssertFalse(FileManager.default.fileExists(atPath: base + "/target/Model"))
    XCTAssertEqual(try store.jobs().last?.state, .cancelled)
    // Keep the small fixture as queue evidence; no concurrent scan deletion.
  }
}

extension QueueTests {
  func testRestartOfCancelledJobOnlyRetriesTemporaryCleanup() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/queue/" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: base + "/source/Model", withIntermediateDirectories: true)
    try FileManager.default.createDirectory(atPath: base + "/target", withIntermediateDirectories: true)
    try Data("cancelled synthetic source must stay".utf8).write(to: URL(fileURLWithPath: base + "/source/Model/file"))
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let store = try JournalStore(path: base + "/state")
    var job = TransferJob(source: source, destination: target, package: try Scanner.scan(source)[0])
    job.state = .temporaryCleanupPending
    try store.saveJob(job)
    let model = try Coordinator(store: store)
    XCTAssertEqual(model.jobs[0].state, .temporaryCleanupPending)
    let finished = expectation(description: "Only cancellation cleanup retried")
    model.onChange = {
      if model.jobs[0].state == .cancelled { model.onChange = nil; finished.fulfill() }
    }
    model.resume(model.jobs[0])
    wait(for: [finished], timeout: 5)
    XCTAssertNil(model.activeID)
    XCTAssertTrue(FileManager.default.fileExists(atPath: base + "/source/Model/file"))
    XCTAssertFalse(FileManager.default.fileExists(atPath: base + "/target/Model"))
    XCTAssertEqual(try store.jobs()[0].state, .cancelled)
  }
  func testHistoryDirectionSurvivesChangingBothLibraries() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/queue/" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: base + "/source/Model", withIntermediateDirectories: true)
    try FileManager.default.createDirectory(atPath: base + "/target", withIntermediateDirectories: true)
    try Data("synthetic direction history".utf8).write(to: URL(fileURLWithPath: base + "/source/Model/file"))
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    var job = TransferJob(source: source, destination: target, package: try Scanner.scan(source)[0])
    XCTAssertEqual(job.direction(localID: "new", remoteID: target.id), "Mac → NAS")
    XCTAssertEqual(job.direction(localID: "new", remoteID: "new2"), "源库 → 目标库")
    job.sourceSide = 0
    let persisted = try JSONDecoder().decode(TransferJob.self, from: JSONEncoder().encode(job))
    XCTAssertEqual(persisted.direction(localID: "new", remoteID: "new2"), "Mac → NAS")
    var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(job)) as! [String: Any]
    legacy.removeValue(forKey: "sourceSide")
    let decoded = try JSONDecoder().decode(TransferJob.self, from: JSONSerialization.data(withJSONObject: legacy))
    XCTAssertNil(decoded.sourceSide)
    XCTAssertEqual(decoded.direction(localID: source.id, remoteID: nil), "Mac → NAS")
  }
  func testRestartKeepsFailureReasonWithoutDuplicatingIt() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/queue/" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: base + "/source/Model", withIntermediateDirectories: true)
    try FileManager.default.createDirectory(atPath: base + "/target", withIntermediateDirectories: true)
    try Data("synthetic failure recovery".utf8).write(to: URL(fileURLWithPath: base + "/source/Model/file"))
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let store = try JournalStore(path: base + "/state")
    var failed = TransferJob(source: source, destination: target, package: try Scanner.scan(source)[0])
    failed.state = .failed
    failed.error = "Original I/O failure; source preserved"
    try store.saveJob(failed)
    let first = try Coordinator(store: store)
    let second = try Coordinator(store: store)
    XCTAssertEqual(first.jobs[0].state, .paused)
    XCTAssertTrue(first.jobs[0].error?.contains(failed.error!) == true)
    XCTAssertEqual(first.jobs[0].error, second.jobs[0].error)
    XCTAssertTrue(FileManager.default.fileExists(atPath: base + "/source/Model/file"))
  }
  func testStaleButtonSnapshotCannotRewriteCompletedJob() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/queue/" + UUID().uuidString
    try FileManager.default.createDirectory(
      atPath: base + "/source/Model", withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      atPath: base + "/target", withIntermediateDirectories: true)
    try Data("synthetic stale event".utf8).write(
      to: URL(fileURLWithPath: base + "/source/Model/file"))
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let store = try JournalStore(path: base + "/state")
    let package = try Scanner.scan(source)[0]
    let stale = TransferJob(source: source, destination: target, package: package)
    let completed = TransferEngine(store: store).run(stale)
    XCTAssertEqual(completed.state, .completed)
    let model = try Coordinator(store: store)
    model.pause(stale)
    model.resume(stale, targetName: "Wrong")
    model.cancel(stale)
    XCTAssertEqual(model.jobs[0].state, .completed)
    XCTAssertEqual(model.jobs[0].targetName, "Model")
    XCTAssertTrue(model.jobs[0].published)
    XCTAssertNil(model.activeID)
    XCTAssertEqual(try store.jobs()[0].state, .completed)
  }
}

final class JobRecordDeletionTests: XCTestCase {
  func testDeleteJobRemovesOnlyThatRecord() throws {
    // The store refuses paths that pass through a symlink, as /var does.
    let dir = String(cString: realpath(NSTemporaryDirectory(), nil)) + "/modelshelf-store-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: dir + "/jobs", withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: dir) }
    try Data("{}".utf8).write(to: URL(fileURLWithPath: dir + "/jobs/a.json"))
    try Data("{}".utf8).write(to: URL(fileURLWithPath: dir + "/jobs/b.json"))
    let store = try JournalStore(path: dir)
    try store.deleteJob(id: "a")
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir + "/jobs"), ["b.json"])
  }
}
