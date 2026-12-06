import CSafeFS
import CryptoKit
import Darwin
import Foundation
import os

/// Per-file copy timings (sizes and seconds only), readable afterwards with
/// `log show --predicate 'subsystem == "local.modelshelf.app"' --info`.
let transferLog = Logger(subsystem: "local.modelshelf.app", category: "transfer")

public enum TransferEvent: String {
  case preflight, copyChunk, afterFile, afterCopy, beforeVerify, beforePublish,
    afterPublishBeforePersist, afterPublish, beforeCleanup, afterCleanupMember,
    afterClaimBeforePersist, afterClaimedMember,
    beforeDestinationCapabilityCheck, beforeSourceCapabilityCheck
}
public final class TransferEngine {
  public let store: JournalStore
  public var smbFactory: SMBTransportFactory
  public var smbHook: ((SMBTransferEvent, TransferJob) throws -> Void)?
  public var hook: ((TransferEvent, TransferJob) throws -> Void)?
  public var progress: ((TransferJob) -> Void)?
  public var reserveBytes: UInt64 = 16 * 1024 * 1024
  /// What is repeated before source members are removed, after the complete
  /// target has already passed its SHA-256 read-back in this run.
  /// `.full` hashes the published target and the source again;
  /// `.stamps` confirms by size and modification time that neither side
  /// changed since it was hashed. A run that did not hash the target itself
  /// (a task resumed after publication) always hashes it in full first.
  public enum Recheck { case full, stamps }
  public var recheck: Recheck = .full
  /// false ("fast moves"): a file just written is not read back. Its size
  /// and modification time are noted when it has been written, and the
  /// verification only confirms they did not change; if they did, it is
  /// read back and hashed as usual. Corruption that keeps both, such as a
  /// bad write on the server, is not found. Only with `.stamps`.
  public var readBack = true
  /// Files whose stamps were noted when written, not read back, this run.
  private var notedWhenWritten = Set<String>()
  private var contentVerified = false
  /// Size and modification time of each target member as observed around its
  /// SHA-256 read-back in this run.
  private var verifiedStamps = [String: Stamp]()
  /// Members whose source content was hashed in this run. Only these may be
  /// removed on the strength of an unchanged size and modification time.
  private var sourceHashed = Set<String>()
  /// Light confirmation of an already hashed target member: unchanged size and
  /// exact modification time. Anything else (including a server that restamped
  /// the file while it was moved into place) is settled by hashing it again.
  private func confirmTarget(
    _ job: TransferJob, _ fs: SafeRoot, _ path: String, _ m: Member, _ control: TaskControl,
    requireSource: Bool = true
  ) throws {
    let now = try fs.stamp(path)
    guard now.regular, now.size == m.stamp.size, let expected = job.hashes[m.relative] else {
      throw ShelfError.message("正式目标在校验后发生变化；停止源清理：\(m.relative)")
    }
    if let seen = verifiedStamps[m.relative], seen.size == now.size, seen.seconds == now.seconds,
      seen.nanos == now.nanos
    { return }
    guard try timedHash(fs, path, job, control, requireSource: requireSource) == expected else {
      throw ShelfError.message("正式目标在校验后发生变化；停止源清理：\(m.relative)")
    }
    let after = try fs.stamp(path)
    if after.size == now.size, after.seconds == now.seconds, after.nanos == now.nanos {
      verifiedStamps[m.relative] = after
    }
  }
  private var copyElapsed: Double = 0, verifyElapsed: Double = 0, baseCopy: Double = 0,
    baseVerify: Double = 0
  private func statistics(_ job: inout TransferJob) {
    job.copySeconds = baseCopy + copyElapsed
    job.verifySeconds = baseVerify + verifyElapsed
  }
  private func timedHash(
    _ fs: SafeRoot, _ path: String, _ job: TransferJob, _ control: TaskControl,
    requireSource: Bool = true, read: (Int) -> Void = { _ in }
  )
    throws -> String
  {
    let start = ProcessInfo.processInfo.systemUptime
    defer { verifyElapsed += ProcessInfo.processInfo.systemUptime - start }
    return try fs.hash(path, checkpoint: {
      try self.checkpoint(job, control: control, requireSource: requireSource)
    }, read: read)
  }
  public init(store: JournalStore, smbFactory: @escaping SMBTransportFactory = { _ in
    throw ShelfError.message("SMB 凭据未在本次运行中提供；保留任务数据")
  }) { self.store = store; self.smbFactory = smbFactory }
  private func smbEngine(_ job: TransferJob) throws -> SMBTransferEngine {
    guard let binding = job.smb else { throw ShelfError.message("缺少 SMB 任务绑定") }
    let remote = try smbFactory(binding.endpoint)
    try remote.validateNamespace(binding.namespace)
    let engine = SMBTransferEngine(store: store, remote: remote)
    engine.progress = progress; engine.hook = smbHook; engine.reserveBytes = reserveBytes
    return engine
  }
  func emit(_ job: inout TransferJob, _ state: JobState? = nil) throws {
    if let state = state {
      job.state = state
      if state != .copying { job.rate = 0 }
      job.verifiedBytes = state == .verifying ? 0 : nil
    }
    statistics(&job)
    job.updated = Date()
    try store.saveJob(job)
    progress?(job)
  }
  public func run(_ initial: TransferJob, control: TaskControl = TaskControl()) -> TransferJob {
    if initial.smb != nil {
      do { return try smbEngine(initial).run(initial, control: control) }
      catch {
        var job = initial
        job.state = job.published ? .cleanupPending : (job.publishIntent ? .publicationUnknown : .paused)
        job.rate = 0; job.error = "SMB 连接或身份核验失败；保留两端：" + error.localizedDescription
        job.updated = Date()
        do { try store.saveJob(job) } catch { job.error! += "；任务保存失败：" + error.localizedDescription }
        progress?(job); return job
      }
    }
    var job = initial
    contentVerified = false
    verifiedStamps = [:]
    sourceHashed = []
    copyElapsed = 0
    verifyElapsed = 0
    baseCopy = initial.copySeconds
    baseVerify = initial.verifySeconds
    do {
      guard !job.state.terminal else { return job }
      guard relativeSafe(job.targetName),
        !job.targetName.split(separator: "/").contains(where: { $0.hasPrefix(".modelshelf-") })
      else { throw ShelfError.message("目标包名称无效") }
      let dst = try job.destination.openVerified()
      // Resolve the rename/journal crash gap using the saved payload identity, never by name alone.
      // Do this read-only reconciliation before checking capabilities for new mutations:
      // a changed mount capability must not hide an already published complete target.
      if try job.publishIntent && !job.published
        && (job.claimStamp != nil || dst.exists(job.targetName))
      {
        // An offline source must not prevent proving that the complete target
        // was published. This branch only reads the verified destination and
        // persists the result; all source mutations still require both roots.
        try reconcilePublication(&job, control: control)
      }
      if job.published {
        // Also for a task that only removes the Mac copy of files the NAS
        // already has: the copy that remains is read in full once, against
        // the SHA-256 recorded when it was kept, before anything is deleted.
        try verifyTarget(job, fs: dst, base: job.targetName, control: control, requireSource: false)
        contentVerified = true
        try LibraryRoot.validatePair(job.source, job.destination)
        let src = try job.source.openVerified()
        try hook?(.beforeSourceCapabilityCheck, job)
        _ = try src.publishStrategy("源")
        job.error = nil
        if job.keepsSource {
          try keepSource(&job, src: src, dst: dst, control: control)
        } else {
          try cleanSource(&job, src: src, dst: dst, control: control)
        }
        return job
      }
      try LibraryRoot.validatePair(job.source, job.destination)
      let src = try job.source.openVerified()
      // Decide how each volume can publish/clean without overwriting before any
      // staging. A capability query that fails for permission or I/O reasons
      // still stops here; a volume that merely lacks exclusive rename uses the
      // exclusively created package directory instead.
      try hook?(.beforeDestinationCapabilityCheck, job)
      let strategy = try dst.publishStrategy("目标")
      try hook?(.beforeSourceCapabilityCheck, job)
      _ = try src.publishStrategy("源")
      try control.check()
      job.error = nil
      try emit(&job, .preflight)
      let fresh = try Scanner.inspect(job.source, spec: job.package.spec, fs: src)
      guard fresh.issues.isEmpty else {
        throw ShelfError.message(fresh.issues.joined(separator: "\n"))
      }
      try requireUnchanged(job.package, fresh, source: job.source)
      // A model found inside folders (image/loras/…) goes into the same folders
      // on the other side. They are ordinary shared folders: created when
      // missing, never claimed, emptied or removed by a task.
      let targetFolder = parentPath(job.targetName)
      if !targetFolder.isEmpty && !job.publishIntent { try dst.mkdir(targetFolder) }
      if try dst.exists(job.targetName) {
        let existing = try dst.stamp(job.targetName)
        let emptyDirectory = try existing.directory && dst.names(job.targetName).isEmpty
        throw ShelfError.message(
          "同名冲突：\(job.finalPath)。请选择跳过、改名后移动或取消；不会覆盖或合并。"
            + (emptyDirectory ? "该同名项是空目录；若确认它是上次发布中断留下的占位，可在访达中删除后重试。" : ""))
      }
      let vol = try dst.volume()
      guard vol.available >= job.package.size, vol.available - job.package.size >= reserveBytes
      else {
        throw ShelfError.message(
          "目标可用空间不足：需要 \(bytesText(Int64(job.package.size)))，可用 \(bytesText(Int64(vol.available)))")
      }
      try prepareOwned(dst, path: job.incoming, job: job)
      try dst.mkdir(job.payload)
      // Actual exclusive write checks permission and avoids trusting cached accessibility flags.
      let probe = job.incoming + "/probe-" + UUID().uuidString
      try dst.write(probe, data: Data([0]))
      try dst.unlink(probe)
      try hook?(.preflight, job)
      for d in job.package.directories where !d.relative.isEmpty {
        try dst.mkdir(join(job.payload, d.relative))
      }
      job.completedBytes = 0
      job.reused = []
      job.currentMember = nil
      job.currentMemberBytes = nil
      try emit(&job, .copying)
      var recent = RecentRate()
      var tick = Date()
      var copiedThisRun: UInt64 = 0
      let total = job.package.members.count
      transferLog.notice(
        "copy start: \(total, privacy: .public) files, \(Self.megabytes(job.package.size), privacy: .public) MB, to \(job.destination.isSMB ? "SMB" : "local", privacy: .public)")
      for (index, m) in job.package.members.enumerated() {
        try checkpoint(job, control: control)
        job.currentMember = m.relative
        job.currentMemberBytes = 0
        let target = join(job.payload, m.relative)
        let part = target + ".modelshelf-part-" + job.id
        if try dst.exists(target) {
          let seen = try dst.stamp(target)
          let actual = try timedHash(dst, target, job, control)
          if let expected = job.hashes[m.relative], actual == expected,
            try timedHash(src, m.source, job, control) == expected
          {
            // Hashed just now: the verification pass need not read it again
            // unless its size or modification time moves.
            let now = try dst.stamp(target)
            if now.size == seen.size, now.seconds == seen.seconds, now.nanos == seen.nanos {
              verifiedStamps[m.relative] = now
            }
            sourceHashed.insert(m.relative)
            job.reused.append(m.relative)
            job.completedBytes += m.stamp.size
            job.currentMember = nil
            job.currentMemberBytes = nil
            try emit(&job)
            continue
          }
          try discardStaged(dst, target, job)
        }
        if try dst.exists(part) { try discardStaged(dst, part, job) }
        if !parentPath(target).isEmpty { try dst.mkdir(parentPath(target)) }
        try emit(&job)
        let input = try src.file(m.source)
        let output: Int32
        do { output = try dst.file(part, write: true, exclusive: true) } catch {
          close(input)
          throw error
        }
        let hasher = HashStream()
        // Reading the source, hashing and writing the target overlap: the
        // reader runs ahead on its own thread and each chunk is hashed while
        // it is being written.
        let reader = ReadAhead(fd: input, operation: "复制读取 \(m.source)")
        // Where the time of each file goes, for the log: waiting for the
        // source, writing to the target, waiting for the hash, and the flush
        // and rename at the end. Only sizes and times are logged, no names.
        var waited = 0.0, writing = 0.0, hashing = 0.0, flushing = 0.0
        let fileStart = ProcessInfo.processInfo.systemUptime
        func clock() -> Double { ProcessInfo.processInfo.systemUptime }
        do {
          defer { reader.close() }
          let ioStart = ProcessInfo.processInfo.systemUptime
          defer { copyElapsed += ProcessInfo.processInfo.systemUptime - ioStart }
          guard m.stamp.sameFile(try stampFD(input)) else {
            throw ShelfError.message("源变化：\(m.source)")
          }
          while true {
            try checkpoint(job, control: control)
            var t = clock()
            guard let (chunk, n) = try reader.next() else { break }
            waited += clock() - t
            hasher.update(UnsafeRawBufferPointer(start: chunk, count: n))
            var offset = 0, writeError: Int32 = 0
            t = clock()
            while offset < n {
              let wrote = Darwin.write(output, chunk.advanced(by: offset), n - offset)
              if wrote < 0 && errno == EINTR { continue }
              if wrote <= 0 { writeError = wrote == 0 ? EIO : errno; break }
              offset += wrote
            }
            writing += clock() - t
            t = clock()
            hasher.wait()
            hashing += clock() - t
            reader.recycle(chunk)
            if writeError != 0 { throw ShelfError.posix("复制写入 \(m.relative)", writeError) }
            job.completedBytes += UInt64(n)
            job.currentMemberBytes = (job.currentMemberBytes ?? 0) + UInt64(n)
            copiedThisRun += UInt64(n)
            job.rate = recent.add(total: copiedThisRun)
            try hook?(.copyChunk, job)
            if Date().timeIntervalSince(tick) > 0.2 {
              progress?(job)
              tick = Date()
            }
          }
          guard m.stamp.sameFile(try stampFD(input)),
            m.stamp.sameFile(try src.stamp(m.source))
          else { throw ShelfError.message("源变化：\(m.source)") }
          guard (job.currentMemberBytes ?? 0) == m.stamp.size else {
            throw ShelfError.message("复制读取 \(m.source)：读到的长度与源文件大小不一致")
          }
          // Flush first: a network volume may stamp the file again when the
          // buffered data reaches the server, undoing an earlier time update.
          let t = clock()
          guard ms_sync(output) == 0 else { throw ShelfError.posix("同步目标 \(m.relative)", errno) }
          flushing = clock() - t
          guard ms_time(output, m.stamp.seconds, m.stamp.nanos) == 0 else {
            throw ShelfError.posix("保留修改时间 \(m.relative)", errno)
          }
        } catch {
          close(input)
          close(output)
          throw error
        }
        let closing = clock()
        close(input)
        close(output)
        try dst.renameOwned(part, toRoot: dst, to: target)
        try keepModified(dst, target, m)
        if !readBack, recheck == .stamps {
          verifiedStamps[m.relative] = try dst.stamp(target)
          notedWhenWritten.insert(m.relative)
        }
        let seconds = clock() - fileStart
        transferLog.notice(
          "copy \(index + 1, privacy: .public)/\(total, privacy: .public): \(Self.megabytes(m.stamp.size), privacy: .public) MB in \(Self.round(seconds), privacy: .public) s = \(Self.megabytes(UInt64(Double(m.stamp.size) / max(seconds, 0.001))), privacy: .public) MB/s; source wait \(Self.round(waited), privacy: .public) s, write \(Self.round(writing), privacy: .public) s, hash wait \(Self.round(hashing), privacy: .public) s, flush \(Self.round(flushing), privacy: .public) s, close and rename \(Self.round(clock() - closing), privacy: .public) s")
        job.hashes[m.relative] = hasher.finish()
        sourceHashed.insert(m.relative)
        job.currentMember = nil
        job.currentMemberBytes = nil
        try emit(&job)
        try hook?(.afterFile, job)
      }
      try hook?(.afterCopy, job)
      try requireUnchanged(
        job.package, Scanner.inspect(job.source, spec: job.package.spec, fs: src),
        source: job.source)
      try emit(&job, .verifying)
      try hook?(.beforeVerify, job)
      try verifyTarget(job, fs: dst, base: job.payload, control: control, report: true)
      contentVerified = true
      // Some files were only confirmed by size and time: say so on the task.
      if !notedWhenWritten.isEmpty { job.readBack = false }
      try requireUnchanged(
        job.package, Scanner.inspect(job.source, spec: job.package.spec, fs: src),
        source: job.source)
      try checkpoint(job, control: control)
      job.publishIntent = true
      job.payloadStamp = try dst.stamp(job.staged)
      job.claimStamp = nil
      try emit(&job, .publishing)
      try hook?(.beforePublish, job)
      try checkpoint(job, control: control)
      do {
        if job.isFlat {
          try publishFile(&job, dst: dst)
        } else {
          switch strategy {
          case .exclusiveRename: try dst.rename(job.payload, toRoot: dst, to: job.targetName)
          case .claimedDirectory: try publishClaimed(&job, dst: dst)
          }
        }
      } catch {
        // EXCL may reject a late competing target. Conversely, rename can have
        // succeeded before a directory fsync reports failure. Reconcile only
        // what the surviving payload/final identities actually prove.
        let renameError = error
        try? reconcilePublication(&job, control: control)
        throw renameError
      }
      // From this instruction onwards a failure must retain the complete final target.
      job.published = true
      try hook?(.afterPublishBeforePersist, job)
      try emit(&job, .cleanupPending)
      try hook?(.afterPublish, job)
      if job.keepsSource {
        try keepSource(&job, src: src, dst: dst, control: control)
      } else {
        try cleanSource(&job, src: src, dst: dst, control: control)
      }
    } catch {
      let reason = error.localizedDescription
      // A task that only removes the Mac copy, cancelled before any Mac file
      // was deleted: everything goes back where it was.
      if case ShelfError.cancelled = error, job.release == true, job.cleaned.isEmpty {
        var attempt = job
        if (try? cancelRelease(&attempt)) != nil { return attempt }
      }
      if job.published {
        job.state = .cleanupPending
      } else if case ShelfError.paused = error {
        job.state = .paused
      } else if case ShelfError.cancelled = error {
        do {
          try cancelTemporary(job)
          job.state = .cancelled
        } catch {
          job.state = .temporaryCleanupPending
          job.error = error.localizedDescription
        }
      } else {
        job.state = reason.contains("源变化") ? .sourceChanged : .failed
      }
      if job.error == nil || job.state != .temporaryCleanupPending { job.error = reason }
      statistics(&job)
      job.updated = Date()
      do { try store.saveJob(job) } catch {
        job.error = (job.error ?? "") + "；任务持久化失败：" + error.localizedDescription
      }
      progress?(job)
    }
    return job
  }
  /// Publication of a one-file package: the verified file itself takes the
  /// final name, never replacing anything there. A network volume may give the
  /// file another identity and time at its new path, so the identity at the
  /// final path is what later checks compare against.
  func publishFile(_ job: inout TransferJob, dst: SafeRoot) throws {
    do { try dst.renameClaimingFile(job.staged, toRoot: dst, to: job.targetName) } catch {
      if case ShelfError.posix(_, let code) = error, code == EEXIST {
        throw ShelfError.message(
          "同名冲突：\(job.finalPath) 在发布时已存在。请选择跳过、改名后移动或取消；不会覆盖或合并。")
      }
      throw error
    }
    try keepModified(dst, job.targetName, job.package.members[0])
    job.claimStamp = try dst.stamp(job.targetName)
  }
  /// Publication for volumes without exclusive rename. The package directory
  /// is created exclusively (an existing name fails, nothing is overwritten or
  /// merged), its identity is persisted, and only then are the verified members
  /// moved from this task's payload into it. Not a single atomic step: an
  /// interruption leaves a persisted claim that `completeClaimed` finishes.
  func publishClaimed(_ job: inout TransferJob, dst: SafeRoot) throws {
    do { try dst.mkdirExclusive(job.targetName) } catch {
      if case ShelfError.posix(_, let code) = error, code == EEXIST {
        throw ShelfError.message(
          "同名冲突：\(job.finalPath) 在发布时已存在。请选择跳过、改名后移动或取消；不会覆盖或合并。")
      }
      throw error
    }
    job.claimStamp = try dst.stamp(job.targetName)
    try hook?(.afterClaimBeforePersist, job)
    try emit(&job)
    try completeClaimed(job, dst: dst)
  }
  /// Idempotent: moves whatever verified members remain in the payload into
  /// the claimed directory. A member present at both places, or at neither,
  /// is never resolved by guessing.
  func completeClaimed(_ job: TransferJob, dst: SafeRoot) throws {
    guard let claim = job.claimStamp,
      claim.sameIdentity(try dst.stamp(job.targetName)),
      try dst.read(job.incoming + "/owner") == Data(job.token.utf8)
    else { throw ShelfError.message("已占位的正式目标或任务暂存身份变化；保留两端") }
    let expectedFiles = Set(job.package.members.map(\.relative))
    let expectedDirs = Set(job.package.directories.map(\.relative).filter { !$0.isEmpty })
    func requireOnlyExpected(_ path: String, _ rel: String) throws {
      for n in try dst.names(path) {
        let r = join(rel, n)
        let s = try dst.stamp(join(path, n))
        if s.directory {
          guard expectedDirs.contains(r) else { throw ShelfError.message("已占位目标出现未知目录：\(r)；保留两端") }
          try requireOnlyExpected(join(path, n), r)
        } else {
          guard s.regular, expectedFiles.contains(r) else {
            throw ShelfError.message("已占位目标出现未知成员：\(r)；保留两端")
          }
        }
      }
    }
    try requireOnlyExpected(job.targetName, "")
    for d in job.package.directories.map(\.relative).filter({ !$0.isEmpty }).sorted() {
      try dst.mkdir(join(job.targetName, d))
    }
    for m in job.package.members {
      _ = try job.destination.openVerified()
      let from = join(job.payload, m.relative)
      let to = join(job.targetName, m.relative)
      if try dst.exists(from) {
        guard !(try dst.exists(to)) else {
          throw ShelfError.message("发布状态不明：成员同时存在于暂存与正式目标：\(m.relative)；保留两端")
        }
        if !parentPath(to).isEmpty { try dst.mkdir(parentPath(to)) }
        try dst.renameOwned(from, toRoot: dst, to: to)
        try keepModified(dst, to, m)
        try hook?(.afterClaimedMember, job)
      } else {
        guard try dst.exists(to) else {
          throw ShelfError.message("发布状态不明：成员在暂存与正式目标均不存在：\(m.relative)；保留源")
        }
        try keepModified(dst, to, m)
      }
    }
    guard claim.sameIdentity(try dst.stamp(job.targetName))
    else { throw ShelfError.message("正式目标目录在发布期间被替换；保留两端") }
  }
  /// Remove an incomplete staged file of this task. After a dropped SMB
  /// connection the server can keep the old handle for a while and refuse the
  /// delete (EBUSY, observed on a real NAS) while still allowing a rename, so
  /// the file is then moved aside inside this task's own staging directory and
  /// removed with it later.
  func discardStaged(_ fs: SafeRoot, _ path: String, _ job: TransferJob) throws {
    do { try fs.unlink(path) } catch {
      guard case ShelfError.posix(_, let code) = error, code == EBUSY else { throw error }
      let stale = job.incoming + "/stale"
      try fs.mkdir(stale)
      try fs.renameOwned(path, toRoot: fs, to: stale + "/" + UUID().uuidString)
    }
  }
  /// A network volume can restamp a file when it is closed or renamed, so the
  /// source modification time is re-applied at the file's settled path.
  func keepModified(_ fs: SafeRoot, _ path: String, _ member: Member) throws {
    if member.stamp.modifiedWithinTolerance(try fs.stamp(path)) { return }
    try fs.setModified(path, seconds: member.stamp.seconds, nanos: member.stamp.nanos)
    guard member.stamp.modifiedWithinTolerance(try fs.stamp(path)) else {
      throw ShelfError.message("目标卷未能保留修改时间：\(member.relative)；保留源文件")
    }
  }
  func checkpoint(_ job: TransferJob, control: TaskControl, requireSource: Bool = true) throws {
    try control.check()
    if requireSource { _ = try job.source.openVerified() }
    _ = try job.destination.openVerified()
  }
  func requireUnchanged(_ expected: ModelPackage, _ fresh: ModelPackage, source: LibraryRoot) throws
  {
    guard fresh.issues.isEmpty, expected.members.count == fresh.members.count,
      zip(expected.members, fresh.members).allSatisfy({
        $0.source == $1.source && $0.relative == $1.relative
          && $0.stamp.sameFile($1.stamp)
      }), expected.directories.count == fresh.directories.count,
      zip(expected.directories, fresh.directories).allSatisfy({
        $0.source == $1.source && $0.relative == $1.relative
          && $0.stamp.sameIdentity($1.stamp)
      })
    else { throw ShelfError.message("源变化：成员、身份、大小或修改时间不再匹配；保留源文件") }
  }
  func prepareOwned(_ fs: SafeRoot, path: String, job: TransferJob) throws {
    if try fs.exists(path) {
      guard try fs.read(path + "/owner") == Data(job.token.utf8) else {
        throw ShelfError.message("临时目录归属不明：\(path)")
      }
    } else {
      try fs.mkdir(path)
      try fs.write(path + "/owner", data: Data(job.token.utf8))
    }
  }
  // Read-only file reconciliation, also used when cancelling after a crash in
  // the publication/journal gap. Never resumes copying or source cleanup.
  public func reconcilePublication(
    _ job: inout TransferJob, control: TaskControl = TaskControl()
  ) throws {
    if job.smb != nil {
      // A pre-publication cancellation has nothing to reconcile. Connecting
      // first would turn an ordinary offline cleanup failure into UNKNOWN and
      // lose the durable cancellation intent. Preserve all actual or legacy
      // uncertain-publication states; they must still use read-only recovery.
      guard job.publishIntent || job.published || job.state == .publicationUnknown
        || job.smb?.phase == .unknown || job.smb?.phase == .intentPersisted else { return }
      do { try smbEngine(job).reconcilePublication(&job, control: control) }
      catch {
        job.state = job.published ? .cleanupPending : .publicationUnknown
        job.error = "SMB 只读核对失败；保留两端：" + error.localizedDescription
        try store.saveJob(job); progress?(job); throw error
      }
      return
    }
    guard job.publishIntent || job.published else { return }
    guard relativeSafe(job.targetName),
      !job.targetName.split(separator: "/").contains(where: { $0.hasPrefix(".modelshelf-") })
    else { throw ShelfError.message("目标包名称无效") }
    let dst = try job.destination.openVerified()
    if !job.published, job.claimStamp != nil, !job.isFlat {
      // The exclusive claim is durable, so publication has begun. Finishing the
      // remaining moves into this task's own directory is the only consistent
      // outcome; the complete target is then verified below like any other.
      try completeClaimed(job, dst: dst)
    } else if !job.published {
      if try dst.exists(job.staged) {
        guard let expected = job.payloadStamp,
          expected.sameIdentity(try dst.stamp(job.staged)),
          try dst.read(job.incoming + "/owner") == Data(job.token.utf8)
        else { throw ShelfError.message("发布载荷归属或身份不明；保留两端") }
        if try dst.exists(job.targetName),
          expected.sameIdentity(try dst.stamp(job.targetName))
        {
          throw ShelfError.message("发布载荷与正式目标身份重叠；保留两端")
        }
        // The original payload is still at its owned staging path, so it has
        // not been published at the final path. A late competitor must remain
        // untouched, while this task can safely be renamed or cancelled.
        job.publishIntent = false
        job.payloadStamp = nil
        job.claimStamp = nil
        job.updated = Date()
        try store.saveJob(job)
        progress?(job)
        return
      }
      guard try dst.exists(job.targetName) else {
        throw ShelfError.message("发布载荷与正式目标均不存在；状态不明，保留源与任务记录")
      }
      let final = try dst.stamp(job.targetName)
      // A moved file can change identity on a network volume; there its size
      // and type are compared, and the SHA-256 check below decides.
      guard let expected = job.payloadStamp,
        job.isFlat && job.destination.isSMB
          ? expected.sameMovedFile(final, smb: true)
          : expected.sameIdentity(final),
        !(try dst.exists(job.staged))
      else { throw ShelfError.message("发布状态不明；保留两端，禁止自动清源") }
      if job.isFlat { job.claimStamp = final }
    }
    try verifyTarget(job, fs: dst, base: job.targetName, control: control, requireSource: false)
    job.published = true
    job.state = .cleanupPending
    job.rate = 0
    job.updated = Date()
    // Do not overwrite accumulated transfer timings when called by cancellation.
    try store.saveJob(job)
    progress?(job)
  }
  public func cancelTemporary(_ job: TransferJob) throws {
    var job = job
    try cancelTemporary(&job)
  }
  public func cancelTemporary(_ job: inout TransferJob) throws {
    if job.smb != nil { try smbEngine(job).cancelTemporary(&job); return }
    guard !job.published else { throw ShelfError.message("目标已发布；保留目标和剩余源") }
    let fs = try job.destination.openVerified()
    if try job.publishIntent && fs.exists(job.targetName) {
      throw ShelfError.message("发布需核对；禁止取消删除已发布目标")
    }
    if try fs.exists(job.incoming) {
      guard try fs.read(job.incoming + "/owner") == Data(job.token.utf8) else {
        throw ShelfError.message("临时目录归属不明")
      }
      try fs.removeOwnedTree(job.incoming)
    }
  }
  func verifyTarget(
    _ job: TransferJob, fs: SafeRoot, base: String, control: TaskControl,
    requireSource: Bool = true, content: Bool = true, report: Bool = false
  ) throws {
    // How far the read-back is, for the window: bytes checked and speed.
    var shown = job, checked: UInt64 = 0, recent = RecentRate(), tick = Date.distantPast
    func checkedMore(_ n: Int) {
      guard report else { return }
      checked += UInt64(n)
      shown.verifiedBytes = checked
      shown.rate = recent.add(total: checked)
      if Date().timeIntervalSince(tick) > 0.2 {
        progress?(shown)
        tick = Date()
      }
    }
    if base == job.targetName {
      guard let identity = job.finalIdentity,
        identity.sameIdentity(try fs.stamp(base))
      else { throw ShelfError.message("正式目标目录身份变化；禁止源清理") }
    }
    // A one-file package at its final name is that file, with nothing to list.
    let single = job.isFlat && base == job.targetName
    if single {
      guard try fs.stamp(base).regular else { throw ShelfError.message("目标成员清单不一致") }
    }
    var actual = Set<String>()
    var dirs = Set<String>()
    func walk(_ p: String, _ rel: String) throws {
      for n in try fs.names(p) {
        let sub = join(p, n)
        let r = join(rel, n)
        let s = try fs.stamp(sub)
        if s.directory {
          dirs.insert(r)
          try walk(sub, r)
        } else if s.regular {
          actual.insert(r)
        } else {
          throw ShelfError.message("目标含不安全链接或特殊文件：\(r)")
        }
      }
    }
    if !single {
      try walk(base, "")
      guard actual == Set(job.package.members.map(\.relative)),
        dirs == Set(job.package.directories.map(\.relative).filter { !$0.isEmpty })
      else { throw ShelfError.message("目标成员清单不一致") }
    }
    for m in job.package.members {
      try checkpoint(job, control: control, requireSource: requireSource)
      let target = single ? base : join(base, m.relative)
      let stamp = try fs.stamp(target)
      if !content {
        try confirmTarget(job, fs, target, m, control, requireSource: requireSource)
        continue
      }
      if recheck == .stamps, job.hashes[m.relative] != nil, stamp.size == m.stamp.size,
        let seen = verifiedStamps[m.relative], seen.size == stamp.size,
        seen.seconds == stamp.seconds, seen.nanos == stamp.nanos
      {
        checkedMore(Int(clamping: m.stamp.size))
        continue
      }
      guard let expected = job.hashes[m.relative], stamp.size == m.stamp.size,
        try timedHash(fs, target, job, control, requireSource: requireSource, read: checkedMore) == expected
      else { throw ShelfError.message("SHA-256 内容校验失败：\(m.relative)") }
      // Remember the stamp only if it did not move while the file was read.
      let after = try fs.stamp(target)
      if after.size == stamp.size, after.seconds == stamp.seconds, after.nanos == stamp.nanos {
        verifiedStamps[m.relative] = after
      } else {
        verifiedStamps[m.relative] = nil
      }
    }
    if report { progress?(shown) }
  }
  func cleanSource(_ job: inout TransferJob, src: SafeRoot, dst: SafeRoot, control: TaskControl)
    throws
  {
    try checkpoint(job, control: control)
    try hook?(.beforeCleanup, job)
    let light = recheck == .stamps && contentVerified
    try verifyTarget(job, fs: dst, base: job.targetName, control: control, content: !light)
    try prepareOwned(src, path: job.quarantine, job: job)
    // Reconcile actual remaining members, including a crash between quarantine and unlink.
    try validateRemaining(job, src: src)
    try emit(&job, .cleaning)
    for (index, m) in job.package.members.enumerated() {
      try checkpoint(job, control: control)
      let held = job.quarantine + "/member-\(index)"
      if try !src.exists(m.source) && !src.exists(held) {
        if !job.cleaned.contains(m.relative) {
          job.cleaned.append(m.relative)
          try emit(&job)
        }
        continue
      }
      // Revalidate the final counterpart immediately before touching this source member.
      let final = job.published(m)
      guard let hash = job.hashes[m.relative] else {
        throw ShelfError.message("正式目标已损坏；停止源清理：\(m.relative)")
      }
      if light {
        try confirmTarget(job, dst, final, m, control)
      } else {
        guard try timedHash(dst, final, job, control) == hash else {
          throw ShelfError.message("正式目标已损坏；停止源清理：\(m.relative)")
        }
      }
      // The source may only skip its SHA-256 when this very run hashed it and
      // it is quarantined now. A member left in quarantine by an earlier
      // process, or a source this run never read, is always hashed.
      var lightSource = light && sourceHashed.contains(m.relative)
      if !(try src.exists(held)) {
        guard m.stamp.sameFile(try src.stamp(m.source)),
          try lightSource || timedHash(src, m.source, job, control) == hash
        else { throw ShelfError.message("源变化：\(m.source)") }
        // Exclusive quarantine + post-rename validation closes the check/unlink replacement race.
        try src.renameOwned(m.source, toRoot: src, to: held)
      } else {
        lightSource = false
      }
      let heldStamp = try src.stamp(held)
      // Identity alone is weak on SMB (size and type): without a hash the
      // quarantined file must still carry the exact recorded time.
      if lightSource,
        heldStamp.size != m.stamp.size || heldStamp.seconds != m.stamp.seconds
          || heldStamp.nanos != m.stamp.nanos
      { lightSource = false }
      guard m.stamp.sameMovedFile(heldStamp, smb: job.source.isSMB),
        try lightSource || timedHash(src, held, job, control) == hash
      else {
        if !(try src.exists(m.source)) { try? src.renameClaimingFile(held, toRoot: src, to: m.source) }
        throw ShelfError.message("源变化：清理暂存成员不匹配，已保留 \(held)")
      }
      try control.check()
      try src.unlink(held)
      if !job.cleaned.contains(m.relative) { job.cleaned.append(m.relative) }
      try emit(&job)
      try hook?(.afterCleanupMember, job)
    }
    try validateRemaining(job, src: src)
    for d in job.package.directories.sorted(by: { $0.source.count > $1.source.count }) {
      if try src.exists(d.source) {
        guard d.stamp.sameIdentity(try src.stamp(d.source)),
          try src.names(d.source).isEmpty
        else { throw ShelfError.message("源变化或源目录非空：\(d.source)") }
        try src.unlink(d.source, directory: true)
      }
    }
    guard try src.read(job.quarantine + "/owner") == Data(job.token.utf8),
      try src.names(job.quarantine) == ["owner"]
    else { throw ShelfError.message("源暂存仍有待处理内容") }
    try src.unlink(job.quarantine + "/owner")
    try src.unlink(job.quarantine, directory: true)
    if try dst.exists(job.incoming) {
      guard try dst.read(job.incoming + "/owner") == Data(job.token.utf8) else {
        throw ShelfError.message("目标暂存归属变化")
      }
      do { try dst.removeOwnedTree(job.incoming) } catch {
        throw ShelfError.message(
          "目标已完整发布，源已清理完毕；只剩目标侧的任务暂存暂时删不掉（连接中断后服务器可能仍占用残留文件）。稍后点“继续”即可清理。原因："
            + error.localizedDescription)
      }
    }
    job.error = nil
    job.rate = 0
    try emit(&job, .completed)
  }
  /// Finishes a task that leaves the originals in place: the placed model is
  /// confirmed once more, the stamps it has now are noted for the record of
  /// the kept copy, and only the task's own staging area is removed.
  func keepSource(_ job: inout TransferJob, src: SafeRoot, dst: SafeRoot, control: TaskControl) throws {
    try checkpoint(job, control: control)
    let light = recheck == .stamps && contentVerified
    try verifyTarget(job, fs: dst, base: job.targetName, control: control, content: !light)
    var stamps = [String: Stamp]()
    for m in job.package.members { stamps[m.relative] = try dst.stamp(job.published(m)) }
    // The record is only made when the originals are still exactly what
    // was hashed: otherwise the two sides are not known to be the same.
    do {
      try validateRemaining(job, src: src)
      for m in job.package.members {
        guard m.stamp.sameFile(try src.stamp(m.source)) else {
          throw ShelfError.message("源变化：\(m.source)")
        }
      }
      job.keptStamps = stamps
    } catch {
      job.keptStamps = nil
    }
    if try dst.exists(job.incoming) {
      guard try dst.read(job.incoming + "/owner") == Data(job.token.utf8) else {
        throw ShelfError.message("目标暂存归属变化")
      }
      do { try dst.removeOwnedTree(job.incoming) } catch {
        throw ShelfError.message(
          "模型已完整放好，原文件按设置保留；只剩任务暂存暂时删不掉。稍后点“继续”即可清理。原因：" + error.localizedDescription)
      }
    }
    job.error = nil
    job.rate = 0
    try emit(&job, .completed)
  }
  /// Gives up a task that only removes the Mac copy of files the NAS
  /// already has, before any Mac file is gone: files held for deletion are
  /// put back and nothing on the NAS is read or touched.
  public func cancelRelease(_ job: inout TransferJob) throws {
    guard job.release == true, job.cleaned.isEmpty else { throw ShelfError.message("已删除部分 Mac 上的文件；继续把剩下的删完") }
    let src = try job.source.openVerified()
    if try src.exists(job.quarantine) {
      guard try src.read(job.quarantine + "/owner") == Data(job.token.utf8) else {
        throw ShelfError.message("临时目录归属不明：\(job.quarantine)")
      }
      for (index, m) in job.package.members.enumerated() {
        let held = job.quarantine + "/member-\(index)"
        guard try src.exists(held) else { continue }
        guard try !src.exists(m.source), m.stamp.sameMovedFile(try src.stamp(held), smb: job.source.isSMB) else {
          throw ShelfError.message("放回原处失败：\(m.source)；文件留在 \(held)")
        }
        try src.renameClaimingFile(held, toRoot: src, to: m.source)
      }
      guard try src.names(job.quarantine) == ["owner"] else { throw ShelfError.message("源暂存仍有待处理内容") }
      try src.unlink(job.quarantine + "/owner")
      try src.unlink(job.quarantine, directory: true)
    }
    job.state = .cancelled
    job.error = nil
    job.rate = 0
    job.updated = Date()
    try store.saveJob(job)
    progress?(job)
  }
  func validateRemaining(_ job: TransferJob, src: SafeRoot) throws {
    let expected = Dictionary(
      uniqueKeysWithValues: job.package.members.map { ($0.source, $0.stamp) })
    let dirs = Dictionary(
      uniqueKeysWithValues: job.package.directories.map { ($0.source, $0.stamp) })
    func walk(_ path: String) throws {
      guard try src.exists(path) else { return }
      let s = try src.stamp(path)
      if s.directory {
        guard let d = dirs[path], d.sameIdentity(s) else {
          throw ShelfError.message("源变化：目录 \(path)")
        }
        for n in try src.names(path) { try walk(join(path, n)) }
      } else {
        guard let old = expected[path], old.sameFile(s) else {
          throw ShelfError.message("源变化：新增/替换/修改成员 \(path)")
        }
      }
    }
    for p in job.package.spec.paths { try walk(p) }
  }
}
extension TransferEngine {
  static func megabytes(_ bytes: UInt64) -> Int { Int(bytes / 1_000_000) }
  static func round(_ seconds: Double) -> String { String(format: "%.2f", seconds) }
}
