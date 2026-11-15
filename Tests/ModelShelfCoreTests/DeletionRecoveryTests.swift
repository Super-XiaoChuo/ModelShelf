import Foundation
import XCTest

@testable import ModelShelfCore

final class DeletionRecoveryTests: XCTestCase {
  var base = "", root: LibraryRoot!, store: JournalStore!, service: DeletionService!
  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/unit/recovery-" + UUID().uuidString
    for name in ["library", "state"] {
      try FileManager.default.createDirectory(atPath: join(base, name), withIntermediateDirectories: true)
    }
    root = try LibraryRoot.capture(join(base, "library"))
    store = try JournalStore(path: join(base, "state"))
    service = DeletionService(store: store)
  }
  override func tearDownWithError() throws {
    guard base.contains("/Model_Switch/.test-data/unit/recovery-") else { return }
    try FileManager.default.removeItem(atPath: base)
  }
  func put(_ path: String, text: String = "SYNTHETIC recovery fixture") throws {
    let fs = try root.openVerified()
    if !parentPath(path).isEmpty { try fs.mkdir(parentPath(path)) }
    try fs.write(path, data: Data(text.utf8))
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)],
      ofItemAtPath: join(root.path, path))
  }
  // Test-only holding directory substitutes for Trash. This never calls or
  // grants access to the user's real system Trash and proves no TCC behavior.
  func heldRecord(scattered: Bool = false) throws -> DeletionRecord {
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
    let fs = try root.openVerified()
    let package = try Scanner.inspect(root,
      spec: PackageSpec(name: "synthetic", paths: paths, directory: !scattered, confirmed: true), fs: fs)
    XCTAssertTrue(package.issues.isEmpty)
    var record = DeletionRecord(root: root, package: package, permanent: false)
    record.recoveryHashes = try Dictionary(uniqueKeysWithValues: package.members.map {
      ($0.source, try fs.hash($0.source))
    })
    try fs.mkdir("test-holding")
    for (i, path) in paths.enumerated() {
      let held = "test-holding/item-\(i)"
      try fs.rename(path, toRoot: fs, to: held)
      record.trash[path] = join(root.path, held)
      record.removed.append(path)
    }
    record.remaining = []
    try service.save(record)
    return record
  }
  func testA18_RecoveryRestoresCompleteDirectoryAndEmptyMembers() throws {
    let record = try heldRecord()
    let restored = try service.restore(record)
    XCTAssertTrue(restored.restored)
    XCTAssertTrue(restored.trash.isEmpty)
    let fs = try root.openVerified()
    XCTAssertEqual(try fs.names("Model"), ["config.json", "empty", "tokenizer.json"])
    for member in record.package.members {
      XCTAssertEqual(try fs.hash(member.source), record.recoveryHashes?[member.source])
    }
  }
  func testA18_RecoveryRejectsSameSizeSameTimestampCorruption() throws {
    let record = try heldRecord()
    let fs = try root.openVerified()
    let held = "test-holding/item-0/config.json"
    try fs.write(held, data: Data("!!".utf8), exclusive: false)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)],
      ofItemAtPath: join(root.path, held))
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertFalse(try fs.exists("Model"))
    XCTAssertEqual(try fs.read(held), Data("!!".utf8))
    XCTAssertFalse(try service.records()[0].restored)
  }
  func testA18_RecoveryRejectsAddedAndMissingMembers() throws {
    let record = try heldRecord()
    let fs = try root.openVerified()
    try put("test-holding/item-0/extra.txt")
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertFalse(try fs.exists("Model"))
    try fs.unlink("test-holding/item-0/extra.txt")
    try fs.unlink("test-holding/item-0/tokenizer.json")
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertTrue(try fs.exists("test-holding/item-0/config.json"))
  }
  func testA18_RecoveryRejectsReplacementEvenWithIdenticalContents() throws {
    let record = try heldRecord(scattered: true)
    let fs = try root.openVerified()
    try fs.rename("test-holding/item-0", toRoot: fs, to: "test-holding/original")
    try put("test-holding/item-0")
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertFalse(try fs.exists("a.bin"))
    XCTAssertFalse(try fs.exists("b.bin"))
    XCTAssertTrue(try fs.exists("test-holding/original"))
  }
  func testA18_RecoveryPreflightsAllItemsBeforeMovingFirst() throws {
    let record = try heldRecord(scattered: true)
    let fs = try root.openVerified()
    try fs.unlink("test-holding/item-1")
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertFalse(try fs.exists("a.bin"))
    XCTAssertTrue(try fs.exists("test-holding/item-0"))
  }
  func testA18_RecoveryReconcilesExactExternalPutBack() throws {
    let record = try heldRecord()
    let fs = try root.openVerified()
    try fs.rename("test-holding/item-0", toRoot: fs, to: "Model")
    let restored = try service.restore(record)
    XCTAssertTrue(restored.restored)
    XCTAssertTrue(restored.trash.isEmpty)
    XCTAssertEqual(try fs.hash("Model/config.json"), record.recoveryHashes?["Model/config.json"])
  }
  func testA18_RecoveryDoesNotAcceptSameContentReplacementAtOriginalPath() throws {
    let record = try heldRecord(scattered: true)
    try put("a.bin")
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertTrue(try root.openVerified().exists("test-holding/item-0"))
    XCTAssertFalse(try root.openVerified().exists("b.bin"))
  }
  func testA18_RecoveryRenameJournalGapResumesWithoutOverwriting() throws {
    let record = try heldRecord(scattered: true)
    service.beforeRecordSave = { state in
      if state.trash.count == 1 { throw ShelfError.message("SYNTHETIC journal failure after first rename") }
    }
    XCTAssertThrowsError(try service.restore(record))
    let fs = try root.openVerified()
    XCTAssertTrue(try fs.exists("a.bin"))
    XCTAssertFalse(try fs.exists("b.bin"))
    let durable = try service.records()[0]
    XCTAssertEqual(durable.trash.count, 2)
    service.beforeRecordSave = nil
    let restored = try service.restore(durable)
    XCTAssertTrue(restored.restored)
    XCTAssertTrue(try fs.exists("b.bin"))
    XCTAssertTrue(restored.trash.isEmpty)
  }
  func testA18_RecoveryPersistsPartialSuccessAndResumesRemainingItem() throws {
    let record = try heldRecord(scattered: true)
    let fs = try root.openVerified()
    let expected = try fs.read("test-holding/item-1")
    service.beforeRecordSave = { state in
      if state.trash.count == 1 {
        try fs.write("test-holding/item-1", data: Data("changed".utf8), exclusive: false)
      }
    }
    XCTAssertThrowsError(try service.restore(record))
    let durable = try service.records()[0]
    XCTAssertEqual(Set(durable.trash.keys), ["b.bin"])
    XCTAssertTrue(try fs.exists("a.bin"))
    XCTAssertFalse(try fs.exists("b.bin"))
    service.beforeRecordSave = nil
    try fs.write("test-holding/item-1", data: expected, exclusive: false)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)],
      ofItemAtPath: join(root.path, "test-holding/item-1"))
    XCTAssertTrue(try service.restore(durable).restored)
    XCTAssertEqual(try fs.hash("a.bin"), record.recoveryHashes?["a.bin"])
    XCTAssertEqual(try fs.hash("b.bin"), record.recoveryHashes?["b.bin"])
  }
  func testA18_LegacyRecordWithoutHashesCannotClaimRestored() throws {
    var record = try heldRecord()
    record.recoveryHashes = nil
    let encoded = try JSONEncoder().encode(record)
    record = try JSONDecoder().decode(DeletionRecord.self, from: encoded)
    XCTAssertNil(record.recoveryHashes)
    let fs = try root.openVerified()
    try fs.rename("test-holding/item-0", toRoot: fs, to: "Model")
    XCTAssertThrowsError(try service.restore(record)) { error in
      XCTAssertTrue(error.localizedDescription.contains("旧删除记录"))
    }
    XCTAssertTrue(try fs.exists("Model/config.json"))
  }
  func testA18_StageRecoveryRejectsMutationAndPreservesPayload() throws {
    try put("Model/a.bin")
    let package = try Scanner.scan(root).first { $0.spec.paths == ["Model"] }!
    service.afterStage = { _ in throw ShelfError.message("SYNTHETIC stage interruption") }
    let record = service.delete(DeletionRecord(root: root, package: package, permanent: true))
    XCTAssertNotNil(record.recoveryHashes)
    XCTAssertEqual(record.staged?.count, 1)
    let held = try XCTUnwrap(record.staged?["Model/a.bin"])
    let fs = try root.openVerified()
    try fs.write(held, data: Data("changed".utf8), exclusive: false)
    XCTAssertThrowsError(try service.restore(record))
    XCTAssertFalse(try fs.exists("Model/a.bin"))
    XCTAssertEqual(try fs.read(held), Data("changed".utf8))
  }
}
