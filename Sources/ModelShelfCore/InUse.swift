import Darwin
import Foundation

/// Identity of a file on a mounted volume.
public struct FileKey: Hashable {
  public let device: UInt64, inode: UInt64
  public init(device: UInt64, inode: UInt64) {
    self.device = device
    self.inode = inode
  }
}
/// A process that holds a file.
public struct ProcessUse: Hashable {
  public let pid: Int32, name: String
}
/// Finds which processes on this Mac currently hold given files, either
/// through an open descriptor or a memory mapping (model runners usually map
/// the weights and may close the descriptor afterwards).
///
/// Only processes of the current user can be inspected. A file used from
/// another computer through the NAS is not visible here.
public enum InUseScanner {
  /// Indexers and sync daemons touch every file briefly; they are not users.
  static let ignored: Set<String> = [
    "mds", "mds_stores", "mdworker", "mdworker_shared", "mdsync", "backupd", "bird", "cloudd",
    "fileproviderd", "revisiond", "QuickLookSatellite", "quicklookd", "fseventsd",
  ]
  private static let regionPathInfo2: Int32 = 22  // PROC_PIDREGIONPATHINFO2: vnode-backed regions only
  /// Whether the program at `path` is one of an iOS simulator's own system
  /// programs (inside the simulator's runtime). A running simulator has about
  /// 300 of them, and when the runtime has no shared library cache each maps
  /// the system libraries file by file (about 2,900 mappings each was
  /// measured): walking those took nearly all of a scan's time, minutes with
  /// several simulators open. They work on the simulator's own files, so their
  /// mappings are not walked; their open files are still looked at, and apps
  /// installed in a simulator are checked in full.
  static func simulatorSystem(path: String) -> Bool {
    path.contains(".simruntime/Contents/Resources/RuntimeRoot/")
  }

  /// For each wanted file that is in use: the names of the processes using it.
  public static func scan(_ wanted: Set<FileKey>, includeSelf: Bool = false) -> [FileKey: Set<String>] {
    scanProcesses(wanted, includeSelf: includeSelf).mapValues { Set($0.map(\.name)) }
  }
  /// Memory the process really occupies (what Activity Monitor shows), in bytes.
  public static func footprint(pid: Int32) -> UInt64? {
    var usage = rusage_info_v2()
    let result = withUnsafeMutablePointer(to: &usage) {
      $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
    }
    return result == 0 ? usage.ri_phys_footprint : nil
  }
  /// The keys of a package's files on its volume as mounted now. `device` is
  /// read from the library's root at the time: the scanner keeps every member
  /// on that volume, and the device number saved in a package may be from an
  /// earlier mount (see `Stamp`).
  public static func keys(of package: ModelPackage, device: UInt64) -> Set<FileKey> {
    Set(package.members.map { FileKey(device: device, inode: $0.stamp.inode) })
  }
  /// The processes using any member of the package (`device`: see `keys`).
  public static func processes(of package: ModelPackage, device: UInt64, in usage: [FileKey: Set<ProcessUse>])
    -> [ProcessUse]
  {
    var all = Set<ProcessUse>()
    for key in keys(of: package, device: device) {
      if let set = usage[key] { all.formUnion(set) }
    }
    return all.sorted { ($0.name, $0.pid) < ($1.name, $1.pid) }
  }
  /// Like `scan`, with the process ids.
  public static func scanProcesses(_ wanted: Set<FileKey>, includeSelf: Bool = false) -> [FileKey: Set<ProcessUse>] {
    scanProcesses(wanted, includeSelf: includeSelf, mappingsSkipped: simulatorSystem)
  }
  /// `mappingsSkipped` says, from a program's path, that its memory mappings
  /// need not be walked (see `simulatorSystem`).
  static func scanProcesses(_ wanted: Set<FileKey>, includeSelf: Bool, mappingsSkipped: (String) -> Bool)
    -> [FileKey: Set<ProcessUse>]
  {
    guard !wanted.isEmpty else { return [:] }
    var found = [FileKey: Set<ProcessUse>]()
    var pathBuffer = [CChar](repeating: 0, count: 4096)
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [:] }
    var pids = [pid_t](repeating: 0, count: Int(count) + 64)
    let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    let own = getpid()
    for pid in pids.prefix(Int(max(0, filled))) where pid > 0 && (includeSelf || pid != own) {
      var hits = Set<FileKey>()
      // Open descriptors.
      let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
      if bytes > 0 {
        let capacity = Int(bytes) / MemoryLayout<proc_fdinfo>.size + 16
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
        let got = proc_pidinfo(
          pid, PROC_PIDLISTFDS, 0, &fds, Int32(capacity * MemoryLayout<proc_fdinfo>.size))
        for fd in fds.prefix(Int(max(0, got)) / MemoryLayout<proc_fdinfo>.size)
        where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
          var info = vnode_fdinfo()
          let size = Int32(MemoryLayout<vnode_fdinfo>.size)
          guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEINFO, &info, size) == size else { continue }
          let key = FileKey(
            device: UInt64(info.pvi.vi_stat.vst_dev), inode: info.pvi.vi_stat.vst_ino)
          if wanted.contains(key) { hits.insert(key) }
        }
      }
      // File-backed memory mappings.
      let pathLength = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
      let walked = !mappingsSkipped(pathLength > 0 ? String(cString: pathBuffer) : "")
      var address: UInt64 = 0
      var region = proc_regionwithpathinfo()
      let regionSize = Int32(MemoryLayout<proc_regionwithpathinfo>.size)
      var guardCount = 0
      while walked, guardCount < 20_000,
        proc_pidinfo(pid, regionPathInfo2, address, &region, regionSize) == regionSize
      {
        guardCount += 1
        let stat = region.prp_vip.vip_vi.vi_stat
        let key = FileKey(device: UInt64(stat.vst_dev), inode: stat.vst_ino)
        if wanted.contains(key) { hits.insert(key) }
        let next = region.prp_prinfo.pri_address &+ region.prp_prinfo.pri_size
        if next <= address { break }
        address = next
      }
      guard !hits.isEmpty else { continue }
      var nameBuffer = [CChar](repeating: 0, count: 256)
      proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
      let name = String(cString: nameBuffer)
      if ignored.contains(name) { continue }
      // Named as the user knows it: the app or the environment, not "python3.12".
      let shown = SystemSampler.label(pid: pid, fallback: name.isEmpty ? "进程 \(pid)" : name)
      for key in hits {
        found[key, default: []].insert(ProcessUse(pid: pid, name: shown))
      }
    }
    return found
  }
  /// Process names using any member of the package, sorted (`device`: see `keys`).
  public static func users(of package: ModelPackage, device: UInt64, in usage: [FileKey: Set<String>]) -> [String] {
    var names = Set<String>()
    for key in keys(of: package, device: device) {
      if let set = usage[key] { names.formUnion(set) }
    }
    return names.sorted()
  }
}
