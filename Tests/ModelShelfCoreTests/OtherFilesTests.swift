import Foundation
import XCTest

@testable import ModelShelfCore

/// A folder that also holds things other than models (the top of a share):
/// they must not be mistaken for models or split into many packages, and the
/// app can tell that most of the folder is not models.
final class OtherFilesTests: XCTestCase {
  private var base = ""
  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/other-files/" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
  }
  private func write(_ relative: String, _ text: String = "synthetic") throws {
    let url = URL(fileURLWithPath: base + "/" + relative)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
  }
  private func scan() throws -> [ModelPackage] { try Scanner.scan(LibraryRoot.capture(base)) }

  func testWebAppManifestDoesNotSplitAProjectFolder() throws {
    // A web front end ships a manifest.json; it is not a model, so the project
    // around it stays one package instead of one per subfolder.
    try write("stack/app/ui/manifest.json", "{\"name\":\"ui\"}")
    try write("stack/app/ui/index.html")
    try write("stack/app/ui/assets/main.js")
    try write("stack/app/inbox/clip.mp4")
    try write("stack/app/release/deploy.py")
    try write("stack/notes.txt")
    XCTAssertEqual(try scan().map(\.target), ["stack"])
  }

  func testManifestNextToWeightedPartsIsOneModel() throws {
    try write("image/flow/manifest.json")
    try write("image/flow/transformer/0.safetensors")
    try write("image/flow/vae/0.safetensors")
    try write("image/other/manifest.json")
    try write("image/other/model.safetensors")
    XCTAssertEqual(Set(try scan().map(\.target)), ["image/flow", "image/other"])
  }

  func testCoreMLPackagesStayWhole() throws {
    for name in ["A", "B"] {
      try write("coreml/\(name).mlpackage/Manifest.json")
      try write("coreml/\(name).mlpackage/Data/com.apple.CoreML/model.mlmodel")
      try write("coreml/\(name).mlpackage/Data/com.apple.CoreML/weights/weight.bin")
    }
    let found = try scan()
    XCTAssertEqual(Set(found.map(\.target)), ["coreml/A.mlpackage", "coreml/B.mlpackage"])
    XCTAssertEqual(found.first?.members.count, 3)
  }

  func testMostlyOtherThingsIsNoticed() throws {
    try write("Model-A/config.json")
    try write("Model-A/model.safetensors")
    try write("photos/1.jpg")
    try write("videos/1.mp4")
    try write("project/app.py")
    try write("empty-folder/.keep")
    let found = try scan()
    XCTAssertEqual(found.count, 5)
    XCTAssertEqual(Scanner.mostlyOtherThings(found), 4)
  }

  func testAModelFolderWithAFewOtherThingsIsFine() throws {
    try write("Model-A/config.json")
    try write("Model-A/model.safetensors")
    try write("Model-B.gguf")
    try write("Old-Torch/pytorch_model.bin")
    try write("notes/readme.txt")
    try write("photos/1.jpg")
    XCTAssertNil(Scanner.mostlyOtherThings(try scan()))
  }
}
