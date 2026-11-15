import Darwin
import Foundation
import XCTest

@testable import ModelShelfCore

// Volumes without exclusive rename (macOS smbfs) publish through an exclusively
// created package directory. These tests run that path on local APFS by marking
// the synthetic roots as lacking the capability. SIMULATED volume capability;
// real file operations. This does not certify a real SMB mount.
final class ClaimedPublicationTests: XCTestCase {
  var base = "", local: LibraryRoot!, remote: LibraryRoot!, store: JournalStore!,
    engine: TransferEngine!
  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/unit/claimed-" + UUID().uuidString
    for p in ["local", "remote", "state"] {
      try FileManager.default.createDirectory(
        atPath: join(base, p), withIntermediateDirectories: true)
    }
    local = try LibraryRoot.capture(join(base, "local"))
    remote = try LibraryRoot.capture(join(base, "remote"))
    store = try JournalStore(path: join(base, "state"))
    engine = TransferEngine(store: store)
    SafeRoot.noExclusiveRenamePrefixes = [local.path, remote.path]
  }
  override func tearDownWithError() throws {
    SafeRoot.noExclusiveRenamePrefixes = []
    guard base.contains("/.test-data/unit/claimed-") else { return }
    try FileManager.default.removeItem(atPath: base)
  }
  func put(_ path: String, _ data: Data = Data("synthetic fixture".utf8), root: LibraryRoot? = nil)
    throws
  {
    let fs = try (root ?? local).openVerified()
    let parent = parentPath(path)
    if !parent.isEmpty { try fs.mkdir(parent) }
    try fs.write(path, data: data, exclusive: false)
  }
  func directory() throws -> ModelPackage {
    try put("Model/weights/a.bin", Data(repeating: 1, count: 128 * 1024))
    try put("Model/weights/b.bin", Data(repeating: 2, count: 64 * 1024))
    try put("Model/config.json", Data("{}".utf8))
    try local.openVerified().mkdir("Model/empty")
    return try Scanner.scan(local).first { $0.spec.paths.contains("Model") }!
  }
  func job(_ p: ModelPackage) -> TransferJob {
    TransferJob(source: local, destination: remote, package: p)
  }
  func exists(_ root: LibraryRoot, _ p: String) throws -> Bool { try root.openVerified().exists(p) }
  func manifest(_ root: LibraryRoot, _ p: String) throws -> [String: String] {
    let fs = try root.openVerified()
    var r = [String: String]()
    func walk(_ path: String) throws {
      let s = try fs.stamp(path)
      if s.directory {
        for n in try fs.names(path) { try walk(join(path, n)) }
      } else {
        r[path] = try fs.hash(path)
      }
    }
    try walk(p)
    return r
  }

  func testA08_StrategyIsClaimedDirectoryWithoutExclusiveRename() throws {
    XCTAssertEqual(try remote.openVerified().publishStrategy("目标"), .claimedDirectory)
    SafeRoot.noExclusiveRenamePrefixes = []
    XCTAssertEqual(try remote.openVerified().publishStrategy("目标"), .exclusiveRename)
  }

  func testA08_ClaimedPublishMovesWholePackageAndCleansSource() throws {
    let p = try directory()
    let before = try manifest(local, "Model")
    let result = engine.run(job(p))
    XCTAssertEqual(result.state, .completed, result.error ?? "")
    XCTAssertNotNil(result.claimStamp)
    XCTAssertEqual(before, try manifest(remote, "Model"))
    XCTAssertTrue(try exists(remote, "Model/empty"))
    XCTAssertFalse(try exists(remote, "Model/Model"))
    XCTAssertFalse(try exists(local, "Model"))
    XCTAssertFalse(try exists(remote, result.incoming))
    XCTAssertFalse(try exists(local, result.quarantine))
  }

  func testA12_ExistingTargetIsNeverMergedOrOverwritten() throws {
    let p = try directory()
    try put("Model/theirs.bin", Data("other package".utf8), root: remote)
    let source = try manifest(local, "Model")
    let theirs = try manifest(remote, "Model")
    let result = engine.run(job(p))
    XCTAssertEqual(result.state, .failed)
    XCTAssertTrue(result.error?.contains("同名冲突") == true)
    XCTAssertEqual(source, try manifest(local, "Model"))
    XCTAssertEqual(theirs, try manifest(remote, "Model"))
  }

  func testA12_LateCompetitorAtPublishKeepsBothSides() throws {
    let p = try directory()
    let source = try manifest(local, "Model")
    engine.hook = { event, _ in
      if event == .beforePublish {
        try self.put("Model/late.bin", Data("late competitor".utf8), root: self.remote)
      }
    }
    let result = engine.run(job(p))
    XCTAssertEqual(result.state, .failed)
    XCTAssertFalse(result.published)
    XCTAssertFalse(result.publishIntent)
    XCTAssertNil(result.claimStamp)
    XCTAssertEqual(source, try manifest(local, "Model"))
    XCTAssertEqual(try manifest(remote, "Model").keys.sorted(), ["Model/late.bin"])
    // Renaming the outer package keeps the verified payload and completes.
    engine.hook = nil
    var renamed = result
    renamed.targetName = "Model-2"
    renamed.state = .queued
    let done = engine.run(renamed)
    XCTAssertEqual(done.state, .completed, done.error ?? "")
    XCTAssertEqual(
      Set(source.keys.map { $0.replacingOccurrences(of: "Model/", with: "Model-2/") }),
      Set(try manifest(remote, "Model-2").keys))
    XCTAssertEqual(try manifest(remote, "Model").keys.sorted(), ["Model/late.bin"])
  }

  func testA16_InterruptedClaimedPublishResumesFromJournal() throws {
    let p = try directory()
    let before = try manifest(local, "Model")
    var moved = 0
    engine.hook = { event, _ in
      if event == .afterClaimedMember {
        moved += 1
        if moved == 1 { throw ShelfError.message("SIMULATED process exit during claimed publish") }
      }
    }
    _ = engine.run(job(p))
    // Use only what was durable when the process "exited".
    var durable = try store.jobs()[0]
    durable.published = false
    XCTAssertNotNil(durable.claimStamp)
    XCTAssertEqual(before, try manifest(local, "Model"), "source untouched before publication completes")
    engine.hook = nil
    // The in-run reconciliation may already have completed the moves; a fresh
    // engine must reach the same verified result from the durable record.
    let result = TransferEngine(store: store).run(durable)
    XCTAssertEqual(result.state, .completed, result.error ?? "")
    XCTAssertEqual(before, try manifest(remote, "Model"))
    XCTAssertFalse(try exists(local, "Model"))
  }

  func testA16_PartialClaimedPublishOnDiskIsCompletedNotRestarted() throws {
    let p = try directory()
    let before = try manifest(local, "Model")
    var snapshot: TransferJob?
    engine.hook = { event, job in
      if event == .afterClaimBeforePersist { snapshot = job }
      if event == .beforeCleanup { throw ShelfError.message("SIMULATED stop before cleanup") }
    }
    let published = engine.run(job(p))
    XCTAssertEqual(published.state, .cleanupPending)
    // Rebuild the on-disk state of a crash after exactly one member moved.
    let fs = try remote.openVerified()
    var partial = try XCTUnwrap(snapshot)
    partial.published = false
    partial.hashes = published.hashes
    let members = p.members.map(\.relative)
    for rel in members.dropFirst() {
      if !parentPath(join(partial.payload, rel)).isEmpty {
        try fs.mkdir(parentPath(join(partial.payload, rel)))
      }
      try fs.renameOwned(join("Model", rel), toRoot: fs, to: join(partial.payload, rel))
    }
    try store.saveJob(partial)
    engine.hook = nil
    var reconciled = partial
    try engine.reconcilePublication(&reconciled)
    XCTAssertTrue(reconciled.published)
    XCTAssertEqual(reconciled.state, .cleanupPending)
    XCTAssertEqual(before, try manifest(remote, "Model"))
    XCTAssertEqual(before, try manifest(local, "Model"), "reconciliation never cleans the source")
    XCTAssertThrowsError(try engine.cancelTemporary(reconciled))
    XCTAssertEqual(engine.run(reconciled).state, .completed)
  }

  func testA16_UnrecordedEmptyClaimIsReportedNotAdopted() throws {
    let p = try directory()
    let before = try manifest(local, "Model")
    // Durable state of a process that exited after the exclusive mkdir but
    // before the claim identity reached the journal: intent without a claim,
    // intact payload, and an empty directory at the final name.
    var captured: TransferJob?
    engine.hook = { event, _ in
      if event == .beforePublish {
        captured = try self.store.jobs()[0]
        throw ShelfError.message("SIMULATED process exit")
      }
    }
    _ = engine.run(job(p))
    let durable = try XCTUnwrap(captured)
    try store.saveJob(durable)
    try remote.openVerified().mkdirExclusive("Model")
    XCTAssertNil(durable.claimStamp)
    XCTAssertTrue(durable.publishIntent)
    engine.hook = nil
    let result = TransferEngine(store: store).run(durable)
    XCTAssertEqual(result.state, .failed)
    XCTAssertTrue(result.error?.contains("空目录") == true, result.error ?? "")
    XCTAssertEqual(before, try manifest(local, "Model"))
    XCTAssertTrue(try remote.openVerified().names("Model").isEmpty)
    // After the user removes the empty placeholder the same task completes.
    try remote.openVerified().unlink("Model", directory: true)
    let done = TransferEngine(store: store).run(result)
    XCTAssertEqual(done.state, .completed, done.error ?? "")
    XCTAssertEqual(before, try manifest(remote, "Model"))
  }

  func testA16_ForeignMemberInsideClaimStopsPublication() throws {
    let p = try directory()
    let before = try manifest(local, "Model")
    engine.hook = { event, _ in
      if event == .afterClaimBeforePersist {
        try self.put("Model/intruder.bin", Data("not ours".utf8), root: self.remote)
      }
    }
    let result = engine.run(job(p))
    XCTAssertFalse(result.published)
    XCTAssertNotEqual(result.state, .completed)
    XCTAssertEqual(before, try manifest(local, "Model"))
    XCTAssertTrue(try exists(remote, "Model/intruder.bin"))
  }

  func testA18_PermanentDeleteWithoutExclusiveRename() throws {
    let p = try directory()
    try put("Model/other-side", root: remote)
    let service = DeletionService(store: store)
    service.beforeMember = { i in if i == 1 { throw ShelfError.posix("注入删除失败", EIO) } }
    let partial = service.delete(DeletionRecord(root: local, package: p, permanent: true))
    XCTAssertEqual(partial.removed.count, 1)
    XCTAssertEqual(partial.remaining.count, p.members.count - 1)
    XCTAssertNotNil(partial.error)
    service.beforeMember = nil
    let current = try Scanner.scan(local).first { $0.spec.paths.contains("Model") }!
    let done = service.delete(DeletionRecord(root: local, package: current, permanent: true))
    XCTAssertNil(done.error)
    XCTAssertFalse(try exists(local, "Model"))
    XCTAssertTrue(try exists(remote, "Model/other-side"))
  }

  func testA18_StagedMemberRestoreNeverOverwrites() throws {
    let p = try directory()
    let service = DeletionService(store: store)
    service.afterStage = { _ in throw ShelfError.posix("注入暂存后失败", EIO) }
    let failed = service.delete(DeletionRecord(root: local, package: p, permanent: true))
    XCTAssertEqual(failed.staged?.count, 1)
    let restored = try service.restore(failed)
    XCTAssertTrue(restored.restored)
    XCTAssertEqual(
      try Scanner.scan(local).first { $0.spec.paths.contains("Model") }!.members.count,
      p.members.count)
  }

  func testOwnedAndClaimingRenamesRejectExistingNames() throws {
    try put("a.bin", Data("a".utf8))
    try put("b.bin", Data("b".utf8))
    let fs = try local.openVerified()
    XCTAssertThrowsError(try fs.renameOwned("a.bin", toRoot: fs, to: "b.bin"))
    XCTAssertThrowsError(try fs.renameClaimingFile("a.bin", toRoot: fs, to: "b.bin"))
    XCTAssertEqual(try fs.read("b.bin"), Data("b".utf8))
    try fs.renameClaimingFile("a.bin", toRoot: fs, to: "c.bin")
    XCTAssertEqual(try fs.read("c.bin"), Data("a".utf8))
    XCTAssertFalse(try fs.exists("a.bin"))
    try fs.mkdirExclusive("dir")
    XCTAssertThrowsError(try fs.mkdirExclusive("dir"))
  }
}
