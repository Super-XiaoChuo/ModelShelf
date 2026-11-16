import Foundation

/// Some NAS systems keep whatever is deleted over SMB in a `#recycle` folder
/// at the top of the share, mirroring the original path. The files the app
/// removes always pass through its own hidden folders under a per-task name,
/// so their recycled copies can be found and removed without touching
/// anything else in the recycle bin. Nothing but the app writes to those
/// folders, so everything recycled from them is the app's own leftovers.
public enum NASRecycleBin {
  static let owned = [".modelshelf-cleanup", ".modelshelf-incoming"]
  /// The folder inside the share's recycle bin that mirrors this library.
  public static func mirror(of root: LibraryRoot) -> String? {
    let mount = root.volume.mount
    guard root.isSMB, root.path == mount || root.path.hasPrefix(mount + "/") else { return nil }
    return mount + "/#recycle" + String(root.path.dropFirst(mount.count))
  }
  /// Removes the app's recycled leftovers. Returns what it removed.
  @discardableResult
  public static func purge(mirror: String) -> [String] {
    var removed = [String]()
    // SafeRoot refuses symlinked paths, so a planted link is never followed.
    guard let top = try? SafeRoot(path: mirror) else { return removed }
    for folder in owned {
      guard let fs = try? SafeRoot(path: mirror + "/" + folder), let names = try? fs.names() else { continue }
      for name in names where (try? fs.removeOwnedTree(name)) != nil { removed.append(folder + "/" + name) }
      try? top.unlink(folder, directory: true)
    }
    return removed
  }
}
