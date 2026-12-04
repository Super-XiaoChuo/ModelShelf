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
    // A UUID that was saved must be read again.
    saved = live
    var unread = live
    unread.volume.uuid = nil
    XCTAssertFalse(saved.canRebind(to: unread))
  }

  /// An external disk attached in another order gets another device node
  /// (/dev/diskNsM) as well as another device number.
  func testAnExternalDiskWithAnotherDeviceNodeIsStillTheSameLibrary() throws {
    let live = try LibraryRoot.capture(join(base, "mac"))
    var saved = live
    saved.stamp.device += 4
    saved.volume.source = "/dev/disk99s9"
    XCTAssertNoThrow(try saved.openVerified())
    XCTAssertTrue(saved.canRebind(to: live))
    // Only a device node may stand for another: any other source is refused.
    var other = saved
    other.volume.source = "//synthetic.invalid/share"
    XCTAssertThrowsError(try other.openVerified())
    // Without a UUID the device node is all there is to tell disks apart.
    saved.volume.uuid = nil
    XCTAssertThrowsError(try saved.openVerified())
  }

  func testStampsAreEqualWhateverTheirDeviceNumber() throws {
    let a = try LibraryRoot.capture(join(base, "mac")).stamp
    var b = a
    b.device += 4
    XCTAssertEqual(a, b)
    XCTAssertTrue(a.sameFile(b))
    b.inode += 1
    XCTAssertNotEqual(a, b)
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

  // MARK: Saved tasks and deletion records

  /// The value as it would be read back after a restart that renumbered the
  /// disk: every saved device number moved; `legacy` also drops the volume
  /// UUIDs, as in tasks saved before 0.10.1.
  func renumbered<T: Codable>(_ value: T, legacy: Bool = false) throws -> T {
    func shift(_ any: Any) -> Any {
      if var dict = any as? [String: Any] {
        for (key, inner) in dict {
          if key == "device", let n = inner as? NSNumber {
            dict[key] = NSNumber(value: n.uint64Value + 4)
          } else if key == "uuid", legacy, dict["mount"] != nil {
            dict[key] = nil
          } else {
            dict[key] = shift(inner)
          }
        }
        return dict
      }
      if let array = any as? [Any] { return array.map(shift) }
      return any
    }
    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    let data = try JSONSerialization.data(withJSONObject: shift(json))
    let back = try JSONDecoder().decode(T.self, from: data)
    XCTAssertNotEqual(try JSONEncoder().encode(back), try JSONEncoder().encode(value))
    return back
  }

  func fixture() throws -> (LibraryRoot, LibraryRoot, ModelPackage, [String: String]) {
    let mac = try LibraryRoot.capture(join(base, "mac"))
    let nas = try LibraryRoot.capture(join(base, "nas"))
    let fs = try mac.openVerified()
    try fs.mkdir("Model/empty")
    var weights = Data(count: 9 * 1024 * 1024 + 77)
    for i in stride(from: 0, to: weights.count, by: 4093) { weights[i] = UInt8(i % 251) }
    try fs.write("Model/weights.bin", data: weights, exclusive: false)
    try fs.write("Model/config.json", data: Data("{}".utf8), exclusive: false)
    let package = try XCTUnwrap(Scanner.scan(mac).first { $0.name == "Model" })
    XCTAssertTrue(package.issues.isEmpty)
    let hashes = try Dictionary(uniqueKeysWithValues: package.members.map { ($0.relative, try fs.hash($0.source)) })
    return (mac, nas, package, hashes)
  }

  /// A move stopped at each stage, as if the Mac restarted there, is resumed
  /// after every saved device number changed, and finishes normally.
  func testAMoveInterruptedByARestartFinishesAfterTheDiskIsRenumbered() throws {
    let stops: [(TransferEvent, String)] = [
      (.afterFile, "copying"), (.beforePublish, "verified"), (.afterPublish, "published"),
      (.afterCleanupMember, "cleaning"),
    ]
    for mode in [TransferEngine.Recheck.full, .stamps] {
      for (index, (stop, label)) in stops.enumerated() {
        let legacy = index % 2 == 1
        let what = "\(label) \(mode) legacy=\(legacy)"
        try? FileManager.default.removeItem(atPath: join(base, "mac/Model"))
        try? FileManager.default.removeItem(atPath: join(base, "nas/Model"))
        let (mac, nas, package, hashes) = try fixture()
        let first = TransferEngine(store: store)
        first.recheck = mode
        var stopped = false
        first.hook = { event, _ in
          if event == stop, !stopped {
            stopped = true
            throw ShelfError.posix("SIMULATED restart", ENOTCONN)
          }
        }
        let interrupted = first.run(TransferJob(source: mac, destination: nas, package: package))
        XCTAssertTrue(stopped, what)
        XCTAssertNotEqual(interrupted.state, .completed, what)

        let next = TransferEngine(store: store)
        next.recheck = mode
        let done = next.run(try renumbered(interrupted, legacy: legacy))
        XCTAssertEqual(done.state, .completed, "\(what): \(done.error ?? "")")
        let nasFS = try nas.openVerified()
        for (relative, hash) in hashes {
          XCTAssertEqual(try nasFS.hash("Model/" + relative), hash, what)
        }
        XCTAssertTrue(try nasFS.stamp("Model/empty").directory, what)
        XCTAssertFalse(try mac.openVerified().exists("Model"), what)
      }
    }
  }

  /// A deleted model whose record was saved before the disk was renumbered
  /// can still be put back.
  func testADeletionRecordSurvivesARenumberedDisk() throws {
    let (mac, _, package, hashes) = try fixture()
    let fs = try mac.openVerified()
    let service = DeletionService(store: store)
    var record = DeletionRecord(root: mac, package: package, permanent: false)
    record.recoveryHashes = try Dictionary(uniqueKeysWithValues: package.members.map {
      ($0.source, try fs.hash($0.source))
    })
    try fs.mkdir("test-holding")
    try fs.rename("Model", toRoot: fs, to: "test-holding/item-0")
    record.trash["Model"] = join(mac.path, "test-holding/item-0")
    record.removed.append("Model")
    record.remaining = []
    let saved = try renumbered(record)
    try service.save(saved)
    let restored = try service.restore(saved)
    XCTAssertTrue(restored.restored)
    for (relative, hash) in hashes { XCTAssertEqual(try fs.hash("Model/" + relative), hash) }
  }

  /// A model a program has open is found even when the package was read
  /// with another device number (a cache from before a restart, or a share
  /// remounted since the scan).
  func testAModelInUseIsFoundWhateverDeviceNumberWasSaved() throws {
    var cfg = Configuration()
    cfg.local = try LibraryRoot.capture(join(base, "mac"))
    cfg.remote = try LibraryRoot.capture(join(base, "nas"))
    try store.saveConfig(cfg)
    let model = try Coordinator(store: store)
    model.errorHandler = { XCTFail($0) }
    let scanned = expectation(description: "scanned")
    var done = false
    model.onChange = {
      if !done, model.online[0], model.localPackages.count == 1 { done = true; scanned.fulfill() }
    }
    model.refresh()
    wait(for: [scanned], timeout: 10)
    model.onChange = nil
    let package = try renumbered(try XCTUnwrap(model.localPackages.first))
    XCTAssertEqual(model.usersNow(of: package), [])

    let tail = Process()
    tail.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
    tail.arguments = ["-f", join(base, "mac/Model/weights.bin")]
    tail.standardOutput = FileHandle.nullDevice
    try tail.run()
    defer { tail.terminate() }
    var users = [String]()
    for _ in 0..<40 where users.isEmpty {
      usleep(50_000)
      users = model.usersNow(of: package)
    }
    XCTAssertEqual(users, ["tail"])
    // The background check that the shelf shows (one may already be running).
    let deadline = Date().addingTimeInterval(10)
    while model.users(of: package) != ["tail"], Date() < deadline {
      model.refreshUsage()
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    XCTAssertEqual(model.users(of: package), ["tail"])
  }

  // MARK: Another disk mounted inside a library

  @discardableResult
  func hdiutil(_ args: [String]) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return -1 }
    p.waitUntilExit()
    return p.terminationStatus
  }
  /// Attaches a new small disk image at `mountPoint` (created if missing).
  func mountImage(at mountPoint: String) throws {
    try FileManager.default.createDirectory(atPath: mountPoint, withIntermediateDirectories: true)
    let image = join(base, "inner-\(UUID().uuidString).dmg")
    guard hdiutil(["create", "-size", "4m", "-fs", "HFS+", "-volname", "SyntheticInner", image]) == 0,
      hdiutil(["attach", "-nobrowse", "-mountpoint", mountPoint, image]) == 0
    else { throw XCTSkip("hdiutil cannot create or attach a disk image here") }
    addTeardownBlock { self.hdiutil(["detach", "-force", mountPoint]) }
  }

  /// The only recursive delete (a task's own staging folder) stops at a disk
  /// mounted inside it and keeps everything.
  func testTheTaskFolderDeleteDoesNotGoIntoAMountedDisk() throws {
    let mountPoint = join(base, "nas/.modelshelf-incoming/task/payload/inner")
    try mountImage(at: mountPoint)
    try Data("SYNTHETIC".utf8).write(to: URL(fileURLWithPath: mountPoint + "/keep.bin"))
    let fs = try SafeRoot(path: join(base, "nas"))
    XCTAssertThrowsError(try fs.removeOwnedTree(".modelshelf-incoming/task")) {
      XCTAssertTrue("\($0)".contains("挂载"), "\($0)")
    }
    XCTAssertTrue(FileManager.default.fileExists(atPath: mountPoint + "/keep.bin"))
  }

  /// Since device numbers are not compared, nothing on another volume may be
  /// taken for a file of the library: a disk mounted inside it is listed as
  /// a package that cannot be moved, and the scan does not go into it.
  func testADiskMountedInsideALibraryIsNotTreatedAsPartOfIt() throws {
    let mountPoint = join(base, "mac/image/Mounted")
    try mountImage(at: mountPoint)
    // A model of the library's own next to it, in the same sorting folder.
    try FileManager.default.createDirectory(atPath: join(base, "mac/image/Own"), withIntermediateDirectories: true)
    try Data("SYNTHETIC".utf8).write(to: URL(fileURLWithPath: join(base, "mac/image/Own/model.safetensors")))
    try Data("SYNTHETIC".utf8).write(to: URL(fileURLWithPath: mountPoint + "/weights.safetensors"))
    try Data("{}".utf8).write(to: URL(fileURLWithPath: mountPoint + "/config.json"))

    let mac = try LibraryRoot.capture(join(base, "mac"))
    let packages = try Scanner.scan(mac)
    let mounted = try XCTUnwrap(packages.first { $0.spec.paths == ["image/Mounted"] })
    XCTAssertFalse(mounted.movable)
    XCTAssertTrue(mounted.members.isEmpty)
    XCTAssertTrue(mounted.issues.contains { $0.contains("挂载") }, "\(mounted.issues)")
    // The library's own models are unaffected.
    XCTAssertTrue(try XCTUnwrap(packages.first { $0.name == "Model" }).issues.isEmpty)
    XCTAssertTrue(try XCTUnwrap(packages.first { $0.spec.paths == ["image/Own"] }).issues.isEmpty)
  }
}
