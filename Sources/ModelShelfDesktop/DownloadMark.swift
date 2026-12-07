import Darwin
import Foundation

/// A copy of the app downloaded with a browser has every file in it marked as
/// downloaded (`com.apple.quarantine`). The person approves the app when they
/// first open it, but the `modelshelf` command inside it is a program of its
/// own: run by Claude Code or a terminal while still marked, macOS may check
/// it again and stop it (the hook then fails without a word). Once the app runs,
/// the mark is taken off the command and the Claude Code plugin it carries,
/// and off nothing else.
public enum DownloadMark {
  public static let attribute = "com.apple.quarantine"

  /// Removes the mark from each path and, for a folder, everything inside it.
  /// Links are not followed. Errors are ignored: a copy that cannot be changed
  /// (read-only volume, another owner) stays as it is. Returns how many files
  /// had the mark.
  @discardableResult
  public static func clear(_ paths: [String]) -> Int {
    var cleared = 0
    func one(_ path: String) {
      if removexattr(path, attribute, XATTR_NOFOLLOW) == 0 { cleared += 1 }
    }
    for path in paths {
      var isFolder: ObjCBool = false
      guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { continue }
      one(path)
      guard isFolder.boolValue, let inside = FileManager.default.enumerator(atPath: path) else { continue }
      for case let relative as String in inside { one(path + "/" + relative) }
    }
    return cleared
  }

  public static func has(_ path: String) -> Bool {
    getxattr(path, attribute, nil, 0, 0, XATTR_NOFOLLOW) >= 0
  }
}
