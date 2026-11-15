import Darwin
import Foundation
import XCTest

@testable import ModelShelfCore

// A locator for explicitly allocated project fixtures. These tests never call
// delete(), system Trash, chmod, unlink or removeItem. All model mutations are
// reversible exclusive renames, and the small fixture roots are retained.
private final class StatusFixtureLocator: DeletionTrashBackend {
  var paths: [String: URL] = [:]
  var error: Error?
  var resolutions = 0
  func bookmark(for reference: URL) throws -> Data {
    throw ShelfError.message("Fixture tests do not call the Trash operation")
  }
  func resolve(_ bookmark: Data) throws -> URL {
    resolutions += 1
    if let error { throw error }
    guard let key = String(data: bookmark, encoding: .utf8), let path = paths[key] else {
      throw ShelfError.posix("SYNTHETIC locator absent", ENOENT)
    }
    return path
  }
  func trash(_ reference: URL) throws -> URL? {
    XCTFail("This suite must not perform deletion")
    throw ShelfError.message("Deletion disabled in this fixture backend")
  }
}

final class DeletionStatusTests: XCTestCase {
  var base = "", root: LibraryRoot!, store: JournalStore!, service: DeletionService!
  private var locator: StatusFixtureLocator!
  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/unit/deletion-status-" + UUID().uuidString
    for name in ["library", "holding", "state"] {
      try FileManager.default.createDirectory(atPath: join(base, name), withIntermediateDirectories: true)
    }
    root = try LibraryRoot.capture(join(base, "library"))
    store = try JournalStore(path: join(base, "state"))
    locator = StatusFixtureLocator()
    service = DeletionService(store: store, trashBackend: locator)
  }
  // Deliberately no destructive teardown under this round's local-only policy.
  private func holding() throws -> SafeRoot { try SafeRoot(path: join(base, "holding")) }
  private func heldRecord(scattered: Bool = false, intentOnly: Bool = false) throws -> DeletionRecord {
    let fs = try root.openVerified()
    let paths = scattered ? ["a.bin", "b.bin"] : ["Model"]
    if scattered {
      try fs.write("a.bin", data: Data("SYNTHETIC first".utf8))
      try fs.write("b.bin", data: Data("SYNTHETIC second".utf8))
    } else {
      try fs.mkdir("Model/empty")
      try fs.write("Model/config.json", data: Data("{}".utf8))
      try fs.write("Model/tokenizer.json", data: Data("[]".utf8))
    }
    let package = try Scanner.inspect(root,
      spec: PackageSpec(name: "SYNTHETIC recoverable package", paths: paths, directory: !scattered, confirmed: true))
    XCTAssertTrue(package.issues.isEmpty)
    var record = DeletionRecord(root: root, package: package, permanent: false)
    record.recoveryHashes = try Dictionary(uniqueKeysWithValues: package.members.map { ($0.source, try fs.hash($0.source)) })
    record.trashIntents = [:]
    for (i, path) in paths.enumerated() {
      let held = "item-\(i)"
      try fs.rename(path, toRoot: holding(), to: held)
      let url = URL(fileURLWithPath: join(join(base, "holding"), held))
      locator.paths[path] = url
      record.trashIntents?[path] = DeletionTrashIntent(bookmark: Data(path.utf8))
      if !intentOnly { record.trash[path] = url.path }
    }
    try service.save(record)
    return record
  }
  private func durable() throws -> DeletionRecord {
    try XCTUnwrap(DeletionService(store: JournalStore(path: store.path), trashBackend: locator).records().last)
  }
  private func assertHeldDirectory(_ record: DeletionRecord) throws {
    let fs = try holding()
    XCTAssertEqual(try fs.names("item-0"), ["config.json", "empty", "tokenizer.json"])
    XCTAssertEqual(try fs.hash("item-0/config.json"), record.recoveryHashes?["Model/config.json"])
    XCTAssertEqual(try fs.hash("item-0/tokenizer.json"), record.recoveryHashes?["Model/tokenizer.json"])
  }
  private func assertRestored(_ record: DeletionRecord) throws {
    let fs = try root.openVerified()
    for member in record.package.members {
      XCTAssertEqual(try fs.hash(member.source), record.recoveryHashes?[member.source])
    }
    XCTAssertTrue(record.restored)
    XCTAssertFalse(record.hasRecoverableItems)
  }

  func testA18_DeniedLocatorPersistsActionableStateAcrossServiceRestart() throws {
    let record = try heldRecord(intentOnly: true)
    locator.error = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
    XCTAssertThrowsError(try service.restore(record)) { error in
      let failure = error as? DeletionRecoveryError
      XCTAssertEqual(failure?.issue.kind, .permissionDenied)
      XCTAssertEqual((failure?.underlyingError as NSError?)?.code, Int(EACCES))
      XCTAssertTrue(error.localizedDescription.contains("待核对"))
      XCTAssertTrue(error.localizedDescription.contains("未绕过系统权限"))
    }
    let pending = try durable()
    XCTAssertEqual(pending.recoveryState, .needsAttention)
    XCTAssertEqual(pending.recoveryIssue?.kind, .permissionDenied)
    XCTAssertTrue(pending.hasRecoverableItems)
    XCTAssertFalse(pending.restored)
    XCTAssertFalse(try root.openVerified().exists("Model"))
    try assertHeldDirectory(record)
    locator.error = nil
    let restored = try DeletionService(store: store, trashBackend: locator).restore(pending)
    XCTAssertNil(restored.recoveryIssue)
    XCTAssertEqual(restored.recoveryState, .restored)
    XCTAssertEqual(restored.recoveryActions?["Model"], .movedByApplication)
    try assertRestored(restored)
  }

  func testA18_UnsupportedLocatorPreservesRecordAndDoesNotClaimTrashSupport() throws {
    let record = try heldRecord(intentOnly: true)
    locator.error = NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError)
    XCTAssertThrowsError(try service.restore(record)) { error in
      XCTAssertEqual((error as? DeletionRecoveryError)?.issue.kind, .unsupported)
      XCTAssertTrue(error.localizedDescription.contains("不会改用覆盖或永久删除"))
    }
    let pending = try durable()
    XCTAssertEqual(pending.recoveryIssue?.kind, .unsupported)
    XCTAssertEqual(pending.trashIntents?.keys.sorted(), ["Model"])
    XCTAssertFalse(try root.openVerified().exists("Model"))
    try assertHeldDirectory(record)
  }

  func testA18_NestedPOSIXCauseClassifiesWithoutParsingLocalizedText() throws {
    let record = try heldRecord(intentOnly: true)
    locator.error = NSError(domain: "SyntheticLocator", code: 77,
      userInfo: [NSLocalizedDescriptionKey: "arbitrary fixture wording",
        NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))])
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertEqual(try durable().recoveryIssue?.kind, .permissionDenied)
    try assertHeldDirectory(record)
  }

  func testA18_MissingLocationRetainsIntentThenRecoversAfterLocatorCorrection() throws {
    let record = try heldRecord()
    let fs = try holding()
    try fs.rename("item-0", toRoot: fs, to: "moved-original")
    XCTAssertThrowsError(try service.restore(record))
    let pending = try durable()
    XCTAssertEqual(pending.recoveryIssue?.kind, .locationUnavailable)
    XCTAssertTrue(pending.hasRecoverableItems)
    XCTAssertFalse(try root.openVerified().exists("Model"))
    locator.paths["Model"] = URL(fileURLWithPath: join(fs.path, "moved-original"))
    let restored = try service.restore(pending)
    XCTAssertNil(restored.recoveryIssue)
    try assertRestored(restored)
  }

  func testA18_VerifiedOriginalDoesNotClaimApplicationMovedIt() throws {
    let record = try heldRecord(scattered: true)
    try holding().rename("item-0", toRoot: root.openVerified(), to: "a.bin")
    let restored = try service.restore(record)
    XCTAssertEqual(restored.recoveryActions?["a.bin"], .verifiedAtOriginalPath)
    XCTAssertEqual(restored.recoveryActions?["b.bin"], .movedByApplication)
    XCTAssertEqual(restored.recoverySummary, "应用移动恢复 1 项；原路径已存在并核验 1 项")
    XCTAssertEqual(try durable().recoveryActions, restored.recoveryActions)
    try assertRestored(restored)
  }

  func testA18_JournalFailureAfterRenameKeepsRecoveryEntryUntilRetry() throws {
    let record = try heldRecord(scattered: true)
    var failed = false
    service.beforeRecordSave = { next in
      if next.trash.count == 1, !failed {
        failed = true
        throw ShelfError.posix("SYNTHETIC recovery journal write", EIO)
      }
    }
    XCTAssertThrowsError(try service.restore(record)) { error in
      XCTAssertEqual((error as? DeletionRecoveryError)?.issue.kind, .journalWriteFailed)
    }
    let pending = try durable()
    XCTAssertEqual(pending.trash.count, 2)
    XCTAssertEqual(pending.recoveryIssue?.kind, .journalWriteFailed)
    XCTAssertFalse(pending.restored)
    XCTAssertTrue(try root.openVerified().exists("a.bin"))
    XCTAssertTrue(try holding().exists("item-1"))
    service.beforeRecordSave = nil
    let restored = try service.restore(pending)
    XCTAssertEqual(restored.recoveryActions?["a.bin"], .verifiedAtOriginalPath)
    XCTAssertEqual(restored.recoveryActions?["b.bin"], .movedByApplication)
    try assertRestored(restored)
  }

  func testA18_IssueJournalFailureStillThrowsAndRetainsBothTypedCauses() throws {
    let record = try heldRecord(intentOnly: true)
    locator.error = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
    service.beforeRecordSave = { _ in throw ShelfError.posix("SYNTHETIC issue journal write", EIO) }
    XCTAssertThrowsError(try service.restore(record)) { error in
      let failure = error as? DeletionRecoveryError
      XCTAssertEqual(failure?.issue.kind, .permissionDenied)
      XCTAssertNotNil(failure?.journalError)
      let first = failure?.underlyingError as? DeletionRecoveryError
      XCTAssertEqual((first?.underlyingError as NSError?)?.code, Int(EACCES))
      XCTAssertTrue(error.localizedDescription.contains("恢复问题记录也未写入"))
    }
    let saved = try durable()
    XCTAssertNil(saved.recoveryIssue, "The failed issue write must not be reported as durable")
    XCTAssertTrue(saved.hasRecoverableItems)
    XCTAssertFalse(saved.restored)
    try assertHeldDirectory(record)
  }

  func testA18_CompletedRestorationRetainsCompletionWhenLaterJournalWriteFails() throws {
    let record = try heldRecord()
    var terminalWrites = 0
    service.beforeRecordSave = { next in
      if next.restored && !next.hasRecoverableItems {
        terminalWrites += 1
        if terminalWrites == 2 { throw ShelfError.posix("SYNTHETIC later journal update", EIO) }
      }
    }
    XCTAssertThrowsError(try service.restore(record)) { error in
      XCTAssertEqual((error as? DeletionRecoveryError)?.issue.kind, .journalWriteFailed)
      XCTAssertTrue(error.localizedDescription.contains("内容恢复已核验并记录"))
      XCTAssertFalse(error.localizedDescription.contains("保留恢复入口"))
    }
    let saved = try durable()
    XCTAssertEqual(terminalWrites, 3)
    XCTAssertEqual(saved.recoveryState, .restored)
    XCTAssertEqual(saved.recoveryIssue?.kind, .journalWriteFailed)
    XCTAssertEqual(saved.recoveryActions?["Model"], .movedByApplication)
    try assertRestored(saved)
  }

  func testA18_PartialSuccessFailurePersistsLatestProgressInsteadOfOriginalSnapshot() throws {
    let record = try heldRecord(scattered: true)
    let fs = try holding()
    var moved = false
    service.beforeRecordSave = { next in
      if next.trash.count == 1, !moved {
        moved = true
        try fs.rename("item-1", toRoot: fs, to: "held-unavailable")
      }
    }
    XCTAssertThrowsError(try service.restore(record))
    let pending = try durable()
    XCTAssertEqual(pending.trash.keys.sorted(), ["b.bin"])
    XCTAssertEqual(pending.recoveryActions?["a.bin"], .movedByApplication)
    XCTAssertEqual(pending.recoveryIssue?.kind, .locationUnavailable)
    XCTAssertTrue(try root.openVerified().exists("a.bin"))
    XCTAssertFalse(try root.openVerified().exists("b.bin"))
    service.beforeRecordSave = nil
    try fs.rename("held-unavailable", toRoot: fs, to: "item-1")
    let restored = try service.restore(pending)
    XCTAssertEqual(restored.recoveryActions?.count, 2)
    try assertRestored(restored)
  }

  func testA18_MissingLegacyHashesStayBlockedWithoutInventingEvidence() throws {
    var record = try heldRecord()
    record.recoveryHashes = nil
    try service.save(record)
    XCTAssertThrowsError(try service.restore(record))
    let pending = try durable()
    XCTAssertEqual(pending.recoveryIssue?.kind, .verificationRequired)
    XCTAssertNil(pending.recoveryHashes)
    XCTAssertTrue(pending.hasRecoverableItems)
    XCTAssertEqual(locator.resolutions, 0)
    XCTAssertFalse(try root.openVerified().exists("Model"))
    XCTAssertTrue(try holding().exists("item-0/config.json"))
  }

  func testA18_NewFieldsDecodeHistoricalRecordAndDoNotInventRecoveryActor() throws {
    let record = try heldRecord()
    var encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
    encoded.removeValue(forKey: "recoveryIssue")
    encoded.removeValue(forKey: "recoveryActions")
    var legacy = try JSONDecoder().decode(DeletionRecord.self, from: JSONSerialization.data(withJSONObject: encoded))
    XCTAssertNil(legacy.recoveryIssue)
    XCTAssertNil(legacy.recoveryActions)
    XCTAssertEqual(legacy.recoveryState, .pending)
    legacy.restored = true
    XCTAssertEqual(legacy.recoverySummary, "历史记录标记已恢复；恢复方式未记录")
    XCTAssertFalse(legacy.recoverySummary.contains("应用移动恢复"))
    try assertHeldDirectory(record)
  }

  func testA18_AlreadyRestoredHistoricalRecordDoesNotClaimCurrentVerification() throws {
    let package = ModelPackage(id: UUID().uuidString, rootID: root.id,
      spec: PackageSpec(name: "SYNTHETIC history only", paths: ["Absent"], directory: true),
      kind: "ordinary", members: [], directories: [], issues: [])
    var historical = DeletionRecord(root: root, package: package, permanent: false)
    historical.restored = true
    try service.save(historical)
    XCTAssertFalse(historical.hasRecoverableItems)
    XCTAssertThrowsError(try service.restore(historical)) { error in
      XCTAssertEqual((error as? DeletionRecoveryError)?.issue.kind, .verificationRequired)
      XCTAssertTrue(error.localizedDescription.contains("没有可恢复"))
      XCTAssertFalse(error.localizedDescription.contains("内容恢复已核验并记录"))
    }
    let saved = try durable()
    XCTAssertTrue(saved.restored, "Historical flags are preserved, not promoted to current proof")
    XCTAssertNil(saved.recoveryActions)
    XCTAssertEqual(saved.recoverySummary, "历史记录标记已恢复；恢复方式未记录")
    XCTAssertFalse(saved.recoveryIssue?.message.contains("内容恢复已核验并记录") == true)
    XCTAssertEqual(locator.resolutions, 0)
    XCTAssertTrue(try root.openVerified().names().isEmpty)
    XCTAssertTrue(try holding().names().isEmpty)
  }
}
