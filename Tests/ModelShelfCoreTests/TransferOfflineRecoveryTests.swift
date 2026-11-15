import Foundation
import XCTest
@testable import ModelShelfCore

// Renaming isolated APFS fixture roots simulates unavailability or replacement.
// These tests do not claim a live SMB disconnect or a changed mount point.
extension CoreTests {
  private func publishedCrashIntent() throws -> TransferJob {
    let package = try directory()
    var durable: TransferJob?
    engine.hook = { event, _ in
      if event == .afterPublishBeforePersist {
        durable = try self.store.jobs().first
        throw ShelfError.message("SIMULATED process exit before publication journal")
      }
    }
    _ = engine.run(job(package))
    engine.hook = nil
    let result = try XCTUnwrap(durable)
    XCTAssertTrue(result.publishIntent)
    XCTAssertFalse(result.published)
    // A thrown hook lets run() persist its catch state. Restore the snapshot
    // a real process exit would have left before testing the next process.
    try store.saveJob(result)
    return result
  }

  private func hideSourceRoot() throws -> LibraryRoot {
    let hidden = join(base, "source-offline")
    try FileManager.default.moveItem(atPath: local.path, toPath: hidden)
    return try LibraryRoot.capture(hidden)
  }

  func testA16_OfflineSourceStillReconcilesPublishedTarget_SIMULATED() throws {
    let intent = try publishedCrashIntent()
    let source = try manifest(local, "Model")
    let target = try manifest(remote, "Model")
    let hidden = try hideSourceRoot()
    let result = TransferEngine(store: store).run(intent)
    XCTAssertTrue(result.published)
    XCTAssertEqual(result.state, .cleanupPending)
    XCTAssertTrue(result.cleaned.isEmpty)
    XCTAssertEqual(try manifest(hidden, "Model"), source)
    XCTAssertEqual(try manifest(remote, "Model"), target)
    let saved = try XCTUnwrap(store.jobs().first)
    XCTAssertTrue(saved.published)
    XCTAssertThrowsError(try engine.cancelTemporary(saved))
    try FileManager.default.moveItem(atPath: hidden.path, toPath: local.path)
    let recovered = TransferEngine(store: store).run(saved)
    XCTAssertEqual(recovered.state, .completed, recovered.error ?? "")
    XCTAssertEqual(try manifest(remote, "Model"), target)
    XCTAssertFalse(try exists(local, "Model"))
  }

  func testA15_ReplacementSourceRootIsNeverCleaned_SIMULATED() throws {
    let intent = try publishedCrashIntent()
    let hidden = try hideSourceRoot()
    let original = try manifest(hidden, "Model")
    try FileManager.default.createDirectory(atPath: local.path, withIntermediateDirectories: false)
    let replacement = try LibraryRoot.capture(local.path)
    try put("Model/unrelated.txt", root: replacement)
    let untouched = try manifest(replacement, "Model")
    let result = TransferEngine(store: store).run(intent)
    XCTAssertTrue(result.published)
    XCTAssertEqual(result.state, .cleanupPending)
    XCTAssertTrue(result.error?.contains("库身份已变化") == true)
    XCTAssertEqual(try manifest(hidden, "Model"), original)
    XCTAssertEqual(try manifest(replacement, "Model"), untouched)
    XCTAssertTrue(result.cleaned.isEmpty)
  }

  func testA16_OfflineSourceDoesNotAuthorizeDamagedTarget_SIMULATED() throws {
    let intent = try publishedCrashIntent()
    let hidden = try hideSourceRoot()
    let original = try manifest(hidden, "Model")
    try remote.openVerified().write("Model/config.json", data: Data("xx".utf8), exclusive: false)
    let result = TransferEngine(store: store).run(intent)
    XCTAssertFalse(result.published)
    XCTAssertEqual(result.state, .failed)
    XCTAssertTrue(result.error?.contains("SHA-256") == true)
    XCTAssertEqual(try manifest(hidden, "Model"), original)
    XCTAssertThrowsError(try engine.cancelTemporary(result))
    try remote.openVerified().write("Model/config.json", data: Data("{}".utf8), exclusive: false)
    let verified = TransferEngine(store: store).run(result)
    XCTAssertTrue(verified.published)
    XCTAssertEqual(verified.state, .cleanupPending)
    XCTAssertEqual(try manifest(hidden, "Model"), original)
  }

  func testA15_ReplacementDestinationCannotProvePublication_SIMULATED() throws {
    let intent = try publishedCrashIntent()
    let source = try manifest(local, "Model")
    let hiddenPath = join(base, "destination-offline")
    try FileManager.default.moveItem(atPath: remote.path, toPath: hiddenPath)
    try FileManager.default.createDirectory(atPath: remote.path, withIntermediateDirectories: false)
    let fake = try LibraryRoot.capture(remote.path)
    try put("Model/sentinel", root: fake)
    let fakeBefore = try manifest(fake, "Model")
    let result = TransferEngine(store: store).run(intent)
    XCTAssertFalse(result.published)
    XCTAssertEqual(result.state, .failed)
    XCTAssertEqual(try manifest(fake, "Model"), fakeBefore)
    XCTAssertEqual(try manifest(local, "Model"), source)
    XCTAssertEqual(try manifest(LibraryRoot.capture(hiddenPath), "Model"), source)
  }

  func testA16_ReconciliationJournalFailureNeverStartsCleanup_SIMULATED() throws {
    let intent = try publishedCrashIntent()
    let source = try manifest(local, "Model")
    var cleanupEntered = false
    let recovery = TransferEngine(store: store)
    recovery.hook = { event, _ in
      if event == .beforeCleanup { cleanupEntered = true }
    }
    store.beforeSave = { job in
      if job.published { throw ShelfError.message("SIMULATED publication journal write failure") }
    }
    let result = recovery.run(intent)
    XCTAssertEqual(result.state, .cleanupPending)
    XCTAssertTrue(result.cleaned.isEmpty)
    XCTAssertFalse(cleanupEntered, "Even an online source must not be cleaned before the publication journal saves")
    XCTAssertEqual(try manifest(local, "Model"), source)
    XCTAssertEqual(try manifest(remote, "Model"), source)
    XCTAssertFalse(try XCTUnwrap(store.jobs().first).published)
    store.beforeSave = nil
    let savedIntent = try XCTUnwrap(store.jobs().first)
    let reconciled = TransferEngine(store: store).run(savedIntent)
    XCTAssertTrue(reconciled.published)
    XCTAssertEqual(reconciled.state, .completed)
    XCTAssertFalse(try exists(local, "Model"))
    XCTAssertEqual(try manifest(remote, "Model"), source)
    XCTAssertTrue(try XCTUnwrap(store.jobs().first).published)
  }

  func testA16_CancelDuringOfflineReconciliationKeepsBothCopies_SIMULATED() throws {
    let intent = try publishedCrashIntent()
    let hidden = try hideSourceRoot()
    let before = try manifest(hidden, "Model")
    let control = TaskControl()
    control.cancel()
    let result = TransferEngine(store: store).run(intent, control: control)
    XCTAssertFalse(result.published, "Cancelled verification cannot certify a complete target")
    XCTAssertNotEqual(result.state, .cancelled, "Published path requires reconciliation, not temporary removal")
    XCTAssertEqual(try manifest(hidden, "Model"), before)
    XCTAssertEqual(try manifest(remote, "Model"), before)
  }
}
