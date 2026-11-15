import Darwin
import Foundation
import XCTest

@testable import ModelShelfCore

final class CoreTests: XCTestCase {
  var base = "", local: LibraryRoot!, remote: LibraryRoot!, store: JournalStore!,
    engine: TransferEngine!
  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/unit/" + UUID().uuidString
    for p in ["local", "remote", "state"] {
      try FileManager.default.createDirectory(
        atPath: join(base, p), withIntermediateDirectories: true)
    }
    local = try LibraryRoot.capture(join(base, "local"))
    remote = try LibraryRoot.capture(join(base, "remote"))
    store = try JournalStore(path: join(base, "state"))
    engine = TransferEngine(store: store)
  }
  override func tearDownWithError() throws {  // All fixtures are disposable and confined to this project's test root.
    guard base.contains("/Model_Switch/.test-data/unit/") else { return }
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
  func pkg(_ path: String = "Model") throws -> ModelPackage {
    try Scanner.scan(local).first { $0.spec.paths.contains(path) }!
  }
  func directory() throws -> ModelPackage {
    try put("Model/weights/a.bin", Data(repeating: 1, count: 128 * 1024))
    try put("Model/config.json", Data("{}".utf8))
    try put("Model/tokenizer.json", Data("{}".utf8))
    try local.openVerified().mkdir("Model/empty")
    return try pkg()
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
  func gguf(no: Int? = nil, count: Int? = nil) -> Data {
    var d = Data("GGUF".utf8)
    func num(_ v: UInt64, _ bytes: Int) {
      for n in 0..<bytes { d.append(UInt8((v >> UInt64(n * 8)) & 255)) }
    }
    func str(_ s: String) {
      num(UInt64(s.utf8.count), 8)
      d.append(Data(s.utf8))
    }
    num(3, 4)
    num(0, 8)
    num(no == nil ? 1 : 3, 8)
    str("general.name")
    num(8, 4)
    str("SYNTHETIC - not an inference model")
    if let no = no, let count = count {
      str("split.no")
      num(2, 4)
      num(UInt64(no), 2)
      str("split.count")
      num(2, 4)
      num(UInt64(count), 2)
    }
    while d.count % 32 != 0 { d.append(0) }
    return d
  }
  func shards(_ count: Int = 5) throws {
    for n in 1...count {
      try put(String(format: "Q4-001-%05d-of-%05d.gguf", n, count), gguf(no: n - 1, count: count))
    }
  }
  func testA03_AllKindsAndFiveShards() throws {
    _ = try directory()
    try put("single.gguf", gguf())
    try shards()
    try put("another-Q8.gguf", gguf())
    try put("ordinary.dat")
    try put("MLX/model.safetensors", Data([2, 0, 0, 0, 0, 0, 0, 0, 123, 125]))
    try put("MLX/config.json", Data("{}".utf8))
    try put("MLX/tokenizer.json")
    try put("MLX/README.md")
    try put("MLX/assets/image.bin")
    try put(
      "MLX/model.safetensors.index.json",
      Data("{\"weight_map\":{\"w\":\"model.safetensors\"}}".utf8))
    let list = try Scanner.scan(local)
    XCTAssertEqual(list.count, 6)
    XCTAssertEqual(list.first { $0.name == "Q4-001.gguf" }?.members.count, 5)
    XCTAssertEqual(list.first { $0.name == "MLX" }?.members.count, 6)
    XCTAssertTrue(list.allSatisfy { $0.issues.isEmpty })
  }
  func testA04_MissingShardAndHeaderMismatch() throws {
    try shards()
    try local.openVerified().unlink("Q4-001-00003-of-00005.gguf")
    let p = try Scanner.scan(local)[0]
    XCTAssertTrue(p.issues.contains { $0.contains("3/5") })
    let j = engine.run(job(p))
    XCTAssertEqual(j.state, .failed)
    XCTAssertEqual(try Scanner.scan(local)[0].members.count, 4)
    XCTAssertFalse(try exists(remote, p.name))
    try put("Q4-001-00003-of-00005.gguf", gguf(no: 4, count: 9))
    XCTAssertTrue(try Scanner.scan(local)[0].issues.contains { $0.contains("头") })
  }
  func testA04_MissingIndexDependency() throws {
    try put(
      "MLX/model.safetensors.index.json",
      Data("{\"weight_map\":{\"w\":\"missing.safetensors\"}}".utf8))
    let p = try pkg("MLX")
    XCTAssertTrue(p.issues.contains { $0.contains("missing.safetensors") })
    XCTAssertEqual(engine.run(job(p)).state, .failed)
    XCTAssertTrue(try exists(local, "MLX/model.safetensors.index.json"))
  }
  func testA07_AlwaysCopyBothDirectionsNoDoubleNesting() throws {
    let p = try directory()
    let before = try manifest(local, "Model")
    var observedCopy = false
    engine.hook = { event, j in
      if event == .afterCopy {
        observedCopy = true
        XCTAssertTrue(try self.exists(self.local, "Model/config.json"))
        XCTAssertFalse(try self.exists(self.remote, "Model"))
      }
    }
    let j = engine.run(job(p))
    XCTAssertEqual(j.state, .completed, j.error ?? "")
    XCTAssertTrue(observedCopy)
    XCTAssertFalse(try exists(local, "Model"))
    XCTAssertEqual(before, try manifest(remote, "Model"))
    XCTAssertFalse(try exists(remote, "Model/Model"))
    XCTAssertTrue(try exists(remote, "Model/empty"))
    engine.hook = nil
    let back = engine.run(
      TransferJob(source: remote, destination: local, package: try Scanner.scan(remote)[0]))
    XCTAssertEqual(back.state, .completed, back.error ?? "")
    XCTAssertEqual(before, try manifest(local, "Model"))
  }
  func testA07_ScatteredShardsBecomeOneDirectory() throws {
    try shards()
    let p = try Scanner.scan(local)[0]
    let j = engine.run(job(p))
    XCTAssertEqual(j.state, .completed, j.error ?? "")
    XCTAssertEqual(try Scanner.scan(local).count, 0)
    XCTAssertEqual(try Scanner.scan(remote)[0].members.count, 5)
    XCTAssertFalse(try exists(remote, p.name + "/" + p.name))
  }
  func testA09_SpaceAndInjectedWriteIOAndPermission() throws {
    let p = try directory()
    let before = try manifest(local, "Model")
    engine.reserveBytes = UInt64.max - p.size
    let j = engine.run(job(p))
    XCTAssertEqual(j.state, .failed)
    XCTAssertTrue(j.error?.contains("空间不足") == true)
    XCTAssertEqual(before, try manifest(local, "Model"))
    engine.reserveBytes = 0
    for error in [ENOSPC, EIO, EACCES] {
      engine.hook = { event, _ in if event == .copyChunk { throw ShelfError.posix("故障注入", error) } }
      let r = engine.run(job(p))
      XCTAssertEqual(r.state, .failed)
      XCTAssertEqual(before, try manifest(local, "Model"))
      XCTAssertFalse(try exists(remote, "Model"))
      try engine.cancelTemporary(r)
    }
  }
  func testA10_SameLengthCorruptionDetected() throws {
    let p = try directory()
    let before = try manifest(local, "Model")
    engine.hook = { event, j in
      if event == .beforeVerify {
        let fs = try self.remote.openVerified()
        let m = j.package.members[0]
        try fs.write(
          join(j.payload, m.relative), data: Data(repeating: 7, count: Int(m.stamp.size)),
          exclusive: false)
      }
    }
    let j = engine.run(job(p))
    XCTAssertEqual(j.state, .failed)
    XCTAssertTrue(j.error?.contains("SHA-256") == true)
    XCTAssertFalse(try exists(remote, "Model"))
    XCTAssertEqual(before, try manifest(local, "Model"))
  }
  func testA11_SourceChangedAddedAndReplaced() throws {
    for mode in ["modify", "replace", "add"] {
      let p = try directory()
      engine.hook = { event, _ in
        if event == .afterCopy {
          if mode == "replace" { try self.local.openVerified().unlink("Model/config.json") }
          try self.put(mode == "add" ? "Model/new.txt" : "Model/config.json", Data("changed".utf8))
        }
      }
      let j = engine.run(job(p))
      XCTAssertEqual(j.state, .sourceChanged, j.error ?? "")
      XCTAssertFalse(try exists(remote, "Model"))
      XCTAssertTrue(try exists(local, "Model/weights/a.bin"))
      if mode == "add" { XCTAssertTrue(try exists(local, "Model/new.txt")) }
      engine.hook = nil
      try local.openVerified().removeOwnedTree("Model")  // disposable fixture only
    }
  }
  func testA12_ConflictAndPublicationRace() throws {
    let p = try directory()
    try put("Model/existing", root: remote)
    var j = engine.run(job(p))
    XCTAssertEqual(j.state, .failed)
    XCTAssertTrue(try exists(remote, "Model/existing"))
    XCTAssertTrue(try exists(local, "Model/config.json"))
    try remote.openVerified().removeOwnedTree("Model")
    engine.hook = { event, _ in
      if event == .beforePublish { try self.put("Model/winner", root: self.remote) }
    }
    j = engine.run(job(p))
    XCTAssertEqual(j.state, .failed)
    XCTAssertTrue(try exists(remote, "Model/winner"))
    XCTAssertFalse(try exists(remote, "Model/config.json"))
    XCTAssertTrue(try exists(local, "Model/config.json"))
    engine.hook = nil
    j.targetName = "Renamed"
    j = engine.run(j)
    XCTAssertEqual(j.state, .completed, j.error ?? "")
    XCTAssertTrue(try exists(remote, "Renamed/config.json"))
    XCTAssertTrue(try exists(remote, "Model/winner"))
  }
  func testA13_PauseRestartReusesValidatedFiles() throws {
    let p = try directory()
    let control = TaskControl()
    engine.hook = { event, _ in if event == .afterFile { control.pause() } }
    let j = engine.run(job(p), control: control)
    XCTAssertEqual(j.state, .paused)
    XCTAssertEqual(j.hashes.count, 1)
    let recovered = try JournalStore(path: store.path).jobs()[0]
    engine.hook = nil
    let resumed = engine.run(recovered)
    XCTAssertEqual(resumed.state, .completed, resumed.error ?? "")
    XCTAssertEqual(resumed.reused.count, 1)
  }
  func testA13_ResumeDoesNotTrustDamagedTemporary() throws {
    let p = try directory()
    let control = TaskControl()
    engine.hook = { e, _ in if e == .afterFile { control.pause() } }
    let j = engine.run(job(p), control: control)
    let relative = j.hashes.keys.first!
    try remote.openVerified().write(
      join(j.payload, relative), data: Data("xx".utf8), exclusive: false)
    engine.hook = nil
    let resumed = engine.run(j)
    XCTAssertEqual(resumed.state, .completed, resumed.error ?? "")
    XCTAssertTrue(resumed.reused.isEmpty)
  }
  func testA14_CancelOnlyOwnedTemporary() throws {
    let p = try directory()
    let control = TaskControl()
    let before = try manifest(local, "Model")
    try put(".modelshelf-incoming/unrelated/user.txt", root: remote)
    engine.hook = { e, _ in if e == .copyChunk { control.cancel() } }
    let j = engine.run(job(p), control: control)
    XCTAssertEqual(j.state, .cancelled)
    XCTAssertEqual(before, try manifest(local, "Model"))
    XCTAssertFalse(try exists(remote, j.incoming))
    XCTAssertTrue(try exists(remote, ".modelshelf-incoming/unrelated/user.txt"))
  }
  func testA14_OfflineCancelLeavesPendingRecord() throws {
    let p = try directory()
    let control = TaskControl()
    engine.hook = { e, _ in
      if e == .copyChunk {
        try FileManager.default.moveItem(
          atPath: self.remote.path, toPath: self.remote.path + "-offline")
        control.cancel()
      }
    }
    let j = engine.run(job(p), control: control)
    XCTAssertEqual(j.state, .temporaryCleanupPending)
    XCTAssertTrue(try exists(local, "Model/config.json"))
    try FileManager.default.moveItem(atPath: remote.path + "-offline", toPath: remote.path)
    try engine.cancelTemporary(j)
    XCTAssertFalse(try exists(remote, j.incoming))
  }
  func testA15_FakeMountDirectoryIdentityRejected_SIMULATED() throws {
    let p = try directory()
    engine.hook = { e, _ in
      if e == .copyChunk {
        try FileManager.default.moveItem(
          atPath: self.remote.path, toPath: self.remote.path + "-old")
        try FileManager.default.createDirectory(
          atPath: self.remote.path, withIntermediateDirectories: false)
      }
    }
    let j = engine.run(job(p))
    XCTAssertEqual(j.state, .failed)
    XCTAssertTrue(j.error?.contains("身份已变化") == true)
    XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: remote.path).isEmpty)
    XCTAssertTrue(try exists(local, "Model/config.json"))
  }
  func testA16_AfterPublishCrashGapRecover() throws {
    let p = try directory()
    var durable: TransferJob?
    engine.hook = { e, _ in
      if e == .afterPublishBeforePersist {
        durable = try self.store.jobs()[0]
        throw ShelfError.message("模拟进程终止边界")
      }
    }
    let j = engine.run(job(p))
    XCTAssertEqual(j.state, .cleanupPending)
    XCTAssertTrue(try exists(local, "Model/config.json"))
    XCTAssertTrue(try exists(remote, "Model/config.json"))
    XCTAssertFalse(durable!.published)
    XCTAssertTrue(durable!.publishIntent)
    engine.hook = nil
    let resumed = engine.run(durable!)
    XCTAssertEqual(resumed.state, .completed, resumed.error ?? "")
  }
  func testA16_PublishedJournalWriteFailureRetainsBoth() throws {
    let p = try directory()
    store.beforeSave = { j in if j.published { throw ShelfError.message("注入持久化失败") } }
    let j = engine.run(job(p))
    XCTAssertEqual(j.state, .cleanupPending)
    XCTAssertTrue(try exists(local, "Model/config.json"))
    XCTAssertTrue(try exists(remote, "Model/config.json"))
    store.beforeSave = nil
    XCTAssertEqual(engine.run(try store.jobs()[0]).state, .completed)
  }
  func testA17_PartialCleanupRetryAndDamagedTargetGuard() throws {
    let p = try directory()
    engine.hook = { e, _ in
      if e == .afterCleanupMember { throw ShelfError.posix("注入源清理失败", EACCES) }
    }
    let j = engine.run(job(p))
    XCTAssertEqual(j.state, .cleanupPending)
    XCTAssertEqual(j.cleaned.count, 1)
    XCTAssertTrue(try exists(remote, "Model/weights/a.bin"))
    let original = try remote.openVerified().read("Model/weights/a.bin")
    try put("Model/weights/a.bin", Data(repeating: 9, count: original.count), root: remote)
    engine.hook = nil
    let failed = engine.run(j)
    XCTAssertEqual(failed.state, .cleanupPending)
    XCTAssertTrue(try exists(local, "Model/weights/a.bin"))
    try put("Model/weights/a.bin", original, root: remote)
    let resumed = engine.run(failed)
    XCTAssertEqual(resumed.state, .completed, resumed.error ?? "")
  }
  func testA17_AddedFileAfterPublicationPreserved() throws {
    let p = try directory()
    engine.hook = { e, _ in if e == .afterPublish { try self.put("Model/new-user.txt") } }
    let j = engine.run(job(p))
    XCTAssertEqual(j.state, .cleanupPending)
    XCTAssertEqual(j.cleaned.count, 0)
    XCTAssertTrue(try exists(local, "Model/new-user.txt"))
    XCTAssertTrue(try exists(remote, "Model/config.json"))
  }
  func testA18_PermanentDeleteScopeAndPartialFailure() throws {
    let p = try directory()
    try put("Model/other-side", root: remote)
    let service = DeletionService(store: store)
    service.beforeMember = { i in if i == 1 { throw ShelfError.posix("注入删除失败", EIO) } }
    let result = service.delete(DeletionRecord(root: local, package: p, permanent: true))
    XCTAssertEqual(result.removed.count, 1)
    XCTAssertEqual(result.remaining.count, 2)
    XCTAssertNotNil(result.error)
    XCTAssertTrue(try exists(remote, "Model/other-side"))
    XCTAssertTrue(try exists(local, "Model/weights/a.bin"))
    service.beforeMember = nil
    let current = try pkg()
    let done = service.delete(DeletionRecord(root: local, package: current, permanent: true))
    XCTAssertNil(done.error)
    XCTAssertFalse(try exists(local, "Model"))
    XCTAssertTrue(try exists(remote, "Model/other-side"))
  }
  func testA19_SpecialPathsOverlapSymlinksAndCache() throws {
    try put("中文 空格（括号）/a.bin")
    let p = try pkg("中文 空格（括号）")
    XCTAssertEqual(engine.run(job(p)).state, .completed)
    XCTAssertThrowsError(try LibraryRoot.validatePair(local, local))
    try local.openVerified().mkdir("Nested")
    XCTAssertThrowsError(
      try LibraryRoot.validatePair(local, LibraryRoot.capture(join(local.path, "Nested"))))
    try put("Safe/data")
    try FileManager.default.createSymbolicLink(
      atPath: join(local.path, "Safe/link"), withDestinationPath: remote.path)
    let link = try pkg("Safe")
    XCTAssertTrue(link.issues.contains { $0.contains("符号链接") })
    XCTAssertEqual(engine.run(job(link)).state, .failed)
    try put("Indexed/model.index.json", Data("{\"weight_map\":{\"w\":\"../escape\"}}".utf8))
    XCTAssertTrue(try pkg("Indexed").issues.contains { $0.contains("越界") })
    try local.openVerified().mkdir("Cache/blobs")
    try local.openVerified().mkdir("Cache/snapshots")
    XCTAssertTrue(try pkg("Cache").issues.contains { $0.contains("共享缓存") })
    try put("blobs-is-only-a-name.dat")
    XCTAssertTrue(try pkg("blobs-is-only-a-name.dat").movable)
  }
  func testA19_ExplicitRegistrationDisallowsOverlap() throws {
    _ = try directory()
    let a = PackageSpec(name: "parent", paths: ["Model"], directory: true)
    let b = PackageSpec(name: "child", paths: ["Model/weights"], directory: true)
    XCTAssertThrowsError(try Scanner.scan(local, registrations: [a, b]))
    let only = try Scanner.scan(local, registrations: [b])
    XCTAssertEqual(only.count, 1)
    XCTAssertEqual(only[0].members.count, 1)
  }
  func testA20_MetadataDateSizeAndVolume() throws {
    try put("dated/file.bin", Data(repeating: 3, count: 1024))
    let date = Date(timeIntervalSince1970: 1_600_000_000)
    try FileManager.default.setAttributes(
      [.modificationDate: date], ofItemAtPath: join(local.path, "dated/file.bin"))
    let p = try pkg("dated")
    XCTAssertEqual(p.size, 1024)
    XCTAssertEqual(p.modified.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 0.01)
    XCTAssertGreaterThan(try local.openVerified().volume().available, 0)
    XCTAssertEqual(engine.run(job(p)).state, .completed)
    let moved = try Scanner.scan(remote)[0]
    XCTAssertEqual(moved.modified.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 0.01)
  }
  func testA22_PersistentConfigAndJobActualState() throws {
    var config = Configuration()
    config.local = local
    config.remote = remote
    try store.saveConfig(config)
    let reloaded = try JournalStore(path: store.path)
    XCTAssertEqual(try reloaded.loadConfig().local, local)
    let p = try directory()
    let c = TaskControl()
    c.pause()
    let j = engine.run(job(p), control: c)
    XCTAssertEqual(j.state, .paused)
    XCTAssertEqual(try reloaded.jobs().count, 1)
    try put("Model/new.txt")
    let resumed = engine.run(try reloaded.jobs()[0])
    XCTAssertEqual(resumed.state, .sourceChanged)
    XCTAssertTrue(try exists(local, "Model/new.txt"))
    XCTAssertFalse(try exists(remote, "Model"))
    XCTAssertFalse(
      String(decoding: try SafeRoot(path: store.path).read("config.json"), as: UTF8.self).contains(
        "password"))
  }
}

extension CoreTests {
  func testA04_ManualCannotIgnoreNonstandardMissingShard() throws {
    try put("odd-part1.gguf", gguf(no: 0, count: 5))
    let spec = PackageSpec(
      name: "Manual", paths: ["odd-part1.gguf"], directory: false, confirmed: true)
    let p = try Scanner.inspect(local, spec: spec)
    XCTAssertTrue(p.issues.contains { $0.contains("不能通过人工确认忽略") })
    XCTAssertEqual(engine.run(job(p)).state, .failed)
    XCTAssertTrue(try exists(local, "odd-part1.gguf"))
  }
  func testA04_ProjectorNeedsExplicitMembership() throws {
    try put("mmproj-vision.gguf", gguf())
    XCTAssertFalse(try pkg("mmproj-vision.gguf").movable)
    let spec = PackageSpec(
      name: "explicit", paths: ["mmproj-vision.gguf"], directory: false, confirmed: true)
    XCTAssertTrue(try Scanner.inspect(local, spec: spec).movable)
  }
  func testA17_PublishedTargetDirectoryReplacementBlocked() throws {
    let p = try directory()
    engine.hook = { e, j in
      if e == .afterPublish {
        let fs = try self.remote.openVerified()
        try fs.rename("Model", toRoot: fs, to: "Model-original")
        try FileManager.default.copyItem(
          atPath: join(self.remote.path, "Model-original"), toPath: join(self.remote.path, "Model"))
      }
    }
    let j = engine.run(job(p))
    XCTAssertEqual(j.state, .cleanupPending)
    XCTAssertEqual(j.cleaned.count, 0)
    XCTAssertTrue(j.error?.contains("身份变化") == true)
    XCTAssertTrue(try exists(local, "Model/config.json"))
  }
  func testA19_SourceDirectoryReplacedWithSymlinkBlocked() throws {
    let p = try directory()
    let outside = join(base, "outside")
    try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: false)
    try Data("untouched".utf8).write(to: URL(fileURLWithPath: join(outside, "config.json")))
    engine.hook = { e, _ in
      if e == .afterCopy {
        let fs = try self.local.openVerified()
        try fs.rename("Model", toRoot: fs, to: "Model-original")
        try FileManager.default.createSymbolicLink(
          atPath: join(self.local.path, "Model"), withDestinationPath: outside)
      }
    }
    let j = engine.run(job(p))
    XCTAssertEqual(j.state, .sourceChanged)
    XCTAssertEqual(try String(contentsOfFile: join(outside, "config.json")), "untouched")
    XCTAssertTrue(try exists(local, "Model-original/weights/a.bin"))
    XCTAssertFalse(try exists(remote, "Model"))
  }
  func testA19_LongUnicodeNameMoves() throws {
    let name = String(repeating: "模", count: 60) + " (test)"
    try put(name + "/文件.bin")
    XCTAssertEqual(engine.run(job(try pkg(name))).state, .completed)
    XCTAssertTrue(try exists(remote, name + "/文件.bin"))
  }
  func testA21_AllHashStagesTimedSeparately() throws {
    let j = engine.run(job(try directory()))
    XCTAssertEqual(j.state, .completed)
    XCTAssertGreaterThan(j.copySeconds, 0)
    XCTAssertGreaterThan(j.verifySeconds, 0)
  }
}

extension CoreTests {
  func testA18_PermanentDeletionStageFailureCanRestoreRemaining() throws {
    let p = try directory()
    let service = DeletionService(store: store)
    service.afterStage = { _ in throw ShelfError.posix("注入暂存后失败", EIO) }
    let failed = service.delete(DeletionRecord(root: local, package: p, permanent: true))
    XCTAssertNotNil(failed.error)
    XCTAssertEqual(failed.staged?.count, 1)
    XCTAssertEqual(failed.removed.count, 0)
    let restored = try service.restore(failed)
    XCTAssertTrue(restored.restored)
    XCTAssertEqual(try pkg().members.count, p.members.count)
  }
  func testA18_TrashDirectoryReplacementBlockedBeforeSystemCall() throws {
    let p = try directory()
    let service = DeletionService(store: store)
    service.beforeMember = { _ in
      let fs = try self.local.openVerified()
      try fs.rename("Model", toRoot: fs, to: "OldModel")
      try fs.mkdir("Model")
      try self.put("Model/new.txt")
    }
    let result = service.delete(DeletionRecord(root: local, package: p, permanent: false))
    XCTAssertNotNil(result.error)
    XCTAssertTrue(result.trash.isEmpty)
    XCTAssertTrue(try exists(local, "Model/new.txt"))
    XCTAssertTrue(try exists(local, "OldModel/config.json"))
  }
}

extension CoreTests {
  func testA03_RegistrationDisappearsOnlyWhenAllMembersGone() throws {
    try put("a.txt")
    try put("b.txt")
    let spec = PackageSpec(
      name: "Registered", paths: ["a.txt", "b.txt"], directory: false, confirmed: true)
    let p = try Scanner.scan(local, registrations: [spec])[0]
    XCTAssertEqual(engine.run(job(p)).state, .completed)
    XCTAssertTrue(try Scanner.scan(local, registrations: [spec]).isEmpty)
  }
}

extension CoreTests {
  func testA06_PublishedPendingTaskLocksBothRealPackages() throws {
    let p = try directory()
    engine.hook = { e, _ in
      if e == .afterPublish { throw ShelfError.message("pause after publish") }
    }
    let j = engine.run(job(p))
    let target = try Scanner.scan(remote)[0]
    XCTAssertEqual(j.state, .cleanupPending)
    XCTAssertTrue(j.blocks(p))
    XCTAssertTrue(j.blocks(target))
    try put("Unrelated/file", root: remote)
    XCTAssertFalse(j.blocks(try Scanner.scan(remote).first { $0.name == "Unrelated" }!))
  }
}

extension CoreTests {
  func testA09_ActualFilesystemPermissionFailurePreservesSource() throws {
    let p = try directory()
    let before = try manifest(local, "Model")
    XCTAssertEqual(chmod(remote.path, 0o500), 0)
    defer { _ = chmod(remote.path, 0o700) }
    let result = engine.run(job(p))
    XCTAssertEqual(result.state, .failed)
    XCTAssertEqual(before, try manifest(local, "Model"))
    XCTAssertFalse(try exists(remote, "Model"))
  }
  func testA03_OrdinaryIndexFilenameIsNotGuessedAsWeightIndex() throws {
    try put("Ordinary/search.index.json", Data("{\"search\":1}".utf8))
    XCTAssertTrue(try pkg("Ordinary").movable)
    try put("Broken/model.safetensors.index.json", Data("{}".utf8))
    XCTAssertFalse(try pkg("Broken").movable)
  }
}

extension CoreTests {
  func testA15_RemountRebindPolicy_SIMULATEDMetadata_LiveRootStillRequired() throws {
    var old = local!
    old.path = "/Volumes/Models/Library"
    old.volume.type = "smbfs"
    old.volume.source = "//synthetic-nas/Models"
    old.volume.mount = "/Volumes/Models"
    var selected = old
    selected.path = "/Volumes/Models-1/Library"
    selected.volume.mount = "/Volumes/Models-1"
    selected.stamp.device += 1
    XCTAssertTrue(old.canRebind(to: selected))
    XCTAssertThrowsError(
      try selected.openVerified(), "Metadata alone cannot authorize file operations")
    var wrong = selected
    wrong.volume.source = "//synthetic-other/Models"
    XCTAssertFalse(old.canRebind(to: wrong))
    wrong = selected
    wrong.stamp.inode += 1
    XCTAssertFalse(old.canRebind(to: wrong))
    wrong = selected
    wrong.path += "-different"
    XCTAssertFalse(old.canRebind(to: wrong))
    wrong = selected
    wrong.volume.type = "apfs"
    XCTAssertFalse(old.canRebind(to: wrong))
  }
  func testA03_RepeatedRootEnumerationDoesNotConsumeOtherReaders() throws {
    try put("one.bin")
    try put("two.bin")
    let fs = try local.openVerified()
    XCTAssertEqual(try fs.names(), ["one.bin", "two.bin"])
    XCTAssertEqual(try fs.names(), ["one.bin", "two.bin"])
    XCTAssertEqual(try fs.names(), ["one.bin", "two.bin"])
  }
  func testA04_MainWeightWithUnassignedProjectorCannotSilentlyMoveAlone() throws {
    try put("vision.gguf", gguf())
    try put("mmproj-vision.gguf", gguf())
    let p = try pkg("vision.gguf")
    XCTAssertFalse(p.movable)
    XCTAssertEqual(engine.run(job(p)).state, .failed)
    let spec = PackageSpec(
      name: "Vision", paths: ["vision.gguf", "mmproj-vision.gguf"], directory: false,
      confirmed: true)
    let confirmed = try Scanner.inspect(local, spec: spec)
    XCTAssertTrue(confirmed.movable)
    XCTAssertEqual(confirmed.members.count, 2)
    XCTAssertEqual(engine.run(job(confirmed)).state, .completed)
  }
}
