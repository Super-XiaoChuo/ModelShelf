import Foundation
import XCTest

@testable import ModelShelfCore
@testable import ModelShelfDesktop

// Several saved NAS-side locations (for example an SSD and an HDD directory).
// Local APFS directories stand in for the two locations; this exercises the
// desktop entry points, not a real SMB mount.
final class RemoteLocationTests: XCTestCase {
  var base = "", store: JournalStore!, model: Coordinator!
  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/unit/locations-" + UUID().uuidString
    for p in ["mac/Model", "ssd", "hdd/Old", "state"] {
      try FileManager.default.createDirectory(atPath: join(base, p), withIntermediateDirectories: true)
    }
    try Data("SYNTHETIC weights".utf8).write(to: URL(fileURLWithPath: base + "/mac/Model/weights.bin"))
    try Data("SYNTHETIC old".utf8).write(to: URL(fileURLWithPath: base + "/hdd/Old/old.bin"))
    store = try JournalStore(path: join(base, "state"))
    model = try Coordinator(store: store)
    model.errorHandler = { XCTFail($0) }
  }
  override func tearDownWithError() throws {
    guard base.contains("/.test-data/unit/locations-") else { return }
    try FileManager.default.removeItem(atPath: base)
  }
  /// Wait until the coordinator is idle and `condition` holds.
  func settle(_ what: String, _ condition: @escaping () -> Bool) {
    let done = expectation(description: what)
    var fulfilled = false
    func check() {
      if !fulfilled, !model.operationBusy, model.activeID == nil, condition() {
        fulfilled = true
        done.fulfill()
      }
    }
    model.onChange = check
    check()
    wait(for: [done], timeout: 10)
    model.onChange = nil
  }

  func testChoosingASecondNASLocationKeepsBothAndSwitches() throws {
    model.configure(0, path: join(base, "mac"))
    settle("mac configured") { self.model.config.local != nil && self.model.online[0] }
    model.configure(1, path: join(base, "hdd"))
    settle("hdd configured") { self.model.online[1] && self.model.remotePackages.count == 1 }
    let hdd = try XCTUnwrap(model.root(1))
    model.configure(1, path: join(base, "ssd"))
    settle("ssd configured") {
      self.model.root(1)?.path.hasSuffix("/ssd") == true && self.model.online[1]
        && self.model.remotePackages.isEmpty
    }
    let ssd = try XCTUnwrap(model.root(1))
    XCTAssertEqual(Set(model.remoteLocations.map(\.id)), [hdd.id, ssd.id])

    // A move goes to the location currently shown: the SSD directory.
    model.enqueue(try XCTUnwrap(model.localPackages.first), from: 0)
    settle("moved to ssd") { self.model.jobs.first?.state == .completed }
    XCTAssertTrue(FileManager.default.fileExists(atPath: base + "/ssd/Model/weights.bin"))
    XCTAssertFalse(FileManager.default.fileExists(atPath: base + "/hdd/Model"))
    XCTAssertFalse(FileManager.default.fileExists(atPath: base + "/mac/Model"))

    // Switching back shows the other location's real contents.
    model.selectRemote(id: hdd.id)
    settle("switched to hdd") {
      self.model.root(1)?.id == hdd.id && self.model.online[1]
        && self.model.remotePackages.map(\.name) == ["Old"]
    }
    // The saved list and the selection survive a restart.
    let reopened = try Coordinator(store: store)
    XCTAssertEqual(reopened.root(1)?.id, hdd.id)
    XCTAssertEqual(Set(reopened.remoteLocations.map(\.id)), [hdd.id, ssd.id])

    // Re-adding a known directory does not create a duplicate.
    model.configure(1, path: join(base, "ssd"))
    settle("ssd reselected") { self.model.root(1)?.id == ssd.id && self.model.online[1] }
    XCTAssertEqual(model.remoteLocations.count, 2)

    // Removing a saved location forgets the setting only.
    model.removeRemote(id: hdd.id)
    XCTAssertEqual(model.remoteLocations.map(\.id), [ssd.id])
    XCTAssertTrue(FileManager.default.fileExists(atPath: base + "/hdd/Old/old.bin"))
  }

  func testShownLocationAndLocationsWithPendingTasksCannotBeRemoved() throws {
    model.configure(0, path: join(base, "mac"))
    settle("mac configured") { self.model.online[0] }
    model.configure(1, path: join(base, "hdd"))
    settle("hdd configured") { self.model.online[1] }
    let hdd = try XCTUnwrap(model.root(1))
    var errors = [String]()
    model.errorHandler = { errors.append($0) }
    model.removeRemote(id: hdd.id)
    XCTAssertEqual(errors.count, 1)
    XCTAssertEqual(model.remoteLocations.map(\.id), [hdd.id])

    // A paused task bound to the HDD location keeps that location in the list.
    var job = TransferJob(
      source: try XCTUnwrap(model.root(0)), destination: hdd,
      package: try XCTUnwrap(model.localPackages.first))
    job.state = .paused
    try store.saveJob(job)
    model.jobs.append(job)
    model.configure(1, path: join(base, "ssd"))
    model.errorHandler = { errors.append($0) }
    settle("ssd configured") { self.model.root(1)?.path.hasSuffix("/ssd") == true && self.model.online[1] }
    model.removeRemote(id: hdd.id)
    XCTAssertEqual(errors.count, 2)
    XCTAssertEqual(model.remoteLocations.count, 2)
  }

  func testLocationOverlappingMacLibraryIsRejected() throws {
    model.configure(0, path: join(base, "mac"))
    settle("mac configured") { self.model.online[0] }
    var errors = [String]()
    model.errorHandler = { errors.append($0) }
    model.configure(1, path: join(base, "mac/Model"))
    settle("rejected") { !errors.isEmpty }
    XCTAssertNil(model.root(1))
    XCTAssertTrue(model.remoteLocations.isEmpty)
  }
}
