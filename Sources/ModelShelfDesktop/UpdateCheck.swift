import CryptoKit
import Foundation
import ModelShelfControl
import ModelShelfCore

/// What the update check knows, saved as `updates.json`. Models are known by
/// their place inside the library (`target`), the same on both sides.
public struct UpdateBook: Codable, Equatable {
  public struct Entry: Codable, Equatable {
    public var source: ModelSource?
    /// The commit of the download record when the source was looked for.
    public var commit: String?
    public var tried: Date?
    /// For loose files: the folder `--local-dir` pointed at and the file's
    /// path in the repository, for the download command.
    public var localDir: String?
    public var repoPath: String?
  }
  public var lastCheck: Date?
  public var sources: [String: Entry] = [:]
  public var findings: [String: [UpdateFinding]] = [:]
  /// `UpdateFinding.ignoreKey`s the user chose to ignore.
  public var ignored: [String] = []
  public init() {}
}

/// SHA-256 of files this app has moved, by the model's place, the file in it,
/// its size and modification time (kept by a move), so the update check can
/// compare files whose download left no record.
public final class KnownHashes {
  private let store: JournalStore
  private var values: [String: String]
  /// Written after moves on the operations queue, read by the update check.
  private let lock = NSLock()
  public init(store: JournalStore) {
    self.store = store
    values = (try? store.read([String: String].self, name: "hashes.json")) ?? [:]
  }
  /// Keyed without the time, which a move keeps only to within 2 seconds;
  /// the value is "<sha256>|<seconds>".
  static func key(_ target: String, _ member: Member) -> String {
    "\(target)/\(member.relative)|\(member.stamp.size)"
  }
  public func record(_ job: TransferJob) {
    lock.lock()
    defer { lock.unlock() }
    var changed = false
    for m in job.package.members {
      guard let hash = job.hashes[m.relative] else { continue }
      values[Self.key(job.targetName, m)] = hash + "|\(m.stamp.seconds)"
      changed = true
    }
    guard changed else { return }
    if values.count > 50_000 { values = [:] }
    try? store.save(values, name: "hashes.json")
  }
  public func hash(_ package: ModelPackage, _ member: Member) -> String? {
    lock.lock()
    defer { lock.unlock() }
    guard let value = values[Self.key(package.target, member)] else { return nil }
    let parts = value.split(separator: "|")
    guard parts.count == 2, let seconds = Int64(parts[1]), abs(seconds - member.stamp.seconds) <= 2 else { return nil }
    return String(parts[0])
  }
}

public enum UpdateChecker {
  /// One model to look at.
  public struct Item {
    public var package: ModelPackage
    public var read: (String) -> Data?
    public var known: (Member) -> String?
    public init(package: ModelPackage, read: @escaping (String) -> Data?, known: @escaping (Member) -> String?) {
      self.package = package
      self.read = read
      self.known = known
    }
  }
  static let retryAfter: TimeInterval = 30 * 86400

  /// Identifies each model and checks it; returns the new book. Findings of
  /// a model whose check failed for a network reason are kept from before.
  public static func run(_ items: [Item], book old: UpdateBook, client: HFClient, now: Date = Date()) -> UpdateBook {
    var book = old
    var families = [String: UpdateFinding?]()
    var checked = Set<String>()
    for item in items {
      let package = item.package, target = package.target
      guard !checked.contains(target) else { continue }
      checked.insert(target)
      let local = HFLocal.read(package, read: item.read)
      var entry = book.sources[target] ?? UpdateBook.Entry()
      if entry.source?.how != "manual", let commit = local.commit {
        let known = entry.source?.commit == commit
        let recentlyFailed = entry.source == nil && entry.commit == commit
          && now.timeIntervalSince(entry.tried ?? .distantPast) < retryAfter
        if !known && !recentlyFailed {
          if let source = try? identify(package, local: local, commit: commit, client: client) {
            entry = UpdateBook.Entry(source: source, commit: commit, tried: now)
          } else if client.budget > 0 {
            entry = UpdateBook.Entry(source: nil, commit: commit, tried: now)
          }
        }
      }
      if !package.spec.directory {
        entry.localDir = local.localDir
        entry.repoPath = package.spec.paths.first.flatMap { local.paths[$0] }
      }
      book.sources[target] = entry
      guard var source = entry.source else {
        book.findings[target] = nil
        continue
      }
      do {
        var findings = try check(package, local: local, source: source, known: item.known, read: item.read, client: client)
        // A source set by hand counts once a file matched the repository.
        if source.how == "manual", source.verified != true, let matched = findings.first?.matched {
          source.verified = matched
          entry.source = source
          book.sources[target] = entry
        }
        findings = findings.map { var f = $0; f.matched = nil; return f }
        let name = String(source.repo.split(separator: "/").last ?? "")
        let extensions = Set(local.files.keys.filter(HFLocal.isWeight).map { ($0 as NSString).pathExtension.lowercased() })
        if let shape = NameShape.parse(name) {
          let key = "repo:" + source.repo.lowercased()
          if families[key] == nil {
            families[key] = try? newer(than: source.repo, shape: shape, client: client, extensions: extensions, kind: .newerRepo)
          }
          if let found = families[key] ?? nil { findings.append(found) }
        }
        for upstream in source.upstream.prefix(2) where upstream.lowercased() != source.repo.lowercased() {
          guard let shape = NameShape.parse(String(upstream.split(separator: "/").last ?? "")) else { continue }
          let key = "up:" + upstream.lowercased()
          if families[key] == nil { families[key] = try? newer(than: upstream, shape: shape, client: client, extensions: nil, kind: .upstreamNewer) }
          if let found = families[key] ?? nil { findings.append(found) }
        }
        book.findings[target] = findings
      } catch HFClient.Failure.loginNeeded {
        book.findings[target] = [UpdateFinding(kind: .loginNeeded, repo: source.repo)]
      } catch HFClient.Failure.notFound {
        book.findings[target] = []
      } catch {
        // Offline or out of requests: keep what was found before.
      }
    }
    // Forget models that are gone from both libraries.
    let present = Set(items.map(\.package.target))
    book.findings = book.findings.filter { present.contains($0.key) }
    book.lastCheck = now
    return book
  }

  static func identify(_ package: ModelPackage, local: LocalDownload, commit: String, client: HFClient) throws -> ModelSource? {
    let folder = package.spec.directory ? package.name : ((package.name as NSString).deletingPathExtension)
    var tried = Set<String>()
    func attempt(_ repo: String) throws -> ModelSource? {
      guard tried.insert(repo.lowercased()).inserted else { return nil }
      guard let id = try client.confirm(repo, commit: commit) else { return nil }
      return ModelSource(repo: id, commit: commit, how: "download-record", upstream: local.upstream)
    }
    // Only names from the model card are tried; the folder name only ranks them.
    for repo in HFLocal.candidates(folder: folder, mentioned: local.mentioned) {
      if let found = try attempt(repo) { return found }
    }
    return nil
  }

  /// The file name without its weight extension ("…-0.9.8-dev").
  static func stem(_ path: String) -> String {
    let name = (path as NSString).lastPathComponent
    return HFLocal.isWeight(name) ? (name as NSString).deletingPathExtension : name
  }

  /// The git blob id of a small file, as Hugging Face gives for files not
  /// kept in LFS.
  static func blob(_ data: Data) -> String {
    var bytes = Data("blob \(data.count)\u{0}".utf8)
    bytes.append(data)
    return Insecure.SHA1.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
  }

  static func check(
    _ package: ModelPackage, local: LocalDownload, source: ModelSource, known: (Member) -> String?,
    read: (String) -> Data? = { _ in nil }, client: HFClient
  ) throws -> [UpdateFinding] {
    let info = try client.info(source.repo)
    let gated: Bool? = info.gated ? true : nil
    let commit = local.commit ?? source.commit
    if commit == info.sha {
      var f = UpdateFinding(kind: .current, repo: info.id, commit: info.sha, date: info.lastModified)
      f.gated = gated
      f.matched = true
      return [f]
    }
    // Downloaded from another branch (--revision fp16) and still its tip.
    if let commit, let branches = try? client.branches(info.id), let branch = branches.first(where: { $0.value == commit && $0.key != "main" }) {
      var f = UpdateFinding(kind: .current, repo: info.id, commit: commit, date: nil, comparedBy: "branch")
      f.files = [branch.key]
      f.gated = gated
      f.matched = true
      return [f]
    }
    let remote = Dictionary(info.siblings.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
    // SHA-256 this app computed itself, and git blob ids of small files, by
    // the file's path in the repository.
    var computed = [String: String](), blobs = [String: String]()
    for m in package.members where !HFLocal.hidden(m.relative) {
      var path = local.paths[m.source] ?? (package.spec.directory ? m.relative : (m.source as NSString).lastPathComponent)
      if let prefix = local.prefix, path.hasPrefix(prefix + "/") { path = String(path.dropFirst(prefix.count + 1)) }
      if let hash = known(m) { computed[path] = hash }
      if m.stamp.size < 4 * 1024 * 1024, local.files[path]?.blob == nil, remote[path]?.sha256 == nil, remote[path]?.blob != nil,
        let data = read(m.source)
      {
        blobs[path] = blob(data)
      }
    }
    var content = [String](), documents = [String](), removed = [String]()
    var sizeOnly = false, matched = false
    var after: UInt64 = 0
    for (path, file) in local.files.sorted(by: { $0.key < $1.key }) {
      guard let r = remote[path] else {
        if HFLocal.isWeight(path) { after += file.size }
        if !HFLocal.isDocument(path) { removed.append(path) }
        continue
      }
      let same: Bool
      if let sha = file.sha256 ?? computed[path], let theirs = r.sha256 {
        same = sha.lowercased() == theirs.lowercased()
        if same && HFLocal.isWeight(path) { matched = true }
      } else if let blob = file.blob ?? blobs[path], let theirs = r.blob {
        same = blob == theirs
      } else {
        same = r.size == nil || r.size == file.size
        // Equal sizes say little: a retrained checkpoint keeps its size.
        if !HFLocal.isDocument(path) && same { sizeOnly = true }
        if same && HFLocal.isWeight(path) && r.size != nil { matched = true }
      }
      if HFLocal.isWeight(path) { after += r.size ?? file.size }
      if !same { if HFLocal.isDocument(path) { documents.append(path) } else { content.append(path) } }
    }
    var findings = [UpdateFinding]()
    if !content.isEmpty {
      var f = UpdateFinding(
        kind: .updated, repo: info.id, commit: info.sha, date: info.lastModified, files: content, bytes: after,
        comparedBy: content.allSatisfy({ local.files[$0]?.sha256 != nil || computed[$0] != nil || local.files[$0]?.blob != nil || blobs[$0] != nil }) ? "hash" : "size")
      f.removed = removed.isEmpty ? nil : removed
      f.gated = gated
      findings.append(f)
    }
    // A newer weight file next to one the user has ("…-0.9.8-dev" after "…-0.9.7-dev").
    var newest = [String: (HFClient.Sibling, NameShape)]()
    for r in info.siblings where local.files[r.path] == nil && HFLocal.isWeight(r.path) {
      guard let theirs = NameShape.parse(stem(r.path)) else { continue }
      for mine in local.files.keys where HFLocal.isWeight(mine) && parentPath(mine) == parentPath(r.path) {
        guard let shape = NameShape.parse(stem(mine)), theirs.isNewer(than: shape) else { continue }
        if let best = newest[mine], !theirs.isNewer(than: best.1) { continue }
        newest[mine] = (r, theirs)
      }
    }
    for (_, (file, _)) in newest.sorted(by: { $0.key < $1.key }) where !findings.contains(where: { $0.files == [file.path] }) {
      var f = UpdateFinding(
        kind: .newerFile, repo: info.id, commit: info.sha, date: info.lastModified, files: [file.path], bytes: file.size)
      f.gated = gated
      findings.append(f)
    }
    if findings.isEmpty {
      var f = UpdateFinding(
        kind: documents.isEmpty ? .current : .docsOnly, repo: info.id, commit: info.sha, date: info.lastModified,
        files: documents, comparedBy: sizeOnly ? "size" : "hash")
      f.gated = gated
      findings.append(f)
    }
    findings[0].matched = matched
    return findings
  }

  /// A repository of the same author whose name differs only by a higher
  /// version number. A guess from names, never certain.
  static func newer(than repo: String, shape: NameShape, client: HFClient, extensions: Set<String>?, kind: UpdateFinding.Kind) throws -> UpdateFinding? {
    let author = String(repo.split(separator: "/")[0])
    guard shape.search.count >= 2 else { return nil }
    let listed = try client.search(shape.search, author: author, limit: 100)
    var best: (HFClient.Listed, NameShape)?
    for item in listed {
      guard let theirs = NameShape.parse(String(item.id.split(separator: "/").last ?? "")), theirs.isNewer(than: shape) else { continue }
      if let current = best, !theirs.isNewer(than: current.1) { continue }
      best = (item, theirs)
    }
    guard let (found, _) = best else { return nil }
    var bytes: UInt64?, commit: String?, date = found.createdAt, gated: Bool?
    if let extensions, let info = try? client.info(found.id) {
      bytes = info.weightsBytes(like: extensions)
      commit = info.sha
      date = info.createdAt ?? info.lastModified ?? date
      gated = info.gated ? true : nil
    }
    var f = UpdateFinding(kind: kind, repo: found.id, commit: commit, date: date, bytes: bytes)
    f.gated = gated
    return f
  }
}

/// The app's suggestion for one model, from fixed rules.
public enum Advisor {
  public struct Input {
    public var findings: [UpdateFinding]
    public var usage: UsageSummary
    public var usageSince: Date
    public var hardware: HardwareInfo
    /// Weights of the model now.
    public var weightsBytes: UInt64
    /// Free space on the Mac above the floor.
    public var macRoom: UInt64?
    public var onMac: Bool
    /// Where the model is, or would go, on the Mac.
    public var macPath: String?
    public var macLibrary: String?
    public var target: String
    public var flat: Bool
    /// A "<commit>/" folder level inside the model, as some tools lay it out.
    public var nested: Bool
    /// Large models on the Mac not used for 30 days, largest first.
    public var idleOnMac: [String]
    public var now: Date
    /// The source is known to be right (a download record, or a file matched).
    public var verified: Bool
    /// The NAS keeps the same files (kept when it was brought back).
    public var hasTwin: Bool
    /// For loose files: the folder `--local-dir` pointed at, in the library,
    /// and the file's path in the repository.
    public var localDir: String?
    public var repoPath: String?
    public init(
      findings: [UpdateFinding], usage: UsageSummary, usageSince: Date, hardware: HardwareInfo, weightsBytes: UInt64,
      macRoom: UInt64?, onMac: Bool, macPath: String?, macLibrary: String?, target: String, flat: Bool, nested: Bool,
      idleOnMac: [String], now: Date = Date(), verified: Bool = true, hasTwin: Bool = false, localDir: String? = nil,
      repoPath: String? = nil
    ) {
      self.verified = verified
      self.hasTwin = hasTwin
      self.localDir = localDir
      self.repoPath = repoPath
      self.findings = findings
      self.usage = usage
      self.usageSince = usageSince
      self.hardware = hardware
      self.weightsBytes = weightsBytes
      self.macRoom = macRoom
      self.onMac = onMac
      self.macPath = macPath
      self.macLibrary = macLibrary
      self.target = target
      self.flat = flat
      self.nested = nested
      self.idleOnMac = idleOnMac
      self.now = now
    }
  }
  static func gb(_ bytes: UInt64) -> String {
    let value = Double(bytes) / 1_000_000_000
    return value >= 10 ? String(format: "%.0f GB", value) : String(format: "%.1f GB", value)
  }
  static func days(_ from: Date, _ to: Date) -> Int { max(0, Int(to.timeIntervalSince(from) / 86400)) }
  static func quote(_ path: String) -> String {
    "\"" + path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
      .replacingOccurrences(of: "$", with: "\\$").replacingOccurrences(of: "`", with: "\\`") + "\""
  }
  static func describe(_ f: UpdateFinding) -> String {
    let date = f.date.map { UsageLog.day($0) }
    switch f.kind {
    case .updated:
      let names = f.files.prefix(2).map { ($0 as NSString).lastPathComponent }.joined(separator: L("、", ", "))
      let more = f.files.count > 2 ? L(" 等 \(f.files.count) 个文件", " and \(f.files.count - 2) more") : ""
      let by = f.comparedBy == "size" ? L("（按文件大小判断）", " (judged by file size)") : ""
      return L("\(f.repo) \(date.map { "在 \($0) " } ?? "")有新提交，\(names)\(more)有变化\(by)",
        "\(f.repo) has a newer commit\(date.map { " (\($0))" } ?? ""): \(names)\(more) changed\(by)")
    case .newerFile:
      let name = (f.files.first.map { ($0 as NSString).lastPathComponent }) ?? ""
      return L("\(f.repo) 里有更新版本的文件 \(name)\(f.bytes.map { "（\(gb($0))）" } ?? "")",
        "\(f.repo) has a newer file \(name)\(f.bytes.map { " (\(gb($0)))" } ?? "")")
    case .newerRepo:
      return L("同一作者有看起来更新的版本 \(f.repo)\(date.map { "（\($0)）" } ?? "")，按名字推测",
        "The same author has what looks like a newer version, \(f.repo)\(date.map { " (\($0))" } ?? ""), guessed from the name")
    case .upstreamNewer:
      return L("它的上游有看起来更新的版本 \(f.repo)，可能还没有对应的转换版本",
        "The model it was made from has what looks like a newer version, \(f.repo); a converted version may not exist yet")
    case .docsOnly: return L("只有说明文件更新", "Only the documents changed")
    case .current: return L("已是最新", "Up to date")
    case .loginNeeded: return L("\(f.repo) 需要登录 Hugging Face 才能查", "\(f.repo) needs a Hugging Face sign-in to check")
    }
  }
  public static func advise(_ input: Input) -> UpgradeAdvice? {
    guard let primary = input.findings.first(where: \.certain)
      ?? input.findings.first(where: { $0.kind == .newerRepo })
      ?? input.findings.first(where: { $0.kind == .upstreamNewer })
    else { return nil }
    var reasons = [describe(primary)]
    let now = input.now
    let u = input.usage
    // Only days on which the app was running say anything about use.
    let tracked = u.daysSampled90 ?? days(input.usageSince, now)
    let fetchedRecently = u.lastFetched.map { now.timeIntervalSince($0) < 30 * 86400 } ?? false
    let recent = u.daysUsed30 > 0 || fetchedRecently
    if u.daysUsed30 > 0, let last = u.lastUsed {
      let ago = days(last, now)
      let app = u.apps.first.map { L("，\($0)", ", \($0)") } ?? ""
      reasons.append(L("近 30 天用了 \(u.daysUsed30) 天，上次\(ago == 0 ? "是今天" : " \(ago) 天前")\(app)",
        "Used on \(u.daysUsed30) of the last 30 days, last \(ago == 0 ? "today" : "\(ago) days ago")\(app)"))
    } else if fetchedRecently {
      reasons.append(L("近 30 天搬回过 Mac", "Brought back to the Mac in the last 30 days"))
    } else if tracked < 30 {
      reasons.append(L("使用记录不足（近 90 天里 ModelShelf 只开着 \(tracked) 天），还看不出常不常用", "Not enough usage recorded (ModelShelf ran on only \(tracked) of the last 90 days)"))
    } else if u.daysUsed90 > 0 {
      reasons.append(L("近 30 天没用过，近 90 天用过 \(u.daysUsed90) 天", "Not used in the last 30 days; used on \(u.daysUsed90) of the last 90"))
    } else {
      reasons.append(L("近 90 天里记录到的 \(tracked) 天都没用过", "Not used on any of the \(tracked) days recorded in the last 90"))
    }
    if primary.gated == true {
      reasons.append(L("下载需要登录 Hugging Face 并接受许可", "Downloading needs a Hugging Face sign-in and accepting the licence"))
    }
    if !input.verified {
      reasons.append(L("来源是手动设置的，本地文件和这个仓库还没对上，先打开页面确认", "The source was set by hand and no local file has matched the repository yet; check the page first"))
    }
    if let removed = primary.removed, !removed.isEmpty, primary.kind == .updated {
      let name = (removed[0] as NSString).lastPathComponent
      reasons.append(L("仓库里已经没有本地的 \(removed.count) 个文件（如 \(name)），原地更新会留下旧文件；建议下到新文件夹，能用后再删旧的",
        "\(removed.count) local files (such as \(name)) are gone from the repository; updating in place would leave them behind. Download to a new folder and delete the old one once the new one works"))
    }
    if input.hasTwin, primary.kind == .updated || primary.kind == .newerFile {
      reasons.append(L("NAS 上还保留着同一份；更新后那份就是旧版本了，可以在 NAS 一栏删掉", "The NAS keeps the same files; after updating, that copy is the old version and can be deleted from the NAS shelf"))
    }
    let newBytes = primary.kind == .updated ? (primary.bytes ?? input.weightsBytes) : primary.bytes
    if newBytes == nil, primary.kind == .newerRepo {
      reasons.append(L("仓库里有多个版本，看不出该下哪个，大小无法判断", "The repository holds several variants; which one and how large cannot be told"))
    }
    let budget = input.hardware.weightBudget
    var tooBig = false, tight = false
    if let newBytes, newBytes > 0, budget > 0 {
      let ratio = Double(newBytes) / Double(budget)
      tooBig = ratio > 1
      tight = ratio > 0.7 && !tooBig
      let verdict = tooBig ? L("，放不下", "; it does not fit") : (tight ? L("，偏紧", "; tight") : "")
      reasons.append(L("新版本权重约 \(gb(newBytes))，这台 Mac 的 GPU 可用约 \(gb(budget))\(verdict)",
        "New weights about \(gb(newBytes)); this Mac's GPU can use about \(gb(budget))\(verdict)"))
    }
    // What a download would add on the Mac.
    let extra: UInt64 = {
      guard let newBytes else { return 0 }
      if primary.kind == .updated { return input.onMac ? (newBytes > input.weightsBytes ? newBytes - input.weightsBytes : 0) : newBytes }
      return newBytes
    }()
    if let room = input.macRoom, extra > room {
      let idle = input.idleOnMac.prefix(3).joined(separator: L("、", ", "))
      reasons.append(L("Mac 空间不够，先把不常用的模型移到 NAS\(idle.isEmpty ? "" : "（比如 \(idle)）")",
        "Not enough room on the Mac; move models you rarely use to the NAS first\(idle.isEmpty ? "" : " (for example \(idle))")"))
    }
    if !input.onMac && primary.certain {
      reasons.append(L("模型在 NAS 上，先搬回 Mac 再更新", "The model is on the NAS; bring it back to the Mac before updating"))
    }
    let level: UpgradeAdvice.Level
    if tooBig {
      level = .skip
    } else if tracked >= 30 && u.daysUsed90 == 0 && !fetchedRecently {
      level = .skip
    } else if primary.certain && recent && !tight && input.verified {
      // Weights near the GPU limit leave too little for the rest of the run.
      level = .upgrade
    } else {
      level = .consider
    }
    return UpgradeAdvice(level: level, reasons: reasons, command: input.verified ? command(primary, input) : nil)
  }
  /// A download of exactly the files that changed, at the checked commit;
  /// never a whole repository into a folder that has other files.
  static func command(_ f: UpdateFinding, _ input: Advisor.Input) -> String? {
    guard let library = input.macLibrary, !input.nested, let commit = f.commit else { return nil }
    let place = library + "/" + input.target
    let revision = " --revision \(commit)"
    func files(_ list: [String]) -> String { list.map(quote).joined(separator: " ") }
    switch f.kind {
    case .updated:
      guard f.removed?.isEmpty ?? true, !f.files.isEmpty else { return nil }
      if input.flat {
        // The file's path in the repository below the folder --local-dir used.
        let dir = input.localDir.map { library + "/" + $0 } ?? parentPath(place)
        let path = input.repoPath ?? (input.target as NSString).lastPathComponent
        return "hf download \(f.repo) \(quote(path))\(revision) --local-dir \(quote(dir))"
      }
      return "hf download \(f.repo) \(files(f.files))\(revision) --local-dir \(quote(place))"
    case .newerFile:
      guard let file = f.files.first else { return nil }
      let dir = input.flat ? (input.localDir.map { library + "/" + $0 } ?? parentPath(place)) : place
      return "hf download \(f.repo) \(quote(file))\(revision) --local-dir \(quote(dir))"
    case .newerRepo:
      // Only when it is one model, not a shelf of variants.
      guard f.bytes != nil, !input.flat else { return nil }
      let name = String(f.repo.split(separator: "/").last ?? "")
      return "hf download \(f.repo)\(revision) --local-dir \(quote(library + "/" + join(parentPath(input.target), name)))"
    default: return nil
    }
  }
}
