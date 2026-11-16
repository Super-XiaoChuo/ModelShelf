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

  /// For each wanted file that is in use: the names of the processes using it.
  public static func scan(_ wanted: Set<FileKey>, includeSelf: Bool = false) -> [FileKey: Set<String>] {
    guard !wanted.isEmpty else { return [:] }
    var found = [FileKey: Set<String>]()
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
      var address: UInt64 = 0
      var region = proc_regionwithpathinfo()
      let regionSize = Int32(MemoryLayout<proc_regionwithpathinfo>.size)
      var guardCount = 0
      while guardCount < 20_000,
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
      for key in hits { found[key, default: []].insert(name.isEmpty ? "进程 \(pid)" : name) }
    }
    return found
  }
  /// Process names using any member of the package, sorted.
  public static func users(of package: ModelPackage, in usage: [FileKey: Set<String>]) -> [String] {
    var names = Set<String>()
    for member in package.members {
      if let set = usage[FileKey(device: member.stamp.device, inode: member.stamp.inode)] {
        names.formUnion(set)
      }
    }
    return names.sorted()
  }
  public static func keys(of packages: [ModelPackage]) -> Set<FileKey> {
    Set(packages.flatMap { $0.members.map { FileKey(device: $0.stamp.device, inode: $0.stamp.inode) } })
  }
}
