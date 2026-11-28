import Darwin
import Foundation
import XCTest

@testable import ModelShelfControl
@testable import ModelShelfCore
@testable import ModelShelfDesktop

/// Keeping the NAS copy when a model comes back, and the moves and
/// deletions that rely on it, with real files in two local folders.
final class CopiesTests: XCTestCase {
  private var base = ""
  private var model: Coordinator!
  private let weight = Data((0..<300_000).map { UInt8($0 % 251) })

  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/copies/" + UUID().uuidString.prefix(8)
    let files = FileManager.default
    try files.createDirectory(atPath: base + "/mac/image", withIntermediateDirectories: true)
    try files.createDirectory(atPath: base + "/nas/video/ltx/vae", withIntermediateDirectories: true)
    try weight.write(to: URL(fileURLWithPath: base + "/nas/video/ltx/model.safetensors"))
    try Data("{}".utf8).write(to: URL(fileURLWithPath: base + "/nas/video/ltx/config.json"))
    try Data(repeating: 3, count: 5000).write(to: URL(fileURLWithPath: base + "/nas/video/ltx/vae/vae.safetensors"))
    let store = try JournalStore(path: base + "/state")
    model = try Coordinator(store: store)
    model.config.local = try LibraryRoot.capture(base + "/mac")
    model.config.remote = try LibraryRoot.capture(base + "/nas")
    model.config.nasCopies = "keep"
    try store.saveConfig(model.config)
    model.errorHandler = { XCTFail("Unexpected alert: \($0)") }
    rescan()
  }
  override func tearDown() {
    try? FileManager.default.removeItem(atPath: base)
  }

  private func spin(timeout: Double = 30, _ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
  }
  private func rescan() {
    let generation = model.scanGeneration
    model.refresh()
    spin { self.model.scanGeneration > generation && self.model.online[0] && self.model.online[1] && !self.model.status[0].hasPrefix("扫描") && !self.model.status[1].hasPrefix("扫描") }
    spin(timeout: 2) { false }
  }
  private func finish(_ job: TransferJob) -> TransferJob {
    var current = job
    spin(timeout: 60) {
      current = self.model.jobs.first { $0.id == job.id } ?? current
      let stopped = current.state.terminal || [.failed, .cleanupPending, .sourceChanged].contains(current.state)
      return stopped && self.model.activeID == nil && self.model.operationBusy == false
    }
    rescan()
    return current
  }
  private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: base + "/" + path) }
  private func bringBack() throws -> TransferJob {
    let package = try XCTUnwrap(model.remotePackages.first { $0.target == "video/ltx" })
    let job = try model.requestMove(package, from: 1)
    XCTAssertEqual(job.keptSource, true)
    let done = finish(job)
    XCTAssertEqual(done.state, .completed, done.error ?? "")
    return done
  }

  func testBringingBackKeepsTheNASCopy() throws {
    let done = try bringBack()
    XCTAssertNotNil(done.keptStamps)
    XCTAssertTrue(exists("mac/video/ltx/model.safetensors"))
    XCTAssertTrue(exists("nas/video/ltx/model.safetensors"), "The NAS copy stays")
    XCTAssertFalse(exists("nas/.modelshelf-cleanup/\(done.id)"))
    XCTAssertFalse(exists("mac/.modelshelf-incoming/\(done.id)"))
    XCTAssertEqual(model.copies.count, 1)
    let mac = try XCTUnwrap(model.localPackages.first { $0.target == "video/ltx" })
    let nas = try XCTUnwrap(model.remotePackages.first { $0.target == "video/ltx" })
    XCTAssertNotNil(model.twin(of: mac, side: 0))
    XCTAssertNotNil(model.twin(of: nas, side: 1))
    XCTAssertEqual(model.twins().count, 1)
  }

  func testPuttingItBackOnlyDeletesTheMacFiles() throws {
    _ = try bringBack()
    let mac = try XCTUnwrap(model.localPackages.first { $0.target == "video/ltx" })
    let job = try model.requestMove(mac, from: 0)
    XCTAssertEqual(job.release, true)
    XCTAssertTrue(job.published)
    let done = finish(job)
    XCTAssertEqual(done.state, .completed, done.error ?? "")
    XCTAssertFalse(exists("mac/video/ltx"))
    XCTAssertEqual(FileManager.default.contents(atPath: base + "/nas/video/ltx/model.safetensors"), weight)
    XCTAssertFalse(exists("nas/.modelshelf-incoming/\(done.id)"), "Nothing was copied")
    XCTAssertTrue(model.copies.isEmpty)
  }

  func testWithTheFullRecheckTheNASFilesAreHashed() throws {
    _ = try bringBack()
    model.config.strictRecheck = true
    let mac = try XCTUnwrap(model.localPackages.first { $0.target == "video/ltx" })
    let done = finish(try model.requestMove(mac, from: 0))
    XCTAssertEqual(done.state, .completed, done.error ?? "")
    XCTAssertGreaterThan(done.verifySeconds, 0)
    XCTAssertFalse(exists("mac/video/ltx"))
  }

  func testANASFileThatChangedIsNotTheSameCopy() throws {
    _ = try bringBack()
    // Another size: certainly not the same any more.
    try Data("{\"changed\": true}".utf8).write(to: URL(fileURLWithPath: base + "/nas/video/ltx/config.json"))
    rescan()
    let mac = try XCTUnwrap(model.localPackages.first { $0.target == "video/ltx" })
    XCTAssertNil(model.twin(of: mac, side: 0))
    XCTAssertTrue(model.copies.isEmpty, "The record is dropped once both sides were read")
    model.errorHandler = nil
    let job = try model.requestMove(mac, from: 0)
    XCTAssertNotEqual(job.release, true)
    let done = finish(job)
    XCTAssertEqual(done.state, .failed)
    XCTAssertTrue(done.error?.contains("同名冲突") == true, done.error ?? "")
    XCTAssertTrue(exists("mac/video/ltx/model.safetensors"))
  }

  func testAMacFileChangedInPlaceIsNotDeleted() throws {
    _ = try bringBack()
    let mac = try XCTUnwrap(model.localPackages.first { $0.target == "video/ltx" })
    let gate = DispatchSemaphore(value: 0)
    model.work.async { gate.wait() }
    let job = try model.requestMove(mac, from: 0)
    XCTAssertEqual(job.release, true)
    // Same size, same time, other bytes: only the hash can tell.
    let path = base + "/mac/video/ltx/model.safetensors"
    var st = stat()
    XCTAssertEqual(stat(path, &st), 0)
    let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path))
    try handle.write(contentsOf: Data(repeating: 9, count: 100))
    try handle.close()
    var times = [st.st_atimespec, st.st_mtimespec]
    XCTAssertEqual(utimensat(AT_FDCWD, path, &times, 0), 0)
    gate.signal()
    let done = finish(job)
    XCTAssertNotEqual(done.state, .completed)
    XCTAssertTrue(exists("mac/video/ltx/model.safetensors"), "Kept: it differs from the NAS copy")
    XCTAssertTrue(exists("nas/video/ltx/model.safetensors"))
  }

  func testDeletingTheNASCopiesKeepsTheMacOnes() throws {
    _ = try bringBack()
    var notice: String?
    model.noticeHandler = { notice = $0 }
    model.deleteNASCopies(["video/ltx"])
    spin { notice != nil }
    XCTAssertTrue(notice?.contains("1") == true, notice ?? "")
    XCTAssertFalse(exists("nas/video/ltx"))
    XCTAssertTrue(exists("mac/video/ltx/model.safetensors"))
    XCTAssertTrue(model.copies.isEmpty)
  }

  func testDeleteSettingStillDeletes() throws {
    model.config.nasCopies = "delete"
    let package = try XCTUnwrap(model.remotePackages.first { $0.target == "video/ltx" })
    let job = try model.requestMove(package, from: 1)
    XCTAssertNil(job.keptSource)
    XCTAssertEqual(finish(job).state, .completed)
    XCTAssertFalse(exists("nas/video/ltx"))
    XCTAssertTrue(model.copies.isEmpty)
  }

  /// Rewrites a file with other bytes of the same size and puts its times back.
  private func corrupt(_ path: String) throws {
    var st = stat()
    XCTAssertEqual(stat(path, &st), 0)
    let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path))
    try handle.write(contentsOf: Data(repeating: 7, count: 64))
    try handle.close()
    var times = [st.st_atimespec, st.st_mtimespec]
    XCTAssertEqual(utimensat(AT_FDCWD, path, &times, 0), 0)
  }

  func testADamagedNASCopyIsCaughtBeforeTheMacCopyGoes() throws {
    _ = try bringBack()
    // Same size and time on the NAS, other bytes: only reading it can tell.
    try corrupt(base + "/nas/video/ltx/model.safetensors")
    rescan()
    let mac = try XCTUnwrap(model.localPackages.first { $0.target == "video/ltx" })
    XCTAssertNotNil(model.twin(of: mac, side: 0), "Stamps alone still look the same")
    model.errorHandler = nil
    let job = try model.requestMove(mac, from: 0)
    XCTAssertEqual(job.release, true)
    var current = job
    spin(timeout: 60) {
      current = self.model.jobs.first { $0.id == job.id } ?? current
      return self.model.activeID == nil && current.state != .queued
    }
    XCTAssertNotEqual(current.state, .completed)
    XCTAssertTrue(current.error?.contains("SHA-256") == true, current.error ?? "")
    XCTAssertEqual(FileManager.default.contents(atPath: base + "/mac/video/ltx/model.safetensors"), weight, "The good copy stays")
    // Giving up puts everything back without reading the NAS again.
    model.cancel(current)
    var cancelled = current
    spin {
      cancelled = self.model.jobs.first { $0.id == job.id } ?? cancelled
      return cancelled.state == .cancelled
    }
    XCTAssertEqual(cancelled.state, .cancelled, cancelled.error ?? "")
    XCTAssertEqual(FileManager.default.contents(atPath: base + "/mac/video/ltx/model.safetensors"), weight)
    XCTAssertFalse(exists("mac/.modelshelf-cleanup/\(job.id)"))
  }

  func testAReleaseCanBeCancelledBeforeItRuns() throws {
    _ = try bringBack()
    let mac = try XCTUnwrap(model.localPackages.first { $0.target == "video/ltx" })
    let gate = DispatchSemaphore(value: 0)
    model.work.async { gate.wait() }
    let job = try model.requestMove(mac, from: 0)
    model.cancel(job)
    gate.signal()
    let done = finish(job)
    XCTAssertEqual(done.state, .cancelled, done.error ?? "")
    XCTAssertTrue(exists("mac/video/ltx/model.safetensors"))
    XCTAssertTrue(exists("nas/video/ltx/model.safetensors"))
    let again = try XCTUnwrap(model.localPackages.first { $0.target == "video/ltx" })
    XCTAssertNotNil(model.twin(of: again, side: 0), "Still the same copy")
  }

  func testRenamingOnTheMacDropsTheKeep() throws {
    try FileManager.default.createDirectory(atPath: base + "/mac/video/ltx", withIntermediateDirectories: true)
    try Data("other".utf8).write(to: URL(fileURLWithPath: base + "/mac/video/ltx/other.txt"))
    rescan()
    model.errorHandler = nil
    let package = try XCTUnwrap(model.remotePackages.first { $0.target == "video/ltx" })
    let job = try model.requestMove(package, from: 1)
    XCTAssertEqual(job.keptSource, true)
    let failed = finish(job)
    XCTAssertEqual(failed.state, .failed)
    model.resume(failed, targetName: "video/ltx-2")
    let done = finish(failed)
    XCTAssertEqual(done.state, .completed, done.error ?? "")
    XCTAssertNil(done.keptSource)
    XCTAssertFalse(exists("nas/video/ltx"), "Moved under another name: nothing pairs with the NAS copy")
    XCTAssertTrue(model.copies.isEmpty)
  }

  func testARecordLostInACrashIsRebuilt() throws {
    let done = try bringBack()
    try FileManager.default.removeItem(atPath: base + "/state/copies.json")
    var job = try XCTUnwrap(model.jobs.first { $0.id == done.id })
    job.keptRecorded = nil
    try model.store.saveJob(job)
    let again = try Coordinator(store: model.store)
    XCTAssertEqual(again.copies.count, 1)
    XCTAssertEqual(again.copies.first?.job, done.id)
  }

  func testAChangedTimeCanBeCheckedAgain() throws {
    _ = try bringBack()
    var times = [timespec(tv_sec: 1_600_000_000, tv_nsec: 0), timespec(tv_sec: 1_600_000_000, tv_nsec: 0)]
    XCTAssertEqual(utimensat(AT_FDCWD, base + "/nas/video/ltx/config.json", &times, 0), 0)
    rescan()
    let mac = try XCTUnwrap(model.localPackages.first { $0.target == "video/ltx" })
    XCTAssertNil(model.twin(of: mac, side: 0))
    XCTAssertNotNil(model.staleCopy(of: mac, side: 0), "Kept: hashing both sides can tell")
    XCTAssertThrowsError(try model.requestMove(mac, from: 0)) { error in
      XCTAssertTrue(error.localizedDescription.contains("核对两边"), error.localizedDescription)
    }
    var notice: String?
    model.noticeHandler = { notice = $0 }
    model.recheckCopy(mac, side: 0)
    spin { notice != nil }
    XCTAssertTrue(notice?.contains("同一份") == true, notice ?? "")
    let checked = try XCTUnwrap(model.localPackages.first { $0.target == "video/ltx" })
    XCTAssertNotNil(model.twin(of: checked, side: 0))
    let done = finish(try model.requestMove(checked, from: 0))
    XCTAssertEqual(done.state, .completed, done.error ?? "")
    XCTAssertFalse(exists("mac/video/ltx"))

  }

  func testOtherContentIsNotTheSameCopy() throws {
    _ = try bringBack()
    try Data("{\"a\"}".utf8).write(to: URL(fileURLWithPath: base + "/nas/video/ltx/config.json"))
    try Data("{}".utf8).write(to: URL(fileURLWithPath: base + "/nas/video/ltx/config.json"))
    try corrupt(base + "/nas/video/ltx/vae/vae.safetensors")
    var times = [timespec(tv_sec: 1_600_000_000, tv_nsec: 0), timespec(tv_sec: 1_600_000_000, tv_nsec: 0)]
    XCTAssertEqual(utimensat(AT_FDCWD, base + "/nas/video/ltx/vae/vae.safetensors", &times, 0), 0)
    rescan()
    let mac = try XCTUnwrap(model.localPackages.first { $0.target == "video/ltx" })
    var failure: String?
    model.errorHandler = { failure = $0 }
    model.recheckCopy(mac, side: 0)
    spin { failure != nil }
    XCTAssertTrue(failure?.contains("vae") == true, failure ?? "")
    XCTAssertTrue(model.copies.isEmpty)
  }

  func testAKeptMoveResumedAfterACrashLeavesTheNASFiles() throws {
    let nas = try XCTUnwrap(model.config.remote), mac = try XCTUnwrap(model.config.local)
    let package = try XCTUnwrap(try Scanner.scan(nas).first { $0.target == "video/ltx" })
    var job = TransferJob(source: nas, destination: mac, package: package, targetName: "video/ltx")
    job.sourceSide = 1
    job.keptSource = true
    let first = TransferEngine(store: model.store)
    first.hook = { event, _ in if event == .afterPublish { throw ShelfError.message("crash after publish") } }
    let stopped = first.run(job)
    XCTAssertTrue(stopped.published)
    XCTAssertNotEqual(stopped.state, .completed)
    let done = TransferEngine(store: model.store).run(stopped)
    XCTAssertEqual(done.state, .completed, done.error ?? "")
    XCTAssertTrue(exists("nas/video/ltx/model.safetensors"))
    XCTAssertTrue(exists("mac/video/ltx/model.safetensors"))
    XCTAssertNotNil(done.keptStamps)
    XCTAssertFalse(exists("nas/.modelshelf-cleanup/\(job.id)"))
  }

  func testRoomMeansAFifthAndAHundredGigabytes() {
    XCTAssertTrue(Coordinator.roomy(free: 311_000_000_000, total: 450_000_000_000))
    XCTAssertFalse(Coordinator.roomy(free: 80_000_000_000, total: 450_000_000_000))
    XCTAssertFalse(Coordinator.roomy(free: 90_000_000_000, total: 200_000_000_000), "Less than 100 GB")
    XCTAssertFalse(Coordinator.roomy(free: 1_000_000_000_000, total: 8_000_000_000_000), "Less than a fifth")
  }
}
