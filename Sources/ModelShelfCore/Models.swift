import CSafeFS
import CryptoKit
import Foundation

/// Interface language. Chinese unless the app switches it at launch; saved
/// records and scanner findings stay in Chinese and are translated for display.
public enum Lang {
  public static var english = false
}
/// The text for the current interface language.
public func L(_ zh: @autoclosure () -> String, _ en: @autoclosure () -> String) -> String {
  Lang.english ? en() : zh()
}

public enum ShelfError: Error, LocalizedError {
  case message(String)
  case posix(String, Int32)
  case paused, cancelled
  public var errorDescription: String? {
    switch self {
    case .message(let s): return s
    case .posix(let s, let n): return "\(s)：\(String(cString: strerror(n))) (\(n))"
    case .paused: return L("已暂停", "Paused")
    case .cancelled: return L("已取消", "Cancelled")
    }
  }
}
public func digestID(_ value: String) -> String {
  SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
}
public func relativeSafe(_ path: String) -> Bool {
  !path.isEmpty && !path.hasPrefix("/") && !path.utf8.contains(0)
    && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
      !$0.isEmpty && $0 != "." && $0 != ".."
    }
}
public func join(_ a: String, _ b: String) -> String { a.isEmpty ? b : a + "/" + b }
public func parentPath(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
public func bytesText(_ bytes: Int64) -> String {
  if bytes == 0 { return "0 bytes" }
  return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
/// What `lstat` said about one file or folder.
///
/// `device` is kept as read but never compared, not even by `==`. macOS
/// hands out device numbers when it mounts a volume, so they change after a
/// restart or a system update, when a disk is plugged in again and every time
/// a share is mounted, and saved stamps (in tasks, deletion records, caches)
/// outlive them. A saved stamp is compared with the same path read again
/// through its library, whose volume `LibraryRoot.openVerified` proves (volume
/// UUID or share), or through the folder the file was moved to (the Trash,
/// where the SHA-256 is compared as well). The scanner keeps out anything
/// mounted inside a library, so within it inode and type identify a file.
/// Only two stamps read at the same moment may compare `device` directly.
public struct Stamp: Codable, Equatable {
  public var device: UInt64, inode: UInt64, size: UInt64, seconds: Int64, nanos: Int64,
    mode: UInt32, links: UInt32
  public var regular: Bool { mode & 0o170000 == 0o100000 }
  public var directory: Bool { mode & 0o170000 == 0o040000 }
  public var symlink: Bool { mode & 0o170000 == 0o120000 }
  public var date: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1e9) }
  public static func == (a: Stamp, b: Stamp) -> Bool {
    a.sameFile(b) && a.links == b.links
  }
  public func sameFile(_ other: Stamp) -> Bool {
    inode == other.inode && size == other.size && seconds == other.seconds && nanos == other.nanos
      && mode == other.mode
  }
  /// For a file this task has just moved to another name. A mounted SMB share
  /// may derive inode numbers from the path and may restamp the modification
  /// time when a recently written file is renamed (both observed on a real
  /// NAS), so there only size and type are compared. Callers always pair this
  /// with a SHA-256 comparison before deleting anything.
  public func sameMovedFile(_ other: Stamp, smb: Bool) -> Bool {
    if !smb { return sameFile(other) }
    return size == other.size && (mode & 0o170000) == (other.mode & 0o170000)
  }
  /// Whether a copied file kept this modification time, allowing for the
  /// coarser timestamp resolution of network and FAT-style volumes.
  public func modifiedWithinTolerance(_ other: Stamp) -> Bool {
    abs((Double(seconds) + Double(nanos) / 1e9) - (Double(other.seconds) + Double(other.nanos) / 1e9)) < 2
  }
  public func sameIdentity(_ other: Stamp) -> Bool {
    inode == other.inode && (mode & 0o170000) == (other.mode & 0o170000)
  }
}
public struct VolumeInfo: Codable, Equatable {
  public var type: String, source: String, mount: String
  public var available: UInt64, total: UInt64
  /// The volume's own UUID. nil on network shares, on volumes that have none
  /// (some FAT disks), when it cannot be read, and in libraries saved before
  /// 0.10.1.
  public var uuid: String? = nil
}
public struct LibraryRoot: Codable, Equatable, Identifiable {
  public var id: String, path: String, stamp: Stamp, volume: VolumeInfo
  public var isSMB: Bool { volume.type == "smbfs" }
  /// Short label for choosing between saved locations: the share (or volume)
  /// name followed by the directory inside it.
  public var displayName: String {
    let inside = path.hasPrefix(volume.mount) ? String(path.dropFirst(volume.mount.count)) : ""
    let volumeName = isSMB
      ? (volume.source as NSString).lastPathComponent : (volume.mount as NSString).lastPathComponent
    let base = volumeName.isEmpty || volume.mount == "/" ? path : volumeName + inside
    return base.isEmpty ? path : base
  }
  public static func capture(_ path: String, id: String = UUID().uuidString) throws -> LibraryRoot {
    let canonical = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    let fs = try SafeRoot(path: canonical)
    return LibraryRoot(id: id, path: canonical, stamp: try fs.stamp(""), volume: try fs.volume())
  }
  /// Whether a live folder stamp and volume are still this library: the same
  /// folder inode, volume type, mount point (a mounted snapshot of the same
  /// disk has the same UUID and inodes, but another mount point) and source
  /// (the share on SMB), and on a disk of this Mac the same volume UUID.
  /// Device numbers are never compared (see `Stamp`). A disk's device node
  /// (`/dev/diskNsM`) is numbered when it is attached too, so where a UUID
  /// proves the volume one device node may stand for another. A library saved
  /// without a UUID is matched by the rest, and the app records the UUID; a
  /// UUID that was recorded must be read again.
  public func identifies(_ current: Stamp, on vol: VolumeInfo) -> Bool {
    guard stamp.sameIdentity(current), vol.type == volume.type, vol.mount == volume.mount else { return false }
    guard let saved = volume.uuid, !isSMB else { return vol.source == volume.source }
    let renumbered = vol.source.hasPrefix("/dev/disk") && volume.source.hasPrefix("/dev/disk")
    return saved == vol.uuid && (vol.source == volume.source || renumbered)
  }
  public func openVerified() throws -> SafeRoot {
    let fs = try SafeRoot(path: path)
    guard identifies(try fs.stamp(""), on: try fs.volume()) else {
      throw ShelfError.message("未连接或库身份已变化：\(path)。请挂载原共享；挂载点更名时在设置重新选择并核对共享。")
    }
    return fs
  }
  /// This library as it is now on its volume (same id and path), for
  /// recording the UUID of a library saved without one. nil when it is not
  /// this library any more.
  public func current() -> LibraryRoot? {
    guard let fs = try? SafeRoot(path: path), let live = try? fs.stamp(""), let vol = try? fs.volume(),
      identifies(live, on: vol)
    else { return nil }
    return LibraryRoot(id: id, path: path, stamp: live, volume: vol)
  }
  // This is an eligibility check, not proof of a live mount. The transfer engine
  // still calls openVerified on the selected root before reading or writing it.
  public func canRebind(to selected: LibraryRoot) -> Bool {
    if path == selected.path, identifies(selected.stamp, on: selected.volume) {
      return true
    }
    guard isSMB, selected.isSMB, volume.source == selected.volume.source,
      stamp.sameIdentity(selected.stamp),
      path == volume.mount || path.hasPrefix(volume.mount + "/"),
      selected.path == selected.volume.mount || selected.path.hasPrefix(selected.volume.mount + "/")
    else { return false }
    return String(path.dropFirst(volume.mount.count))
      == String(selected.path.dropFirst(selected.volume.mount.count))
  }
  public static func validatePair(_ a: LibraryRoot, _ b: LibraryRoot) throws {
    let refusal = ShelfError.message(L("本地与 NAS 库不能相同、互相嵌套或指向同一目录。", "The Mac and NAS folders cannot be the same or inside one another."))
    guard a.path != b.path, !a.path.hasPrefix(b.path + "/"), !b.path.hasPrefix(a.path + "/") else { throw refusal }
    let af = try a.openVerified()
    let bf = try b.openVerified()
    let currentA = try af.stamp("")
    let currentB = try bf.stamp("")
    // Both read just now, so here the device numbers can be compared.
    guard !(currentA.device == currentB.device && currentA.inode == currentB.inode) else { throw refusal }
    let ab = ms_has_ancestor(af.fd, currentB.device, currentB.inode)
    let ba = ms_has_ancestor(bf.fd, currentA.device, currentA.inode)
    guard ab == 0, ba == 0 else { throw ShelfError.message("真实目录层级重叠或无法核验；不能配置为两侧库") }
    if a.isSMB && b.isSMB && a.volume.source.lowercased() == b.volume.source.lowercased() {
      let ar = String(a.path.dropFirst(a.volume.mount.count)).lowercased()
      let br = String(b.path.dropFirst(b.volume.mount.count)).lowercased()
      if ar == br || ar.hasPrefix(br + "/") || br.hasPrefix(ar + "/") {
        throw ShelfError.message("两侧指向同一 SMB 共享内的重叠路径")
      }
    }
  }
}
public struct Member: Codable, Equatable {
  public var source: String, relative: String, stamp: Stamp
}
public struct PackageDirectory: Codable, Equatable {
  public var source: String, relative: String, stamp: Stamp
}
public struct PackageSpec: Codable, Equatable {
  public var name: String, paths: [String], directory: Bool, confirmed: Bool
  public init(name: String, paths: [String], directory: Bool, confirmed: Bool = false) {
    self.name = name
    self.paths = paths
    self.directory = directory
    self.confirmed = confirmed
  }
}
public struct ModelPackage: Codable, Identifiable {
  public var id: String, rootID: String, spec: PackageSpec, kind: String, members: [Member],
    directories: [PackageDirectory], issues: [String]
  public var name: String { spec.name }
  /// Where the package belongs inside a library: its name under the same
  /// folders it was found in, so a model keeps its place on both sides.
  public var target: String { join(parentPath(spec.paths.first ?? ""), spec.name) }
  /// The folders it sits in ("image/loras"), empty at the top of the library.
  public var folder: String { parentPath(spec.paths.first ?? "") }
  public var size: UInt64 { members.reduce(0) { $0 + $1.stamp.size } }
  public var modified: Date {
    members.map(\.stamp.date).max() ?? directories.map(\.stamp.date).max()
      ?? Date(timeIntervalSince1970: 0)
  }
  public var movable: Bool { issues.isEmpty }
  /// A folder holding nothing but hidden files (a download cache, .DS_Store)
  /// is not a model: typically a sorting folder (video/, loras/) whose models
  /// have all been moved away. It is left on disk and not shown.
  public var leftover: Bool {
    spec.directory && issues.isEmpty
      && members.allSatisfy { $0.relative.split(separator: "/").contains { $0.hasPrefix(".") } }
  }
}
public enum JobState: String, Codable {
  case queued, preflight, copying, verifying, publishing, cleaning, completed, paused, failed,
    sourceChanged, cancelled, cleanupPending, temporaryCleanupPending, publicationUnknown
  public var label: String {
    switch self {
    case .queued: return L("排队", "Queued")
    case .preflight: return L("检查中", "Checking")
    case .copying: return L("复制中", "Copying")
    case .verifying: return L("校验中", "Verifying")
    case .publishing: return L("入库中", "Placing")
    case .cleaning: return L("删除原文件", "Deleting originals")
    case .completed: return L("完成", "Done")
    case .paused: return L("已暂停", "Paused")
    case .failed: return L("失败", "Failed")
    case .sourceChanged: return L("原文件有变化", "Originals changed")
    case .cancelled: return L("已取消", "Cancelled")
    case .cleanupPending: return L("已入库 · 原文件待删除", "Placed · originals pending deletion")
    case .temporaryCleanupPending: return L("临时文件待清理", "Temporary files to clean")
    case .publicationUnknown: return L("结果待核对", "Result needs checking")
    }
  }
  public var terminal: Bool { self == .completed || self == .cancelled }
}
public struct TransferJob: Codable, Identifiable {
  public var id = UUID().uuidString
  public var token = UUID().uuidString
  public var source: LibraryRoot, destination: LibraryRoot, package: ModelPackage,
    targetName: String
  public var state: JobState = .queued, error: String? = nil
  public var sourceSide: Int? = nil
  /// The tool that asked for this move through the control interface (for
  /// example "Claude Code"); nil when the user started it in the window.
  public var requestedBy: String? = nil
  public var smb: SMBTransferBinding? = nil
  /// NAS → Mac with the NAS files left in place (decided when the task is
  /// created, from the setting and the free space on the NAS then).
  public var keptSource: Bool? = nil
  /// The Mac members' stamps once placed, for the record of the kept copy.
  public var keptStamps: [String: Stamp]? = nil
  /// Mac → NAS where the NAS already has the same files (a kept copy): only
  /// the Mac files are checked against the recorded SHA-256 and removed.
  public var release: Bool?
  /// The record of the kept copy has been written (a crash before that is
  /// repaired from the task at the next launch).
  public var keptRecorded: Bool? = nil
  public var hashes: [String: String] = [:], cleaned: [String] = [], reused: [String] = []
  public var published: Bool = false, publishIntent: Bool = false
  public var payloadStamp: Stamp? = nil
  /// Identity of the package directory this task created exclusively on a
  /// volume without exclusive rename. Set and persisted before any verified
  /// member is moved into it; nil for exclusive-rename publication.
  public var claimStamp: Stamp? = nil
  /// The directory identity that proves the final target belongs to this task.
  public var finalIdentity: Stamp? { claimStamp ?? payloadStamp }
  /// A package that is one loose file is published as that file, at the same
  /// place in the other library, not wrapped in a folder of its name. Decided
  /// when the task is created; tasks saved by earlier versions keep nil.
  public var flat: Bool? = nil
  public var isFlat: Bool { flat == true && package.members.count == 1 }
  /// What is moved to the final name: the payload folder, or the one file in it.
  public var staged: String { isFlat ? join(payload, package.members[0].relative) : payload }
  /// Where a member is once published.
  public func published(_ member: Member) -> String {
    isFlat ? targetName : join(targetName, member.relative)
  }
  public var completedBytes: UInt64 = 0, rate: Double = 0, copySeconds: Double = 0,
    verifySeconds: Double = 0
  // Display-only checkpoints. They never authorize reuse or byte-range resume;
  // durable hashes and live source/target validation remain authoritative.
  public var currentMember: String? = nil
  public var currentMemberBytes: UInt64? = nil
  /// While the copy is read back and checked: how much has been checked.
  /// Display only, like the two above.
  public var verifiedBytes: UInt64? = nil
  /// false: a fast move; some files were confirmed only by size and
  /// modification time after being written, not read back (nil: all were).
  public var readBack: Bool? = nil
  public var created = Date(), updated = Date()
  public var incoming: String { ".modelshelf-incoming/\(id)" }
  public var payload: String { incoming + "/payload" }
  public var quarantine: String { ".modelshelf-cleanup/\(id)" }
  public var finalPath: String { join(destination.path, targetName) }
  /// Scheduling keeps a resumed published task queued until work begins.
  /// Presentation must distinguish that cleanup queue from a fresh copy queue;
  /// this label never changes journal state or authorizes source deletion.
  /// Leaves the originals in place at the end: only while the model lands
  /// at the same path it came from.
  public var keepsSource: Bool { keptSource == true && package.spec.paths == [targetName] }
  public func displayStateLabel(active: Bool) -> String {
    if published && state == .queued && keepsSource {
      return active ? L("核对目标", "Checking destination") : L("等待收尾（原文件保留）", "Waiting to finish (originals kept)")
    }
    if published && state == .queued && release == true {
      return active ? L("核对 NAS 上的副本", "Checking the NAS copy") : L("等待核对并删除 Mac 上的", "Waiting to check and delete the Mac copy")
    }
    if published && state == .queued {
      return active ? L("核对目标", "Checking destination") : L("等待删除原文件", "Waiting to delete originals")
    }
    return state.label
  }
  public var recoveryPolicyDescription: String {
    "恢复时先核对两侧目录身份；已完成成员重新核对源与目标 SHA-256 后复用，未完成成员从头重传。"
  }
  public var memberProgressDescription: String? {
    guard let member = currentMember else { return nil }
    let amount = currentMemberBytes.map { bytesText(Int64(clamping: $0)) } ?? L("未记录", "unknown")
    return L("当前文件：\(member) · 已复制 \(amount)", "Current file: \(member) · \(amount) copied")
  }
  public func direction(localID: String?, remoteID: String?) -> String {
    if let sourceSide { return sourceSide == 0 ? "Mac → NAS" : "NAS → Mac" }
    // Legacy journals did not store the UI side. Infer only from a matching
    // endpoint; changing both libraries must never reverse a historical job.
    if source.id == localID || destination.id == remoteID { return "Mac → NAS" }
    if source.id == remoteID || destination.id == localID { return "NAS → Mac" }
    return "源库 → 目标库"
  }
  public func blocks(_ candidate: ModelPackage) -> Bool {
    guard !state.terminal else { return false }
    if package.id == candidate.id { return true }
    if candidate.rootID == destination.id {
      return candidate.spec.paths.contains { p in
        p == targetName || p.hasPrefix(targetName + "/") || targetName.hasPrefix(p + "/")
      }
    }
    if candidate.rootID == source.id {
      return candidate.spec.paths.contains { p in
        package.spec.paths.contains { s in p == s || p.hasPrefix(s + "/") || s.hasPrefix(p + "/") }
      }
    }
    return false
  }
  public init(
    source: LibraryRoot, destination: LibraryRoot, package: ModelPackage, targetName: String? = nil
  ) {
    self.source = source
    self.destination = destination
    self.package = package
    self.targetName = targetName ?? package.target
    flat = !package.spec.directory && package.members.count == 1 && package.directories.isEmpty
  }
}
public struct Configuration: Codable {
  public var local: LibraryRoot?, remote: LibraryRoot?, smbURL: String = "",
    registrations: [String: [PackageSpec]] = [:]
  public var smbEndpoint: SMBEndpoint? = nil
  public var smbNamespace: SMBNamespaceIdentity? = nil
  /// Every NAS-side library the user has added (for example one directory on
  /// an SSD volume and one on an HDD volume). `remote` is the one currently
  /// shown and used as the destination of new moves.
  public var remoteLocations: [LibraryRoot]? = nil
  /// true: hash the published target and the source once more before every
  /// source cleanup. Default (nil/false): confirm by size and modification
  /// time that nothing changed since the SHA-256 verification of this run.
  public var strictRecheck: Bool? = nil
  /// true ("fast moves"): files just written are not read back; the check
  /// only confirms their size and modification time (see TransferEngine.readBack).
  /// Default (nil/false): every file is read back and hashed. Ignored with
  /// strictRecheck.
  public var fastMoves: Bool? = nil
  /// true: leave what the app deletes on the NAS in the share's recycle bin.
  /// Default (nil/false): also remove the recycled copies, so the space is freed.
  public var nasRecycle: Bool? = nil
  /// What AI tools and the command line may do through the control socket:
  /// "off", "read", "fetch" (default when nil) or "all".
  public var aiAccess: String? = nil
  /// What happens to the NAS copy when a model is brought back to the Mac:
  /// "delete", "roomy" (default when nil: kept while the NAS has room) or "keep".
  public var nasCopies: String? = nil
  /// How often to look for newer versions on Hugging Face: "off" (default
  /// when nil), "daily" or "weekly".
  public var updateChecks: String? = nil
  public var savedRemotes: [LibraryRoot] {
    var all = remoteLocations ?? []
    if let remote, !all.contains(where: { $0.id == remote.id }) { all.append(remote) }
    return all
  }
  public init() {}
}
