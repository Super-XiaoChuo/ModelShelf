import Foundation
import XCTest

@testable import ModelShelfCore

/// A library sorted into folders (image/, video/, image/loras/): the models
/// inside are the packages, and each keeps its folders when moved.
final class NestedLibraryTests: XCTestCase {
  private var base = ""
  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/nested/" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: base + "/target", withIntermediateDirectories: true)
  }
  private func write(_ relative: String, _ text: String = "synthetic") throws {
    let url = URL(fileURLWithPath: base + "/source/" + relative)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
  }
  private func library() throws {
    // One model at the top, as before.
    try write("TopModel/config.json")
    try write("TopModel/model-00001.safetensors")
    try write("TopModel/model-00002.safetensors")
    // A diffusers model: parts in folders of their own.
    try write("image/Turbo/transformer/config.json")
    try write("image/Turbo/transformer/diffusion_pytorch_model.safetensors")
    try write("image/Turbo/vae/config.json")
    try write("image/Turbo/vae/diffusion_pytorch_model.safetensors")
    // A download kept under a revision folder.
    try write("image/imgflow-q8/0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c/manifest.json")
    try write("image/imgflow-q8/0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c/transformer/0.safetensors")
    // Separate single-file models.
    try write("image/loras/Speed-8steps.safetensors")
    try write("image/loras/Another.safetensors")
    try write("image/loras/.cache/huggingface/ignored.json")
    // Different weight files that are the parts of one model.
    try write("video/vidgen/vidgen-transformer.safetensors")
    try write("video/vidgen/vidgen-video-vae.safetensors")
    try write("video/vidgen/gemma-text-encoder.safetensors")
    try write("video/Serve-8bit/config.json")
    try write("video/Serve-8bit/model.safetensors")
    // Not a model at all: stays one plain package.
    try write("notes/readme.txt")
  }
  func testModelsInsideSortingFoldersAreSeparatePackages() throws {
    try library()
    let found = try Scanner.scan(LibraryRoot.capture(base + "/source"))
    XCTAssertEqual(
      Set(found.map { $0.spec.paths.count == 1 ? $0.spec.paths[0] : $0.target }),
      [
        "TopModel", "image/Turbo", "image/imgflow-q8", "image/loras/Speed-8steps.safetensors",
        "image/loras/Another.safetensors", "video/vidgen", "video/Serve-8bit", "notes",
      ])
    XCTAssertTrue(found.allSatisfy(\.movable), "\(found.map(\.issues))")
    let lora = try XCTUnwrap(found.first { $0.name == "Speed-8steps.safetensors" })
    XCTAssertEqual(lora.target, "image/loras/Speed-8steps.safetensors")
    XCTAssertEqual(lora.kind, "safetensors")
    XCTAssertEqual(found.first { $0.name == "vidgen" }?.members.count, 3)
  }
  func testMovedModelKeepsItsFolders() throws {
    try library()
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let store = try JournalStore(path: base + "/state")
    let engine = TransferEngine(store: store)
    let found = try Scanner.scan(source)
    for name in ["Turbo", "Speed-8steps.safetensors"] {
      let package = try XCTUnwrap(found.first { $0.name == name })
      let done = engine.run(TransferJob(source: source, destination: target, package: package))
      XCTAssertEqual(done.state, .completed, done.error ?? "")
    }
    let files = FileManager.default
    XCTAssertTrue(files.fileExists(atPath: base + "/target/image/Turbo/vae/config.json"))
    // A loose file arrives as a file, not wrapped in a folder of its name.
    var isFolder: ObjCBool = true
    XCTAssertTrue(
      files.fileExists(
        atPath: base + "/target/image/loras/Speed-8steps.safetensors", isDirectory: &isFolder))
    XCTAssertFalse(isFolder.boolValue)
    XCTAssertFalse(files.fileExists(atPath: base + "/source/image/Turbo"))
    XCTAssertFalse(files.fileExists(atPath: base + "/source/image/loras/Speed-8steps.safetensors"))
    // Neighbours and the sorting folders themselves are left alone.
    XCTAssertTrue(files.fileExists(atPath: base + "/source/image/loras/Another.safetensors"))
    XCTAssertTrue(files.fileExists(atPath: base + "/source/image/imgflow-q8"))
    // The other side shows the same two models, in the same folders.
    XCTAssertEqual(
      Set(try Scanner.scan(target).map(\.target)),
      ["image/Turbo", "image/loras/Speed-8steps.safetensors"])
  }
  func testSameNameInTheSameFolderIsAConflict() throws {
    try library()
    try FileManager.default.createDirectory(
      atPath: base + "/target/image/Turbo", withIntermediateDirectories: true)
    try Data("other".utf8).write(to: URL(fileURLWithPath: base + "/target/image/Turbo/config.json"))
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let package = try XCTUnwrap(try Scanner.scan(source).first { $0.name == "Turbo" })
    let done = TransferEngine(store: try JournalStore(path: base + "/state")).run(
      TransferJob(source: source, destination: target, package: package))
    XCTAssertEqual(done.state, .failed)
    XCTAssertTrue(FileManager.default.fileExists(atPath: base + "/source/image/Turbo/vae/config.json"))
    XCTAssertEqual(
      try String(contentsOfFile: base + "/target/image/Turbo/config.json", encoding: .utf8), "other")
  }
  func testDeletingAModelInsideAFolderLeavesItsNeighbours() throws {
    try library()
    let source = try LibraryRoot.capture(base + "/source")
    let found = try Scanner.scan(source)
    let service = DeletionService(store: try JournalStore(path: base + "/state"))
    for name in ["Turbo", "Speed-8steps.safetensors"] {
      var record = DeletionRecord(
        root: source, package: try XCTUnwrap(found.first { $0.name == name }), permanent: false)
      record.permanent = true
      let result = service.delete(record)
      XCTAssertNil(result.error)
    }
    let files = FileManager.default
    XCTAssertFalse(files.fileExists(atPath: base + "/source/image/Turbo"))
    XCTAssertFalse(files.fileExists(atPath: base + "/source/image/loras/Speed-8steps.safetensors"))
    XCTAssertTrue(files.fileExists(atPath: base + "/source/image/loras/Another.safetensors"))
    XCTAssertTrue(files.fileExists(atPath: base + "/source/image/imgflow-q8"))
  }
  private func tree(_ root: String) throws -> [String: String] {
    var result = [String: String]()
    let files = FileManager.default
    for path in try files.subpathsOfDirectory(atPath: root)
    where !path.hasPrefix(".modelshelf-") && !path.contains("/.cache") {
      var folder: ObjCBool = false
      files.fileExists(atPath: root + "/" + path, isDirectory: &folder)
      if !folder.boolValue { result[path] = try String(contentsOfFile: root + "/" + path, encoding: .utf8) }
    }
    return result
  }
  /// Out and back again: every model returns to exactly the path it had.
  private func roundTrip(sourceName: String) throws {
    try library()
    try FileManager.default.moveItem(atPath: base + "/source", toPath: base + "/" + sourceName)
    try FileManager.default.createDirectory(
      atPath: base + "/" + sourceName + "/image/loras/.cache", withIntermediateDirectories: true)
    let before = try tree(base + "/" + sourceName)
    let mac = try LibraryRoot.capture(base + "/" + sourceName)
    let nas = try LibraryRoot.capture(base + "/target")
    let engine = TransferEngine(store: try JournalStore(path: base + "/state"))
    for package in try Scanner.scan(mac) {
      let done = engine.run(TransferJob(source: mac, destination: nas, package: package))
      XCTAssertEqual(done.state, .completed, "\(package.target): \(done.error ?? "")")
    }
    XCTAssertEqual(try tree(base + "/target"), before)
    XCTAssertTrue(try tree(base + "/" + sourceName).isEmpty)
    // The emptied sorting folders stay, and are not shown as models.
    XCTAssertTrue(FileManager.default.fileExists(atPath: base + "/" + sourceName + "/video"))
    XCTAssertTrue(try Scanner.scan(mac).allSatisfy(\.leftover))
    for package in try Scanner.scan(nas) {
      let done = engine.run(TransferJob(source: nas, destination: mac, package: package))
      XCTAssertEqual(done.state, .completed, "\(package.target): \(done.error ?? "")")
    }
    XCTAssertEqual(try tree(base + "/" + sourceName), before)
    XCTAssertTrue(try tree(base + "/target").isEmpty)
  }
  func testRoundTripRestoresEveryPath() throws { try roundTrip(sourceName: "source") }
  /// The same on volumes without exclusive rename, as a mounted NAS share is.
  func testRoundTripWithoutExclusiveRename() throws {
    let saved = SafeRoot.noExclusiveRenamePrefixes
    SafeRoot.noExclusiveRenamePrefixes = saved + [base]
    defer { SafeRoot.noExclusiveRenamePrefixes = saved }
    try roundTrip(sourceName: "mac")
  }
  func testLooseFileNeverReplacesAnExistingOne() throws {
    try library()
    try FileManager.default.createDirectory(
      atPath: base + "/target/image/loras", withIntermediateDirectories: true)
    try Data("other".utf8).write(
      to: URL(fileURLWithPath: base + "/target/image/loras/Another.safetensors"))
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let store = try JournalStore(path: base + "/state")
    let package = try XCTUnwrap(try Scanner.scan(source).first { $0.name == "Another.safetensors" })
    var done = TransferEngine(store: store).run(
      TransferJob(source: source, destination: target, package: package))
    XCTAssertEqual(done.state, .failed)
    XCTAssertTrue(done.error?.contains("同名冲突") == true, done.error ?? "")
    XCTAssertEqual(
      try String(contentsOfFile: base + "/target/image/loras/Another.safetensors", encoding: .utf8), "other")
    XCTAssertTrue(FileManager.default.fileExists(atPath: base + "/source/image/loras/Another.safetensors"))
    // Moved under another name, it stays in the same folder.
    done.targetName = "image/loras/Another-copy.safetensors"
    done.state = .queued
    done.error = nil
    done = TransferEngine(store: store).run(done)
    XCTAssertEqual(done.state, .completed, done.error ?? "")
    XCTAssertEqual(
      try String(contentsOfFile: base + "/target/image/loras/Another-copy.safetensors", encoding: .utf8),
      "synthetic")
    XCTAssertFalse(FileManager.default.fileExists(atPath: base + "/source/image/loras/Another.safetensors"))
  }
  func testInterruptedLooseFilePublicationIsRecognised() throws {
    try library()
    let source = try LibraryRoot.capture(base + "/source")
    let target = try LibraryRoot.capture(base + "/target")
    let store = try JournalStore(path: base + "/state")
    let package = try XCTUnwrap(try Scanner.scan(source).first { $0.name == "Another.safetensors" })
    let engine = TransferEngine(store: store)
    struct Stop: Error {}
    engine.hook = { point, _ in if point == .afterPublishBeforePersist { throw Stop() } }
    let stopped = engine.run(TransferJob(source: source, destination: target, package: package))
    XCTAssertNotEqual(stopped.state, .completed)
    XCTAssertTrue(FileManager.default.fileExists(atPath: base + "/source/image/loras/Another.safetensors"))
    // A new process only has the journal: intent recorded, publication not.
    var saved = try XCTUnwrap(try store.jobs().last { $0.id == stopped.id })
    saved.published = false
    saved.claimStamp = nil
    let done = TransferEngine(store: store).run(saved)
    XCTAssertEqual(done.state, .completed, done.error ?? "")
    XCTAssertEqual(
      try String(contentsOfFile: base + "/target/image/loras/Another.safetensors", encoding: .utf8),
      "synthetic")
    XCTAssertFalse(FileManager.default.fileExists(atPath: base + "/source/image/loras/Another.safetensors"))
  }
}
