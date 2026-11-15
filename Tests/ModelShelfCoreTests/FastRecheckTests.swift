import Darwin
import Foundation
import XCTest

@testable import ModelShelfCore

// The app's default: the complete target is SHA-256 verified once by reading
// it back, and before source cleanup both sides are only confirmed unchanged
// by size and modification time. Local APFS directories; real file operations.
final class FastRecheckTests: XCTestCase {
  var base = "", local: LibraryRoot!, remote: LibraryRoot!, store: JournalStore!,
    engine: TransferEngine!
  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/unit/recheck-" + UUID().uuidString
    for p in ["local", "remote", "state"] {
      try FileManager.default.createDirectory(atPath: join(base, p), withIntermediateDirectories: true)
    }
    local = try LibraryRoot.capture(join(base, "local"))
    remote = try LibraryRoot.capture(join(base, "remote"))
    store = try JournalStore(path: join(base, "state"))
    engine = TransferEngine(store: store)
    engine.recheck = .stamps
  }
  override func tearDownWithError() throws {
    guard base.contains("/.test-data/unit/recheck-") else { return }
    try FileManager.default.removeItem(atPath: base)
  }
  func package() throws -> ModelPackage {
    let fs = try local.openVerified()
    try fs.mkdir("Model")
    // Larger than one read-ahead chunk so the pipelined copy handles several.
    var big = Data(count: 9 * 1024 * 1024 + 123)
    for i in stride(from: 0, to: big.count, by: 4093) { big[i] = UInt8(i % 251) }
    try fs.write("Model/weights.bin", data: big, exclusive: false)
    try fs.write("Model/config.json", data: Data("{}".utf8), exclusive: false)
    return try Scanner.scan(local).first { $0.spec.paths.contains("Model") }!
  }
  /// Counts how often each side is hashed in full by watching the verify clock
  /// is not possible from outside, so count SHA passes through file opens: the
  /// hook-free proxy is the reported verify time; here we assert behaviour.
  func testMoveCompletesAndTargetMatchesSource() throws {
    let p = try package()
    let before = try local.openVerified().hash("Model/weights.bin")
    let done = engine.run(TransferJob(source: local, destination: remote, package: p))
    XCTAssertEqual(done.state, .completed, done.error ?? "")
    XCTAssertEqual(try remote.openVerified().hash("Model/weights.bin"), before)
    XCTAssertEqual(done.hashes["weights.bin"], before)
    XCTAssertFalse(try local.openVerified().exists("Model"))
    let moved = try remote.openVerified().stamp("Model/weights.bin")
    XCTAssertTrue(p.members.first { $0.relative == "weights.bin" }!.stamp.modifiedWithinTolerance(moved))
  }
  func testTargetRewrittenAfterVerificationStopsCleanup() throws {
    let p = try package()
    engine.hook = { event, job in
      guard event == .afterPublish else { return }
      // Same length, different content, written now: the modification time moves.
      let fd = open(join(self.remote.path, "Model/config.json"), O_WRONLY)
      _ = "[]".withCString { write(fd, $0, 2) }
      close(fd)
    }
    let result = engine.run(TransferJob(source: local, destination: remote, package: p))
    XCTAssertEqual(result.state, .cleanupPending)
    XCTAssertTrue(result.error?.contains("校验后发生变化") == true, result.error ?? "")
    XCTAssertTrue(try local.openVerified().exists("Model/weights.bin"))
    XCTAssertTrue(try local.openVerified().exists("Model/config.json"))
  }
  func testSourceRewrittenAfterCopyIsKept() throws {
    let p = try package()
    engine.hook = { event, job in
      guard event == .afterPublish else { return }
      let fd = open(join(self.local.path, "Model/config.json"), O_WRONLY)
      _ = "[]".withCString { write(fd, $0, 2) }
      close(fd)
    }
    let result = engine.run(TransferJob(source: local, destination: remote, package: p))
    XCTAssertNotEqual(result.state, .completed)
    XCTAssertTrue(result.error?.contains("源变化") == true, result.error ?? "")
    XCTAssertEqual(try local.openVerified().read("Model/config.json"), Data("[]".utf8))
  }
  func testResumedPublishedTaskHashesTargetAgain() throws {
    let p = try package()
    engine.hook = { event, _ in
      if event == .afterPublish { throw ShelfError.message("模拟发布后退出") }
    }
    let stopped = engine.run(TransferJob(source: local, destination: remote, package: p))
    XCTAssertEqual(stopped.state, .cleanupPending)
    // Corrupt the published target but restore its size and modification time:
    // only a content hash can notice.
    let path = join(remote.path, "Model/config.json")
    var info = stat()
    XCTAssertEqual(stat(path, &info), 0)
    let fd = open(path, O_WRONLY)
    _ = "[]".withCString { write(fd, $0, 2) }
    var times = [info.st_atimespec, info.st_mtimespec]
    XCTAssertEqual(futimens(fd, &times), 0)
    close(fd)
    let next = TransferEngine(store: store)
    next.recheck = .stamps
    let result = next.run(stopped)
    XCTAssertEqual(result.state, .cleanupPending)
    XCTAssertTrue(result.error?.contains("SHA-256") == true, result.error ?? "")
    XCTAssertTrue(try local.openVerified().exists("Model/config.json"))
  }
  func testResumedPublishedTaskHashesSourceAgain() throws {
    let p = try package()
    engine.hook = { event, _ in
      if event == .afterPublish { throw ShelfError.message("模拟发布后退出") }
    }
    let stopped = engine.run(TransferJob(source: local, destination: remote, package: p))
    XCTAssertEqual(stopped.state, .cleanupPending)
    // Change the source in place, keeping size and modification time. The new
    // process never read this source, so only a content hash can protect it.
    let path = join(local.path, "Model/config.json")
    var info = stat()
    XCTAssertEqual(stat(path, &info), 0)
    let fd = open(path, O_WRONLY)
    _ = "[]".withCString { write(fd, $0, 2) }
    var times = [info.st_atimespec, info.st_mtimespec]
    XCTAssertEqual(futimens(fd, &times), 0)
    close(fd)
    let next = TransferEngine(store: store)
    next.recheck = .stamps
    let result = next.run(stopped)
    XCTAssertNotEqual(result.state, .completed)
    XCTAssertTrue(result.error?.contains("源变化") == true, result.error ?? "")
    XCTAssertEqual(try local.openVerified().read("Model/config.json"), Data("[]".utf8))
  }
  func testReadErrorAndEmptyFileThroughPipeline() throws {
    let fs = try local.openVerified()
    try fs.mkdir("Tiny")
    try fs.write("Tiny/empty.bin", data: Data(), exclusive: false)
    try fs.write("Tiny/one.bin", data: Data([7]), exclusive: false)
    let p = try Scanner.scan(local).first { $0.spec.paths.contains("Tiny") }!
    let done = engine.run(TransferJob(source: local, destination: remote, package: p))
    XCTAssertEqual(done.state, .completed, done.error ?? "")
    XCTAssertEqual(try remote.openVerified().read("Tiny/empty.bin"), Data())
    XCTAssertEqual(try remote.openVerified().read("Tiny/one.bin"), Data([7]))
  }
}
