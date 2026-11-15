import Darwin
import Foundation
import XCTest

@testable import ModelShelfCore

// All mutations are exclusive renames inside this test's owned fixture. The
// real backend is used ONLY for bookmark creation/resolution, never for Trash.
private final class FixtureTrashBackend: DeletionTrashBackend {
  let holding: String
  var calls = 0, resolutions = 0
  var failBefore: Error?, failAfter: Error?, resolveError: Error?
  var omitResult = false
  var resolvedOverride: URL?
  var beforeMove: (() throws -> Void)?, afterMove: (() throws -> Void)?
  init(holding: String) { self.holding = holding }
  func bookmark(for reference: URL) throws -> Data {
    try SystemDeletionTrashBackend().bookmark(for: reference)
  }
  func resolve(_ bookmark: Data) throws -> URL {
    resolutions += 1
    if let resolveError { throw resolveError }
    return try resolvedOverride ?? SystemDeletionTrashBackend().resolve(bookmark)
  }
  func trash(_ reference: URL) throws -> URL? {
    let index = calls
    calls += 1
    if let failBefore { throw failBefore }
    try beforeMove?()
    guard let original = (reference as NSURL).filePathURL else {
      throw ShelfError.message("SYNTHETIC missing reference")
    }
    let src = try SafeRoot(path: parentPath(original.path))
    try src.rename(original.lastPathComponent, toRoot: SafeRoot(path: holding), to: "item-\(index)")
    try afterMove?()
    if let failAfter { throw failAfter }
    return omitResult ? nil : URL(fileURLWithPath: join(holding, "item-\(index)"))
  }
}

final class DeletionIntentTests: XCTestCase {
  var base = "", root: LibraryRoot!, store: JournalStore!
  private var backend: FixtureTrashBackend!
  var service: DeletionService!
  let fixedDate = Date(timeIntervalSince1970: 1_600_000_000)
  override func setUpWithError() throws {
    let prefix = FileManager.default.currentDirectoryPath + "/.test-data/unit/deletion-intent-"
    if let shared = ProcessInfo.processInfo.environment["MODELSHELF_INTENT_PROCESS_ROOT"] {
      guard shared.hasPrefix(prefix), UUID(uuidString: String(shared.dropFirst(prefix.count))) != nil else {
        throw ShelfError.message("SYNTHETIC invalid child fixture root")
      }
      base = shared
    } else {
      base = prefix + UUID().uuidString
    }
    for name in ["library", "state", "holding"] {
      try FileManager.default.createDirectory(atPath: join(base, name), withIntermediateDirectories: true)
    }
    root = try LibraryRoot.capture(join(base, "library"))
    store = try JournalStore(path: join(base, "state"))
    backend = FixtureTrashBackend(holding: join(base, "holding"))
    service = DeletionService(store: store, trashBackend: backend)
  }
  override func tearDownWithError() throws {
    if ProcessInfo.processInfo.environment["MODELSHELF_INTENT_PROCESS_ROOT"] != nil { return }
    guard base.contains("/Model_Switch/.test-data/unit/deletion-intent-") else { return }
    try FileManager.default.removeItem(atPath: base)
  }
  func put(_ path: String, text: String = "SYNTHETIC intent fixture", at fs: SafeRoot? = nil) throws {
    let fs = try fs ?? root.openVerified()
    if !parentPath(path).isEmpty { try fs.mkdir(parentPath(path)) }
    try fs.write(path, data: Data(text.utf8))
    try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: join(fs.path, path))
  }
  func plan(scattered: Bool = false) throws -> DeletionRecord {
    let paths: [String]
    if scattered {
      try put("a.bin"); try put("b.bin")
      paths = ["a.bin", "b.bin"]
    } else {
      try put("Model/config.json", text: "{}")
      try put("Model/tokenizer.json", text: "[]")
      try root.openVerified().mkdir("Model/empty")
      paths = ["Model"]
    }
    let package = try Scanner.inspect(root,
      spec: PackageSpec(name: "synthetic", paths: paths, directory: !scattered, confirmed: true))
    XCTAssertTrue(package.issues.isEmpty)
    return DeletionRecord(root: root, package: package, permanent: false)
  }
  func durable() throws -> DeletionRecord {
    try XCTUnwrap(DeletionService(store: JournalStore(path: store.path), trashBackend: backend).records().last)
  }
  func interrupted(scattered: Bool = false) throws -> DeletionRecord {
    service.beforeRecordSave = { record in
      if record.trash.count == (scattered ? 2 : 1) {
        throw ShelfError.message("SYNTHETIC post-Trash journal failure")
      }
    }
    let result = service.delete(try plan(scattered: scattered))
    XCTAssertNotNil(result.error)
    service.beforeRecordSave = nil
    return try durable()
  }
  func assertPending(_ record: DeletionRecord, original: String = "Model") throws {
    let saved = try durable()
    XCTAssertFalse(saved.restored)
    XCTAssertNotNil(saved.trashIntents?[original])
    XCTAssertTrue(saved.hasRecoverableItems)
    XCTAssertEqual(saved.id, record.id)
  }

  func testA18_IntentDurableBeforeSystemMutationAndNormalRestore() throws {
    let input = try plan()
    backend.beforeMove = {
      let saved = try self.durable()
      XCTAssertNotNil(saved.trashIntents?["Model"])
      XCTAssertNotNil(saved.recoveryHashes?["Model/config.json"])
      XCTAssertTrue(saved.removed.isEmpty)
      XCTAssertTrue(saved.trash.isEmpty)
      XCTAssertFalse(saved.restored)
    }
    let result = service.delete(input)
    XCTAssertNil(result.error)
    XCTAssertEqual(backend.calls, 1)
    XCTAssertTrue(result.hasRecoverableItems)
    XCTAssertEqual(result.removed, ["Model"])
    let restored = try service.restore(try durable())
    XCTAssertTrue(restored.restored)
    XCTAssertFalse(restored.hasRecoverableItems)
    XCTAssertEqual(try root.openVerified().names("Model"), ["config.json", "empty", "tokenizer.json"])
  }

  func testA18_IntentWriteFailurePreventsSystemMutation() throws {
    service.beforeRecordSave = { record in
      if !(record.trashIntents ?? [:]).isEmpty { throw ShelfError.message("SYNTHETIC disk full") }
    }
    let result = service.delete(try plan())
    XCTAssertNotNil(result.error)
    XCTAssertEqual(backend.calls, 0)
    XCTAssertTrue(try root.openVerified().exists("Model/config.json"))
    XCTAssertTrue(try SafeRoot(path: backend.holding).names().isEmpty)
    XCTAssertFalse(try durable().hasRecoverableItems)
  }

  func testA18_IntentRechecksContentAfterJournalWriteBeforeTrash() throws {
    var changed = false
    service.beforeRecordSave = { record in
      if record.trashIntents?["Model"] != nil, !changed {
        changed = true
        let fs = try self.root.openVerified()
        try fs.write("Model/config.json", data: Data("!!".utf8), exclusive: false)
        try FileManager.default.setAttributes([.modificationDate: self.fixedDate],
          ofItemAtPath: join(fs.path, "Model/config.json"))
      }
    }
    let result = service.delete(try plan())
    XCTAssertNotNil(result.error)
    XCTAssertEqual(backend.calls, 0)
    XCTAssertEqual(try root.openVerified().read("Model/config.json"), Data("!!".utf8))
    XCTAssertThrowsError(try service.restore(try durable()))
    try assertPending(result)
  }

  func testA18_IntentRestartsAfterSuccessfulTrashWithNoResultJournal() throws {
    let record = try interrupted()
    XCTAssertTrue(record.trash.isEmpty)
    XCTAssertTrue(record.removed.isEmpty)
    XCTAssertEqual(record.remaining.count, 2)
    XCTAssertFalse(try root.openVerified().exists("Model"))
    // No backend memory or result path is reused by the new service.
    let nextBackend = FixtureTrashBackend(holding: backend.holding)
    let next = DeletionService(store: try JournalStore(path: store.path), trashBackend: nextBackend)
    let restored = try next.restore(record)
    XCTAssertTrue(restored.restored)
    XCTAssertEqual(nextBackend.calls, 0)
    XCTAssertEqual(nextBackend.resolutions, 1)
    XCTAssertEqual(try root.openVerified().hash("Model/config.json"), record.recoveryHashes?["Model/config.json"])
  }

  func testA18_IntentSystemFailureDoesNotFallBackToPermanentDelete() throws {
    backend.failBefore = ShelfError.message("SYNTHETIC system failure")
    let result = service.delete(try plan())
    XCTAssertNotNil(result.error)
    XCTAssertTrue(result.removed.isEmpty)
    XCTAssertTrue(result.trash.isEmpty)
    XCTAssertTrue(try root.openVerified().exists("Model/config.json"))
    XCTAssertTrue(try SafeRoot(path: backend.holding).names().isEmpty)
    try assertPending(result)
    XCTAssertTrue(try service.restore(try durable()).restored)
    XCTAssertEqual(backend.resolutions, 0)
  }

  func testA18_IntentSystemCancellationKeepsOriginalAndCanBeReconciled() throws {
    backend.failBefore = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
    let result = service.delete(try plan())
    XCTAssertNotNil(result.error)
    XCTAssertTrue(result.removed.isEmpty)
    XCTAssertTrue(try root.openVerified().exists("Model/tokenizer.json"))
    try assertPending(result)
    XCTAssertTrue(try service.restore(try durable()).restored)
  }

  func testA18_IntentThrowAfterMutationKeepsUnknownOutcomeRecoverable() throws {
    backend.failAfter = ShelfError.message("SYNTHETIC result delivery failure")
    let result = service.delete(try plan())
    XCTAssertNotNil(result.error)
    XCTAssertTrue(result.removed.isEmpty)
    XCTAssertTrue(result.trash.isEmpty)
    XCTAssertFalse(try root.openVerified().exists("Model"))
    try assertPending(result)
    XCTAssertTrue(try service.restore(try durable()).restored)
  }

  func testA18_IntentNilResultCannotClaimConfirmedDeletion() throws {
    backend.omitResult = true
    let result = service.delete(try plan())
    XCTAssertNotNil(result.error)
    XCTAssertTrue(result.removed.isEmpty)
    XCTAssertEqual(result.remaining.count, 2)
    try assertPending(result)
    XCTAssertTrue(try service.restore(try durable()).restored)
  }

  func testA18_IntentDeniedResolutionRetainsOriginalPathAndRecord() throws {
    let record = try interrupted()
    backend.resolveError = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
    XCTAssertThrowsError(try service.restore(record)) { error in
      XCTAssertTrue(error.localizedDescription.contains(join(self.root.path, "Model")))
      XCTAssertTrue(error.localizedDescription.contains("待核对"))
    }
    XCTAssertFalse(try root.openVerified().exists("Model"))
    XCTAssertTrue(try SafeRoot(path: backend.holding).exists("item-0/config.json"))
    try assertPending(record)
    XCTAssertTrue(record.removed.isEmpty)
  }

  func testA18_IntentInvalidBookmarkRetainedWithoutInferringDeletion() throws {
    var record = try interrupted()
    record.trashIntents?["Model"] = DeletionTrashIntent(bookmark: Data("invalid bookmark".utf8))
    try service.save(record)
    XCTAssertThrowsError(try service.restore(record))
    try assertPending(record)
    XCTAssertTrue(try durable().removed.isEmpty)
  }

  func testA18_IntentExternalPutBackReconcilesWithoutReadingTrash() throws {
    let record = try interrupted()
    backend.resolveError = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
    try SafeRoot(path: backend.holding).rename("item-0", toRoot: root.openVerified(), to: "Model")
    let restored = try service.restore(record)
    XCTAssertTrue(restored.restored)
    XCTAssertEqual(backend.resolutions, 0)
    XCTAssertFalse(restored.hasRecoverableItems)
  }

  func testA18_IntentOriginalReplacementRejectedWithoutOverwriting() throws {
    let record = try interrupted()
    try put("Model/config.json", text: "{}")
    try put("Model/tokenizer.json", text: "[]")
    try root.openVerified().mkdir("Model/empty")
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertTrue(try SafeRoot(path: backend.holding).exists("item-0/config.json"))
    XCTAssertEqual(try root.openVerified().read("Model/config.json"), Data("{}".utf8))
    try assertPending(record)
  }

  func testA18_IntentResolverReplacementRejectedDespiteMatchingContents() throws {
    let record = try interrupted(scattered: true)
    let fs = try SafeRoot(path: backend.holding)
    try put("replacement", at: fs)
    backend.resolvedOverride = URL(fileURLWithPath: join(fs.path, "replacement"))
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertFalse(try root.openVerified().exists("a.bin"))
    XCTAssertTrue(try fs.exists("item-0"))
    XCTAssertTrue(try fs.exists("item-1"))
    XCTAssertTrue(try fs.exists("replacement"))
    try assertPending(record, original: "b.bin")
  }

  func testA18_RecordedTrashPathMovedAgainResolvesBookmarkAndRestores() throws {
    let result = service.delete(try plan())
    XCTAssertNil(result.error)
    let record = try durable()
    XCTAssertNotNil(record.trash["Model"])
    let fs = try SafeRoot(path: backend.holding)
    try fs.rename("item-0", toRoot: fs, to: "renamed-original")
    let restored = try service.restore(record)
    XCTAssertTrue(restored.restored)
    XCTAssertFalse(restored.hasRecoverableItems)
    XCTAssertEqual(backend.resolutions, 1)
    XCTAssertFalse(try fs.exists("renamed-original"))
    XCTAssertEqual(try root.openVerified().names("Model"), ["config.json", "empty", "tokenizer.json"])
    for member in record.package.members {
      XCTAssertEqual(try root.openVerified().hash(member.source), record.recoveryHashes?[member.source])
    }
  }

  func testA18_RecordedTrashPathReplacementPreservedWhileBookmarkRestoresOriginal() throws {
    let result = service.delete(try plan())
    XCTAssertNil(result.error)
    let record = try durable()
    let fs = try SafeRoot(path: backend.holding)
    try fs.rename("item-0", toRoot: fs, to: "renamed-original")
    try put("item-0/config.json", text: "{}", at: fs)
    try put("item-0/tokenizer.json", text: "[]", at: fs)
    try fs.mkdir("item-0/empty")
    let replacement = try fs.stamp("item-0")
    let restored = try service.restore(record)
    XCTAssertTrue(restored.restored)
    XCTAssertEqual(backend.resolutions, 1)
    XCTAssertTrue(replacement.sameIdentity(try fs.stamp("item-0")))
    XCTAssertEqual(try fs.read("item-0/config.json"), Data("{}".utf8))
    XCTAssertEqual(try fs.names("item-0"), ["config.json", "empty", "tokenizer.json"])
    XCTAssertFalse(try fs.exists("renamed-original"))
    let originalIdentity = try XCTUnwrap(record.package.directories.first { $0.source == "Model" })
    XCTAssertTrue(originalIdentity.stamp.sameIdentity(try root.openVerified().stamp("Model")))
  }

  func testA18_RecordedPathAndBookmarkReplacementBothRejected() throws {
    let result = service.delete(try plan())
    XCTAssertNil(result.error)
    let record = try durable()
    let fs = try SafeRoot(path: backend.holding)
    try fs.rename("item-0", toRoot: fs, to: "renamed-original")
    try put("item-0/config.json", text: "{}", at: fs)
    try put("item-0/tokenizer.json", text: "[]", at: fs)
    try fs.mkdir("item-0/empty")
    backend.resolvedOverride = URL(fileURLWithPath: join(fs.path, "item-0"))
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertEqual(backend.resolutions, 1)
    XCTAssertFalse(try root.openVerified().exists("Model"))
    XCTAssertEqual(try fs.read("item-0/config.json"), Data("{}".utf8))
    XCTAssertTrue(try fs.exists("renamed-original/config.json"))
    try assertPending(record)
    XCTAssertEqual(try durable().trash["Model"], record.trash["Model"])
  }

  func testA18_RecordedPathFallbackRejectsChangedOriginalContent() throws {
    let result = service.delete(try plan())
    XCTAssertNil(result.error)
    let record = try durable()
    let fs = try SafeRoot(path: backend.holding)
    try fs.rename("item-0", toRoot: fs, to: "renamed-original")
    try fs.write("renamed-original/config.json", data: Data("!!".utf8), exclusive: false)
    try FileManager.default.setAttributes([.modificationDate: fixedDate],
      ofItemAtPath: join(fs.path, "renamed-original/config.json"))
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertEqual(backend.resolutions, 1)
    XCTAssertFalse(try root.openVerified().exists("Model"))
    XCTAssertEqual(try fs.read("renamed-original/config.json"), Data("!!".utf8))
    try assertPending(record)
  }

  func testA18_RecordedPathFallbackDeniedResolutionKeepsBothJournalEntries() throws {
    let result = service.delete(try plan())
    XCTAssertNil(result.error)
    let record = try durable()
    let fs = try SafeRoot(path: backend.holding)
    try fs.rename("item-0", toRoot: fs, to: "renamed-original")
    backend.resolveError = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
    XCTAssertThrowsError(try service.restore(record)) { error in
      XCTAssertTrue(error.localizedDescription.contains("书签位置无法核验"))
    }
    XCTAssertEqual(backend.resolutions, 1)
    XCTAssertFalse(try root.openVerified().exists("Model"))
    XCTAssertTrue(try fs.exists("renamed-original/config.json"))
    try assertPending(record)
    XCTAssertEqual(try durable().trash["Model"], record.trash["Model"])
  }

  func testA18_IntentSameSizeTimestampMutationRejected() throws {
    let record = try interrupted()
    let fs = try SafeRoot(path: backend.holding)
    try fs.write("item-0/config.json", data: Data("!!".utf8), exclusive: false)
    try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: join(fs.path, "item-0/config.json"))
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertFalse(try root.openVerified().exists("Model"))
    XCTAssertEqual(try fs.read("item-0/config.json"), Data("!!".utf8))
    try assertPending(record)
  }

  func testA18_IntentAddedAndMissingMembersPreserveWholeTree() throws {
    let record = try interrupted()
    let fs = try SafeRoot(path: backend.holding)
    try put("item-0/extra", at: fs)
    XCTAssertThrowsError(try service.restore(record))
    try fs.unlink("item-0/extra")
    try fs.unlink("item-0/tokenizer.json")
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertFalse(try root.openVerified().exists("Model"))
    XCTAssertTrue(try fs.exists("item-0/config.json"))
    try assertPending(record)
  }

  func testA18_IntentPreflightsAllItemsBeforeRestoringAny() throws {
    let record = try interrupted(scattered: true)
    XCTAssertEqual(record.trash.count, 1)
    XCTAssertEqual(record.trashIntents?.count, 2)
    let fs = try SafeRoot(path: backend.holding)
    try fs.write("item-1", data: Data("changed".utf8), exclusive: false)
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertFalse(try root.openVerified().exists("a.bin"))
    XCTAssertFalse(try root.openVerified().exists("b.bin"))
    XCTAssertTrue(try fs.exists("item-0"))
    try assertPending(record, original: "b.bin")
  }

  func testA18_IntentOptionalFieldDecodesHistoricalRecords() throws {
    let result = service.delete(try plan())
    XCTAssertNil(result.error)
    var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(result)) as? [String: Any])
    json.removeValue(forKey: "trashIntents")
    let legacy = try JSONDecoder().decode(DeletionRecord.self, from: JSONSerialization.data(withJSONObject: json))
    XCTAssertNil(legacy.trashIntents)
    XCTAssertTrue(legacy.hasRecoverableItems)
    XCTAssertTrue(try service.restore(legacy).restored)
  }

  func testA18_IntentNeverInventsMissingHistoricalHashes() throws {
    var record = try interrupted()
    record.recoveryHashes = nil
    try service.save(record)
    XCTAssertThrowsError(try service.restore(record)) { error in
      XCTAssertTrue(error.localizedDescription.contains("旧删除记录"))
    }
    XCTAssertEqual(backend.resolutions, 0)
    try assertPending(record)
    XCTAssertNil(try durable().recoveryHashes)
  }

  func testA18_IntentSourceReplacedDuringJournalWriteIsNeverTrashed() throws {
    var replaced = false
    service.beforeRecordSave = { record in
      if record.trashIntents?["Model"] != nil, !replaced {
        replaced = true
        let fs = try self.root.openVerified()
        try fs.rename("Model", toRoot: fs, to: "preserved-original")
        try self.put("Model/config.json", text: "{}")
        try self.put("Model/tokenizer.json", text: "[]")
        try fs.mkdir("Model/empty")
      }
    }
    let result = service.delete(try plan())
    XCTAssertNotNil(result.error)
    XCTAssertEqual(backend.calls, 0)
    XCTAssertTrue(try root.openVerified().exists("preserved-original/config.json"))
    XCTAssertTrue(try root.openVerified().exists("Model/config.json"))
    XCTAssertTrue(try SafeRoot(path: backend.holding).names().isEmpty)
    XCTAssertThrowsError(try service.restore(try durable()))
    try assertPending(result)
  }

  func testA18_IntentRestoreRaceCannotOverwriteTargetCreatedAfterPreflight() throws {
    let record = try interrupted(scattered: true)
    var inserted = false
    service.beforeRecordSave = { state in
      if state.trashIntents?.count == 1, !inserted {
        inserted = true
        try self.put("b.bin", text: "SYNTHETIC concurrent target")
      }
    }
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertTrue(inserted)
    XCTAssertEqual(try root.openVerified().hash("a.bin"), record.recoveryHashes?["a.bin"])
    XCTAssertEqual(try root.openVerified().read("b.bin"), Data("SYNTHETIC concurrent target".utf8))
    XCTAssertTrue(try SafeRoot(path: backend.holding).exists("item-1"))
    let saved = try durable()
    XCTAssertNil(saved.trashIntents?["a.bin"])
    XCTAssertNotNil(saved.trashIntents?["b.bin"])
    try assertPending(record, original: "b.bin")
  }

  func testA18_IntentFinalItemJournalAlreadyRecordsRestoredState() throws {
    let record = try interrupted()
    var terminalWrites = 0
    service.beforeRecordSave = { state in
      if state.restored && !state.hasRecoverableItems {
        terminalWrites += 1
        if terminalWrites == 2 { throw ShelfError.message("SYNTHETIC final redundant save failure") }
      }
    }
    XCTAssertThrowsError(try service.restore(record))
    // The failed second save is still a failure. A third write durably records
    // that issue without undoing the already-committed restored state.
    XCTAssertEqual(terminalWrites, 3)
    let saved = try durable()
    XCTAssertTrue(saved.restored)
    XCTAssertFalse(saved.hasRecoverableItems)
    XCTAssertEqual(saved.recoveryIssue?.kind, .journalWriteFailed)
    XCTAssertTrue(saved.recoveryIssue?.message.contains("内容恢复已核验并记录") == true)
    XCTAssertEqual(try root.openVerified().hash("Model/config.json"), record.recoveryHashes?["Model/config.json"])
  }

  func testA18_PermanentDeleteRejectsHeldReplacementBeforeFinalUnlink() throws {
    var input = try plan()
    input.permanent = true
    var held = ""
    service.afterStage = { index in
      guard index == 0 else { return }
      held = try XCTUnwrap(self.durable().staged?["Model/config.json"])
      let fs = try self.root.openVerified()
      try fs.rename(held, toRoot: fs, to: held + "-original")
      try self.put(held, text: "{}")
    }
    let result = service.delete(input)
    XCTAssertNotNil(result.error)
    XCTAssertFalse(held.isEmpty)
    XCTAssertTrue(result.removed.isEmpty)
    XCTAssertEqual(result.staged?["Model/config.json"], held)
    let fs = try root.openVerified()
    XCTAssertEqual(try fs.read(held), Data("{}".utf8))
    XCTAssertEqual(try fs.read(held + "-original"), Data("{}".utf8))
    XCTAssertTrue(try fs.exists("Model/tokenizer.json"))
    XCTAssertEqual(backend.calls, 0)
    XCTAssertThrowsError(try service.restore(try durable()))
    XCTAssertFalse(try durable().restored)
  }

  func testA18_PermanentDeleteRejectsHeldContentChangeBeforeFinalUnlink() throws {
    var input = try plan()
    input.permanent = true
    var held = ""
    service.afterStage = { index in
      guard index == 0 else { return }
      held = try XCTUnwrap(self.durable().staged?["Model/config.json"])
      let fs = try self.root.openVerified()
      try fs.write(held, data: Data("!!".utf8), exclusive: false)
      try FileManager.default.setAttributes([.modificationDate: self.fixedDate], ofItemAtPath: join(fs.path, held))
    }
    let result = service.delete(input)
    XCTAssertNotNil(result.error)
    XCTAssertFalse(held.isEmpty)
    XCTAssertTrue(result.removed.isEmpty)
    XCTAssertEqual(result.staged?["Model/config.json"], held)
    let fs = try root.openVerified()
    XCTAssertEqual(try fs.read(held), Data("!!".utf8))
    XCTAssertTrue(try fs.exists("Model/tokenizer.json"))
    XCTAssertEqual(backend.calls, 0)
    XCTAssertThrowsError(try service.restore(try durable()))
    XCTAssertFalse(try durable().restored)
  }

  func testA18_IntentActualProcessExitAndNewProcessRecovery() throws {
    let phaseKey = "MODELSHELF_INTENT_PROCESS_PHASE"
    if let phase = ProcessInfo.processInfo.environment[phaseKey] {
      if phase == "delete" {
        backend.afterMove = { _exit(91) }
        _ = service.delete(try plan())
        XCTFail("Child must exit after holding rename, before returned path or journal update")
      } else if phase == "restore" {
        let record = try durable()
        XCTAssertTrue(record.trash.isEmpty)
        XCTAssertTrue(record.removed.isEmpty)
        XCTAssertNotNil(record.trashIntents?["Model"])
        let restored = try service.restore(record)
        XCTAssertTrue(restored.restored)
        XCTAssertFalse(restored.hasRecoverableItems)
        for member in record.package.members {
          XCTAssertEqual(try root.openVerified().hash(member.source), record.recoveryHashes?[member.source])
        }
        XCTAssertTrue(try root.openVerified().names("Model/empty").isEmpty)
      } else {
        XCTFail("Unexpected child phase")
      }
      return
    }
    func runChild(_ phase: String, expectedStatus: Int32) throws {
      let child = Process()
      child.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
      child.arguments = ["xctest", "-XCTest",
        "ModelShelfCoreTests.DeletionIntentTests/testA18_IntentActualProcessExitAndNewProcessRecovery",
        Bundle(for: DeletionIntentTests.self).bundleURL.path]
      child.currentDirectoryURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      // xctest prints its environment on invocation errors. Never forward host
      // credentials or the rest of the interactive environment into this child.
      var environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "MODELSHELF_INTENT_PROCESS_ROOT": base, phaseKey: phase]
      // Only the toolchain location is forwarded, so xcrun can find xctest when
      // the system default is the Command Line Tools.
      if let developer = ProcessInfo.processInfo.environment["DEVELOPER_DIR"] {
        environment["DEVELOPER_DIR"] = developer
      }
      child.environment = environment
      let output = Pipe()
      child.standardOutput = output
      child.standardError = output
      let finished = expectation(description: "Synthetic deletion child \(phase)")
      child.terminationHandler = { _ in finished.fulfill() }
      try child.run()
      wait(for: [finished], timeout: 20)
      if child.isRunning {
        child.terminate()
        throw ShelfError.message("SYNTHETIC child exceeded timeout")
      }
      let message = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      XCTAssertEqual(child.terminationStatus, expectedStatus, message)
    }
    try runChild("delete", expectedStatus: 91)
    XCTAssertFalse(try root.openVerified().exists("Model"))
    let pending = try durable()
    XCTAssertTrue(pending.hasRecoverableItems)
    XCTAssertTrue(pending.removed.isEmpty)
    XCTAssertTrue(pending.trash.isEmpty)
    try runChild("restore", expectedStatus: 0)
    XCTAssertTrue(try durable().restored)
    XCTAssertFalse(try durable().hasRecoverableItems)
    XCTAssertEqual(try root.openVerified().names("Model"), ["config.json", "empty", "tokenizer.json"])
  }
}
