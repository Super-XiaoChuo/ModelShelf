import Foundation
import ModelShelfControl
import ModelShelfCore

/// Finds models by path or name on every shelf the app knows: the Mac, the
/// current NAS location, and the other saved NAS locations (from their scan
/// caches). A move keeps a model's place inside the library, so a path that is
/// missing on the Mac names the model at the same place on the NAS; models
/// that arrived under another path are followed through the move origins.
public struct ModelLocator {
  public struct Shelf {
    /// 0 for the Mac, 1 for a NAS location.
    public var side: Int
    public var root: LibraryRoot
    public var packages: [ModelPackage]
    /// The NAS location the app shows and moves to now (always true on the Mac).
    public var current: Bool
    public init(side: Int, root: LibraryRoot, packages: [ModelPackage], current: Bool) {
      self.side = side
      self.root = root
      self.packages = packages.filter { !$0.leftover }
      self.current = current
    }
  }
  public struct Match {
    public var shelf: Shelf
    public var package: ModelPackage
  }
  public enum Query: Equatable {
    /// Inside a library: the absolute path when one was given, and the path
    /// inside the library.
    case path(absolute: String?, relative: String)
    case name(String)
    /// A path outside every library, or the library folder itself.
    case unmanaged(String)
  }
  public var shelves: [Shelf]
  public var origins: [MoveOrigin]
  public init(shelves: [Shelf], origins: [MoveOrigin] = []) {
    self.shelves = shelves
    self.origins = origins
  }

  /// "/System/Volumes/Data/Users/…" and "/Users/…" are the same place, and so
  /// are "/tmp" and "/private/tmp"; links in the part of the path that exists
  /// are followed, like the library roots.
  public static func canonical(_ path: String) -> String { PathKey.canonical(path) }
  /// What the text names. `cwd` resolves paths relative to the caller's folder.
  public func classify(_ text: String, cwd: String? = nil) -> Query {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    var absolute: String?
    if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
      absolute = trimmed
    } else if trimmed.hasPrefix("$HOME/") || trimmed.hasPrefix("${HOME}/") {
      absolute = NSHomeDirectory() + "/" + trimmed.split(separator: "/", maxSplits: 1).dropFirst().joined()
    } else if let cwd, cwd.hasPrefix("/"), !trimmed.isEmpty {
      // "./models/x" or "models/x" from inside the library folder.
      let joined = Self.canonical((cwd as NSString).appendingPathComponent(trimmed))
      if shelves.contains(where: { PathKey.relative(joined, under: $0.root.path) != nil }) {
        absolute = joined
      } else if trimmed == "." || trimmed == ".." || trimmed.hasPrefix("./") || trimmed.hasPrefix("../")
        || (trimmed.contains("/") && FileManager.default.fileExists(atPath: joined))
      {
        // Clearly a path in the caller's own folder, outside the libraries:
        // not a library path and not a model name.
        return .unmanaged(joined)
      }
    }
    guard let absolute else {
      // "video/ltx" is a path inside the library; a bare word is a name.
      let relative = PathKey.components(trimmed).joined(separator: "/")
      if trimmed.contains("/"), !relative.isEmpty { return .path(absolute: nil, relative: relative) }
      return .name(trimmed)
    }
    let path = Self.canonical(absolute)
    for shelf in shelves {
      if let relative = PathKey.relative(path, under: shelf.root.path) {
        return .path(absolute: path, relative: relative)
      }
    }
    return .unmanaged(path)
  }
  /// Every model the text names, on every shelf.
  public func find(_ text: String, cwd: String? = nil) -> [Match] {
    switch classify(text, cwd: cwd) {
    case .path(_, let relative): return find(relative: relative)
    case .name(let name): return find(name: name)
    case .unmanaged: return []
    }
  }
  public func find(relative: String) -> [Match] {
    var result = [Match]()
    for shelf in shelves {
      for package in shelf.packages where Self.covers(package, relative) {
        result.append(Match(shelf: shelf, package: package))
      }
    }
    // Also where a move put it under another path.
    var path = relative
    for _ in 0..<3 {
      guard let origin = origins.last(where: { o in o.sourcePaths.contains { PathKey.covers($0, path) } }) else { break }
      let source = origin.sourcePaths.first { PathKey.covers($0, path) }!
      let below = PathKey.remainder(path, below: source)
      // Inside a moved folder the rest of the path stays; a moved file
      // becomes one of the files of the new folder.
      path = below.isEmpty || origin.sourcePaths.count > 1 ? origin.target : origin.target + "/" + below
      for shelf in shelves where shelf.root.id == origin.destinationRoot {
        for package in shelf.packages where Self.covers(package, path)
          && !result.contains(where: { $0.package.id == package.id && $0.shelf.root.id == shelf.root.id })
        {
          result.append(Match(shelf: shelf, package: package))
        }
      }
    }
    return result
  }
  /// The package holds this path: it is the package, or a file or folder in it.
  public static func covers(_ package: ModelPackage, _ relative: String) -> Bool {
    (package.spec.paths + [package.target]).contains { PathKey.covers($0, relative) }
  }
  public func find(name: String) -> [Match] {
    let wanted = PathKey.normal(name)
    var exact = [Match](), partial = [Match]()
    for shelf in shelves {
      for package in shelf.packages {
        let names = [PathKey.normal(package.name), PathKey.normal((package.target as NSString).lastPathComponent)]
        if names.contains(wanted) {
          exact.append(Match(shelf: shelf, package: package))
        } else if wanted.count >= 3, names.contains(where: { $0.contains(wanted) }) {
          partial.append(Match(shelf: shelf, package: package))
        }
      }
    }
    return exact.isEmpty ? partial : exact
  }
}
