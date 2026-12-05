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
  /// When each model's findings were last brought up to date.
  public var checked: [String: Date]?
  public var lastRun: CheckRun?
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
  /// a model whose check failed for a network reason are kept from before,
  /// and so are those of models in `keep` (libraries not connected now).
  public static func run(
    _ items: [Item], book old: UpdateBook, client: HFClient, now: Date = Date(), keep: Set<String> = [],
    progress: ((CheckProgress) -> Void)? = nil, finished: ((String, [UpdateFinding]?) -> Void)? = nil
  ) -> UpdateBook {
    var book = old
    var generations = [String: UpdateFinding?]()
    var checked = Set<String>(), done = 0, found = 0
    var dates = old.checked ?? [:]
    let total = Set(items.map(\.package.target)).count
    for item in items {
      let package = item.package, target = package.target
      guard !checked.contains(target) else { continue }
      checked.insert(target)
      progress?(CheckProgress(done: done, total: total, current: package.name, found: found))
      defer { done += 1 }
      guard client.budget > 0 else { continue }
      let local = HFLocal.read(package, read: item.read)
      var entry = book.sources[target] ?? UpdateBook.Entry()
      let folder = package.spec.directory ? package.name : ((package.name as NSString).deletingPathExtension)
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
      } else if entry.source == nil, local.commit == nil,
        now.timeIntervalSince(entry.tried ?? .distantPast) >= retryAfter || entry.commit != nil
      {
        // No download record: the repository the card names after the
        // folder, if its weights have the same sizes as the files here.
        if let source = try? identify(package, local: local, folder: folder, client: client) {
          entry = UpdateBook.Entry(source: source, commit: nil, tried: now)
        } else if client.budget > 0 {
          entry = UpdateBook.Entry(source: nil, commit: nil, tried: now)
        }
      }
      if !package.spec.directory {
        entry.localDir = local.localDir
        entry.repoPath = package.spec.paths.first.flatMap { local.paths[$0] }
      }
      book.sources[target] = entry
      var findings = [UpdateFinding]()
      var complete = true
      if var source = entry.source {
        do {
          findings = try check(package, local: local, source: source, known: item.known, read: item.read, client: client)
          // A source set by hand counts once a file matched the repository.
          if source.how == "manual", source.verified != true, let matched = findings.first?.matched {
            source.verified = matched
            entry.source = source
            book.sources[target] = entry
          }
          findings = findings.map { var f = $0; f.matched = nil; return f }
        } catch HFClient.Failure.loginNeeded {
          findings = [UpdateFinding(kind: .loginNeeded, repo: source.repo)]
        } catch HFClient.Failure.notFound {
          findings = []
        } catch {
          // Offline or out of requests: keep what was found before.
          complete = false
        }
      }
      // The model it was made from: named in its card, or by Hugging Face.
      let named = entry.source.flatMap { try? client.info($0.repo) }
      let upstream = local.upstream.first ?? named?.baseModels.first
        ?? upstreamByName(entry.source.map { GenerationCheck.name($0.repo) } ?? folder, mentioned: local.mentioned, own: entry.source?.repo)
        ?? entry.source?.repo
      if complete, let upstream {
        let quantFrom = entry.source.map { GenerationCheck.name($0.repo) } ?? folder
        let converter = entry.source.map { GenerationCheck.author($0.repo) }
          ?? local.mentioned.first { GenerationCheck.name($0).lowercased() == folder.lowercased() }.map(GenerationCheck.author)
        let shape = GenerationCheck.Local(
          format: local.format ?? named?.library, quant: ModelName.quant(quantFrom), converter: converter,
          extensions: Set(local.files.keys.filter(HFLocal.isWeight).map { ($0 as NSString).pathExtension.lowercased() }))
        do {
          let origin = try GenerationCheck.origin(of: upstream, client: client)
          let key = [origin.id, shape.format ?? "", shape.quant ?? "", shape.converter ?? ""].joined(separator: "|").lowercased()
          if generations[key] == nil { generations[key] = .some(try GenerationCheck.check(origin, local: shape, client: client)) }
          if let g = generations[key] ?? nil {
            findings.append(g)
            if g.kind == .newGeneration { found += 1 }
          }
        } catch HFClient.Failure.notFound {
          generations[upstream.lowercased()] = .some(nil)
        } catch HFClient.Failure.loginNeeded {
        } catch {
          complete = false
        }
      }
      if !complete {
        // Keep the earlier findings this run could not redo.
        let earlier = old.findings[target] ?? []
        let redone = Set(findings.map(\.kind))
        findings += earlier.filter { !redone.contains($0.kind) }
      } else {
        dates[target] = now
      }
      book.findings[target] = entry.source == nil && findings.isEmpty ? nil : findings
      finished?(target, book.findings[target])
    }
    progress?(CheckProgress(done: total, total: total, current: nil, found: found))
    // Forget models that are gone from both libraries.
    let present = Set(items.map(\.package.target)).union(keep)
    book.findings = book.findings.filter { present.contains($0.key) }
    book.checked = dates.filter { present.contains($0.key) }
    book.lastCheck = now
    let finished = items.isEmpty ? 0 : checked.filter { dates[$0] == now }.count
    book.lastRun = CheckRun(
      at: now, seconds: Date().timeIntervalSince(now), models: total, checked: finished,
      stopped: client.tooMany ? "too_many" : client.offline ? "offline" : client.budget == 0 && finished < total ? "budget" : nil)
    return book
  }

  /// When a card names no base model: a repository it mentions, by someone
  /// else, whose name the model's name starts with ("Qwen/Qwen3-ASR-0.6B"
  /// for "Qwen3-ASR-0.6B-8bit"). The folder name only picks among names the
  /// card already gives; it is never sent.
  static func upstreamByName(_ name: String, mentioned: [String], own: String?) -> String? {
    let me = ModelName.core(name)
    let mine = own.map(GenerationCheck.author)?.lowercased()
    return mentioned.filter { repo in
      let theirs = ModelName.core(GenerationCheck.name(repo))
      return theirs.count >= 4 && GenerationCheck.author(repo).lowercased() != mine && repo.lowercased() != own?.lowercased()
        && (me == theirs || me.hasPrefix(theirs + "-"))
    }.max { ModelName.core(GenerationCheck.name($0)).count < ModelName.core(GenerationCheck.name($1)).count }
  }

  /// Without a download record: the repository the card names after the
  /// folder, accepted when every weight here that it also has is the same
  /// size there (or the same SHA-256), and at least one is.
  static func identify(_ package: ModelPackage, local: LocalDownload, folder: String, client: HFClient) throws -> ModelSource? {
    let weights = local.files.filter { HFLocal.isWeight($0.key) }
    guard !weights.isEmpty else { return nil }
    for repo in local.mentioned.filter({ GenerationCheck.name($0).lowercased() == folder.lowercased() }).prefix(2) {
      guard let info = try? client.info(repo) else {
        if client.budget == 0 { throw HFClient.Failure.budget }
        continue
      }
      let remote = Dictionary(info.siblings.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
      var matched = 0, differs = false
      for (path, file) in weights {
        guard let r = remote[path] else { continue }
        if let mine = file.sha256, let theirs = r.sha256 {
          if mine.lowercased() == theirs.lowercased() { matched += 1 } else { differs = true }
        } else if let size = r.size {
          if size == file.size { matched += 1 } else { differs = true }
        }
      }
      if matched > 0 && !differs {
        var source = ModelSource(repo: info.id, commit: nil, how: "model-card", upstream: local.upstream)
        source.verified = true
        return source
      }
    }
    return nil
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
    /// Other local models made for the same model (LoRAs named after it).
    public var related: [String] = []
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
  public static func describe(_ f: UpdateFinding) -> String {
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
    case .newGeneration: return L("有新一代：\(f.repo)", "Newer generation: \(f.repo)")
    case .latestGeneration: return L("\(f.repo) 还是最新一代", "\(f.repo) is still the latest generation")
    }
  }
  public static func advise(_ input: Input) -> UpgradeAdvice? {
    if input.findings.first(where: \.certain) == nil, let generation = input.findings.first(where: { $0.kind == .newGeneration }) {
      return generationAdvice(generation, input)
    }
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

  // MARK: new generations

  static let permissive: Set<String> = ["apache-2.0", "mit", "bsd-2-clause", "bsd-3-clause", "cc-by-4.0", "openrail", "creativeml-openrail-m"]
  /// "Qwen4" and "35B-A3B" of "Qwen4-35B-A3B": the name up to its version, and the rest.
  public static func generationLabel(_ name: String) -> (label: String, rest: String) {
    let tokens = name.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " }).map(String.init)
    guard let parsed = ModelName.parse(name),
      let index = tokens.firstIndex(where: { $0.hasSuffix(parsed.versionText) && !ModelName.matches(ModelName.size, $0.lowercased()) })
    else { return (name, "") }
    var cut = name.startIndex
    var seen = 0
    for (i, ch) in name.enumerated() where ch == "-" || ch == "_" || ch == " " {
      seen += 1
      if seen == index + 1 {
        cut = name.index(name.startIndex, offsetBy: i)
        return (String(name[..<cut]), String(name[name.index(after: cut)...]))
      }
    }
    return (name, "")
  }
  /// "1800 亿参数" / "180B parameters".
  public static func parameters(_ n: UInt64) -> String {
    let yi = Double(n) / 1e8, b = Double(n) / 1e9
    return L(yi >= 10 ? "\(Int(yi.rounded())) 亿参数" : String(format: "%.1f 亿参数", yi),
      b >= 10 ? "\(Int(b.rounded()))B parameters" : String(format: "%.1fB parameters", b))
  }
  public static func formatName(_ format: String) -> String {
    ["mlx-serve": "MLX-Serve", "mlx": "MLX", "mlx-audio": "mlx-audio", "mlx-vlm": "mlx-vlm", "mflux": "mflux", "gguf": "GGUF",
     "diffusers": "Diffusers", "transformers": "Transformers"][format] ?? format
  }
  /// "混合 4/8 bit" for "mixed-4-8bit"; others as they are.
  public static func quantName(_ quant: String) -> String {
    guard quant.hasPrefix("mixed") else { return quant }
    let bits = ModelName.bits(quant).map(String.init).joined(separator: "/")
    return L("混合 \(bits) bit", "mixed \(bits)-bit")
  }
  public static func taskName(_ task: String) -> String {
    let names: [String: (String, String)] = [
      "text-generation": ("文本生成", "text generation"), "image-text-to-text": ("图文对话", "image and text chat"),
      "text-to-image": ("文生图", "text to image"), "image-to-image": ("图像编辑", "image editing"),
      "text-to-speech": ("语音合成", "speech synthesis"), "automatic-speech-recognition": ("语音识别", "speech recognition"),
      "text-to-audio": ("音频生成", "audio generation"), "text-to-video": ("视频生成", "video generation"),
      "image-to-video": ("图生视频", "image to video"), "image-text-to-video": ("视频生成", "video generation"),
    ]
    return names[task].map { L($0.0, $0.1) } ?? task
  }
  /// How well new weights fit: "fits", "tight" or "too big".
  public static func fit(_ bytes: UInt64?, _ hardware: HardwareInfo) -> String? {
    guard let bytes, bytes > 0, hardware.weightBudget > 0 else { return nil }
    let ratio = Double(bytes) / Double(hardware.weightBudget)
    return ratio <= 0.7 ? "fits" : ratio <= 1 ? "tight" : "too_big"
  }
  /// The command that downloads a copy next to the model, in its own folder.
  public static func download(_ c: Conversion, macLibrary: String?, target: String) -> String? {
    guard let library = macLibrary, !c.commit.isEmpty else { return nil }
    return "hf download \(c.repo) --revision \(c.commit) --local-dir \(quote(library + "/" + join(parentPath(target), GenerationCheck.name(c.repo))))"
  }
  static func generationAdvice(_ f: UpdateFinding, _ input: Input) -> UpgradeAdvice {
    guard let g = f.generation else { return UpgradeAdvice(level: .consider, reasons: [describe(f)]) }
    var reasons = [String]()
    let (label, _) = generationLabel(g.to.name)
    let names = g.lineup.map(GenerationCheck.name)
    // How big it is next to the local one, with the numbers to judge by.
    var size = ""
    if let a = g.from.parameters, let b = g.to.parameters, a > 0 {
      let ratio = Double(b) / Double(a)
      let numbers = L("（\(parameters(b))，你这份 \(parameters(a))）", " (\(parameters(b)); yours: \(parameters(a)))")
      size = ratio < 0.5 ? L("比你这份小很多\(numbers)，不是同档替换", "much smaller than yours\(numbers): not a like-for-like replacement")
        : ratio > 2 ? L("比你这份大很多\(numbers)", "much larger than yours\(numbers)") : L("和你这份差不多大\(numbers)", "about as large as yours\(numbers)")
    }
    if names.count <= 1 {
      let rest = generationLabel(g.to.name).rest
      var line = rest.isEmpty ? L("\(label) 目前只有这一个版本", "\(label) is the only one so far") : L("\(label) 目前只发布了 \(rest)", "Only \(label) \(rest) is out so far")
      if !size.isEmpty { line += L("，", ", ") + size }
      reasons.append(line + L("。", "."))
    } else {
      reasons.append(L("这一代目前有 \(names.joined(separator: "、"))。", "This generation so far: \(names.joined(separator: ", "))."))
      if !size.isEmpty { reasons.append(L("\(g.to.name) ", "\(g.to.name) is ") + size + L("。", ".")) }
    }
    // Words of the old name no model of the new generation has yet ("Coder-Next").
    if let old = ModelName.parse(g.from.name), !old.words.isEmpty {
      let have = Set(g.lineup.flatMap { ModelName.parse(GenerationCheck.name($0))?.words ?? [] })
      let missing = old.words.filter { !have.contains($0) }
      if missing.count == old.words.count {
        let shown = generationLabel(g.from.name).rest.split(separator: "-").filter { missing.contains($0.lowercased()) }.joined(separator: "-")
        reasons.append(L("\(label) 还没有 \(shown) 这一档。", "There is no \(label) \(shown) yet."))
      }
    }
    if let a = g.from.license, let b = g.to.license, a.lowercased() != b.lowercased() {
      let freer = permissive.contains(b.lowercased()) && !permissive.contains(a.lowercased())
      let stricter = permissive.contains(a.lowercased()) && !permissive.contains(b.lowercased())
      reasons.append(L("许可证从 \(a) 换成 \(b)", "The licence changed from \(a) to \(b)")
        + (freer ? L("，限制更少。", "; fewer restrictions.") : stricter ? L("，商用前先看条款。", "; read the terms before commercial use.") : L("，用前先看条款。", "; read the terms before use.")))
    }
    let sameFormat = g.conversions.filter(\.sameFormat)
    let format = g.format.map(formatName)
    var copyNote = ""
    if let converter = g.converter, sameFormat.contains(where: { $0.maker == "converter" }) {
      copyNote = L("你这份的转换者 \(converter) 已经发布了转换版", "\(converter), who made your copy, has published a conversion")
    } else if let format, !sameFormat.isEmpty {
      copyNote = L("已经有 \(format) 格式的转换版", "\(format) conversions exist")
    } else if let format {
      copyNote = L("还没有 \(format) 格式的转换版", "There is no \(format) conversion yet")
    }
    if let a = g.from.architecture, let b = g.to.architecture, a != b {
      reasons.append(L("新架构 \(b)", "New architecture \(b)") + (copyNote.isEmpty ? L("。", ".") : L("。", ". ") + copyNote + L("。", ".")))
    } else if !copyNote.isEmpty {
      reasons.append(copyNote + L("。", "."))
    }
    if let a = g.from.task, let b = g.to.task, a != b {
      reasons.append(L("用途从「\(taskName(a))」变成「\(taskName(b))」，用法可能要改。", "Its task changed from \(taskName(a)) to \(taskName(b)); how you use it may change."))
    }
    let u = input.usage, now = input.now
    let tracked = u.daysSampled90 ?? days(input.usageSince, now)
    let fetchedRecently = u.lastFetched.map { now.timeIntervalSince($0) < 30 * 86400 } ?? false
    if u.daysUsed30 > 0 {
      reasons.append(L("你最近常用它（近 30 天用了 \(u.daysUsed30) 天）。换过去以后，现在的工作流和提示词可能要调。",
        "You use it often (on \(u.daysUsed30) of the last 30 days). After switching, your workflows and prompts may need changes."))
    } else if tracked < 1 {
      reasons.append(L("还没有使用记录，看不出你常不常用它。", "There is no usage record yet, so it cannot tell how often you use it."))
    } else {
      let short = tracked < 30 ? L("（使用记录只有 \(tracked) 天）", " (only \(tracked) days recorded)") : ""
      reasons.append(L("这份最近 30 天没用过\(short)\(input.onMac ? "" : "，放在 NAS 上")，不急。", "Not used in the last 30 days\(short)\(input.onMac ? "" : ", and it is on the NAS"); no hurry."))
    }
    if let first = input.related.first {
      let more = input.related.count > 1 ? L(" 等 \(input.related.count) 个", " and \(input.related.count - 1) more") : ""
      reasons.append(L("本地给 \(g.from.name) 用的 \(first)\(more)不能直接用在新一代上。", "\(first)\(more), made for \(g.from.name), will not work with the new generation as is."))
    }
    if f.gated == true {
      reasons.append(L("下载需要登录 Hugging Face 并接受许可。", "Downloading needs a Hugging Face sign-in and accepting the licence."))
    }
    let fits = g.conversions.compactMap { fit($0.bytes, input.hardware) }
    let level: UpgradeAdvice.Level =
      (tracked >= 30 && u.daysUsed90 == 0 && !fetchedRecently) || (!fits.isEmpty && fits.allSatisfy { $0 == "too_big" }) ? .skip : .consider
    let command = g.conversions.first.flatMap { download($0, macLibrary: input.macLibrary, target: input.target) }
    return UpgradeAdvice(level: level, reasons: reasons, command: command)
  }
}
