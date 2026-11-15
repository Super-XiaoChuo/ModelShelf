import Foundation
import XCTest
@testable import ModelShelfCore
@testable import ModelShelfDesktop

// UI-independent entry-point checks. No delete/Trash/permissions/network call;
// every synthetic object remains at its original location and is only verified.
final class RecoveryEntryTests: XCTestCase {
  private func fixture() throws -> (JournalStore, [DeletionRecord]) {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/resume-v015/entry-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: base + "/library", withIntermediateDirectories: true)
    let root = try LibraryRoot.capture(base + "/library")
    let fs = try root.openVerified()
    for name in ["First", "Second"] {
      try fs.mkdir(name)
      try fs.write(name + "/synthetic.txt", data: Data("SYNTHETIC retained source".utf8))
    }
    let store = try JournalStore(path: base + "/state")
    var records: [DeletionRecord] = []
    for package in try Scanner.scan(root) {
      var record = DeletionRecord(root: root, package: package, permanent: false)
      record.recoveryHashes = [package.name + "/synthetic.txt": try fs.hash(package.name + "/synthetic.txt")]
      // The original object is still present; the resolver must never be needed.
      record.trashIntents = [package.name: DeletionTrashIntent(bookmark: Data())]
      try store.save(record, name: "deletion-\(record.id).json")
      records.append(record)
    }
    return (store, records)
  }

  func testA18_RecoveryEntrySelectsExactRecordAndReportsVerificationSeparately() throws {
    let (store, records) = try fixture()
    let coordinator = try Coordinator(store: store)
    let selected = try XCTUnwrap(records.first { $0.package.name == "First" })
    let other = try XCTUnwrap(records.first { $0.package.name == "Second" })
    let finished = expectation(description: "Selected record verified")
    coordinator.errorHandler = { XCTFail($0); finished.fulfill() }
    coordinator.noticeHandler = { message in
      XCTAssertTrue(message.contains("应用移动恢复 0 项"))
      XCTAssertTrue(message.contains("原路径已存在并核验 1 项"))
      finished.fulfill()
    }
    coordinator.restoreRecord(id: selected.id)
    wait(for: [finished], timeout: 5)
    XCTAssertTrue(try store.read(DeletionRecord.self, name: "deletion-\(selected.id).json").restored)
    XCTAssertFalse(try store.read(DeletionRecord.self, name: "deletion-\(other.id).json").restored)
    for record in records {
      XCTAssertEqual(try record.root.openVerified().read(record.package.name + "/synthetic.txt"),
        Data("SYNTHETIC retained source".utf8))
    }
  }

  func testA18_StaleSelectedIDNeverFallsBackToAnotherRecord() throws {
    let (store, records) = try fixture()
    let coordinator = try Coordinator(store: store)
    let stopped = expectation(description: "Stale selection refused")
    coordinator.errorHandler = { message in
      XCTAssertTrue(message.contains("所选恢复记录"))
      stopped.fulfill()
    }
    coordinator.noticeHandler = { _ in XCTFail("Unselected recovery must not run") }
    coordinator.restoreRecord(id: "missing-selected-id")
    wait(for: [stopped], timeout: 5)
    for record in records {
      let saved = try store.read(DeletionRecord.self, name: "deletion-\(record.id).json")
      XCTAssertFalse(saved.restored)
      XCTAssertTrue(saved.hasRecoverableItems)
    }
  }

  func testA18_RecoveryListReadsPersistedIssueWithoutStartingRecovery() throws {
    let (store, records) = try fixture()
    var selected = try XCTUnwrap(records.first)
    selected.recoveryIssue = DeletionRecoveryIssue(kind: .permissionDenied, detail: "SIMULATED permission refusal")
    try store.save(selected, name: "deletion-\(selected.id).json")
    let coordinator = try Coordinator(store: store)
    let loaded = expectation(description: "Pending list loaded")
    coordinator.errorHandler = { XCTFail($0); loaded.fulfill() }
    coordinator.loadRecoveryRecords { pending in
      XCTAssertEqual(pending.count, 2)
      let found = pending.first { $0.id == selected.id }
      XCTAssertEqual(found?.recoveryState, .needsAttention)
      XCTAssertEqual(found?.recoveryIssue?.kind, .permissionDenied)
      loaded.fulfill()
    }
    wait(for: [loaded], timeout: 5)
    XCTAssertFalse(coordinator.operationBusy)
    XCTAssertTrue(try store.jobs().isEmpty)
    XCTAssertFalse(try store.read(DeletionRecord.self, name: "deletion-\(selected.id).json").restored)
  }

  func testA18_DuplicateNamesDoNotChangeSelectedPersistentID() throws {
    let (store, records) = try fixture()
    let original = try XCTUnwrap(records.first)
    var duplicate = original
    duplicate.id = UUID().uuidString
    try store.save(duplicate, name: "deletion-\(duplicate.id).json")
    let coordinator = try Coordinator(store: store)
    let finished = expectation(description: "Exact duplicate-name record selected")
    coordinator.errorHandler = { XCTFail($0); finished.fulfill() }
    coordinator.noticeHandler = { _ in finished.fulfill() }
    coordinator.restoreRecord(id: duplicate.id)
    wait(for: [finished], timeout: 5)
    XCTAssertTrue(try store.read(DeletionRecord.self, name: "deletion-\(duplicate.id).json").restored)
    XCTAssertFalse(try store.read(DeletionRecord.self, name: "deletion-\(original.id).json").restored)
  }

  func testA18_RecoveryListCancelOrFailureReleasesQueuedWork() throws {
    for mode in ["cancel-list", "failed-list", "failed-restore"] {
      let (store, records) = try fixture()
      let record = try XCTUnwrap(records.first)
      let targetPath = parentPath(store.path) + "/target"
      try FileManager.default.createDirectory(atPath: targetPath, withIntermediateDirectories: true)
      var invalidSource = record.root
      invalidSource.volume.mount += "/synthetic-identity-mismatch"
      var job = TransferJob(source: invalidSource,
        destination: try LibraryRoot.capture(targetPath), package: record.package)
      job.state = .paused
      try store.saveJob(job)
      if mode == "failed-list" {
        try Data("synthetic malformed record".utf8).write(
          to: URL(fileURLWithPath: store.path + "/deletion-invalid.json"))
      }
      let coordinator = try Coordinator(store: store)
      let finished = expectation(description: "Queued task released after " + mode)
      coordinator.errorHandler = { _ in } // Intentional list/selection failure.
      coordinator.onChange = {
        if coordinator.jobs.first?.state == .failed && coordinator.activeID == nil {
          coordinator.onChange = nil
          finished.fulfill()
        }
      }
      if mode == "failed-restore" {
        coordinator.restoreRecord(id: "no-such-record")
      } else {
        coordinator.loadRecoveryRecords { _ in /* Simulate cancel without restoring. */ }
      }
      XCTAssertTrue(coordinator.operationBusy)
      coordinator.resume(coordinator.jobs[0])
      XCTAssertEqual(coordinator.jobs[0].state, .queued)
      wait(for: [finished], timeout: 5)
      XCTAssertFalse(coordinator.operationBusy)
      XCTAssertEqual(coordinator.jobs[0].completedBytes, 0)
      XCTAssertTrue(try SafeRoot(path: targetPath).names().isEmpty)
      XCTAssertEqual(try record.root.openVerified().read(record.package.name + "/synthetic.txt"),
        Data("SYNTHETIC retained source".utf8))
    }
  }
}
