import Foundation

/// A model brought back to the Mac whose NAS copy was kept: the same files
/// on both sides, proven by SHA-256 when the copy was made. Saved in
/// `copies.json`. It only counts while both sides still show exactly these
/// files with the recorded sizes and modification times.
public struct KeptCopy: Codable, Equatable {
  public struct File: Codable, Equatable {
    public var relative: String
    public var size: UInt64
    public var sha256: String
    public var macSeconds: Int64, macNanos: Int64
    public var nasSeconds: Int64, nasNanos: Int64
    public init(relative: String, size: UInt64, sha256: String, macSeconds: Int64, macNanos: Int64, nasSeconds: Int64, nasNanos: Int64) {
      self.relative = relative
      self.size = size
      self.sha256 = sha256
      self.macSeconds = macSeconds
      self.macNanos = macNanos
      self.nasSeconds = nasSeconds
      self.nasNanos = nasNanos
    }
  }
  public var macRoot: String
  public var nasRoot: String
  /// The same path inside both libraries.
  public var target: String
  public var flat: Bool
  public var files: [File]
  /// Folders inside the model (nil in records from before they were kept).
  public var directories: [String]? = nil
  /// The task that made the copy.
  public var job: String
  public var created: Date

  /// The record for a task that has just placed a model on the Mac and left
  /// the NAS files where they were. nil unless every file has its hash and
  /// its stamp on both sides.
  public static func from(_ job: TransferJob, macStamps: [String: Stamp]) -> KeptCopy? {
    guard job.keptSource == true, job.sourceSide == 1, job.package.spec.paths == [job.targetName] else { return nil }
    var files = [File]()
    for m in job.package.members {
      guard let hash = job.hashes[m.relative], let mac = macStamps[m.relative], mac.size == m.stamp.size else { return nil }
      files.append(File(
        relative: m.relative, size: m.stamp.size, sha256: hash, macSeconds: mac.seconds, macNanos: mac.nanos,
        nasSeconds: m.stamp.seconds, nasNanos: m.stamp.nanos))
    }
    guard !files.isEmpty else { return nil }
    return KeptCopy(
      macRoot: job.destination.id, nasRoot: job.source.id, target: job.targetName, flat: job.isFlat, files: files,
      directories: job.package.directories.map(\.relative).filter { !$0.isEmpty }.sorted(),
      job: job.id, created: Date())
  }
  /// Whether these two scanned packages are still exactly the recorded files.
  public func matches(mac: ModelPackage, nas: ModelPackage) -> Bool {
    guard mac.rootID == macRoot, nas.rootID == nasRoot, mac.target == target, nas.target == target,
      mac.spec.paths == [target], nas.spec.paths == [target],
      mac.spec.directory == !flat, nas.spec.directory == !flat,
      mac.issues.isEmpty, nas.issues.isEmpty,
      mac.members.count == files.count, nas.members.count == files.count
    else { return false }
    if let directories {
      let expected = Set(directories)
      guard Set(mac.directories.map(\.relative).filter { !$0.isEmpty }) == expected,
        Set(nas.directories.map(\.relative).filter { !$0.isEmpty }) == expected
      else { return false }
    }
    let macMembers = Dictionary(mac.members.map { ($0.relative, $0.stamp) }, uniquingKeysWith: { a, _ in a })
    let nasMembers = Dictionary(nas.members.map { ($0.relative, $0.stamp) }, uniquingKeysWith: { a, _ in a })
    for file in files {
      guard let m = macMembers[file.relative], let n = nasMembers[file.relative], m.regular, n.regular,
        m.size == file.size, n.size == file.size,
        m.seconds == file.macSeconds, m.nanos == file.macNanos,
        n.seconds == file.nasSeconds, n.nanos == file.nasNanos
      else { return false }
    }
    return true
  }
  /// Whether the two packages are at least the same files by name and size,
  /// so hashing both can show whether they are still the same copy.
  public func sameShape(mac: ModelPackage, nas: ModelPackage) -> Bool {
    mac.spec.paths == [target] && nas.spec.paths == [target] && mac.spec.directory == nas.spec.directory
      && mac.issues.isEmpty && nas.issues.isEmpty
      && mac.members.map { "\($0.relative)|\($0.stamp.size)" } == nas.members.map { "\($0.relative)|\($0.stamp.size)" }
      && Set(mac.directories.map(\.relative)) == Set(nas.directories.map(\.relative))
  }
  public var size: UInt64 { files.reduce(0) { $0 + $1.size } }
  public var hashes: [String: String] { Dictionary(files.map { ($0.relative, $0.sha256) }, uniquingKeysWith: { a, _ in a }) }
}
