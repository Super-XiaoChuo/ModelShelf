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
    XCTAssertTrue(files.fileExists(atPath: base + "/target/image/loras/Speed-8steps.safetensors"))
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
}
