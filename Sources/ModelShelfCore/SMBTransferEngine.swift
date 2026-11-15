import CryptoKit
import Darwin
import Foundation

/// The production direct-SMB path. Publication requests are submitted at most
/// once per recorded intent. Reopening the app only performs read-only proof
/// reconciliation until the exact published object has been established.
public final class SMBTransferEngine {
  public let store: JournalStore
  public let remote: any SMBRemoteFileSystem
  public var progress: ((TransferJob) -> Void)?
  public var hook: ((SMBTransferEvent, TransferJob) throws -> Void)?
  public var reserveBytes: UInt64 = 16 * 1024 * 1024
  private var started = Date()
  private var transferred: UInt64 = 0
  private var lastProgress = Date.distantPast
  public init(store: JournalStore, remote: any SMBRemoteFileSystem) {
    self.store = store; self.remote = remote
  }
  private func upload(_ job: TransferJob) -> Bool { job.sourceSide != job.smb?.remoteSide }
  private func persist(_ job: inout TransferJob, _ state: JobState? = nil) throws {
    if let state { job.state = state; if state != .copying { job.rate = 0 } }
    job.updated = Date(); try store.saveJob(job); progress?(job)
  }
  private func binding(_ job: TransferJob) throws -> SMBTransferBinding {
    guard let b = job.smb, [0, 1].contains(b.remoteSide), job.sourceSide != nil,
      b.endpoint == remote.endpoint, relativeSafe(job.targetName), !job.targetName.contains("/"),
      !job.targetName.hasPrefix(".modelshelf-")
    else { throw ShelfError.message("SMB 任务配置或目标名称无效") }
    try b.endpoint.validate()
    guard Set(job.package.members.map(\.relative)).count == job.package.members.count,
      Set(job.package.members.map(\.source)).count == job.package.members.count,
      Set(job.package.directories.map(\.relative)).count == job.package.directories.count,
      Set(job.package.members.map(\.relative)).isDisjoint(with: Set(job.package.directories.map(\.relative))),
      job.package.members.allSatisfy({ relativeSafe($0.relative) && relativeSafe($0.source) && $0.stamp.links == 1 }),
      job.package.directories.allSatisfy({ relativeSafe($0.source) && ($0.relative.isEmpty || relativeSafe($0.relative)) })
    else { throw ShelfError.message("模型包成员重复、路径不安全或共享硬链接不明；停止移动") }
    if job.publishIntent, let attempted = b.attemptedTargetName, attempted != job.targetName {
      throw ShelfError.message("发布意图的目标名称已变化；保留两端，不提交新请求")
    }
    guard b.namespace.isUsable else { throw ShelfError.message("SMB 库身份不可用；保留两端") }
    try remote.validateNamespace(b.namespace)
    return b
  }
  private func check(_ job: TransferJob, _ control: TaskControl) throws {
    try control.check(); _ = try binding(job)
    _ = try (upload(job) ? job.source : job.destination).openVerified()
  }
  private func record(_ error: Error, operation: String, job: inout TransferJob) {
    let phase = job.smb?.phase.rawValue ?? "unknown"
    job.smb?.rawErrors.append(SMBErrorRecord(operation: operation, phase: phase,
      code: Int64((error as NSError).code), message: error.localizedDescription))
  }
  private func uncertain(_ job: inout TransferJob, _ message: String) throws {
    job.smb?.phase = .unknown; job.error = message; job.publishIntent = true
    try persist(&job, .publicationUnknown)
  }

  public func run(_ initial: TransferJob, control: TaskControl = TaskControl()) -> TransferJob {
    var job = initial
    started = Date(); transferred = 0
    do {
      guard !job.state.terminal else { return job }
      _ = try binding(job)
      if job.publishIntent || job.smb?.phase == .intentPersisted || job.smb?.phase == .unknown {
        try reconcilePublication(&job, control: control)
        guard job.published else { return job }
      }
      if job.published {
        try cleanup(&job, control)
        return job
      }
      if job.smb?.phase == .rejected {
        // A new target is a separate explicit user choice. A bare retry never
        // repeats the original rejected publication request.
        guard job.targetName != job.smb?.attemptedTargetName else {
          throw ShelfError.message("发布请求已被服务器明确拒绝；请选择新的目标名称或取消。普通重试不会重复提交。")
        }
        job.smb?.phase = .prepared
      }
      try check(job, control)
      job.error = nil
      try persist(&job, .preflight)
      if upload(job) { try prepareUpload(&job, control) }
      else { try prepareDownload(&job, control) }
      try hook?(.afterPrepared, job)
      try check(job, control)
      try publish(&job, control)
      if job.published { try cleanup(&job, control) }
    } catch {
      let ambiguous = job.smb?.phase == .intentPersisted || job.smb?.phase == .unknown
      if ambiguous && !job.published {
        job.smb?.phase = .unknown; job.state = .publicationUnknown
        record(error, operation: "publication-or-reconciliation", job: &job)
        job.error = "发布结果待核对；保留源和临时数据，不重新提交发布。" + error.localizedDescription
      } else if job.published {
        job.state = .cleanupPending; job.error = "已停止源清理；保留已发布目标与剩余源：" + error.localizedDescription
      } else if case ShelfError.paused = error { job.state = .paused; job.error = error.localizedDescription }
      else if case ShelfError.cancelled = error {
        // Cancellation is a separate explicit action: never delete staging as
        // an incidental consequence of a transport exception or a stale UI flag.
        job.state = .temporaryCleanupPending; job.error = "复制已停止；临时数据需安全清理"
      } else {
        job.state = error.localizedDescription.contains("源变化") ? .sourceChanged : .failed
        job.error = error.localizedDescription
      }
      job.rate = 0; job.updated = Date()
      do { try store.saveJob(job) } catch { job.error = (job.error ?? "") + "；任务持久化失败：" + error.localizedDescription }
      progress?(job)
    }
    return job
  }

  /// Reads only. Even when the old staging name still exists, an outstanding
  /// SMB request may commit later. It therefore never retracts an intent.
  public func reconcilePublication(_ job: inout TransferJob, control: TaskControl = TaskControl()) throws {
    guard job.publishIntent || job.published || job.smb?.phase == .unknown || job.smb?.phase == .intentPersisted else { return }
    do {
      _ = try binding(job); try control.check(); try hook?(.beforeReconcile, job)
      if upload(job) {
        guard let proof = job.smb?.payloadIdentity,
          let final = try remote.stat(job.targetName), final.identity == proof,
          try remote.stat(job.payload) == nil
        else {
          try uncertain(&job, "尚无可靠证据确认发布完成；保留两端。临时名称仍存在也不能排除延迟提交。")
          return
        }
        try verifyRemoteTarget(job, base: job.targetName, control)
        try verifyLocalSource(job, allowCleaned: job.published, control)
      } else {
        let dst = try job.destination.openVerified()
        guard let proof = job.smb?.localPayloadStamp,
          try dst.exists(job.targetName), proof.sameIdentity(try dst.stamp(job.targetName)),
          !(try dst.exists(job.payload))
        else {
          try uncertain(&job, "本地发布对象身份尚未确认；保留两端")
          return
        }
        try verifyLocalTarget(job, base: job.targetName, control)
        try verifyRemoteSource(job, allowCleaned: job.published, control)
      }
      job.published = true; job.smb?.phase = .verified; job.error = nil
      try persist(&job, .cleanupPending); try hook?(.afterReconcile, job)
    } catch {
      if !job.published {
        job.smb?.phase = .unknown; job.state = .publicationUnknown
        job.error = "身份或完整性核对失败；保留两端：" + error.localizedDescription
        record(error, operation: "read-only-reconcile", job: &job)
        try store.saveJob(job); progress?(job)
      }
      throw error
    }
  }

  public func cancelTemporary(_ job: TransferJob) throws {
    var mutable = job
    try cancelTemporary(&mutable)
  }
  public func cancelTemporary(_ job: inout TransferJob) throws {
    _ = try binding(job)
    guard !job.published, !job.publishIntent,
      ![SMBPublicationPhase.intentPersisted, .unknown, .verified, .cleaning, .completed].contains(job.smb!.phase)
    else { throw ShelfError.message("发布已开始或结果待核对；禁止取消、删除临时包或重新提交。请先只读核对。") }
    do {
      if upload(job) { try removeRemoteIncoming(&job) }
      else { try removeLocalIncoming(job) }
    } catch {
      job.state = .temporaryCleanupPending; job.error = error.localizedDescription
      record(error, operation: "temporary-cleanup", job: &job)
      try store.saveJob(job); throw error
    }
  }

  private func inventory(_ base: String) throws -> [SMBManifestNode] {
    var result = [SMBManifestNode]()
    func walk(_ path: String, _ relative: String) throws {
      let entry = try remote.requireIdentity(path)
      guard entry.kind != .file || entry.links == 1 else { throw ShelfError.message("共享硬链接或链接数不明：\(path)") }
      result.append(SMBManifestNode(source: path, relative: relative, entry: entry))
      if entry.kind == .directory {
        let children = try remote.list(path)
        guard Set(children.map(\.name)).count == children.count else { throw ShelfError.message("SMB 枚举重复成员") }
        for child in children.sorted(by: { $0.name < $1.name }) {
          guard relativeSafe(child.name), !child.name.contains("/") else { throw ShelfError.message("SMB 成员路径越界") }
          try walk(join(path, child.name), join(relative, child.name))
        }
        guard try Set(remote.list(path).map(\.name)) == Set(children.map(\.name)),
          try remote.requireIdentity(path).identity == entry.identity
        else { throw ShelfError.message("源变化：SMB 枚举期间目录改变") }
      }
    }
    try walk(base, "")
    return result.sorted { $0.relative < $1.relative }
  }
  private func sourceInventory(_ job: TransferJob) throws -> [SMBManifestNode] {
    var nodes = [SMBManifestNode]()
    for path in job.package.spec.paths {
      let tree = try inventory(path)
      nodes += tree.map { node in
        var n = node
        n.relative = job.package.spec.directory ? node.relative : (node.relative.isEmpty ? (path as NSString).lastPathComponent : join((path as NSString).lastPathComponent, node.relative))
        return n
      }
    }
    return nodes.sorted { $0.relative < $1.relative }
  }
  private func remoteHash(_ path: String, expected: SMBIdentity, _ control: TaskControl) throws -> String {
    var hash = SHA256()
    try remote.readFile(path, expected: expected) { chunk in try control.check(); hash.update(data: chunk) }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }
  private func validateLayout(_ job: TransferJob, nodes: [SMBManifestNode]) throws {
    guard Set(nodes.map(\.relative)).count == nodes.count, Set(nodes.map(\.source)).count == nodes.count,
      Set(nodes.filter { $0.entry.kind == .file }.map(\.relative)) == Set(job.package.members.map(\.relative)),
      Set(nodes.filter { $0.entry.kind == .directory && !$0.relative.isEmpty }.map(\.relative))
        == Set(job.package.directories.map(\.relative).filter { !$0.isEmpty }),
      !nodes.contains(where: { $0.entry.kind == .unsafe })
    else { throw ShelfError.message("整包成员或目录清单不一致；保留源") }
  }
  private func verifyRemoteTarget(_ job: TransferJob, base: String, _ control: TaskControl) throws {
    _ = try binding(job)
    let nodes = try inventory(base)
    guard let proof = job.smb?.payloadIdentity, nodes.first(where: { $0.relative.isEmpty })?.entry.identity == proof else {
      throw ShelfError.message("SMB 发布对象身份不匹配；禁止源清理")
    }
    try validateLayout(job, nodes: nodes)
    let recorded = job.smb?.payloadManifest ?? []
    guard Set(recorded.map(\.relative)).count == recorded.count else { throw ShelfError.message("SMB 发布清单含重复路径") }
    let proofs = Dictionary(uniqueKeysWithValues: recorded.map { ($0.relative, $0) })
    guard Set(proofs.keys) == Set(nodes.map(\.relative)) else { throw ShelfError.message("SMB 发布清单身份记录不完整") }
    for node in nodes {
      try control.check()
      guard let old = proofs[node.relative], old.entry.identity == node.entry.identity else {
        throw ShelfError.message("SMB 目标成员身份已变化：\(node.relative)")
      }
      if node.entry.kind == .file {
        guard let hash = job.hashes[node.relative], old.sha256 == hash,
          node.entry.size == old.entry.size,
          try remoteHash(node.source, expected: old.entry.identity, control) == hash
        else { throw ShelfError.message("SHA-256 内容校验失败：\(node.relative)") }
      }
    }
  }
  private func verifyLocalTarget(_ job: TransferJob, base: String, _ control: TaskControl) throws {
    let dst = try job.destination.openVerified()
    try TransferEngine(store: store).verifyTarget(job, fs: dst, base: base, control: control, requireSource: false)
  }
  private func verifyLocalSource(_ job: TransferJob, allowCleaned: Bool = false, _ control: TaskControl) throws {
    let src = try job.source.openVerified()
    let local = TransferEngine(store: store)
    if allowCleaned { try local.validateRemaining(job, src: src) }
    else {
      try local.requireUnchanged(job.package, Scanner.inspect(job.source, spec: job.package.spec, fs: src), source: job.source)
    }
    for (index, m) in job.package.members.enumerated() {
      try control.check()
      let held = job.quarantine + "/member-\(index)"
      let path: String
      if try src.exists(m.source) { path = m.source }
      else if try allowCleaned && src.exists(held) { path = held }
      else if allowCleaned && job.cleaned.contains(m.relative) { continue }
      else { throw ShelfError.message("源变化：成员已消失 \(m.source)") }
      let current = try src.stamp(path)
      guard m.stamp.sameFile(current), current.links == 1 else { throw ShelfError.message("源变化：\(m.source)") }
      if let hash = job.hashes[m.relative], try src.hash(path, checkpoint: { try control.check() }) != hash {
        throw ShelfError.message("源变化：内容校验失败 \(m.source)")
      }
    }
  }
  private func verifyRemoteSource(_ job: TransferJob, allowCleaned: Bool = false,
                                  verifyHashes: Bool = true, _ control: TaskControl) throws {
    _ = try binding(job)
    let recorded = job.smb?.sourceManifest ?? []
    guard !recorded.isEmpty, Set(recorded.map(\.source)).count == recorded.count,
      Set(recorded.map(\.relative)).count == recorded.count else { throw ShelfError.message("SMB 源身份清单缺失或重复") }
    var observed = [SMBManifestNode]()
    for p in job.package.spec.paths where try remote.stat(p) != nil {
      observed += try inventory(p).map { n in
        var node = n; node.relative = job.package.spec.directory ? n.relative : (n.relative.isEmpty ? (p as NSString).lastPathComponent : join((p as NSString).lastPathComponent, n.relative)); return node
      }
    }
    let expected = Dictionary(uniqueKeysWithValues: recorded.map { ($0.source, $0) })
    for n in observed {
      guard let old = expected[n.source], old.entry.identity == n.entry.identity,
        old.entry.kind == n.entry.kind,
        n.entry.kind != .file || old.entry.sameObjectAndContentMetadata(n.entry)
      else { throw ShelfError.message("源变化：SMB 新增、替换或修改成员 \(n.source)") }
      if verifyHashes, n.entry.kind == .file, let hash = old.sha256 {
        guard try remoteHash(n.source, expected: old.entry.identity, control) == hash else { throw ShelfError.message("源变化：SMB 内容 \(n.source)") }
      }
    }
    let paths = Set(observed.map(\.source))
    for n in recorded where !paths.contains(n.source) {
      let wasCleaned = job.smb?.remoteCleaned.contains(n.source) ?? false
      let wasAttempted = job.smb?.remoteCleanupUncertain == n.source
      guard allowCleaned && (wasCleaned || wasAttempted) else { throw ShelfError.message("源变化：SMB 成员消失 \(n.source)") }
    }
  }

  private func prepareUpload(_ job: inout TransferJob, _ control: TaskControl) throws {
    let src = try job.source.openVerified()
    try src.requireExclusiveRename("源")
    try verifyLocalSource(job, control)
    guard try remote.stat(job.targetName) == nil else { throw ShelfError.message("同名冲突：不会覆盖或合并 \(job.targetName)") }
    let free = try remote.availableBytes
    guard free >= job.package.size, free - job.package.size >= reserveBytes else { throw ShelfError.message("SMB 目标可用空间不足") }
    if job.smb?.incomingIdentity == nil {
      if try remote.stat(".modelshelf-incoming") == nil { _ = try remote.createDirectoryExclusive(".modelshelf-incoming") }
      _ = try remote.requireIdentity(".modelshelf-incoming")
      guard try remote.stat(job.incoming) == nil else { throw ShelfError.message("未记录的 SMB 临时目录；归属不明，保留数据") }
      let incoming = try remote.createDirectoryExclusive(job.incoming)
      job.smb?.incomingIdentity = incoming.identity; try persist(&job)
      _ = try remote.createFileExclusive(job.incoming + "/owner", didCreate: { entry in
        job.smb?.ownerIdentity = entry.identity; try self.persist(&job)
      }) { append in try append(Data(job.token.utf8)) }
    }
    _ = try remote.requireIdentity(job.incoming, expected: job.smb?.incomingIdentity)
    if job.smb?.payloadIdentity == nil {
      guard try remote.stat(job.payload) == nil else { throw ShelfError.message("未记录的 SMB 载荷；保留数据") }
      let payload = try remote.createDirectoryExclusive(job.payload)
      let payloadPath = job.payload
      job.smb?.payloadIdentity = payload.identity
      job.smb?.payloadManifest = [SMBManifestNode(source: payloadPath, relative: "", entry: payload)]
      try persist(&job)
    }
    _ = try remote.requireIdentity(job.payload, expected: job.smb?.payloadIdentity)
    for d in job.package.directories.sorted(by: { $0.relative.count < $1.relative.count }) where !d.relative.isEmpty {
      let path = join(job.payload, d.relative)
      if let old = job.smb?.payloadManifest.first(where: { $0.relative == d.relative }) {
        _ = try remote.requireIdentity(path, expected: old.entry.identity)
      } else {
        guard try remote.stat(path) == nil else { throw ShelfError.message("未登记的临时子目录；保留 \(d.relative)") }
        let entry = try remote.createDirectoryExclusive(path)
        job.smb?.payloadManifest.append(SMBManifestNode(source: path, relative: d.relative, entry: entry)); try persist(&job)
      }
    }
    job.completedBytes = 0; job.reused = []; try persist(&job, .copying)
    for m in job.package.members {
      try check(job, control)
      let path = join(job.payload, m.relative)
      if let old = job.smb?.payloadManifest.first(where: { $0.relative == m.relative }) {
        if let hash = old.sha256, job.hashes[m.relative] == hash,
          let current = try remote.stat(path), current.identity == old.entry.identity,
          try remoteHash(path, expected: old.entry.identity, control) == hash,
          try src.hash(m.source, checkpoint: { try control.check() }) == hash {
          job.completedBytes += m.stamp.size; job.reused.append(m.relative); try persist(&job); continue
        }
        if job.smb?.cleanupUncertain.contains(path) == true, try remote.stat(path) != nil {
          throw ShelfError.message("临时成员删除结果待核对；不重复删除或写入 \(m.relative)")
        }
        if try remote.stat(path) != nil {
          // Persist deletion intent before sending, so a crash cannot turn an
          // ambiguous old SET_DISPOSITION into an unrecorded resubmission.
          if job.smb?.cleanupUncertain.contains(path) != true { job.smb?.cleanupUncertain.append(path) }
          try persist(&job)
          let result = try remote.removeExpected(path, expected: old.entry.identity, directory: false)
          job.smb?.rawErrors += result.errors
          guard result.state == .applied else { try persist(&job); throw ShelfError.message("临时成员删除尚未确认；保留源") }
        }
        job.smb?.cleanupUncertain.removeAll { $0 == path }
        job.smb?.payloadManifest.removeAll { $0.relative == m.relative }; job.hashes[m.relative] = nil
        try persist(&job)
      }
      guard try remote.stat(path) == nil else { throw ShelfError.message("临时成员归属不明；保留 \(m.relative)") }
      let input = try src.file(m.source)
      defer { close(input) }
      guard m.stamp.sameFile(try stampFD(input)) else { throw ShelfError.message("源变化：\(m.source)") }
      var hash = SHA256(); job.currentMember = m.relative; job.currentMemberBytes = 0
      let begin = Date()
      let entry = try remote.createFileExclusive(path, didCreate: { entry in
        job.smb?.payloadManifest.append(SMBManifestNode(source: path, relative: m.relative, entry: entry))
        try self.persist(&job)
      }) { append in
        var buffer = [UInt8](repeating: 0, count: 1024 * 1024)
        while true {
          try control.check()
          let n = Darwin.read(input, &buffer, buffer.count)
          if n < 0 && errno == EINTR { continue }
          guard n >= 0 else { throw ShelfError.posix("复制源读取", errno) }
          if n == 0 { break }
          let data = Data(buffer[0..<n]); try append(data); hash.update(data: data)
          self.advance(&job, bytes: UInt64(n))
        }
      }
      job.copySeconds += Date().timeIntervalSince(begin)
      guard m.stamp.sameFile(try stampFD(input)), m.stamp.sameFile(try src.stamp(m.source)), entry.size == m.stamp.size else { throw ShelfError.message("源变化：\(m.source)") }
      let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
      job.hashes[m.relative] = digest
      job.smb?.payloadManifest.removeAll { $0.relative == m.relative }
      job.smb?.payloadManifest.append(SMBManifestNode(source: path, relative: m.relative, entry: entry, sha256: digest))
      job.currentMember = nil; job.currentMemberBytes = nil
      try persist(&job); try hook?(.afterMember, job)
    }
    try persist(&job, .verifying)
    let verifyStart = Date()
    try verifyLocalSource(job, control)
    try verifyRemoteTarget(job, base: job.payload, control)
    job.verifySeconds += Date().timeIntervalSince(verifyStart)
    job.smb?.phase = .prepared; try persist(&job)
  }

  private func prepareDownload(_ job: inout TransferJob, _ control: TaskControl) throws {
    let dst = try job.destination.openVerified()
    try dst.requireExclusiveRename("目标")
    guard !(try dst.exists(job.targetName)) else { throw ShelfError.message("同名冲突：不会覆盖或合并 \(job.targetName)") }
    let fresh = try SMBScanner.inspect(remote: remote, rootID: job.source.id, spec: job.package.spec)
    try TransferEngine(store: store).requireUnchanged(job.package, fresh, source: job.source)
    if job.smb?.sourceManifest.isEmpty == true {
      let nodes = try sourceInventory(job)
      try validateLayout(job, nodes: nodes)
      job.smb?.sourceManifest = nodes; try persist(&job)
    }
    try verifyRemoteSource(job, control)
    let free = try dst.volume().available
    guard free >= job.package.size, free - job.package.size >= reserveBytes else { throw ShelfError.message("本地目标可用空间不足") }
    if job.smb?.localIncomingStamp == nil {
      guard !(try dst.exists(job.incoming)) else { throw ShelfError.message("本地临时目录身份未登记；保留数据") }
      try dst.mkdir(job.incoming)
      let stamp = try dst.stamp(job.incoming); job.smb?.localIncomingStamp = stamp; try persist(&job)
      try dst.write(job.incoming + "/owner", data: Data(job.token.utf8))
      let owner = try dst.stamp(job.incoming + "/owner"); job.smb?.localOwnerStamp = owner; try persist(&job)
    }
    guard job.smb!.localIncomingStamp!.sameIdentity(try dst.stamp(job.incoming)),
      let owner = job.smb?.localOwnerStamp, owner.sameIdentity(try dst.stamp(job.incoming + "/owner")),
      try dst.read(job.incoming + "/owner") == Data(job.token.utf8)
    else { throw ShelfError.message("本地临时目录或 owner 身份已变化") }
    if job.smb?.localPayloadStamp == nil {
      guard !(try dst.exists(job.payload)) else { throw ShelfError.message("本地载荷身份未登记；保留数据") }
      try dst.mkdir(job.payload)
      let payloadStamp = try dst.stamp(job.payload)
      job.smb?.localPayloadStamp = payloadStamp
      job.payloadStamp = job.smb?.localPayloadStamp; try persist(&job)
    }
    guard job.smb!.localPayloadStamp!.sameIdentity(try dst.stamp(job.payload)) else { throw ShelfError.message("本地载荷身份变化") }
    for d in job.package.directories.sorted(by: { $0.relative.count < $1.relative.count }) where !d.relative.isEmpty {
      let path = join(job.payload, d.relative)
      if let expected = job.smb?.localPayloadNodes[d.relative] {
        guard expected.sameIdentity(try dst.stamp(path)) else { throw ShelfError.message("本地临时子目录身份改变") }
      } else {
        guard !(try dst.exists(path)) else { throw ShelfError.message("本地临时子目录归属不明") }
        try dst.mkdir(path)
        let stamp = try dst.stamp(path); job.smb?.localPayloadNodes[d.relative] = stamp; try persist(&job)
      }
    }
    job.completedBytes = 0; job.reused = []; try persist(&job, .copying)
    for m in job.package.members {
      try check(job, control)
      guard let proof = job.smb?.sourceManifest.first(where: { $0.source == m.source }) else { throw ShelfError.message("SMB 源成员身份缺失") }
      let path = join(job.payload, m.relative)
      if try dst.exists(path), let expected = job.smb?.localPayloadNodes[m.relative],
        expected.sameIdentity(try dst.stamp(path)), let hash = job.hashes[m.relative], try dst.hash(path) == hash,
        try remoteHash(m.source, expected: proof.entry.identity, control) == hash {
        job.completedBytes += m.stamp.size; job.reused.append(m.relative); try persist(&job); continue
      }
      let held = job.incoming + "/partial-" + digestID(m.relative)
      if try dst.exists(path) || dst.exists(held) {
        guard let expected = job.smb?.localPayloadNodes[m.relative] else { throw ShelfError.message("本地临时成员身份未登记；保留数据") }
        if !(try dst.exists(held)) {
          guard expected.sameIdentity(try dst.stamp(path)) else { throw ShelfError.message("本地临时成员已被替换；保留数据") }
          try dst.rename(path, toRoot: dst, to: held)
        }
        guard expected.sameIdentity(try dst.stamp(held)) else {
          if !(try dst.exists(path)) { try? dst.rename(held, toRoot: dst, to: path) }
          throw ShelfError.message("本地临时成员隔离身份不匹配；保留数据")
        }
        guard !(try dst.exists(path)) else { throw ShelfError.message("本地临时路径出现新对象；保留两者") }
        try dst.unlink(held)
        job.smb?.localPayloadNodes[m.relative] = nil; job.hashes[m.relative] = nil; try persist(&job)
      }
      let output = try dst.file(path, write: true, exclusive: true)
      var hash = SHA256(); job.currentMember = m.relative; job.currentMemberBytes = 0
      let begin = Date()
      do {
        let created = try stampFD(output); job.smb?.localPayloadNodes[m.relative] = created; try persist(&job)
        let after = try remote.readFile(m.source, expected: proof.entry.identity) { chunk in
          try control.check()
          try chunk.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
              let n = Darwin.write(output, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
              if n < 0 && errno == EINTR { continue }
              guard n > 0 else { throw ShelfError.posix("本地复制写入", errno) }
              offset += n
            }
          }
          hash.update(data: chunk); self.advance(&job, bytes: UInt64(chunk.count))
        }
        guard proof.entry.sameObjectAndContentMetadata(after) else { throw ShelfError.message("源变化：SMB 读取期间成员改变") }
        guard fsync(output) == 0 else { throw ShelfError.posix("同步本地载荷", errno) }
        let completed = try stampFD(output); job.smb?.localPayloadNodes[m.relative] = completed
        close(output)
      } catch { close(output); throw error }
      job.copySeconds += Date().timeIntervalSince(begin)
      let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
      job.hashes[m.relative] = digest
      if let index = job.smb?.sourceManifest.firstIndex(where: { $0.source == m.source }) { job.smb?.sourceManifest[index].sha256 = digest }
      job.currentMember = nil; job.currentMemberBytes = nil
      try persist(&job); try hook?(.afterMember, job)
    }
    try persist(&job, .verifying)
    let verifyStart = Date()
    try verifyRemoteSource(job, control)
    try verifyLocalTarget(job, base: job.payload, control)
    job.verifySeconds += Date().timeIntervalSince(verifyStart)
    job.smb?.phase = .prepared; try persist(&job)
  }

  private func advance(_ job: inout TransferJob, bytes: UInt64) {
    job.completedBytes += bytes; job.currentMemberBytes = (job.currentMemberBytes ?? 0) + bytes
    transferred += bytes; job.rate = Double(transferred) / max(0.001, Date().timeIntervalSince(started))
    if Date().timeIntervalSince(lastProgress) >= 0.2 { progress?(job); lastProgress = Date() }
  }
  private func publish(_ job: inout TransferJob, _ control: TaskControl) throws {
    try check(job, control)
    guard job.smb?.phase == .prepared else { throw ShelfError.message("未完成整包校验，禁止发布") }
    job.smb?.phase = .intentPersisted; job.smb?.attemptedTargetName = job.targetName
    job.smb?.publishAttempts += 1; job.publishIntent = true
    try persist(&job, .publishing)
    try hook?(.beforePublish, job)
    if upload(job) {
      let result: SMBMutationResult
      do { result = try remote.renameNoReplace(job.payload, to: job.targetName, expected: job.smb!.payloadIdentity!) }
      catch { record(error, operation: "rename-no-replace", job: &job); throw error }
      job.smb?.rawErrors += result.errors
      if result.state == .rejected {
        job.smb?.phase = .rejected; job.publishIntent = false
        job.error = "服务器明确拒绝发布，源和临时包均保留；可改名或取消"
        try persist(&job, .failed); return
      }
      if result.state == .unknown { try uncertain(&job, "SMB 发布响应不确定；保留两端，仅允许只读核对"); return }
    } else {
      let dst = try job.destination.openVerified()
      do { try dst.rename(job.payload, toRoot: dst, to: job.targetName) }
      catch {
        if try dst.exists(job.payload), job.smb!.localPayloadStamp!.sameIdentity(try dst.stamp(job.payload)) {
          job.smb?.phase = .rejected; job.publishIntent = false; try persist(&job, .failed)
        }
        throw error
      }
    }
    try hook?(.afterPublishBeforePersist, job)
    try reconcilePublication(&job, control: control)
  }
  private func cleanup(_ job: inout TransferJob, _ control: TaskControl) throws {
    try check(job, control); try hook?(.beforeSourceCleanup, job)
    if upload(job) { try cleanupLocalSource(&job, control) }
    else { try cleanupRemoteSource(&job, control) }
    job.smb?.phase = .completed; job.error = nil; job.rate = 0
    try persist(&job, .completed)
  }
  private func cleanupLocalSource(_ job: inout TransferJob, _ control: TaskControl) throws {
    let src = try job.source.openVerified()
    try src.requireExclusiveRename("源")
    try verifyRemoteTarget(job, base: job.targetName, control)
    try verifyLocalSource(job, allowCleaned: true, control)
    let local = TransferEngine(store: store)
    try local.prepareOwned(src, path: job.quarantine, job: job)
    job.smb?.phase = .cleaning; try persist(&job, .cleaning)
    for (index, m) in job.package.members.enumerated() {
      try check(job, control)
      try local.validateRemaining(job, src: src)
      let held = job.quarantine + "/member-\(index)"
      if try !src.exists(m.source) && !src.exists(held) {
        guard job.cleaned.contains(m.relative) else { throw ShelfError.message("源变化：未记录的成员消失 \(m.source)") }
        continue
      }
      try verifyRemoteTarget(job, base: job.targetName, control)
      guard let hash = job.hashes[m.relative] else { throw ShelfError.message("缺少源校验记录") }
      if !(try src.exists(held)) {
        guard m.stamp.sameFile(try src.stamp(m.source)), try src.hash(m.source) == hash else { throw ShelfError.message("源变化：\(m.source)") }
        try src.rename(m.source, toRoot: src, to: held)
      }
      guard m.stamp.sameFile(try src.stamp(held)), try src.hash(held) == hash else {
        if !(try src.exists(m.source)) { try? src.rename(held, toRoot: src, to: m.source) }
        throw ShelfError.message("源变化：清理暂存成员已保留")
      }
      // Record the deletion attempt first; after a local crash a missing held
      // file is safe to reconcile because the verified target still exists.
      if !job.cleaned.contains(m.relative) { job.cleaned.append(m.relative) }
      try persist(&job)
      try src.unlink(held); try persist(&job); try hook?(.afterSourceMemberCleanup, job)
    }
    try local.validateRemaining(job, src: src)
    for d in job.package.directories.sorted(by: { $0.source.count > $1.source.count }) where try src.exists(d.source) {
      guard d.stamp.sameIdentity(try src.stamp(d.source)), try src.names(d.source).isEmpty else { throw ShelfError.message("源变化：目录非空或身份改变") }
      try src.unlink(d.source, directory: true)
    }
    if try src.exists(job.quarantine) {
      guard try src.read(job.quarantine + "/owner") == Data(job.token.utf8), try src.names(job.quarantine) == ["owner"] else { throw ShelfError.message("源暂存归属或清单变化") }
      try src.unlink(job.quarantine + "/owner"); try src.unlink(job.quarantine, directory: true)
    }
    try removeRemoteIncoming(&job)
  }
  private func cleanupRemoteSource(_ job: inout TransferJob, _ control: TaskControl) throws {
    try verifyLocalTarget(job, base: job.targetName, control)
    try verifyRemoteSource(job, allowCleaned: true, control)
    job.smb?.phase = .cleaning; try persist(&job, .cleaning)
    let nodes = (job.smb?.sourceManifest ?? []).sorted {
      if $0.entry.kind != $1.entry.kind { return $0.entry.kind == .file }
      return $0.source.count > $1.source.count
    }
    for node in nodes {
      try check(job, control)
      if job.smb?.remoteCleaned.contains(node.source) == true { continue }
      try verifyRemoteSource(job, allowCleaned: true, verifyHashes: false, control)
      try verifyLocalTarget(job, base: job.targetName, control)
      if job.smb?.remoteCleanupUncertain == node.source {
        guard try remote.stat(node.source) == nil else { throw ShelfError.message("SMB 源删除结果仍待核对；不重复提交 \(node.source)") }
      } else {
        let current = try remote.requireIdentity(node.source, expected: node.entry.identity)
        if current.kind == .file {
          guard let hash = node.sha256, try remoteHash(node.source, expected: node.entry.identity, control) == hash else { throw ShelfError.message("源变化：SMB 内容改变") }
        } else {
          guard try remote.list(node.source).isEmpty else { throw ShelfError.message("源变化：SMB 目录非空") }
        }
        job.smb?.remoteCleanupUncertain = node.source; try persist(&job)
        let content: SMBDeleteProof?
        if node.entry.kind == .file {
          guard let hash = node.sha256 else { throw ShelfError.message("源清理缺少内容证明") }
          content = SMBDeleteProof(entry: node.entry, sha256: hash)
        } else { content = nil }
        let result = try remote.removeExpected(node.source, expected: node.entry.identity,
          directory: node.entry.kind == .directory, content: content)
        job.smb?.rawErrors += result.errors
        if result.state == .rejected { job.smb?.remoteCleanupUncertain = nil; try persist(&job) }
        guard result.state == .applied else { throw ShelfError.message("SMB 源清理未确认；保留完整目标") }
      }
      job.smb?.remoteCleaned.append(node.source); job.smb?.remoteCleanupUncertain = nil
      if node.entry.kind == .file, !job.cleaned.contains(node.relative) { job.cleaned.append(node.relative) }
      try persist(&job); try hook?(.afterSourceMemberCleanup, job)
    }
    try removeLocalIncoming(job)
  }
  private func removeRemoteRecorded(_ path: String, identity: SMBIdentity, directory: Bool,
                                    job: inout TransferJob) throws {
    if job.smb?.remoteTemporaryCleaned.contains(path) == true {
      guard try remote.stat(path) == nil else { throw ShelfError.message("临时清理路径出现新对象；保留：\(path)") }
      return
    }
    if job.smb?.cleanupUncertain.contains(path) == true {
      guard try remote.stat(path) == nil else { throw ShelfError.message("临时删除结果仍待核对；不重复提交：\(path)") }
    } else {
      _ = try remote.requireIdentity(path, expected: identity)
      job.smb?.cleanupUncertain.append(path); try persist(&job)
      let result = try remote.removeExpected(path, expected: identity, directory: directory)
      job.smb?.rawErrors += result.errors
      if result.state == .rejected {
        job.smb?.cleanupUncertain.removeAll { $0 == path }; try persist(&job)
      }
      guard result.state == .applied else { throw ShelfError.message("临时删除未确认；保留记录：\(path)") }
    }
    job.smb?.cleanupUncertain.removeAll { $0 == path }
    job.smb?.remoteTemporaryCleaned.append(path); try persist(&job)
  }
  private func removeRemoteIncoming(_ job: inout TransferJob) throws {
    _ = try binding(job)
    guard let incoming = job.smb?.incomingIdentity else {
      guard try remote.stat(job.incoming) == nil else { throw ShelfError.message("SMB 临时目录归属不明") }
      return
    }
    // Resolve only absent objects from earlier deletion intents. A still-live
    // object is not permission to resubmit a possibly pending DELETE request.
    for path in job.smb?.cleanupUncertain ?? [] {
      guard path == job.incoming || path.hasPrefix(job.incoming + "/") else { throw ShelfError.message("临时删除记录路径越界") }
      guard try remote.stat(path) == nil else { throw ShelfError.message("临时删除仍待核对；不重复提交：\(path)") }
      job.smb?.cleanupUncertain.removeAll { $0 == path }
      if job.smb?.remoteTemporaryCleaned.contains(path) != true { job.smb?.remoteTemporaryCleaned.append(path) }
      try persist(&job)
    }
    guard let entry = try remote.stat(job.incoming) else { return }
    guard entry.identity == incoming else { throw ShelfError.message("SMB 临时目录身份变化") }
    let expectedNodes = job.smb?.payloadManifest ?? []
    if try remote.stat(job.payload) != nil {
      guard !job.published, !job.publishIntent else { throw ShelfError.message("SMB 载荷尚有未确认发布；保留") }
      let actual = try inventory(job.payload)
      let remaining = expectedNodes.filter { job.smb?.remoteTemporaryCleaned.contains($0.source) != true }
      guard Set(remaining.map(\.relative)).count == remaining.count else { throw ShelfError.message("临时清单包含重复路径") }
      let proofs = Dictionary(uniqueKeysWithValues: remaining.map { ($0.relative, $0.entry.identity) })
      guard actual.count == proofs.count, actual.allSatisfy({ proofs[$0.relative] == $0.entry.identity }) else { throw ShelfError.message("SMB 临时清单归属不明；保留") }
      for node in actual.sorted(by: { $0.source.count > $1.source.count }) {
        try removeRemoteRecorded(node.source, identity: node.entry.identity, directory: node.entry.kind == .directory, job: &job)
      }
    }
    let names = try remote.list(job.incoming).map(\.name)
    guard names.isEmpty || names == ["owner"] else { throw ShelfError.message("SMB 临时目录仍有未知成员") }
    if names == ["owner"] {
      guard let proof = job.smb?.ownerIdentity else { throw ShelfError.message("SMB owner 身份未记录") }
      let ownerPath = job.incoming + "/owner"
      try removeRemoteRecorded(ownerPath, identity: proof, directory: false, job: &job)
    }
    let incomingPath = job.incoming
    try removeRemoteRecorded(incomingPath, identity: incoming, directory: true, job: &job)
  }

  private func removeLocalIncoming(_ job: TransferJob) throws {
    let dst = try job.destination.openVerified()
    let removedRoot = ".modelshelf-incoming/remove-" + job.id
    guard let incoming = job.smb?.localIncomingStamp else {
      guard try !dst.exists(job.incoming) && !dst.exists(removedRoot) else { throw ShelfError.message("本地临时目录身份缺失；保留") }
      return
    }
    if try dst.exists(removedRoot) {
      guard incoming.sameIdentity(try dst.stamp(removedRoot)), try dst.names(removedRoot).isEmpty,
        !(try dst.exists(job.incoming)) else { throw ShelfError.message("本地临时根清理状态不明") }
      try dst.unlink(removedRoot, directory: true); return
    }
    guard try dst.exists(job.incoming) else { return }
    guard incoming.sameIdentity(try dst.stamp(job.incoming)) else { throw ShelfError.message("本地临时根身份改变") }
    var expected = [String: Stamp]()
    if let owner = job.smb?.localOwnerStamp { expected["owner"] = owner }
    if let payload = job.smb?.localPayloadStamp { expected["payload"] = payload }
    for (relative, stamp) in job.smb?.localPayloadNodes ?? [:] {
      expected[join("payload", relative)] = stamp
      if stamp.regular { expected["partial-" + digestID(relative)] = stamp }
    }
    // Deterministic quarantine names allow recovery after rename/unlink gaps;
    // each still needs its original recorded object identity.
    let originals = expected
    for (relative, stamp) in originals { expected["remove-" + digestID(relative)] = stamp }
    var actual = [String: Stamp]()
    func walk(_ path: String, _ relative: String) throws {
      for name in try dst.names(path) {
        let child = join(path, name), rel = join(relative, name)
        let stamp = try dst.stamp(child)
        guard let proof = expected[rel], proof.sameIdentity(stamp), stamp.regular || stamp.directory else { throw ShelfError.message("本地临时目录含未知或替换成员；保留：\(rel)") }
        actual[rel] = stamp
        if stamp.directory { try walk(child, rel) }
      }
    }
    try walk(job.incoming, "")
    for (relative, stamp) in actual.sorted(by: { $0.key.count > $1.key.count }) {
      let path = join(job.incoming, relative)
      guard try dst.exists(path) else { continue }
      guard stamp.sameIdentity(try dst.stamp(path)) else { throw ShelfError.message("本地临时成员在清理期间替换；保留") }
      if stamp.directory, !(try dst.names(path).isEmpty) { throw ShelfError.message("本地临时目录新增成员；保留") }
      let held = relative.hasPrefix("remove-") ? path : join(job.incoming, "remove-" + digestID(relative))
      if held != path { try dst.rename(path, toRoot: dst, to: held) }
      guard stamp.sameIdentity(try dst.stamp(held)), try !stamp.directory || dst.names(held).isEmpty else {
        if try held != path && !dst.exists(path) { try? dst.rename(held, toRoot: dst, to: path) }
        throw ShelfError.message("本地临时隔离对象身份或内容变化；保留")
      }
      try dst.unlink(held, directory: stamp.directory)
    }
    guard incoming.sameIdentity(try dst.stamp(job.incoming)), try dst.names(job.incoming).isEmpty else { throw ShelfError.message("本地临时根新增成员；保留") }
    try dst.rename(job.incoming, toRoot: dst, to: removedRoot)
    guard incoming.sameIdentity(try dst.stamp(removedRoot)), try dst.names(removedRoot).isEmpty else { throw ShelfError.message("本地临时根隔离后变化；保留") }
    try dst.unlink(removedRoot, directory: true)
  }
}
