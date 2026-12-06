import Foundation
import XCTest

@testable import ModelShelfCore
@testable import ModelShelfDesktop

/// While a copy runs, the window says about how long the read-back after it
/// will take: at the speed of the last read-back into the same library.
final class VerifyEstimateTests: XCTestCase {
  var base = "", local: LibraryRoot!, remote: LibraryRoot!
  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/unit/estimate-" + UUID().uuidString
    for p in ["local", "remote", "state", "local/Model"] {
      try FileManager.default.createDirectory(atPath: base + "/" + p, withIntermediateDirectories: true)
    }
    try Data("x".utf8).write(to: URL(fileURLWithPath: base + "/local/Model/weights.bin"))
    local = try LibraryRoot.capture(base + "/local")
    remote = try LibraryRoot.capture(base + "/remote")
  }
  override func tearDownWithError() throws {
    guard base.contains("/.test-data/unit/estimate-") else { return }
    try FileManager.default.removeItem(atPath: base)
  }
  func job(gib: UInt64, state: JobState, store: JournalStore) throws -> TransferJob {
    var package = try XCTUnwrap(Scanner.scan(local).first)
    package.members[0].stamp.size = gib << 30
    var job = TransferJob(source: local, destination: remote, package: package)
    job.state = state
    return job
  }
  func testEstimateUsesTheLastReadBackIntoTheSameLibrary() throws {
    let store = try JournalStore(path: base + "/state")
    var past = try job(gib: 100, state: .completed, store: store)
    past.verifySeconds = 800
    try store.saveJob(past)
    var running = try job(gib: 50, state: .copying, store: store)
    running.rate = 100_000_000
    try store.saveJob(running)
    let model = try Coordinator(store: store)
    XCTAssertEqual(try XCTUnwrap(model.verifyEstimate(for: running)), 400, accuracy: 0.5)
    // Fast moves do not read back, unless the strict check is on.
    model.config.fastMoves = true
    XCTAssertNil(model.verifyEstimate(for: running))
    model.config.strictRecheck = true
    XCTAssertEqual(try XCTUnwrap(model.verifyEstimate(for: running)), 400, accuracy: 0.5)
    // Only while copying.
    running.state = .verifying
    XCTAssertNil(model.verifyEstimate(for: running))
  }
  func testAFastMoveIsNotUsedAsAReadBackSpeed() throws {
    let store = try JournalStore(path: base + "/state")
    var past = try job(gib: 100, state: .completed, store: store)
    past.verifySeconds = 1
    past.readBack = false
    try store.saveJob(past)
    var running = try job(gib: 50, state: .copying, store: store)
    running.rate = 100_000_000
    let model = try Coordinator(store: store)
    // No read-back measured, and a folder on this Mac is not guessed at.
    XCTAssertNil(model.verifyEstimate(for: running))
  }
}
