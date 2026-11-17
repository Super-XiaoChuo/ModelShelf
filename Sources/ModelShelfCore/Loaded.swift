import Darwin
import Foundation

/// How much of a file currently sits in the system's file cache.
///
/// Programs built on PyTorch and similar libraries read the weights into
/// memory and close the file, so nothing holds it any more. What remains is
/// that the file's pages are still in the cache: it was read (or written)
/// recently. Checking this needs no privileges and does not read the file.
public enum FileCache {
  public static func resident(_ path: String) -> (cached: UInt64, size: UInt64)? {
    let fd = open(path, O_RDONLY | O_NOFOLLOW)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { return nil }
    let size = Int(info.st_size)
    guard let base = mmap(nil, size, PROT_READ, MAP_SHARED, fd, 0), base != MAP_FAILED else { return nil }
    defer { munmap(base, size) }
    let page = Int(getpagesize()), pages = (size + page - 1) / page
    var flags = [CChar](repeating: 0, count: pages)
    guard mincore(base, size, &flags) == 0 else { return nil }
    let cached = flags.reduce(0) { $0 + Int($1 & 1) }
    return (UInt64(min(size, cached * page)), UInt64(size))
  }
  /// Drops the file's clean pages from the cache, so that a file this app
  /// has just written does not look as if another program had read it.
  public static func evict(_ path: String) {
    let fd = open(path, O_RDONLY | O_NOFOLLOW)
    guard fd >= 0 else { return }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { return }
    let size = Int(info.st_size)
    guard let base = mmap(nil, size, PROT_READ, MAP_SHARED, fd, 0), base != MAP_FAILED else { return }
    msync(base, size, MS_INVALIDATE)
    munmap(base, size)
  }
  /// Share of the package's large files that is in the cache, 0…1.
  public static func residentShare(of package: ModelPackage, root: String) -> Double {
    var cached: UInt64 = 0, total: UInt64 = 0
    for member in package.members where member.stamp.size >= 16 << 20 {
      guard let r = resident(root + "/" + member.source) else { continue }
      cached += r.cached
      total += r.size
    }
    return total >= 64 << 20 ? Double(cached) / Double(total) : 0
  }
}

/// A running program that has a machine-learning runtime loaded and holds
/// a lot of memory: something that may have a model in memory.
public struct ModelRuntime: Hashable {
  public let pid: Int32, name: String, path: String, footprint: UInt64
}
public enum RuntimeScanner {
  /// Parts of library paths that mark an inference runtime.
  static let markers = ["libtorch", "/torch/", "/mlx/", "libmlx", "libllama", "libggml", "onnxruntime", "tensorflow", "safetensors", "/jax/"]
  private static let regionPathInfo2: Int32 = 22
  /// The app a process belongs to ("Vidgen Studio" for anything inside
  /// `Vidgen Studio.app`), or its own name.
  static func displayName(path: String, fallback: String) -> String {
    for part in path.split(separator: "/") where part.hasSuffix(".app") { return String(part.dropLast(4)) }
    return fallback
  }
  public static func scan(minimumFootprint: UInt64 = 1 << 30) -> [ModelRuntime] {
    var found = [ModelRuntime]()
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    var pids = [pid_t](repeating: 0, count: Int(count) + 64)
    let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    let own = getpid()
    for pid in pids.prefix(Int(max(0, filled))) where pid > 0 && pid != own {
      guard let footprint = InUseScanner.footprint(pid: pid), footprint >= minimumFootprint else { continue }
      var address: UInt64 = 0, steps = 0, marked = false
      var region = proc_regionwithpathinfo()
      let regionSize = Int32(MemoryLayout<proc_regionwithpathinfo>.size)
      while !marked, steps < 20_000, proc_pidinfo(pid, regionPathInfo2, address, &region, regionSize) == regionSize {
        steps += 1
        let path = withUnsafeBytes(of: &region.prp_vip.vip_path) { raw -> String in
          String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self).lowercased()
        }
        if markers.contains(where: { path.contains($0) }) { marked = true }
        let next = region.prp_prinfo.pri_address &+ region.prp_prinfo.pri_size
        if next <= address { break }
        address = next
      }
      guard marked else { continue }
      var nameBuffer = [CChar](repeating: 0, count: 256)
      proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
      var pathBuffer = [CChar](repeating: 0, count: 4096)
      proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
      let path = String(cString: pathBuffer)
      found.append(ModelRuntime(
        pid: pid, name: SystemSampler.label(pid: pid, fallback: displayName(path: path, fallback: String(cString: nameBuffer))),
        path: path, footprint: footprint))
    }
    return found
  }
  /// The runtimes most likely to hold a file at `path`: a program named after
  /// the model family comes first ("Vidgen Studio" for "vidgen-2.5"), then those
  /// installed nearest to it, then the larger ones.
  public static func ranked(_ runtimes: [ModelRuntime], for path: String) -> [ModelRuntime] {
    let target = path.split(separator: "/")
    func shared(_ runtime: ModelRuntime) -> Int {
      zip(runtime.path.split(separator: "/"), target).prefix { $0 == $1 }.count
    }
    let name = String(target.last ?? "")
    func kin(_ runtime: ModelRuntime) -> Int { akin(runtime, to: name) ? 1 : 0 }
    return runtimes.sorted { (kin($0), shared($0), $0.footprint) > (kin($1), shared($1), $1.footprint) }
  }
  /// The leading word of a model's name ("pix" for "Pix-Edit-2511"),
  /// or nothing when it does not start with a word.
  public static func family(_ name: String) -> String {
    let word = String(name.lowercased().prefix { $0.isLetter })
    return word.count >= 3 ? word : ""
  }
  /// Whether the program is named after the model's family.
  public static func akin(_ runtime: ModelRuntime, to name: String) -> Bool {
    let word = family(name)
    return !word.isEmpty && (runtime.name + runtime.path).lowercased().contains(word)
  }
  /// Whether a program that holds `own` open could plausibly also have loaded
  /// `name`, whose files nobody holds any more. A program busy with models of
  /// another family is not blamed for files that an earlier program left in
  /// the cache.
  public static func plausible(_ runtime: ModelRuntime, own: [String], for name: String) -> Bool {
    if own.isEmpty || akin(runtime, to: name) { return true }
    let word = family(name)
    return !word.isEmpty && own.contains { family($0) == word }
  }
}
