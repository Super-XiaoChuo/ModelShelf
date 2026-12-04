import Foundation
import XCTest

@testable import ModelShelfCore
@testable import ModelShelfDesktop

// macOS hands out device numbers when it mounts a volume; after the 27.2
// system update the Mac library's disk came back with another number and
// the library showed as "未连接或库身份已变化" although nothing had changed.
// A shifted device number is simulated here by editing the saved one.
final class RenumberedDiskTests: XCTestCase {
  var base = "", store: JournalStore!
  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/unit/renumbered-" + UUID().uuidString
    for p in ["mac/Model", "nas", "state"] {
      try FileManager.default.createDirectory(atPath: join(base, p), withIntermediateDirectories: true)
    }
    try Data("SYNTHETIC weights".utf8).write(to: URL(fileURLWithPath: base + "/mac/Model/weights.bin"))
    store = try JournalStore(path: join(base, "state"))
  }
  override func tearDownWithError() throws {
    guard base.contains("/.test-data/unit/renumbered-") else { return }
    try FileManager.default.removeItem(atPath: base)
  }

  func testTheVolumeUUIDIsRecordedForADiskOnThisMac() throws {
    let root = try LibraryRoot.capture(join(base, "mac"))
    let uuid = try XCTUnwrap(root.volume.uuid)
    XCTAssertNotNil(UUID(uuidString: uuid))
    // The same volume gives the same UUID from any folder on it.
    XCTAssertEqual(try LibraryRoot.capture(join(base, "nas")).volume.uuid, uuid)
  }

  func testARenumberedDiskIsStillTheSameLibrary() throws {
    let live = try LibraryRoot.capture(join(base, "mac"))
    var saved = live
    saved.stamp.device += 4
    // Same volume UUID: still this library.
    XCTAssertNoThrow(try saved.openVerified())
    XCTAssertTrue(saved.canRebind(to: live))
    // Saved before UUIDs were kept: the disk, mount point, type and inode decide.
    saved.volume.uuid = nil
    XCTAssertNoThrow(try saved.openVerified())
    XCTAssertTrue(saved.canRebind(to: live))
    // A different volume UUID is another disk, whatever the rest says.
    saved.volume.uuid = UUID().uuidString
    XCTAssertThrowsError(try saved.openVerified())
    XCTAssertFalse(saved.canRebind(to: live))
    XCTAssertNil(saved.current())
    // The folder itself is still compared.
    saved = live
    saved.stamp.device += 4
    saved.stamp.inode += 1
    XCTAssertThrowsError(try saved.openVerified())
    saved = live
    saved.stamp.device += 4
    saved.volume.mount += "-other"
    XCTAssertThrowsError(try saved.openVerified())
    // A UUID saved but unreadable now: only the old device number proves it.
    saved = live
    var unread = live
    unread.volume.uuid = nil
    XCTAssertTrue(saved.canRebind(to: unread))
    unread.stamp.device += 4
    XCTAssertFalse(saved.canRebind(to: unread))
  }

  func testTheAppShowsTheLibraryAndSavesItsCurrentIdentity() throws {
    var cfg = Configuration()
    let live = try LibraryRoot.capture(join(base, "mac"))
    var saved = live
    saved.stamp.device += 4
    saved.volume.uuid = nil
    cfg.local = saved
    cfg.remote = try LibraryRoot.capture(join(base, "nas"))
    try store.saveConfig(cfg)

    let model = try Coordinator(store: store)
    model.errorHandler = { XCTFail($0) }
    let done = expectation(description: "scanned")
    var fulfilled = false
    model.onChange = {
      if !fulfilled, model.online[0], model.localPackages.count == 1 {
        fulfilled = true
        done.fulfill()
      }
    }
    model.refresh()
    wait(for: [done], timeout: 10)
    model.onChange = nil

    XCTAssertEqual(model.config.local?.id, saved.id)
    XCTAssertEqual(model.config.local?.stamp.device, live.stamp.device)
    XCTAssertEqual(model.config.local?.volume.uuid, live.volume.uuid)
    let reloaded = try XCTUnwrap(store.loadConfig().local)
    XCTAssertEqual(reloaded.id, saved.id)
    XCTAssertEqual(reloaded.stamp.device, live.stamp.device)
    XCTAssertEqual(reloaded.volume.uuid, live.volume.uuid)
  }
}
