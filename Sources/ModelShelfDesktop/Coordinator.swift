import AppKit
import ModelShelfControl
import ModelShelfCore

public final class Coordinator {
  public let store: JournalStore
  public var config: Configuration
  public var localPackages = [ModelPackage](), remotePackages = [ModelPackage](),
    jobs = [TransferJob]()
  public var status = [L("未选择文件夹", "No folder selected"), L("未选择文件夹", "No folder selected")], online = [false, false],
    volumes: [VolumeInfo?] = [nil, nil]
  public var onChange: (() -> Void)?
  public var activeID: String?, control: TaskControl?
  public var errorHandler: ((String) -> Void)?
  public var noticeHandler: ((String) -> Void)?
  public let work = DispatchQueue(label: "modelshelf.operations", qos: .userInitiated)
  public let scans = DispatchQueue(label: "modelshelf.scanner", qos: .utility)
  public var operationBusy = false, scanGeneration = 0, attemptedAutoReconnect = false
  public var finishingJobs = Set<String>()
  public let smbFactory: SMBTransportFactory
  /// How each model is used, for upgrade advice. Local only.
  public let usageLog: UsageLog
  /// SHA-256 of files this app has moved, for the update check.
  public let knownHashes: KnownHashes
  static func publicationUncertain(_ job: TransferJob) -> Bool {
    !job.published && (job.state == .publicationUnknown || job.claimStamp != nil ||
      (job.smb != nil && (job.publishIntent || job.smb?.phase == .intentPersisted || job.smb?.phase == .unknown)))
  }
  private static func directSMBRoot(_ root: LibraryRoot) -> Bool {
    root.volume.type == "smb-direct" || root.path.hasPrefix("smb://")
  }
  public init(store: JournalStore, smbFactory: @escaping SMBTransportFactory = { _ in
    throw ShelfError.message("SMB 凭据未在本次运行中提供；保留任务数据")
  }) throws {
    self.store = store
    self.smbFactory = smbFactory
    usageLog = UsageLog(store: store)
    knownHashes = KnownHashes(store: store)
    config = try store.loadConfig()
    jobs = try store.jobs()
    for i in jobs.indices where !jobs[i].state.terminal {
      let cancelling = jobs[i].state == .temporaryCleanupPending
      let uncertain = Self.publicationUncertain(jobs[i])
      jobs[i].state = jobs[i].published ? .cleanupPending : (uncertain ? .publicationUnknown : (cancelling ? .temporaryCleanupPending : .paused))
      let notice = uncertain
        ? L("上次退出时还没确认结果，两边的文件都还在。请点“核对结果”。", "The result was not confirmed before the app quit; both copies are still there. Click “Check Result”.")
        : cancelling
        ? L("上次退出时正在取消，请继续清理临时文件。", "The app quit while cancelling. Continue to clean the temporary files.")
        : L("上次退出时没搬完，点“继续”接着搬。", "The move was not finished when the app quit. Click “Continue” to resume.")
      let previous = jobs[i].error
      if previous?.hasPrefix(notice) != true {
        jobs[i].error = notice + (previous.map { L("\n上次原因：", "\nLast reason: ") + $0 } ?? "")
      }
      try store.saveJob(jobs[i])
    }
    origins = (try? store.read([MoveOrigin].self, name: "origins.json")) ?? []
    copies = (try? store.read([KeptCopy].self, name: "copies.json")) ?? []
    // A kept copy whose record was not written before the app stopped.
    for i in jobs.indices where jobs[i].state == .completed && jobs[i].keptSource == true && jobs[i].keptRecorded != true {
      if let copy = KeptCopy.from(jobs[i], macStamps: jobs[i].keptStamps ?? [:]) {
        copies.removeAll { $0.target == copy.target && $0.nasRoot == copy.nasRoot }
        copies.append(copy)
        try? store.save(copies, name: "copies.json")
      }
      jobs[i].keptRecorded = true
      try? store.saveJob(jobs[i])
    }
    if let root = config.local {
      localPackages = (try? store.read([ModelPackage].self, name: "cache-\(root.id).json")) ?? []
      status[0] = L("扫描中", "Scanning")
    }
    if let root = config.remote {
      remotePackages = (try? store.read([ModelPackage].self, name: "cache-\(root.id).json")) ?? []
      status[1] = L("扫描中", "Scanning")
    }
  }
  public func root(_ side: Int) -> LibraryRoot? { side == 0 ? config.local : config.remote }
  public func packages(_ side: Int) -> [ModelPackage] { side == 0 ? localPackages : remotePackages }
  /// A source being cleaned may scan as partial/empty after members enter the
  /// task quarantine. Keep its original manifest as an explicitly labelled UI
  /// record until the task ends; never replace the actual scan or cached data.
  public func packagesForDisplay(_ side: Int) -> [ModelPackage] {
    var result = packages(side).filter { !$0.leftover }
    guard let rootID = root(side)?.id else { return result }
    for job in jobs where job.published && !job.state.terminal && job.source.id == rootID {
      result.removeAll { job.blocks($0) }
      result.append(job.package)
    }
    return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
  public func sourceCleanupJob(for package: ModelPackage) -> TransferJob? {
    jobs.last {
      $0.published && !$0.state.terminal && $0.source.id == package.rootID
        && $0.package.id == package.id
    }
  }
  public func pendingJob(for package: ModelPackage) -> TransferJob? {
    jobs.last { $0.blocks(package) }
  }
  /// Forgets the records of finished and cancelled tasks. Tasks that are
  /// running, paused or waiting for a decision are kept.
  public func clearFinishedJobs() {
    var failures = [String]()
    for job in jobs where job.state.terminal {
      do {
        try store.deleteJob(id: job.id)
        jobs.removeAll { $0.id == job.id }
      } catch { failures.append("\(job.package.name)：\(error)") }
    }
    if !failures.isEmpty { errorHandler?(L("有任务记录没能清理：\n", "Some task records could not be cleared:\n") + failures.joined(separator: "\n")) }
    onChange?()
  }
  public func busy(_ package: ModelPackage) -> Bool {
    operationBusy || pendingJob(for: package) != nil
  }
  /// Files of the listed packages that other programs on this Mac hold open
  /// or mapped right now, refreshed in the background.
  public private(set) var usage = [FileKey: Set<String>]()
  /// The same, with process ids, for showing how much memory each program takes.
  public private(set) var usageProcesses = [FileKey: Set<ProcessUse>]()
  /// The device number of each library's volume when `usage` was read: files
  /// are looked up by it and their inode, never by the device number saved
  /// in a package (see `Stamp`).
  private var usageDevices = [String: UInt64]()
  public func processes(of package: ModelPackage) -> [ProcessUse] {
    guard let device = usageDevices[package.rootID] else { return [] }
    return InUseScanner.processes(of: package, device: device, in: usageProcesses)
  }
  /// Local packages whose files are in the file cache while a program with an
  /// inference runtime is running: it has probably loaded them and closed the
  /// files. A hint only; such a package can still be moved.
  public private(set) var loaded = [String: [ModelRuntime]]()
  public func loadedBy(_ package: ModelPackage) -> [ModelRuntime] { loaded[package.id] ?? [] }
  /// Running programs that have an inference runtime loaded and hold a lot of
  /// memory, whether or not their models are in this library.
  public private(set) var runtimes = [ModelRuntime]()
  private var usageScanning = false, lastUsageScan = Date.distantPast, lastUsageScanTook: TimeInterval = 0
  /// For the routine scans only, and only on `scans` (see `MappingMemo`).
  private let usageMemo = MappingMemo()
  /// How long after the start of the last check a routine one (asked for
  /// with a cooldown) has to wait: the cooldown, or twenty times what the
  /// last check took when that is longer. Routine checks then take at most a
  /// twentieth of the time, however many programs are running. A check asked
  /// for without a cooldown runs at once.
  static func usageWait(cooldown: TimeInterval, lastTook: TimeInterval) -> TimeInterval {
    cooldown > 0 ? max(cooldown, lastTook * 20) : 0
  }
  /// Names of the programs using this package, from the last background scan.
  public func users(of package: ModelPackage) -> [String] {
    guard let device = usageDevices[package.rootID] else { return [] }
    return InUseScanner.users(of: package, device: device, in: usage)
  }
  /// Checks right now, for the moment just before a move or a delete. Empty
  /// when the package's library cannot be opened (the move or delete then
  /// stops there too).
  public func usersNow(of package: ModelPackage) -> [String] {
    guard let root = [config.local, config.remote].compactMap({ $0 }).first(where: { $0.id == package.rootID }),
      let device = try? root.openVerified().stamp("").device
    else { return [] }
    let keys = InUseScanner.keys(of: package, device: device)
    return InUseScanner.users(of: package, device: device, in: InUseScanner.scan(keys))
  }
  /// While a copy runs: about how long reading it back afterwards will take,
  /// at the speed of the last read-back into the same library (else, for a
  /// network share, at the copy's own speed). Nil for fast moves, which do
  /// not read back.
  public func verifyEstimate(for job: TransferJob) -> Double? {
    guard job.state == .copying, (config.strictRecheck ?? false) || !(config.fastMoves ?? false) else { return nil }
    let past = jobs.filter {
      $0.state == .completed && $0.destination.id == job.destination.id && $0.readBack != false
        && $0.verifySeconds > 1 && $0.package.size >= 1 << 30
    }.max { $0.updated < $1.updated }
    guard let past else {
      return job.destination.isSMB && job.rate > 0 ? Double(job.package.size) / job.rate : nil
    }
    return Double(job.package.size) * past.verifySeconds / Double(past.package.size)
  }
  /// `cooldown` skips the check when the last one is more recent than that.
  public func refreshUsage(cooldown: TimeInterval = 0) {
    guard !usageScanning,
      Date().timeIntervalSince(lastUsageScan) >= Self.usageWait(cooldown: cooldown, lastTook: lastUsageScanTook)
    else { return }
    usageScanning = true
    lastUsageScan = Date()
    let shown = [(config.local, localPackages), (config.remote, remotePackages)]
    let local = online[0] ? root(0) : nil, packages = localPackages
    scans.async {
      // Timed from here: waiting behind other work on the queue is not the check's own length.
      let began = Date()
      var devices = [String: UInt64](), keys = Set<FileKey>()
      for case let (root?, packages) in shown {
        guard let device = try? root.openVerified().stamp("").device else { continue }
        devices[root.id] = device
        for package in packages { keys.formUnion(InUseScanner.keys(of: package, device: device)) }
      }
      let detailed = InUseScanner.scanProcesses(keys, memo: self.usageMemo)
      let found = detailed.mapValues { Set($0.map(\.name)) }
      var loaded = [String: [ModelRuntime]]()
      let runtimes = RuntimeScanner.scan().sorted { $0.footprint > $1.footprint }
      if let local, !local.isSMB {
        if !runtimes.isEmpty {
          // What each program certainly has: the packages whose files it holds.
          var own = [Int32: [String]]()
          for package in packages {
            guard let device = devices[package.rootID] else { continue }
            for process in InUseScanner.processes(of: package, device: device, in: detailed) {
              own[process.pid, default: []].append(package.name)
            }
          }
          let cached = packages.filter { FileCache.residentShare(of: $0, root: local.path) >= 0.8 }
          // A program named after a family whose model is in the cache has
          // that model; the other cached models are not put down to it.
          let devoted = Set(runtimes.filter { runtime in cached.contains { RuntimeScanner.akin(runtime, to: $0.name) } }.map(\.pid))
          for package in cached {
            let likely = RuntimeScanner.ranked(runtimes, for: local.path + "/" + (package.spec.paths.first ?? ""))
              .filter {
                RuntimeScanner.plausible($0, own: own[$0.pid] ?? [], for: package.name)
                  && (!devoted.contains($0.pid) || RuntimeScanner.akin($0, to: package.name))
              }
            if !likely.isEmpty { loaded[package.id] = likely }
          }
        }
      }
      let took = Date().timeIntervalSince(began)
      DispatchQueue.main.async {
        self.usageScanning = false
        self.lastUsageScanTook = took
        self.usageProcesses = detailed
        self.noteUse(found: found, devices: devices, loaded: loaded)
        guard found != self.usage || devices != self.usageDevices || loaded != self.loaded || runtimes != self.runtimes
        else { return }
        self.usageDevices = devices
        self.usage = found
        self.loaded = loaded
        self.runtimes = runtimes
        self.onChange?()
      }
    }
  }
  /// Each model some program uses right now counts as used today.
  private func noteUse(found: [FileKey: Set<String>], devices: [String: UInt64], loaded: [String: [ModelRuntime]]) {
    var users = [String: [String]]()
    for package in localPackages + remotePackages {
      let found = devices[package.rootID].map { InUseScanner.users(of: package, device: $0, in: found) } ?? []
      let names = found + (loaded[package.id] ?? []).map(\.name)
      if !names.isEmpty { users[package.target, default: []] += names }
    }
    usageLog.noteUse(users)
  }
  private func inUseMessage(_ package: ModelPackage, _ names: [String], action: String) -> String {
    L("\(names.joined(separator: "、")) 正在使用“\(package.name)”，不能\(action)。请先退出该程序或卸载模型。", "\(names.joined(separator: ", ")) is using “\(package.name)”, so it cannot be \(action). Quit that program or unload the model first.")
  }
  /// The library each shelf's current contents were read from.
  private var scannedRoot: [String?] = [nil, nil]
  /// The folder each side last finished reading, with or without success.
  private var attemptedRoot: [String?] = [nil, nil]
  /// Called after a scan result is in, after a task is queued or finished:
  /// the moments the list of models or tasks changes for the control interface.
  public var onLibraryChange: (() -> Void)?
  /// Where moved models came from, for models placed under another path.
  public private(set) var origins = [MoveOrigin]()
  private func recordOrigin(_ job: TransferJob) {
    let target = job.targetName
    // Only worth keeping when the path changed (shard groups, registered
    // files, a new name after a conflict).
    guard job.package.spec.paths != [target] else { return }
    origins.removeAll { $0.destinationRoot == job.destination.id && $0.target == target }
    origins.append(MoveOrigin(
      sourceRoot: job.source.id, sourcePaths: job.package.spec.paths, destinationRoot: job.destination.id, target: target))
    if origins.count > 500 { origins.removeFirst(origins.count - 500) }
    try? store.save(origins, name: "origins.json")
  }
  /// Models brought back to the Mac with their NAS copy kept.
  public private(set) var copies = [KeptCopy]()
  private func saveCopies() {
    do { try store.save(copies, name: "copies.json") } catch { errorHandler?(error.localizedDescription) }
  }
  /// The kept copy that pairs this package with the same files on the other
  /// side: both sides connected and still showing exactly the recorded files.
  public func twin(of package: ModelPackage, side: Int) -> KeptCopy? {
    guard let (record, other) = record(of: package, side: side) else { return nil }
    return side == 0 ? (record.matches(mac: package, nas: other) ? record : nil) : (record.matches(mac: other, nas: package) ? record : nil)
  }
  /// The record for this package and the package on the other side, whether
  /// or not both still show exactly the recorded files.
  public func record(of package: ModelPackage, side: Int) -> (KeptCopy, ModelPackage)? {
    guard online[0], online[1], let mac = root(0), let nas = root(1), package.rootID == root(side)?.id,
      let record = copies.last(where: { $0.macRoot == mac.id && $0.nasRoot == nas.id && $0.target == package.target }),
      let other = packages(1 - side).first(where: { $0.target == package.target && $0.spec.paths == [package.target] })
    else { return nil }
    return (record, other)
  }
  /// A record whose files changed on either side since (a download record
  /// rewritten, a Finder file added): hashing both sides tells.
  public func staleCopy(of package: ModelPackage, side: Int) -> KeptCopy? {
    guard let (record, _) = record(of: package, side: side), twin(of: package, side: side) == nil else { return nil }
    return record
  }
  /// Kept copies on the current NAS location, for freeing NAS space.
  public func twins() -> [(mac: ModelPackage, nas: ModelPackage, copy: KeptCopy)] {
    localPackages.compactMap { mac in
      guard let copy = twin(of: mac, side: 0), let nas = remotePackages.first(where: { $0.target == mac.target }) else { return nil }
      return (mac, nas, copy)
    }
  }
  /// Saves a library that has just been verified as it is now, to record the
  /// volume UUID of one saved before UUIDs were kept.
  private func adoptIdentity(_ root: LibraryRoot) {
    var cfg = config
    if cfg.local?.id == root.id, cfg.local?.path == root.path { cfg.local = root }
    if cfg.remote?.id == root.id, cfg.remote?.path == root.path { cfg.remote = root }
    cfg.remoteLocations = cfg.remoteLocations?.map { $0.id == root.id && $0.path == root.path ? root : $0 }
    guard cfg.local != config.local || cfg.remote != config.remote || cfg.remoteLocations != config.remoteLocations,
      (try? store.saveConfig(cfg)) != nil
    else { return }
    config = cfg
  }
  /// Records whose model is gone from either side are dropped, but only once
  /// both current libraries have been read: an offline side or a half-read
  /// scan proves nothing. A record that no longer matches is kept: hashing
  /// both sides (recheckCopy) can show the files are still the same.
  private func pruneCopies() {
    guard online[0], online[1], let mac = root(0), let nas = root(1),
      scannedRoot[0] == mac.id, scannedRoot[1] == nas.id
    else { return }
    let before = copies.count
    copies.removeAll { record in
      guard record.macRoot == mac.id, record.nasRoot == nas.id else { return false }
      // A task working on either side keeps the record until it ends.
      if jobs.contains(where: { !$0.state.terminal && ($0.targetName == record.target || $0.package.target == record.target) }) { return false }
      guard let m = localPackages.first(where: { $0.target == record.target }),
        let n = remotePackages.first(where: { $0.target == record.target })
      else { return true }
      return !record.matches(mac: m, nas: n) && !record.sameShape(mac: m, nas: n)
    }
    if copies.count != before { saveCopies() }
  }
  /// A folder just chosen on each side, looked over once its scan is in.
  private var contentCheck: [String?] = [nil, nil]
  private func checkContents(_ side: Int, _ root: LibraryRoot, _ packages: [ModelPackage]) {
    guard contentCheck[side] == root.id else { return }
    contentCheck[side] = nil
    guard let other = Scanner.mostlyOtherThings(packages) else { return }
    let name = (root.path as NSString).lastPathComponent
    noticeHandler?(L(
      "“\(name)”里的 \(packages.count) 项中，有 \(other) 项看起来不是模型。\n\nModelShelf 会把所选文件夹里的每个文件夹都当成一个模型，摆在架子上。建议新建一个只放模型的文件夹，把模型移进去，再选择它。",
      "\(other) of the \(packages.count) items in “\(name)” do not look like models.\n\nModelShelf shows every folder inside the chosen folder as a model. Make a folder just for models, move the models into it, and choose that folder instead."))
  }
  public func refresh() {
    scanGeneration += 1
    let gen = scanGeneration
    let cfg = config
    // A shelf that is already shown stays as it is while it is read again;
    // the result of the scan decides. Greying everything out for a moment
    // after each move only looked like a disconnection. A move still checks
    // the package against the disk before it copies anything.
    // That only holds for the folder that was read: after choosing another
    // one, what is shown belongs elsewhere until the new scan is in.
    for side in 0...1 where root(side) != nil && !(online[side] && scannedRoot[side] == root(side)?.id) {
      status[side] = L("扫描中", "Scanning")
      online[side] = false
    }
    onChange?()
    scans.async {
      for (side, root) in [(0, cfg.local), (1, cfg.remote)] {
        guard let root = root else { continue }
        do {
          let packages: [ModelPackage]
          let vol: VolumeInfo
          if side == 1, let endpoint = cfg.smbEndpoint {
            guard let namespace = cfg.smbNamespace, namespace.isUsable,
              root.path == endpoint.displayPath, Self.directSMBRoot(root)
            else { throw ShelfError.message("直接 SMB 库缺少已保存的身份绑定；请重新配置隔离测试库") }
            let remote = try self.smbFactory(endpoint)
            guard remote.endpoint == endpoint else { throw ShelfError.message("SMB 后端与已配置端点不一致") }
            try remote.validateNamespace(namespace)
            packages = try SMBScanner.scan(remote: remote, rootID: root.id,
              registrations: cfg.registrations[root.id] ?? [])
            vol = try SMBScanner.libraryRoot(remote: remote, id: root.id).volume
          } else {
            guard !Self.directSMBRoot(root) else {
              throw ShelfError.message("直接 SMB 库配置不完整；不会作为本地路径访问")
            }
            let fs = try root.openVerified()
            packages = try Scanner.scan(root, registrations: cfg.registrations[root.id] ?? [])
            vol = try fs.volume()
          }
          // A library saved before volume UUIDs were kept: record its UUID.
          let renewed = root.isSMB || Self.directSMBRoot(root) || root.volume.uuid != nil
            ? nil : root.current().flatMap { $0.volume.uuid == nil ? nil : $0 }
          try self.store.save(packages, name: "cache-\(root.id).json")
          DispatchQueue.main.async {
            guard gen == self.scanGeneration else { return }
            if let renewed { self.adoptIdentity(renewed) }
            if side == 0 { self.localPackages = packages } else { self.remotePackages = packages }
            self.online[side] = true
            self.scannedRoot[side] = root.id
            self.attemptedRoot[side] = root.id
            self.volumes[side] = vol
            self.status[side] = L("已连接 · \(packages.count) 个模型", "Connected · \(packages.count) models")
            self.pruneCopies()
            self.onChange?()
            self.refreshUsage()
            self.onLibraryChange?()
            self.checkContents(side, root, packages)
          }
        } catch {
          let reason = error.localizedDescription
          DispatchQueue.main.async {
            guard gen == self.scanGeneration else { return }
            self.online[side] = false
            self.attemptedRoot[side] = root.id
            self.status[side] = L("未连接：\(reason)", "Offline: \(reason)")
            self.onChange?()
            self.onLibraryChange?()
            if side == 1 { self.autoReconnect() }
          }
        }
      }
    }
  }
  /// Started in the background by the command line: never open smb:// on
  /// its own, which can raise a Finder sign-in window out of nowhere.
  public var quietStart = false
  private func autoReconnect() {
    guard !quietStart, config.smbEndpoint == nil, !attemptedAutoReconnect,
      let root = config.remote, root.isSMB, !Self.directSMBRoot(root) else { return }
    attemptedAutoReconnect = true
    let source = root.volume.source
    guard source.hasPrefix("//"), let url = URL(string: "smb:" + source), url.host != nil,
      url.user == nil, url.password == nil
    else { return }
    // Finder/system authentication owns credentials. One request per launch, no startup blocking or retry loop.
    status[1] = L("未连接 · 正在重连，如有提示请登录", "Offline · reconnecting; sign in if prompted")
    onChange?()
    NSWorkspace.shared.open(url)
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.refresh() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 12) { self.refresh() }
  }
  /// checkContents: warn after the first scan when most of the folder is not
  /// models (skipped when the user already chose to keep a share's top).
  public func configure(_ side: Int, path: String, checkContents: Bool = true) {
    guard activeID == nil, !operationBusy else {
      errorHandler?(L("请先暂停任务，再更换文件夹。", "Pause the task before changing the folder."))
      return
    }
    operationBusy = true
    onChange?()
    var cfg = config
    work.async {
      do {
        var new = try LibraryRoot.capture(path)
        // Re-selecting a known library (possibly at a new mountpoint) keeps its
        // identity so cached listings and pending tasks stay attached to it.
        let known = side == 0 ? [cfg.local].compactMap { $0 } : cfg.savedRemotes
        if let old = known.first(where: { $0.canRebind(to: new) }) {
          new.id = old.id
        }
        if side == 0 {
          guard cfg.smbEndpoint == nil else {
            throw ShelfError.message("直接 SMB 隔离配置必须保持已核验的两侧目录；请先在 NAS 侧选择实际目录后再更换 Mac 库。")
          }
          if let other = cfg.remote { try LibraryRoot.validatePair(new, other) }
          cfg.local = new
        } else {
          if let other = cfg.local { try LibraryRoot.validatePair(other, new) }
          var saved = cfg.savedRemotes.filter { !Self.directSMBRoot($0) && $0.id != new.id }
          saved.append(new)
          cfg.remoteLocations = saved
          cfg.remote = new
          cfg.smbEndpoint = nil
          cfg.smbNamespace = nil
        }
        try self.store.saveConfig(cfg)
        let cached = side == 1
          ? (try? self.store.read([ModelPackage].self, name: "cache-\(new.id).json")) ?? [] : nil
        DispatchQueue.main.async {
          self.config = cfg
          if let cached { self.remotePackages = cached }
          self.contentCheck[side] = checkContents ? new.id : nil
          self.operationBusy = false
          self.refresh()
          self.schedule()
        }
      } catch {
        DispatchQueue.main.async {
          self.operationBusy = false
          self.errorHandler?(error.localizedDescription)
          self.onChange?()
          self.schedule()
        }
      }
    }
  }
  /// NAS-side libraries the user can switch between.
  public var remoteLocations: [LibraryRoot] {
    config.savedRemotes.filter { !Self.directSMBRoot($0) }
  }
  /// Show another saved NAS location. New moves go to the location shown;
  /// tasks already created keep the location they were created for.
  public func selectRemote(id: String) {
    guard activeID == nil, !operationBusy else {
      errorHandler?(L("请先暂停任务，再切换位置。", "Pause the task before switching location."))
      return
    }
    guard config.smbEndpoint == nil, id != config.remote?.id,
      let location = remoteLocations.first(where: { $0.id == id })
    else { return }
    operationBusy = true
    onChange?()
    var cfg = config
    work.async {
      do {
        if let local = cfg.local {
          do { try LibraryRoot.validatePair(local, location) } catch {
            // An unmounted location may still be shown as offline; a reachable
            // one that overlaps the Mac library must not be selected.
            if (try? location.openVerified()) != nil { throw error }
          }
        }
        cfg.remoteLocations = cfg.savedRemotes
        cfg.remote = location
        try self.store.saveConfig(cfg)
        let cached = (try? self.store.read([ModelPackage].self, name: "cache-\(location.id).json")) ?? []
        DispatchQueue.main.async {
          self.config = cfg
          self.remotePackages = cached
          self.volumes[1] = nil
          self.operationBusy = false
          self.refresh()
          self.schedule()
        }
      } catch {
        DispatchQueue.main.async {
          self.operationBusy = false
          self.errorHandler?(error.localizedDescription)
          self.onChange?()
          self.schedule()
        }
      }
    }
  }
  /// Forget a saved NAS location. Only the saved setting is removed; no file
  /// on the NAS is touched.
  public func removeRemote(id: String) {
    guard activeID == nil, !operationBusy else {
      errorHandler?(L("请先暂停任务，再移除位置。", "Pause the task before removing a location."))
      return
    }
    guard id != config.remote?.id else {
      errorHandler?(L("请先切换到其他位置，再移除这个。", "Switch to another location before removing this one."))
      return
    }
    guard !jobs.contains(where: { !$0.state.terminal && ($0.source.id == id || $0.destination.id == id) })
    else {
      errorHandler?(L("这个位置还有未结束的任务。", "This location still has unfinished tasks."))
      return
    }
    var cfg = config
    cfg.remoteLocations = cfg.savedRemotes.filter { $0.id != id }
    do {
      try store.saveConfig(cfg)
      config = cfg
      onChange?()
    } catch { errorHandler?(error.localizedDescription) }
  }
  public func enqueue(_ package: ModelPackage, from: Int, targetName: String? = nil) {
    do { try requestMove(package, from: from, targetName: targetName) } catch {
      errorHandler?(error.localizedDescription)
    }
  }
  /// Why a move cannot start; `code` is one of the control interface codes.
  public struct MoveRefusal: Error, LocalizedError {
    public var code: String, message: String
    public var errorDescription: String? { message }
  }
  /// The checks a move must pass before it is queued; nil when it may start.
  public func moveRefusal(_ package: ModelPackage, from: Int) -> MoveRefusal? {
    guard root(from) != nil, root(1 - from) != nil, online[from], online[1 - from] else {
      return MoveRefusal(code: ControlCode.offline, message: L("请先连接两侧。", "Connect both sides first."))
    }
    guard !busy(package) else {
      return MoveRefusal(code: ControlCode.busy, message: L("这个模型已有任务在进行。", "This model already has a task."))
    }
    guard package.issues.isEmpty else {
      return MoveRefusal(code: ControlCode.notMovable, message: package.issues.joined(separator: "\n"))
    }
    let users = usersNow(of: package)
    guard users.isEmpty else {
      refreshUsage()
      return MoveRefusal(code: ControlCode.inUse, message: inUseMessage(package, users, action: L("移动", "moved")))
    }
    return nil
  }
  /// Queues a move after the same checks as a drag in the window, and
  /// returns the new task. Throws MoveRefusal or the error of saving the task.
  @discardableResult
  public func requestMove(_ package: ModelPackage, from: Int, targetName: String? = nil, requestedBy: String? = nil) throws -> TransferJob {
    if let refusal = moveRefusal(package, from: from) { throw refusal }
    guard let src = root(from), let dst = root(1 - from) else {
      throw MoveRefusal(code: ControlCode.offline, message: L("请先连接两侧。", "Connect both sides first."))
    }
    guard package.rootID == src.id else { throw ShelfError.message("拖动的模型包不属于当前源库；请刷新后重试") }
    if from == 0, targetName == nil, config.smbEndpoint == nil, let release = releaseJob(package, src: src, dst: dst) {
      var job = release
      job.requestedBy = requestedBy
      try store.saveJob(job)
      jobs.append(job)
      onChange?()
      onLibraryChange?()
      schedule()
      return job
    }
    if from == 0, targetName == nil, staleCopy(of: package, side: 0) != nil {
      throw MoveRefusal(code: ControlCode.conflict, message: L(
        "NAS 上有同名的“\(package.target)”，是搬回时保留的那份，但之后有文件变了（比如下载记录被重写，或多了 .DS_Store），不能直接确认还是同一份。\n\n在模型详情里点“核对两边”：一致的话再放回 NAS 就只删 Mac 上的。",
        "The NAS has “\(package.target)”, kept when it was brought back, but files changed since (a download record rewritten, or a .DS_Store added), so it is not known to be the same. Click “Check Both Sides” in the model details: if they match, putting it back on the NAS only deletes the Mac copy."))
    }
    var job = TransferJob(source: src, destination: dst, package: package, targetName: targetName)
    job.sourceSide = from
    job.requestedBy = requestedBy
    if from == 1, config.smbEndpoint == nil, keepsNASCopy(package, job: job, nas: src) { job.keptSource = true }
    if let endpoint = config.smbEndpoint {
      guard let namespace = config.smbNamespace, namespace.isUsable,
        let remote = config.remote, remote.path == endpoint.displayPath,
        Self.directSMBRoot(remote), !Self.directSMBRoot(from == 0 ? src : dst)
      else { throw ShelfError.message("SMB 任务缺少有效的端点、根身份或本地目录绑定") }
      try endpoint.validate()
      job.smb = SMBTransferBinding(endpoint: endpoint, remoteSide: 1, namespace: namespace)
    } else if Self.directSMBRoot(src) || Self.directSMBRoot(dst) {
      throw ShelfError.message("直接 SMB 库未绑定后端；禁止按本地路径执行搬运")
    }
    try store.saveJob(job)
    jobs.append(job)
    onChange?()
    onLibraryChange?()
    schedule()
    return job
  }
  /// Whether a model brought back from the NAS keeps its NAS files: only
  /// when it lands at the same path, and as the setting says.
  func keepsNASCopy(_ package: ModelPackage, job: TransferJob, nas: LibraryRoot) -> Bool {
    guard package.spec.paths == [job.targetName], job.isFlat == !package.spec.directory else { return false }
    switch config.nasCopies ?? "roomy" {
    case "keep": return true
    case "roomy":
      guard let space = volumeSpace(nas.path), space.total > 0 else { return false }
      return Self.roomy(free: space.free, total: space.total)
    default: return false
    }
  }
  /// The NAS has room to spare: at least a fifth and at least 100 GB free.
  public static func roomy(free: UInt64, total: UInt64) -> Bool { free >= max(total / 5, 100 * 1_000_000_000) }
  /// A move to the NAS of a model whose kept copy is still there: the task
  /// only checks the Mac files against the recorded SHA-256 and removes them.
  func releaseJob(_ package: ModelPackage, src: LibraryRoot, dst: LibraryRoot) -> TransferJob? {
    guard let copy = twin(of: package, side: 0),
      let nas = remotePackages.first(where: { $0.target == copy.target && $0.spec.paths == [copy.target] }),
      pendingJob(for: nas) == nil
    else { return nil }
    let identity = copy.flat ? nas.members.first?.stamp : nas.directories.first(where: { $0.relative.isEmpty })?.stamp
    guard let identity else { return nil }
    var job = TransferJob(source: src, destination: dst, package: package, targetName: copy.target)
    guard job.isFlat == copy.flat else { return nil }
    job.sourceSide = 0
    job.release = true
    job.published = true
    job.hashes = copy.hashes
    job.payloadStamp = identity
    return job
  }
  /// Whether this side has been read (or tried) since the app started, or has
  /// no folder.
  public func scanned(_ side: Int) -> Bool { root(side) == nil || attemptedRoot[side] == root(side)?.id }
  public func schedule() {
    guard activeID == nil, !operationBusy,
      let job = jobs.first(where: { $0.state == .queued && !finishingJobs.contains($0.id) })
    else { return }
    if job.smb == nil && (Self.directSMBRoot(job.source) || Self.directSMBRoot(job.destination)) {
      var blocked = job
      blocked.state = .paused
      blocked.error = "直接 SMB 任务缺少协议绑定；保留两端，禁止按本地路径执行。"
      do { try store.saveJob(blocked); replace(blocked) }
      catch { errorHandler?(error.localizedDescription) }
      return
    }
    activeID = job.id
    let c = TaskControl()
    control = c
    // Published recovery may hash a large target before the next engine update.
    // Notify the UI of activation now without changing the durable queued state.
    onChange?()
    let strict = config.strictRecheck ?? false
    let fast = config.fastMoves ?? false
    let keep = config.nasRecycle ?? false
    work.async {
      let engine = TransferEngine(store: self.store, smbFactory: self.smbFactory)
      engine.recheck = strict ? .full : .stamps
      engine.readBack = strict || !fast
      engine.progress = { value in DispatchQueue.main.async { self.replace(value) } }
      let result = engine.run(job, control: c)
      if result.state == .completed || result.state == .cancelled {
        self.purgeRecycled([result.source, result.destination], keep: keep)
      }
      // What this app has just written is in the file cache; drop it so the
      // package does not look as if another program had loaded it.
      if result.state == .completed, !result.destination.isSMB,
        let arrived = try? Scanner.scan(result.destination).first(where: { $0.target == result.targetName })
      {
        for member in arrived.members { FileCache.evict(result.destination.path + "/" + member.source) }
      }
      if result.state == .completed { self.knownHashes.record(result) }
      DispatchQueue.main.async {
        self.replace(result)
        if result.state == .completed {
          self.recordOrigin(result)
          self.recordCopy(result)
          if result.sourceSide == 1 { self.usageLog.noteFetch(result.targetName, byAI: result.requestedBy != nil) }
        }
        self.activeID = nil
        self.control = nil
        self.onLibraryChange?()
        self.refresh()
        self.schedule()
      }
    }
  }
  private func recordCopy(_ job: TransferJob) {
    if job.release == true || job.keptSource == true {
      copies.removeAll { $0.target == job.targetName && ($0.nasRoot == job.destination.id || $0.nasRoot == job.source.id) }
    }
    if let copy = KeptCopy.from(job, macStamps: job.keptStamps ?? [:]) { copies.append(copy) }
    if job.release == true || job.keptSource == true { saveCopies() }
    if job.keptSource == true, let i = jobs.firstIndex(where: { $0.id == job.id }) {
      jobs[i].keptRecorded = true
      try? store.saveJob(jobs[i])
    }
  }
  /// Hashes both sides of a kept copy whose files changed since it was
  /// recorded. The same bytes everywhere make a fresh record; anything else
  /// drops it and says which file differs.
  public func recheckCopy(_ package: ModelPackage, side: Int) {
    guard activeID == nil, !operationBusy, let (record, other) = record(of: package, side: side),
      let mac = root(0), let nas = root(1)
    else {
      errorHandler?(L("有任务在进行或未连接，请稍后再试。", "A task is running or a side is offline. Try again later."))
      return
    }
    let macPackage = side == 0 ? package : other, nasPackage = side == 0 ? other : package
    operationBusy = true
    onChange?()
    work.async {
      var outcome: Result<KeptCopy, Error>
      do {
        let macFS = try mac.openVerified(), nasFS = try nas.openVerified()
        let macNow = try Scanner.inspect(mac, spec: macPackage.spec, fs: macFS)
        let nasNow = try Scanner.inspect(nas, spec: nasPackage.spec, fs: nasFS)
        guard record.sameShape(mac: macNow, nas: nasNow) else {
          let macNames = Set(macNow.members.map(\.relative)), nasNames = Set(nasNow.members.map(\.relative))
          let odd = macNames.symmetricDifference(nasNames).sorted().prefix(3)
          throw ShelfError.message(odd.isEmpty
            ? L("两边的文件大小或文件夹不一样。", "The file sizes or folders differ between the two sides.")
            : L("只在一边有的文件：", "Files on one side only: ") + odd.joined(separator: "、"))
        }
        let base = macNow.spec.paths[0]
        var files = [KeptCopy.File]()
        for (m, n) in zip(macNow.members, nasNow.members) {
          let macPath = macNow.spec.directory ? join(base, m.relative) : base
          let nasPath = nasNow.spec.directory ? join(base, n.relative) : base
          let a = try macFS.hash(macPath)
          FileCache.evict(mac.path + "/" + macPath)
          guard try nasFS.hash(nasPath) == a else {
            throw ShelfError.message(L("内容不同：", "Different content: ") + m.relative)
          }
          files.append(KeptCopy.File(
            relative: m.relative, size: m.stamp.size, sha256: a, macSeconds: m.stamp.seconds, macNanos: m.stamp.nanos,
            nasSeconds: n.stamp.seconds, nasNanos: n.stamp.nanos))
        }
        // Nothing may have moved while it was read.
        let macAfter = try Scanner.inspect(mac, spec: macPackage.spec, fs: macFS)
        let nasAfter = try Scanner.inspect(nas, spec: nasPackage.spec, fs: nasFS)
        var fresh = record
        fresh.files = files
        fresh.flat = !macNow.spec.directory
        fresh.directories = macNow.directories.map(\.relative).filter { !$0.isEmpty }.sorted()
        fresh.created = Date()
        guard fresh.matches(mac: macAfter, nas: nasAfter) else {
          throw ShelfError.message(L("核对时文件又变了，请稍后再试。", "The files changed while they were read. Try again later."))
        }
        outcome = .success(fresh)
      } catch {
        outcome = .failure(error)
      }
      DispatchQueue.main.async {
        self.operationBusy = false
        self.copies.removeAll { $0.target == record.target && $0.nasRoot == record.nasRoot && $0.macRoot == record.macRoot }
        switch outcome {
        case .success(let fresh):
          self.copies.append(fresh)
          self.noticeHandler?(L("两边是同一份（每个文件的 SHA-256 都一致）。现在把它放回 NAS 只会删掉 Mac 上的。", "Both sides are the same (every file has the same SHA-256). Putting it back on the NAS now only deletes the Mac copy."))
        case .failure(let error):
          self.errorHandler?(L("两边不是同一份，已不再当作重复：", "The two sides are not the same and are no longer treated as copies: ") + error.localizedDescription)
        }
        self.saveCopies()
        self.onChange?()
        self.onLibraryChange?()
      }
    }
  }
  /// Unless the user keeps deleted files in the NAS recycle bin, removes the
  /// recycled copies of what the app removed there. Best effort.
  func purgeRecycled(_ roots: [LibraryRoot], keep: Bool) {
    guard !keep else { return }
    for root in roots {
      if let mirror = NASRecycleBin.mirror(of: root) { NASRecycleBin.purge(mirror: mirror) }
    }
  }
  public func replace(_ job: TransferJob) {
    if let i = jobs.firstIndex(where: { $0.id == job.id }) { jobs[i] = job }
    onChange?()
  }
  public func pause(_ requested: TransferJob) {
    guard let job = jobs.first(where: { $0.id == requested.id }) else { return }
    guard !finishingJobs.contains(job.id), !job.state.terminal else { return }
    if activeID == job.id {
      control?.pause()
    } else {
      var j = job
      j.state = j.published ? .cleanupPending : (Self.publicationUncertain(j) ? .publicationUnknown : .paused)
      do { try store.saveJob(j); replace(j) }
      catch { errorHandler?(error.localizedDescription) }
    }
  }
  public func resume(_ requested: TransferJob, targetName: String? = nil) {
    guard let job = jobs.first(where: { $0.id == requested.id }) else { return }
    guard activeID != job.id, !finishingJobs.contains(job.id), !job.state.terminal else { return }
    if Self.publicationUncertain(job) {
      guard targetName == nil else {
        errorHandler?("发布结果待核对；原目标名称必须保留，不能改名或再次发布。")
        return
      }
      reconcileUnknownPublication(job)
      return
    }
    if job.state == .temporaryCleanupPending { cancel(job); return }
    var j = rebound(job)
    if let name = targetName {
      guard !j.published else {
        errorHandler?("目标已发布；保留原目标路径，不能改名后重新搬运。")
        return
      }
      if j.publishIntent {
        // Reconciliation can hash an entire published package. Keep it on the
        // operation queue and retain the original target until it proves that
        // publication did not happen and persists that conclusion.
        finishingJobs.insert(j.id)
        onChange?()
        let pending = j
        work.async {
          var result = pending
          var failure: String?
          do {
            try TransferEngine(store: self.store, smbFactory: self.smbFactory).reconcilePublication(&result)
            guard !result.published, !result.publishIntent else {
              throw ShelfError.message("目标已发布或发布状态待核对；保留原目标路径，不能改名后重新搬运。")
            }
            var renamed = result
            renamed.targetName = name
            renamed.keptSource = nil
            renamed.error = nil
            renamed.state = .queued
            try self.store.saveJob(renamed)
            result = renamed
          } catch {
            result.state = result.published ? .cleanupPending : (Self.publicationUncertain(result) ? .publicationUnknown : .failed)
            result.error = error.localizedDescription
            do { try self.store.saveJob(result) }
            catch {
              result.error = (result.error ?? "") + "；任务持久化失败：" + error.localizedDescription
            }
            failure = result.error
          }
          let resolved = result
          let notice = failure
          DispatchQueue.main.async {
            self.finishingJobs.remove(resolved.id)
            self.replace(resolved)
            if let notice { self.errorHandler?(notice) }
            self.schedule()
          }
        }
        return
      }
      j.targetName = name
      // Kept copies only pair files at the same path.
      j.keptSource = nil
    }
    j.error = nil
    j.state = .queued
    do {
      try store.saveJob(j)
      replace(j)
      schedule()
    } catch { errorHandler?(error.localizedDescription) }
  }
  private func rebound(_ job: TransferJob) -> TransferJob {
    var j = job
    // A user can reselect the same SMB library after the system changes its
    // mountpoint. Preserve task identities, but never adopt a different share,
    // relative directory or inode; openVerified rechecks the live mount in run().
    for selected in [config.local].compactMap({ $0 }) + config.savedRemotes {
      // A direct-SMB job remains bound to its journalled endpoint and namespace.
      // Only its local half can use filesystem mountpoint rebinding.
      if Self.directSMBRoot(selected) { continue }
      if j.smb != nil && selected.id == (j.sourceSide == j.smb?.remoteSide ? j.source.id : j.destination.id) {
        continue
      }
      if j.source.id == selected.id, j.source.canRebind(to: selected) { j.source = selected }
      if j.destination.id == selected.id, j.destination.canRebind(to: selected) {
        j.destination = selected
      }
    }
    return j
  }
  private func reconcileUnknownPublication(_ requested: TransferJob) {
    var pending = rebound(requested)
    pending.state = .publicationUnknown
    pending.rate = 0
    pending.error = "正在只读核对原发布结果；保留两端及原目标名称。"
    do { try store.saveJob(pending) }
    catch { errorHandler?(error.localizedDescription); return }
    finishingJobs.insert(pending.id)
    replace(pending)
    let snapshot = pending
    work.async {
      var result = snapshot
      do {
        try TransferEngine(store: self.store, smbFactory: self.smbFactory).reconcilePublication(&result)
        if result.published {
          result.state = .cleanupPending
          result.error = result.keepsSource
            ? L("已只读核实完整目标；原文件按设置保留，点“继续”收尾。", "The destination was checked read-only; the originals are kept as set. Click “Continue” to finish.")
            : "已只读核实完整目标；请再次继续以核对并清理剩余源成员。"
        } else {
          result.state = .publicationUnknown
          result.error = result.error ?? "发布结果尚无法确认；保留两端，不重新提交。"
        }
      } catch {
        result.state = result.published ? .cleanupPending : .publicationUnknown
        result.error = "只读核对未完成；保留两端：" + error.localizedDescription
      }
      do { try self.store.saveJob(result) }
      catch { result.error = (result.error ?? "") + "；核对记录保存失败：" + error.localizedDescription }
      let resolved = result
      DispatchQueue.main.async {
        self.finishingJobs.remove(resolved.id)
        self.replace(resolved)
        self.refresh()
        self.schedule()
      }
    }
  }
  public func cancel(_ requested: TransferJob) {
    guard let job = jobs.first(where: { $0.id == requested.id }) else { return }
    guard !finishingJobs.contains(job.id), !job.state.terminal else { return }
    if activeID == job.id {
      control?.cancel()
      return
    }
    if Self.publicationUncertain(job) {
      var pending = job
      pending.state = .publicationUnknown
      pending.error = "发布结果待核对；不能取消、删除临时数据或改名。请继续执行只读核对。"
      do { try store.saveJob(pending); replace(pending) }
      catch { errorHandler?(error.localizedDescription); return }
      errorHandler?(pending.error!)
      return
    }
    if job.release == true && job.cleaned.isEmpty {
      // Nothing deleted yet: put back what was held for deletion; the NAS
      // copy is not read or touched.
      finishingJobs.insert(job.id)
      onChange?()
      let pending = rebound(job)
      work.async {
        var j = pending
        do { try TransferEngine(store: self.store, smbFactory: self.smbFactory).cancelRelease(&j) } catch {
          j.state = .cleanupPending
          j.error = error.localizedDescription
          try? self.store.saveJob(j)
        }
        let result = j
        DispatchQueue.main.async {
          self.finishingJobs.remove(result.id)
          self.replace(result)
          self.onLibraryChange?()
          self.refresh()
          self.schedule()
        }
      }
      return
    }
    var cancelling = rebound(job)
    cancelling.state = job.published ? .cleanupPending : .temporaryCleanupPending
    cancelling.error = "正在停止并核对本任务暂存"
    do { try store.saveJob(cancelling) }
    catch { errorHandler?(error.localizedDescription); return }
    finishingJobs.insert(job.id)
    replace(cancelling)
    let cancellation = cancelling
    let keep = config.nasRecycle ?? false
    work.async {
      var j = cancellation
      do {
        let engine = TransferEngine(store: self.store, smbFactory: self.smbFactory)
        try engine.reconcilePublication(&j)
        if j.published {
          j.state = .cleanupPending
          j.error =
            "已停止清理；完整目标保留。剩余源成员 \(j.package.members.count-j.cleaned.count)，清理暂存：\(join(j.source.path,j.quarantine))"
        } else if Self.publicationUncertain(j) {
          j.state = .publicationUnknown
          j.error = "发布结果仍待核对；保留两端，未清理临时数据。"
        } else {
          try engine.cancelTemporary(&j)
          j.state = .cancelled
          j.error = nil
          self.purgeRecycled([j.source, j.destination], keep: keep)
        }
      } catch {
        j.state = j.published ? .cleanupPending : (Self.publicationUncertain(j) ? .publicationUnknown : .temporaryCleanupPending)
        j.error = error.localizedDescription
      }
      do { try self.store.saveJob(j) }
      catch {
        j.state = j.published ? .cleanupPending : (Self.publicationUncertain(j) ? .publicationUnknown : .temporaryCleanupPending)
        j.error = "取消记录写入失败；下次需重新核对暂存：" + error.localizedDescription
      }
      let result = j
      DispatchQueue.main.async {
        self.finishingJobs.remove(result.id)
        self.replace(result)
        self.onLibraryChange?()
        self.refresh()
        self.schedule()
      }
    }
  }
  public func register(_ paths: [String], name: String, side: Int) {
    guard !(side == 1 && config.smbEndpoint != nil), root(side).map(Self.directSMBRoot) != true else {
      errorHandler?("直接 SMB 模式暂不支持手动添加。")
      return
    }
    guard let root = root(side), !paths.isEmpty, !operationBusy, activeID == nil else {
      errorHandler?(L("请先暂停任务，再添加模型。", "Pause the task before adding a model."))
      return
    }
    operationBusy = true
    onChange?()
    let existing = config
    let pending = jobs
    work.async {
      do {
        let fs = try root.openVerified()
        let relative = try paths.map { p -> String in
          let resolved = URL(fileURLWithPath: p).standardizedFileURL.path
          guard resolved.hasPrefix(root.path + "/") else { throw ShelfError.message(L("所选文件必须在当前文件夹内", "The selection must be inside the current folder")) }
          return String(resolved.dropFirst(root.path.count + 1))
        }
        let isDir = try relative.count == 1 && fs.stamp(relative[0]).directory
        guard isDir || Set(relative.map(parentPath)).count == 1 else {
          throw ShelfError.message(L("几个文件必须在同一文件夹里", "The files must be in the same folder"))
        }
        if !isDir {
          for p in relative where !(try fs.stamp(p).regular) {
            throw ShelfError.message(L("只能选普通文件", "Only regular files can be selected"))
          }
        }
        var cfg = existing
        let spec = PackageSpec(name: name, paths: relative, directory: isDir, confirmed: true)
        let candidate = try Scanner.inspect(root, spec: spec, fs: fs)
        guard !pending.contains(where: { $0.blocks(candidate) }) else {
          throw ShelfError.message(L("所选文件正被未完成的任务使用", "The selection is used by an unfinished task"))
        }
        cfg.registrations[root.id, default: []].append(spec)
        _ = try Scanner.scan(root, registrations: cfg.registrations[root.id] ?? [])
        try self.store.saveConfig(cfg)
        DispatchQueue.main.async {
          self.config = cfg
          self.operationBusy = false
          self.refresh()
          self.schedule()
        }
      } catch {
        DispatchQueue.main.async {
          self.operationBusy = false
          self.errorHandler?(error.localizedDescription)
          self.onChange?()
          self.schedule()
        }
      }
    }
  }
  public func delete(_ package: ModelPackage, side: Int, permanent: Bool) {
    guard !(side == 1 && config.smbEndpoint != nil), root(side).map(Self.directSMBRoot) != true else {
      errorHandler?("直接 SMB 模式的独立删除与恢复尚未验收（A18）；此入口暂不可用，文件保留。")
      return
    }
    guard let root = root(side), online[side], !busy(package), activeID == nil else {
      errorHandler?(L("有任务在进行或未连接，请先暂停任务。", "A task is running or the folder is offline. Pause the task first."))
      return
    }
    let users = usersNow(of: package)
    guard users.isEmpty else {
      errorHandler?(inUseMessage(package, users, action: L("删除", "deleted")))
      refreshUsage()
      return
    }
    operationBusy = true
    onChange?()
    let keep = config.nasRecycle ?? false
    work.async {
      let result = DeletionService(store: self.store).delete(
        DeletionRecord(root: root, package: package, permanent: permanent))
      if permanent { self.purgeRecycled([root], keep: keep) }
      DispatchQueue.main.async {
        self.operationBusy = false
        self.refresh()
        if let error = result.error {
          self.errorHandler?(L("删除未完成：\(error)\n剩余内容：\n", "Deletion did not finish: \(error)\nRemaining:\n") + result.remaining.joined(separator: "\n"))
        }
        self.schedule()
      }
    }
  }
  /// Deletes the NAS copies of models that are also on the Mac, to free NAS
  /// space. Each Mac copy is hashed against the record first: it is all that
  /// remains afterwards.
  public func deleteNASCopies(_ targets: [String]) {
    guard activeID == nil, !operationBusy, online[0], online[1], let mac = root(0), let nas = root(1) else {
      errorHandler?(L("有任务在进行或未连接，请先暂停任务。", "A task is running or a side is offline. Pause the task first."))
      return
    }
    var skipped = [String]()
    let list = twins().filter { item in
      guard targets.contains(item.mac.target) else { return false }
      if pendingJob(for: item.nas) != nil || pendingJob(for: item.mac) != nil {
        skipped.append(L("\(item.nas.name)：有任务在进行", "\(item.nas.name): a task is running"))
        return false
      }
      let users = usersNow(of: item.nas)
      if !users.isEmpty {
        skipped.append(L("\(item.nas.name)：\(users.joined(separator: "、")) 正在使用", "\(item.nas.name): in use by \(users.joined(separator: ", "))"))
        return false
      }
      return true
    }
    guard !list.isEmpty else {
      if !skipped.isEmpty { errorHandler?(skipped.joined(separator: "\n")) }
      return
    }
    operationBusy = true
    onChange?()
    let keep = config.nasRecycle ?? false
    work.async {
      var deleted = [(String, UInt64)](), failures = skipped
      for item in list {
        do {
          let macFS = try mac.openVerified()
          let macNow = try Scanner.inspect(mac, spec: item.mac.spec, fs: macFS)
          let nasNow = try Scanner.inspect(nas, spec: item.nas.spec)
          guard item.copy.matches(mac: macNow, nas: nasNow) else {
            throw ShelfError.message(L("两边的文件和记录对不上了，没有删除。", "The files no longer match the record on both sides; nothing deleted."))
          }
          let base = item.mac.spec.paths[0]
          for file in item.copy.files {
            let path = item.copy.flat ? base : join(base, file.relative)
            let hash = try macFS.hash(path)
            // Reading it is not using it.
            FileCache.evict(mac.path + "/" + path)
            guard hash == file.sha256 else {
              throw ShelfError.message(L("Mac 上的 \(file.relative) 与记录的 SHA-256 不符，没有删除 NAS 上的。", "\(file.relative) on the Mac does not match the recorded SHA-256; the NAS copy was not deleted."))
            }
          }
          // Nothing on the Mac may have changed while it was read.
          guard item.copy.matches(mac: try Scanner.inspect(mac, spec: item.mac.spec, fs: macFS), nas: nasNow) else {
            throw ShelfError.message(L("核对时 Mac 上的文件变了，没有删除。", "The Mac files changed while they were read; nothing deleted."))
          }
          let result = DeletionService(store: self.store).delete(DeletionRecord(root: nas, package: nasNow, permanent: true))
          if let error = result.error {
            throw ShelfError.message(error + (result.remaining.isEmpty ? "" : L("\n剩余：", "\nRemaining: ") + result.remaining.joined(separator: "、")))
          }
          deleted.append((item.nas.target, item.copy.size))
        } catch {
          failures.append("\(item.nas.name)：\(error.localizedDescription)")
        }
      }
      if !deleted.isEmpty { self.purgeRecycled([nas], keep: keep) }
      DispatchQueue.main.async {
        self.operationBusy = false
        let gone = Set(deleted.map(\.0))
        self.copies.removeAll { $0.nasRoot == nas.id && gone.contains($0.target) }
        self.saveCopies()
        self.refresh()
        let freed = deleted.reduce(UInt64(0)) { $0 + $1.1 }
        var lines = [String]()
        if !deleted.isEmpty {
          lines.append(L("已删除 NAS 上的 \(deleted.count) 个副本，腾出约 \(bytesText(Int64(freed)))。Mac 上的那份都在。", "Deleted \(deleted.count) NAS copies, freeing about \(bytesText(Int64(freed))). The Mac copies are all there."))
        }
        if !failures.isEmpty { lines.append(L("没有删除：\n", "Not deleted:\n") + failures.joined(separator: "\n")) }
        (failures.isEmpty ? self.noticeHandler : self.errorHandler)?(lines.joined(separator: "\n\n"))
        self.schedule()
      }
    }
  }
  public func loadRecoveryRecords(_ completion: @escaping ([DeletionRecord]) -> Void) {
    guard activeID == nil, !operationBusy else { return }
    operationBusy = true
    onChange?()
    work.async {
      do {
        let records = try DeletionService(store: self.store).records().filter {
          !$0.restored && $0.hasRecoverableItems
        }
        DispatchQueue.main.async {
          self.operationBusy = false
          self.onChange?()
          completion(records)
          self.schedule()
        }
      } catch {
        DispatchQueue.main.async {
          self.operationBusy = false
          self.onChange?()
          self.errorHandler?(error.localizedDescription)
          self.schedule()
        }
      }
    }
  }
  public func restoreLast() { restoreRecord(id: nil) }
  // Resolve the selection against the current journal, never a stale UI record.
  public func restoreRecord(id: String?) {
    guard activeID == nil, !operationBusy else { return }
    operationBusy = true
    onChange?()
    work.async {
      do {
        let service = DeletionService(store: self.store)
        guard
          let record = try service.records().last(where: {
            !$0.restored && $0.hasRecoverableItems && (id == nil || $0.id == id)
          })
        else { throw ShelfError.message("所选恢复记录不存在、已处理或没有可恢复内容；请刷新待恢复记录。") }
        guard !Self.directSMBRoot(record.root) else {
          throw ShelfError.message("直接 SMB 模式的删除恢复尚未验收（A18）；记录和文件保留。")
        }
        let result = try service.restore(record)
        DispatchQueue.main.async {
          self.operationBusy = false
          self.refresh()
          self.noticeHandler?("\(result.package.name)\n\(result.recoverySummary)")
          self.schedule()
        }
      } catch {
        DispatchQueue.main.async {
          self.operationBusy = false
          self.onChange?()
          self.errorHandler?(error.localizedDescription)
          self.schedule()
        }
      }
    }
  }
}
