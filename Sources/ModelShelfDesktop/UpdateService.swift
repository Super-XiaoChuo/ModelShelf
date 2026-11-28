import Foundation
import ModelShelfControl
import ModelShelfCore

/// Runs the update check now and then, and puts together the advice shown
/// in the window and given to AI tools. Main thread only.
public final class UpdateService {
  public let model: Coordinator
  public private(set) var book: UpdateBook
  public private(set) var checking = false
  /// Called on the main thread when the findings or the checking state change.
  public var onChange: (() -> Void)?
  public var makeClient: () -> HFClient
  private let queue = DispatchQueue(label: "modelshelf.updates", qos: .utility)
  private var timer: Timer?
  private var waiting = [(Bool) -> Void]()

  public init(model: Coordinator, version: String) {
    self.model = model
    book = (try? model.store.read(UpdateBook.self, name: "updates.json")) ?? UpdateBook()
    makeClient = { HFClient(get: HFClient.standard(userAgent: "ModelShelf/\(version)")) }
  }

  /// "off", "daily" or "weekly".
  public var schedule: String { model.config.updateChecks ?? "off" }
  var interval: TimeInterval? {
    switch schedule {
    case "daily": return 86400
    case "weekly": return 7 * 86400
    default: return nil
    }
  }
  /// Samples which models are in use every five minutes and checks for
  /// updates when due, while the app runs (also in the background).
  public func start() {
    let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
      self?.model.refreshUsage(cooldown: 240)
      self?.checkIfDue()
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.checkIfDue() }
  }
  public func checkIfDue(now: Date = Date()) {
    guard let interval, !checking, model.scanned(0), model.scanned(1),
      now.timeIntervalSince(book.lastCheck ?? .distantPast) >= interval
    else { return }
    check()
  }
  /// Checks the models on the Mac and on the current NAS location.
  public func check(completion: ((Bool) -> Void)? = nil) {
    if let completion { waiting.append(completion) }
    guard !checking else { return }
    checking = true
    onChange?()
    var sides = [(LibraryRoot, [ModelPackage])]()
    for side in 0...1 where model.online[side] {
      if let root = model.root(side) { sides.append((root, model.packages(side).filter { !$0.leftover })) }
    }
    let old = book, client = makeClient(), hashes = model.knownHashes
    queue.async {
      var items = [UpdateChecker.Item]()
      for (root, packages) in sides {
        guard let fs = try? root.openVerified() else { continue }
        for package in packages {
          items.append(UpdateChecker.Item(
            package: package, read: { try? fs.read($0, limit: 4 * 1024 * 1024) },
            known: { hashes.hash(package, $0) }))
        }
      }
      let result = UpdateChecker.run(items, book: old, client: client)
      DispatchQueue.main.async {
        // A source set while the check ran wins.
        var merged = result
        for (target, entry) in self.book.sources where entry.source?.how == "manual" { merged.sources[target] = entry }
        merged.ignored = self.book.ignored
        self.book = merged
        self.save()
        self.checking = false
        let done = self.waiting
        self.waiting = []
        done.forEach { $0(client.sent > 0) }
        self.onChange?()
      }
    }
  }
  private func save() { try? model.store.save(book, name: "updates.json") }

  public func ignore(_ finding: UpdateFinding) {
    guard !book.ignored.contains(finding.ignoreKey) else { return }
    book.ignored.append(finding.ignoreKey)
    save()
    onChange?()
  }
  public enum SourceProblem: Error, LocalizedError {
    case badName, notFound, otherCommit, offline(String)
    public var errorDescription: String? {
      switch self {
      case .badName: return L("仓库名要写成 org/name 或 huggingface.co 链接", "Write the repository as org/name or a huggingface.co link")
      case .notFound: return L("Hugging Face 上没有这个仓库", "There is no such repository on Hugging Face")
      case .otherCommit: return L("这个仓库里没有本地文件的那个提交，不是它的来源", "That repository does not have the commit of the files here, so it is not where they came from")
      case .offline(let why): return L("连不上 Hugging Face：\(why)", "Cannot reach Hugging Face: \(why)")
      }
    }
  }
  /// "org/name" from what a user or an AI tool typed.
  public static func repoName(_ text: String) -> String? {
    var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    for prefix in ["https://", "http://", "huggingface.co/", "hf.co/", "models/"] where value.lowercased().hasPrefix(prefix) {
      value = String(value.dropFirst(prefix.count))
    }
    if value.lowercased().hasPrefix("huggingface.co/") { value = String(value.dropFirst("huggingface.co/".count)) }
    let parts = value.split(separator: "/").prefix(2).map(String.init)
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_.-"))
    guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }) else { return nil }
    return parts.joined(separator: "/")
  }
  /// Remembers where a model came from, after checking with Hugging Face:
  /// when its folder records a commit, the repository must have it.
  public func setSource(_ package: ModelPackage, side: Int, repo text: String, completion: @escaping (Result<ModelSource, Error>) -> Void) {
    guard let repo = Self.repoName(text) else { return completion(.failure(SourceProblem.badName)) }
    guard let root = model.root(side) else { return completion(.failure(SourceProblem.notFound)) }
    let client = makeClient()
    let known = model.knownHashes
    queue.async {
      let result: Result<ModelSource, Error> = Result {
        let fs = try root.openVerified()
        let local = HFLocal.read(package) { try? fs.read($0, limit: 4 * 1024 * 1024) }
        do {
          if let commit = local.commit {
            guard let id = try client.confirm(repo, commit: commit) else {
              _ = try client.info(repo)
              throw SourceProblem.otherCommit
            }
            var source = ModelSource(repo: id, commit: commit, how: "manual", upstream: local.upstream)
            source.verified = true
            return source
          }
          let info = try client.info(repo)
          var source = ModelSource(repo: info.id, commit: nil, how: "manual", upstream: local.upstream)
          // Without a download record, a local file must match one of the
          // repository's before anything is updated on its word.
          let found = try UpdateChecker.check(
            package, local: local, source: source, known: { known.hash(package, $0) },
            read: { try? fs.read($0, limit: 4 * 1024 * 1024) }, client: client)
          source.verified = found.first?.matched == true
          return source
        } catch HFClient.Failure.notFound {
          throw SourceProblem.notFound
        } catch let failure as HFClient.Failure {
          throw failure == .loginNeeded ? SourceProblem.offline(L("需要登录", "sign-in needed")) : SourceProblem.offline("\(failure)")
        } catch let problem as SourceProblem {
          throw problem
        } catch {
          throw SourceProblem.offline(error.localizedDescription)
        }
      }
      DispatchQueue.main.async {
        if case .success(let source) = result {
          self.book.sources[package.target] = UpdateBook.Entry(
            source: source, commit: source.commit, tried: Date(),
            localDir: self.book.sources[package.target]?.localDir, repoPath: self.book.sources[package.target]?.repoPath)
          self.book.findings[package.target] = nil
          self.save()
          self.onChange?()
        }
        completion(result)
      }
    }
  }

  // MARK: advice

  static func weights(_ package: ModelPackage) -> UInt64 {
    package.members.filter { !HFLocal.hidden($0.relative) && HFLocal.isWeight($0.relative) }.reduce(0) { $0 + $1.stamp.size }
  }
  /// Free space on the Mac above the floor kept for the system.
  var macRoom: UInt64? {
    guard let volume = model.volumes[0] else { return nil }
    let floor = max(UInt64(30) << 30, volume.total / 10)
    return volume.available > floor ? volume.available - floor : 0
  }
  public func findings(for package: ModelPackage) -> [UpdateFinding] {
    (book.findings[package.target] ?? []).filter { !book.ignored.contains($0.ignoreKey) }
  }
  public func source(for package: ModelPackage) -> ModelSource? { book.sources[package.target]?.source }
  public func advice(for package: ModelPackage, side: Int, now: Date = Date()) -> UpgradeAdvice? {
    let findings = findings(for: package)
    guard findings.contains(where: \.isNews) else { return nil }
    let usage = model.usageLog.summary(package.target, now: now)
    let idle = model.localPackages
      .filter { $0.target != package.target && $0.size >= 5_000_000_000 && model.usageLog.summary($0.target, now: now).daysUsed30 == 0 }
      .sorted { $0.size > $1.size }.map(\.name)
    let library = model.root(0)?.path
    // A "<commit>/" folder inside: laid out by a tool whose own update path to use.
    let nested = package.members.contains {
      $0.relative.split(separator: "/").first.map { $0.count == 40 && $0.allSatisfy(\.isHexDigit) } ?? false
    }
    let entry = book.sources[package.target]
    let verified = entry?.source.map { $0.how != "manual" || $0.verified == true } ?? false
    return Advisor.advise(Advisor.Input(
      findings: findings, usage: usage, usageSince: model.usageLog.since, hardware: Hardware.current,
      weightsBytes: Self.weights(package), macRoom: macRoom, onMac: side == 0,
      macPath: library.map { $0 + "/" + package.target }, macLibrary: library, target: package.target,
      flat: !package.spec.directory, nested: nested, idleOnMac: idle, now: now, verified: verified,
      hasTwin: side == 0 && model.twin(of: package, side: 0) != nil, localDir: entry?.localDir, repoPath: entry?.repoPath))
  }
  /// Models with news the user has not ignored, for the toolbar.
  public var newsCount: Int {
    var targets = Set<String>()
    for side in 0...1 {
      for p in model.packages(side) where findings(for: p).contains(where: \.isNews) { targets.insert(p.target) }
    }
    return targets.count
  }
  public func info(now: Date = Date()) -> AdviceInfo {
    var models = [ModelAdvice]()
    for side in 0...1 {
      guard let root = model.root(side) else { continue }
      for p in model.packages(side) where !p.leftover {
        models.append(ModelAdvice(
          name: p.name, side: side == 0 ? "mac" : "nas", relativePath: p.target, path: root.path + "/" + (p.spec.paths.first ?? p.target),
          sizeBytes: p.size, weightsBytes: Self.weights(p), source: source(for: p), findings: findings(for: p),
          advice: advice(for: p, side: side, now: now), usage: model.usageLog.summary(p.target, now: now),
          alsoOnOtherSide: model.twin(of: p, side: side) != nil))
      }
    }
    return AdviceInfo(
      hardware: Hardware.current, macFreeBytes: model.volumes[0]?.available, nasFreeBytes: model.volumes[1]?.available,
      usageSince: model.usageLog.since, lastCheck: book.lastCheck, checking: checking, updateChecks: schedule,
      models: models)
  }
}
