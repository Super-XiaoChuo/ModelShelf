import Foundation
import ModelShelfCore

/// The `modelshelf` command inside the app, and the link that puts it on the
/// user's PATH.
enum CommandLineTool {
  static var helper: String { Bundle.main.bundlePath + "/Contents/Helpers/modelshelf" }
  static var folder: String { NSHomeDirectory() + "/.local/bin" }
  static var link: String { folder + "/modelshelf" }
  static var installed: Bool {
    (try? FileManager.default.destinationOfSymbolicLink(atPath: link)) == helper
  }
  /// Links ~/.local/bin/modelshelf to the command in this copy of the app.
  /// Replaces an older link, never a file that is not a link.
  static func install() throws {
    let files = FileManager.default
    guard files.isExecutableFile(atPath: helper) else {
      throw ShelfError.message(L("这个应用里没有命令行工具：\(helper)", "This copy of the app has no command-line tool: \(helper)"))
    }
    try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
    if (try? files.destinationOfSymbolicLink(atPath: link)) != nil {
      try files.removeItem(atPath: link)
    } else if files.fileExists(atPath: link) {
      throw ShelfError.message(L("\(link) 是别的文件，没有覆盖。", "\(link) is another file; it was not replaced."))
    }
    try files.createSymbolicLink(atPath: link, withDestinationPath: helper)
  }
  /// The Claude Code plugin inside this copy of the app, as a local marketplace.
  static var pluginMarketplace: String { Bundle.main.bundlePath + "/Contents/Resources/ClaudeCode" }
  static var pluginCommands: String {
    let path = pluginMarketplace.contains(" ") ? "\"\(pluginMarketplace)\"" : pluginMarketplace
    return "/plugin marketplace add \(path)\n/plugin install modelshelf@modelshelf"
  }
}
