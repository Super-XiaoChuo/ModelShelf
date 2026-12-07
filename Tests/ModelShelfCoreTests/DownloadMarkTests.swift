import Darwin
import Foundation
import XCTest

@testable import ModelShelfDesktop

/// A downloaded copy: the mark comes off the command and the plugin, through
/// folders, and nowhere a link points to.
final class DownloadMarkTests: XCTestCase {
  var base = ""
  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/unit/download-mark-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: base + "/ClaudeCode/modelshelf/bin", withIntermediateDirectories: true)
  }
  override func tearDownWithError() throws {
    guard base.contains("/.test-data/unit/download-mark-") else { return }
    try FileManager.default.removeItem(atPath: base)
  }
  func mark(_ path: String) {
    let value = "0083;00000000;Safari;"
    XCTAssertEqual(value.withCString { setxattr(path, DownloadMark.attribute, $0, strlen($0), 0, XATTR_NOFOLLOW) }, 0, path)
  }
  func testMarkComesOffTheCommandAndThePluginOnly() throws {
    let files = FileManager.default
    for name in ["modelshelf", "ClaudeCode/modelshelf/bin/modelshelf", "elsewhere"] {
      XCTAssertTrue(files.createFile(atPath: base + "/" + name, contents: Data("x".utf8)))
    }
    try files.createSymbolicLink(atPath: base + "/ClaudeCode/link", withDestinationPath: base + "/elsewhere")
    for name in ["modelshelf", "ClaudeCode", "ClaudeCode/modelshelf", "ClaudeCode/modelshelf/bin/modelshelf", "elsewhere"] {
      mark(base + "/" + name)
    }
    XCTAssertTrue(DownloadMark.has(base + "/modelshelf"))

    XCTAssertEqual(DownloadMark.clear([base + "/modelshelf", base + "/ClaudeCode", base + "/missing"]), 4)
    for name in ["modelshelf", "ClaudeCode", "ClaudeCode/modelshelf", "ClaudeCode/modelshelf/bin/modelshelf"] {
      XCTAssertFalse(DownloadMark.has(base + "/" + name), name)
    }
    // The file the link points to keeps its mark.
    XCTAssertTrue(DownloadMark.has(base + "/elsewhere"))
    // A second time there is nothing to do.
    XCTAssertEqual(DownloadMark.clear([base + "/modelshelf", base + "/ClaudeCode"]), 0)
  }
}
