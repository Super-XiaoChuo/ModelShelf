import Foundation
import XCTest
@testable import ModelShelfCore
@testable import ModelShelfDesktop

final class CleanupDisplayTests: XCTestCase {
  func testA21CleanupSourceCardKeepsOriginalManifestWhenScanIsEmptyOrMissing() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/a21-cleanup-display/" + UUID().uuidString
    for path in ["source/Model", "target", "state"] {
      try FileManager.default.createDirectory(atPath: base + "/" + path, withIntermediateDirectories: true)
    }
    let data = Data("Synthetic original manifest retained while source is quarantined".utf8)
    let sourceFile = base + "/source/Model/weights.bin"
    try data.write(to: URL(fileURLWithPath: sourceFile))
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)],
                                         ofItemAtPath: sourceFile)
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let store = try JournalStore(path: base + "/state")
    let original = try XCTUnwrap(Scanner.scan(source).first)
    let engine = TransferEngine(store: store), control = TaskControl()
    engine.hook = { event, _ in if event == .afterPublish { control.pause() } }
    let job = engine.run(TransferJob(source: source, destination: target, package: original), control: control)
    XCTAssertTrue(job.published)
    XCTAssertEqual(job.state, .cleanupPending)
    let src = try source.openVerified()
    try engine.prepareOwned(src, path: job.quarantine, job: job)
    // Real synthetic filesystem representation of a pause after quarantine,
    // before unlink. This focused test checks presentation, not engine timing.
    let held = job.quarantine + "/member-0"
    try src.rename("Model/weights.bin", toRoot: src, to: held)
    let model = try Coordinator(store: store)
    model.config.local = source; model.config.remote = target
    model.localPackages = try Scanner.scan(source)
    model.remotePackages = try Scanner.scan(target)
    let journal = URL(fileURLWithPath: base + "/state/jobs/" + job.id + ".json")
    let journalBefore = try Data(contentsOf: journal)
    XCTAssertEqual(model.localPackages.first?.members.count, 0)
    let shown = try XCTUnwrap(model.packagesForDisplay(0).first)
    XCTAssertEqual(model.packagesForDisplay(0).count, 1, "Do not duplicate the partial scanned card")
    XCTAssertEqual(shown.members.map(\.relative), original.members.map(\.relative))
    XCTAssertEqual(shown.size, original.size)
    XCTAssertEqual(shown.modified, original.modified)
    XCTAssertEqual(model.sourceCleanupJob(for: shown)?.id, job.id)
    XCTAssertTrue(model.busy(shown), "Recorded source card cannot be dragged or deleted again")
    XCTAssertEqual(model.packagesForDisplay(1).first?.rootID, target.id)
    XCTAssertNil(model.sourceCleanupJob(for: try XCTUnwrap(model.packagesForDisplay(1).first)))

    try src.unlink("Model", directory: true)
    model.localPackages = try Scanner.scan(source)
    XCTAssertTrue(model.packages(0).isEmpty, "Actual scan must remain untouched")
    XCTAssertEqual(model.packagesForDisplay(0).first?.size, original.size)
    XCTAssertEqual(model.packagesForDisplay(0).first?.modified, original.modified)
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: base + "/source/" + held)), data)
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: base + "/target/Model/weights.bin")), data)
    XCTAssertEqual(try Data(contentsOf: journal), journalBefore, "UI projection must never write the journal")
    model.jobs[0].state = .completed
    XCTAssertTrue(model.packagesForDisplay(0).isEmpty, "A terminal task must not leave a ghost source card")
    XCTAssertEqual(try Data(contentsOf: journal), journalBefore)
    // Keep the tiny isolated fixture as evidence. No existing models or NAS.
  }

  func testA21PublishedCleanupResumeNotifiesDisplayBeforeVerification() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/a21-cleanup-display/" + UUID().uuidString
    for path in ["source/Model", "target", "state"] {
      try FileManager.default.createDirectory(atPath: base + "/" + path, withIntermediateDirectories: true)
    }
    let data = Data("Synthetic published cleanup display regression".utf8)
    try data.write(to: URL(fileURLWithPath: base + "/source/Model/member.bin"))
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let store = try JournalStore(path: base + "/state")
    let package = try XCTUnwrap(Scanner.scan(source).first)
    let initial = TransferJob(source: source, destination: target, package: package)
    XCTAssertEqual(initial.displayStateLabel(active: false), "排队")

    // Use the real copy/publish path and its normal pause control. No mock I/O.
    let control = TaskControl()
    let engine = TransferEngine(store: store)
    engine.hook = { event, _ in if event == .afterPublish { control.pause() } }
    let published = engine.run(initial, control: control)
    XCTAssertTrue(published.published)
    XCTAssertEqual(published.state, .cleanupPending)
    XCTAssertTrue(published.cleaned.isEmpty)
    let model = try Coordinator(store: store)
    model.config.local = source; model.config.remote = target

    // Hold the operation queue before target verification so the activation
    // notification itself must update all consumers of the shared UI label.
    let gate = DispatchSemaphore(value: 0), ready = DispatchSemaphore(value: 0)
    model.work.async { ready.signal(); gate.wait() }
    ready.wait()
    defer { gate.signal() }
    var displays = [String]()
    model.onChange = {
      guard let job = model.jobs.first else { return }
      displays.append(job.displayStateLabel(active: model.activeID == job.id))
    }
    model.resume(model.jobs[0])
    XCTAssertEqual(model.activeID, published.id)
    XCTAssertEqual(displays, ["源清理排队", "核对已发布目标"])
    XCTAssertEqual(model.jobs[0].state, .queued)
    let persisted = try XCTUnwrap(store.jobs().first)
    XCTAssertEqual(persisted.state, .queued, "Display changes must not rewrite the safety journal")
    XCTAssertTrue(persisted.published)
    XCTAssertTrue(persisted.cleaned.isEmpty)
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: base + "/source/Model/member.bin")), data)
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: base + "/target/Model/member.bin")), data)

    let finished = expectation(description: "Explicitly resumed cleanup completes")
    model.onChange = {
      if model.jobs.first?.state == .completed {
        model.onChange = nil
        finished.fulfill()
      }
    }
    gate.signal()
    wait(for: [finished], timeout: 5)
    XCTAssertEqual(model.jobs[0].displayStateLabel(active: false), "完成")
    XCTAssertFalse(FileManager.default.fileExists(atPath: base + "/source/Model"))
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: base + "/target/Model/member.bin")), data)
    XCTAssertEqual(try store.jobs().first?.cleaned, ["member.bin"])
    // Keep this tiny project-only fixture as evidence; no real models or NAS.
  }
}
