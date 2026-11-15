import Darwin
import Foundation

public struct DeletionTrashIntent: Codable {
  // A locator, never authority to delete or proof of identity. Recovery still
  // checks the persisted package identities, complete tree and SHA-256 hashes.
  public var bookmark: Data
  public init(bookmark: Data) { self.bookmark = bookmark }
}

public enum DeletionRecoveryState: String, Codable {
  case unavailable, pending, needsAttention, restored
}
public enum DeletionRecoveryAction: String, Codable {
  case movedByApplication, verifiedAtOriginalPath
}
public struct DeletionRecoveryIssue: Codable, Equatable {
  public enum Kind: String, Codable {
    case permissionDenied, unsupported, locationUnavailable, verificationRequired, journalWriteFailed
  }
  public let kind: Kind
  public let message: String
  public let detail: String

  init(kind: Kind, detail: String, recoveryCompleted: Bool = false) {
    self.kind = kind
    self.detail = detail
    if recoveryCompleted {
      message = "内容恢复已核验并记录；后续记录更新或暂存收尾未完成。请查看具体原因，勿重复移动已恢复对象。"
      return
    }
    switch kind {
    case .permissionDenied:
      message = "系统拒绝访问恢复位置；记录和文件保留。请手动核对系统废纸篓；未绕过系统权限。"
    case .unsupported:
      message = "当前位置不支持所需的安全恢复操作；记录和文件保留，不会改用覆盖或永久删除。"
    case .locationUnavailable:
      message = "恢复位置暂不可用或已变化；记录保留，需确认原位置后重试。"
    case .verificationRequired:
      message = "恢复身份、内容或状态需要核对；记录和文件保留，不会强行恢复。"
    case .journalWriteFailed:
      message = "恢复记录写入失败；保留恢复入口，重试时会重新核验原路径与完整内容。"
    }
  }

  static func classify(_ error: Error, depth: Int = 0) -> Kind {
    if let failure = error as? DeletionRecoveryError { return failure.issue.kind }
    var posix: Int?
    if case ShelfError.posix(_, let code) = error { posix = Int(code) }
    let ns = error as NSError
    if ns.domain == NSPOSIXErrorDomain { posix = ns.code }
    if let code = posix {
      if [Int(EACCES), Int(EPERM)].contains(code) { return .permissionDenied }
      if [Int(ENOTSUP), Int(EOPNOTSUPP), Int(ENOSYS), Int(EXDEV)].contains(code) { return .unsupported }
      if [Int(ENOENT), Int(ENODEV), Int(ENXIO), Int(ESTALE), Int(ENOTCONN)].contains(code) {
        return .locationUnavailable
      }
    }
    if ns.domain == NSCocoaErrorDomain {
      if [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(ns.code) { return .permissionDenied }
      if ns.code == NSFeatureUnsupportedError { return .unsupported }
      if ns.code == NSFileReadNoSuchFileError { return .locationUnavailable }
    }
    if depth < 4, let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
      return classify(underlying, depth: depth + 1)
    }
    return .verificationRequired
  }
}

public struct DeletionRecoveryError: Error, LocalizedError {
  public let issue: DeletionRecoveryIssue
  // Preserve the typed cause for callers; never serialize NSError.userInfo.
  public let underlyingError: Error
  public let journalError: Error?
  init(_ error: Error, kind: DeletionRecoveryIssue.Kind? = nil, context: String = "",
    journalError: Error? = nil, recoveryCompleted: Bool = false) {
    underlyingError = error
    self.journalError = journalError
    if let failure = error as? DeletionRecoveryError, kind == nil, context.isEmpty,
      !recoveryCompleted {
      issue = failure.issue
    } else {
      issue = DeletionRecoveryIssue(kind: kind ?? DeletionRecoveryIssue.classify(error),
        detail: (context.isEmpty ? "" : context + "\n") + error.localizedDescription,
        recoveryCompleted: recoveryCompleted)
    }
  }
  public var errorDescription: String? {
    issue.message + "\n" + issue.detail
      + (journalError.map { "\n恢复问题记录也未写入：" + $0.localizedDescription } ?? "")
  }
}

public protocol DeletionTrashBackend {
  func bookmark(for reference: URL) throws -> Data
  func resolve(_ bookmark: Data) throws -> URL
  func trash(_ reference: URL) throws -> URL?
}

public struct SystemDeletionTrashBackend: DeletionTrashBackend {
  public init() {}
  public func bookmark(for reference: URL) throws -> Data {
    try reference.bookmarkData(options: [.withoutImplicitSecurityScope],
      includingResourceValuesForKeys: nil, relativeTo: nil)
  }
  public func resolve(_ bookmark: Data) throws -> URL {
    var stale = false
    // Resolution must neither mount an offline volume nor display authentication
    // UI or acquire implicit security scope. Normal filesystem/TCC checks remain.
    return try URL(resolvingBookmarkData: bookmark,
      options: [.withoutUI, .withoutMounting, .withoutImplicitStartAccessing],
      relativeTo: nil, bookmarkDataIsStale: &stale)
  }
  public func trash(_ reference: URL) throws -> URL? {
    var resulting: NSURL?
    try FileManager.default.trashItem(at: reference, resultingItemURL: &resulting)
    return resulting as URL?
  }
}

public struct DeletionRecord: Codable, Identifiable {
  public var id = UUID().uuidString, root: LibraryRoot, package: ModelPackage, permanent: Bool
  public var removed: [String] = [], trash: [String: String] = [:], remaining: [String] = [],
    error: String? = nil, restored: Bool = false
  public var staged: [String: String]? = [:]
  // Optional for decoding historical journals. Never invent hashes for old deleted data.
  public var recoveryHashes: [String: String]? = nil
  // Persisted before calling Trash, including when its outcome is unknown. Keep
  // the original path recoverable even if the returned location is never saved.
  public var trashIntents: [String: DeletionTrashIntent]? = nil
  // Additive optional fields keep historical records readable. A failure is
  // durable UI state, not permission to bypass the original recovery checks.
  public var recoveryIssue: DeletionRecoveryIssue? = nil
  public var recoveryActions: [String: DeletionRecoveryAction]? = nil
  public var hasRecoverableItems: Bool {
    !trash.isEmpty || !(staged ?? [:]).isEmpty || !(trashIntents ?? [:]).isEmpty
  }
  public var recoveryState: DeletionRecoveryState {
    if restored { return .restored }
    if recoveryIssue != nil { return .needsAttention }
    return hasRecoverableItems ? .pending : .unavailable
  }
  public var recoverySummary: String {
    if restored {
      let actions = Array((recoveryActions ?? [:]).values)
      if actions.isEmpty { return "历史记录标记已恢复；恢复方式未记录" }
      let moved = actions.filter { $0 == .movedByApplication }.count
      let verified = actions.filter { $0 == .verifiedAtOriginalPath }.count
      return "应用移动恢复 \(moved) 项；原路径已存在并核验 \(verified) 项"
    }
    return recoveryIssue?.message ?? (hasRecoverableItems ? "有待恢复内容；执行前仍需核验位置、身份和全部内容" : "没有可自动恢复的内容")
  }
  public init(root: LibraryRoot, package: ModelPackage, permanent: Bool) {
    self.root = root
    self.package = package
    self.permanent = permanent
    self.remaining = package.members.map(\.source)
  }
}
public final class DeletionService {
  let store: JournalStore
  let trashBackend: any DeletionTrashBackend
  public var beforeMember: ((Int) throws -> Void)?
  public var afterStage: ((Int) throws -> Void)?
  public var beforeRecordSave: ((DeletionRecord) throws -> Void)?
  public init(store: JournalStore, trashBackend: any DeletionTrashBackend = SystemDeletionTrashBackend()) {
    self.store = store
    self.trashBackend = trashBackend
  }
  func save(_ record: DeletionRecord) throws {
    try beforeRecordSave?(record)
    try store.save(record, name: "deletion-\(record.id).json")
  }
  public func delete(_ plan: DeletionRecord) -> DeletionRecord {
    var result = plan
    do {
      let fs = try plan.root.openVerified()
      if plan.permanent { _ = try fs.publishStrategy("删除所在") }
      let fresh = try Scanner.inspect(plan.root, spec: plan.package.spec, fs: fs)
      guard fresh.issues.isEmpty, fresh.members == plan.package.members,
        fresh.directories.count == plan.package.directories.count,
        zip(fresh.directories, plan.package.directories).allSatisfy({
          $0.source == $1.source && $0.stamp.sameIdentity($1.stamp)
        })
      else { throw ShelfError.message("源变化或包不完整；重新扫描后确认删除") }
      var hashes: [String: String] = [:]
      for member in fresh.members {
        guard member.stamp.sameFile(try fs.stamp(member.source)) else {
          throw ShelfError.message("源变化：删除前无法记录恢复身份")
        }
        hashes[member.source] = try fs.hash(member.source)
        guard member.stamp.sameFile(try fs.stamp(member.source)) else {
          throw ShelfError.message("源变化：删除前内容读取期间被修改")
        }
      }
      result.recoveryHashes = hashes
      try save(result)
      let owned = ".modelshelf-cleanup/delete-\(result.id)"
      try fs.mkdir(owned)
      try fs.write(owned + "/owner", data: Data(result.id.utf8))
      if plan.permanent {
        for (i, m) in fresh.members.enumerated() {
          try beforeMember?(i)
          _ = try plan.root.openVerified()
          guard let hash = result.recoveryHashes?[m.source], try fs.hash(m.source) == hash else {
            throw ShelfError.message("源变化：删除前内容不再匹配")
          }
          let held = owned + "/member-\(i)"
          guard m.stamp.sameFile(try fs.stamp(m.source)) else {
            throw ShelfError.message("源变化：\(m.source)")
          }
          result.staged?[m.source] = held
          try save(result)
          try fs.renameOwned(m.source, toRoot: fs, to: held)
          guard m.stamp.sameMovedFile(try fs.stamp(held), smb: plan.root.isSMB), try fs.hash(held) == hash else {
            try? fs.renameClaimingFile(held, toRoot: fs, to: m.source)
            throw ShelfError.message("源变化；保留清理暂存 \(held)")
          }
          try afterStage?(i)
          // Isolation is not a lock against another writer. Recheck at the last
          // available boundary before unlink; a changed/replaced held item stays
          // recoverable instead of being deleted under the old confirmation.
          _ = try plan.root.openVerified()
          guard try fs.read(owned + "/owner") == Data(result.id.utf8),
            m.stamp.sameMovedFile(try fs.stamp(held), smb: plan.root.isSMB), try fs.hash(held) == hash,
            m.stamp.sameMovedFile(try fs.stamp(held), smb: plan.root.isSMB) else {
            throw ShelfError.message("删除暂存归属、身份或内容变化；保留待处理：\(held)")
          }
          try fs.unlink(held)
          result.staged?.removeValue(forKey: m.source)
          result.removed.append(m.source)
          result.remaining.removeAll { $0 == m.source }
          try save(result)
        }
        for d in fresh.directories.sorted(by: { $0.source.count > $1.source.count }) {
          guard d.stamp.sameIdentity(try fs.stamp(d.source)), try fs.names(d.source).isEmpty else {
            throw ShelfError.message("目录有新增内容；保留：\(d.source)")
          }
          try fs.unlink(d.source, directory: true)
        }
      } else {
        for (i, path) in fresh.spec.paths.enumerated() {
          try beforeMember?(i)
          _ = try plan.root.openVerified()
          let before = try fs.stamp(path)
          if let expected = fresh.directories.first(where: { $0.source == path })?.stamp
            ?? fresh.members.first(where: { $0.source == path })?.stamp
          {
            guard expected.directory ? expected.sameIdentity(before) : expected.sameFile(before)
            else { throw ShelfError.message("源变化：\(path)") }
          } else {
            throw ShelfError.message("删除范围不明确：\(path)")
          }
          if before.directory {
            let current = try Scanner.inspect(
              plan.root, spec: PackageSpec(name: path, paths: [path], directory: true), fs: fs)
            let expected = fresh.members.filter { $0.source.hasPrefix(path + "/") }
            guard current.issues.isEmpty, current.members.count == expected.count,
              zip(current.members, expected).allSatisfy({
                $0.stamp.sameFile($1.stamp) && $0.source == $1.source
              })
            else { throw ShelfError.message("源变化：删除前成员不再匹配") }
          }
          // A file-reference URL keeps this selected resource stable if its pathname changes.
          // Trash it from the original path so Finder's Put Back returns to the model library.
          let originalURL = NSURL(fileURLWithPath: join(plan.root.path, path))
          guard let reference = originalURL.fileReferenceURL(),
            let resolved = (reference as NSURL).filePathURL,
            resolved.path == join(plan.root.path, path),
            before.directory
              ? before.sameIdentity(try fs.stamp(path)) : before.sameFile(try fs.stamp(path))
          else { throw ShelfError.message("删除前路径身份无法确认") }
          _ = try plan.root.openVerified()
          try verifyRecovery(
            result, hashes: hashes, fs: fs, path: path, original: path)
          let bookmark = try trashBackend.bookmark(for: reference)
          if result.trashIntents == nil { result.trashIntents = [:] }
          result.trashIntents?[path] = DeletionTrashIntent(bookmark: bookmark)
          try save(result)
          // A successful intent write is required before any system mutation.
          // Revalidate after the write; hooks, another process or an editor may
          // have changed the source while the journal was being synchronized.
          _ = try plan.root.openVerified()
          guard (reference as NSURL).filePathURL?.path == join(plan.root.path, path) else {
            throw ShelfError.message("删除意图已保存，但原路径身份变化；保留待处理记录：\(path)")
          }
          try verifyRecovery(result, hashes: hashes, fs: fs, path: path, original: path)
          guard let resulting = try trashBackend.trash(reference), resulting.isFileURL,
            resulting.path.hasPrefix("/") else {
            throw ShelfError.message("系统删除未返回可核对的恢复位置；保留待处理删除意图和原路径：\(join(plan.root.path, path))")
          }
          result.trash[path] = resulting.path
          result.removed.append(path)
          result.remaining.removeAll { $0 == path || $0.hasPrefix(path + "/") }
          try save(result)
        }
      }
      if try fs.names(owned) == ["owner"] {
        try fs.unlink(owned + "/owner")
        try fs.unlink(owned, directory: true)
      }
    } catch { result.error = error.localizedDescription }
    do { try save(result) } catch {
      result.error = (result.error ?? "") + "；删除记录写入失败：" + error.localizedDescription
    }
    return result
  }
  // Verify the selected resource against its persisted, pre-deletion identity and
  // content. Directory recovery must include exactly the recorded subtree.
  private func verifyRecovery(
    _ record: DeletionRecord, hashes: [String: String], fs: SafeRoot,
    path: String, original: String
  ) throws {
    let members = Dictionary(uniqueKeysWithValues: record.package.members.filter {
      $0.source == original || $0.source.hasPrefix(original + "/")
    }.map { ($0.source, $0) })
    let directories = Dictionary(uniqueKeysWithValues: record.package.directories.filter {
      $0.source == original || $0.source.hasPrefix(original + "/")
    }.map { ($0.source, $0.stamp) })
    guard members[original] != nil || directories[original] != nil else {
      throw ShelfError.message("恢复范围不在已确认的成员清单中：\(original)")
    }
    var seenFiles = Set<String>(), seenDirectories = Set<String>()
    func walk(_ actual: String, _ expected: String) throws {
      let stamp = try fs.stamp(actual)
      if stamp.directory {
        guard let identity = directories[expected],
          identity.sameIdentity(stamp, ignoreDevice: record.root.isSMB)
        else { throw ShelfError.message("恢复目录身份变化：\(expected)，保留现状") }
        seenDirectories.insert(expected)
        for name in try fs.names(actual) { try walk(join(actual, name), join(expected, name)) }
        guard identity.sameIdentity(try fs.stamp(actual), ignoreDevice: record.root.isSMB) else {
          throw ShelfError.message("恢复目录在核对期间变化：\(expected)")
        }
      } else {
        // At a holding path on SMB the inode may differ from the original
        // path's; content, size and time are still compared.
        let moved = record.root.isSMB && actual != expected
        func same(_ a: Stamp, _ b: Stamp) -> Bool {
          moved ? a.sameMovedFile(b, smb: true) : a.sameFile(b, ignoreDevice: record.root.isSMB)
        }
        guard let member = members[expected], stamp.regular,
          same(member.stamp, stamp),
          let hash = hashes[expected], try fs.hash(actual) == hash,
          same(member.stamp, try fs.stamp(actual))
        else { throw ShelfError.message("恢复成员身份或内容变化：\(expected)，保留现状") }
        seenFiles.insert(expected)
      }
    }
    try walk(path, original)
    guard seenFiles == Set(members.keys), seenDirectories == Set(directories.keys) else {
      throw ShelfError.message("恢复成员清单不完整：\(original)，保留现状")
    }
  }

  public func restore(_ record: DeletionRecord) throws -> DeletionRecord {
    var result = record
    result.recoveryIssue = nil
    result.error = nil
    do {
      try restoreVerified(&result)
      return result
    } catch {
      var failure = (error as? DeletionRecoveryError) ?? DeletionRecoveryError(error)
      if record.hasRecoverableItems && result.restored && !result.hasRecoverableItems {
        // Each item's completed state was already saved. A later redundant
        // journal write or empty-owner cleanup failure must not claim that
        // restored content is still missing or needs another filesystem move.
        // A legacy restored flag on an input without recovery entries is not
        // evidence of any verification or successful restoration in this call.
        failure = DeletionRecoveryError(failure.underlyingError, kind: failure.issue.kind,
          recoveryCompleted: true)
      }
      result.recoveryIssue = failure.issue
      result.error = failure.localizedDescription
      // Keep this call's latest committed progress. Reading the journal here
      // could overwrite a partial recovery with an older record after a save
      // failure. A failed issue save remains a thrown failure, never success.
      do { try save(result) } catch {
        throw DeletionRecoveryError(failure, journalError: error)
      }
      throw failure
    }
  }
  private func saveRecovery(_ record: DeletionRecord) throws {
    do { try save(record) } catch { throw DeletionRecoveryError(error, kind: .journalWriteFailed) }
  }
  private func restoreVerified(_ result: inout DeletionRecord) throws {
    let record = result
    guard record.hasRecoverableItems else {
      throw ShelfError.message("没有可恢复的废纸篓或保留暂存；已永久删除的成员不可恢复")
    }
    guard let hashes = record.recoveryHashes,
      Set(hashes.keys) == Set(record.package.members.map(\.source)),
      hashes.values.allSatisfy({ $0.count == 64 && $0.allSatisfy { $0.isHexDigit } })
    else {
      throw ShelfError.message("旧删除记录缺少完整内容校验凭据，不能自动恢复或确认已放回。请在 Finder 核对原路径；记录保留。")
    }
    let dst = try record.root.openVerified()
    let owned = ".modelshelf-cleanup/delete-\(record.id)"
    let staged = record.staged ?? [:]
    let intents = record.trashIntents ?? [:]
    let trashPaths = Set(record.trash.keys).union(intents.keys)
    guard Set(staged.keys).isDisjoint(with: trashPaths), !record.permanent || intents.isEmpty else {
      throw ShelfError.message("恢复记录存在重复范围；保留现状")
    }
    let originals = Set(staged.keys).union(trashPaths).sorted()
    var locations: [String: (SafeRoot, String)] = [:]
    var alreadyRestored = Set<String>()
    // Preflight every item before moving any of them. Also reconciles a crash
    // after rename but before the journal write, and a verified Finder Put Back.
    for original in originals {
      guard relativeSafe(original) else { throw ShelfError.message("恢复原路径无效") }
      if let path = staged[original] {
        guard path.hasPrefix(owned + "/"), relativeSafe(path),
          record.package.members.contains(where: { $0.source == original })
        else { throw ShelfError.message("删除暂存归属不明") }
        if try dst.exists(original) {
          guard !(try dst.exists(path)) else {
            throw ShelfError.message("恢复冲突：原路径与暂存均存在，保留两者：\(original)")
          }
          try verifyRecovery(record, hashes: hashes, fs: dst, path: original, original: original)
          alreadyRestored.insert(original)
        } else {
          guard try dst.read(owned + "/owner") == Data(record.id.utf8) else {
            throw ShelfError.message("删除暂存归属不明")
          }
          guard try dst.exists(path) else {
            throw ShelfError.message("原路径与恢复暂存均不存在：\(original)，不能确认恢复")
          }
          try verifyRecovery(record, hashes: hashes, fs: dst, path: path, original: original)
          locations[original] = (dst, path)
        }
      } else if trashPaths.contains(original) {
        guard record.package.spec.paths.contains(original) else {
          throw ShelfError.message("废纸篓恢复范围不明确")
        }
        if try dst.exists(original) {
          // Exact original inode plus complete hashes proves the original resource
          // is back. Reading TCC-protected Trash is unnecessary for reconciliation.
          try verifyRecovery(record, hashes: hashes, fs: dst, path: original, original: original)
          alreadyRestored.insert(original)
        } else {
          func checkedLocation(_ path: String) throws -> (SafeRoot, String) {
            guard path.hasPrefix("/"), !path.utf8.contains(0) else {
              throw ShelfError.message("废纸篓恢复位置无效；保留删除记录")
            }
            let src = try SafeRoot(path: parentPath(path))
            let leaf = (path as NSString).lastPathComponent
            try verifyRecovery(record, hashes: hashes, fs: src, path: leaf, original: original)
            return (src, leaf)
          }
          var knownFailure: Error?
          if let known = record.trash[original] {
            do {
              locations[original] = try checkedLocation(known)
              continue
            } catch {
              knownFailure = error
            }
          }
          // A returned path can become stale after another same-volume move or
          // point at a replacement. Try the durable locator without touching the
          // failed candidate; the located resource must pass the same full checks.
          if let intent = intents[original] {
            do {
              let resolved = try trashBackend.resolve(intent.bookmark)
              guard resolved.isFileURL, let located = (resolved as NSURL).filePathURL else {
                throw ShelfError.message("书签未返回有效文件位置")
              }
              locations[original] = try checkedLocation(located.path)
            } catch {
              throw pendingIntentError(record, original: original, cause: error,
                context: (knownFailure.map { "已记录位置核验失败：\($0.localizedDescription)；" } ?? "")
                  + "书签位置无法核验")
            }
          } else if let known = record.trash[original] {
            throw DeletionRecoveryError(knownFailure ?? ShelfError.message("位置无法核验"), context:
              "请手动核对废纸篓中的 \((known as NSString).lastPathComponent) 与原路径 \(join(record.root.path, original))；不会强行恢复。")
          } else {
            throw ShelfError.message("缺少可核对的恢复位置；保留删除记录")
          }
        }
      }
    }
    for original in originals {
      _ = try record.root.openVerified()
      var next = result
      if next.recoveryActions == nil { next.recoveryActions = [:] }
      if alreadyRestored.contains(original) {
        try verifyRecovery(record, hashes: hashes, fs: dst, path: original, original: original)
        next.recoveryActions?[original] = .verifiedAtOriginalPath
      } else if let (src, path) = locations[original] {
        if staged[original] != nil {
          guard try dst.read(owned + "/owner") == Data(record.id.utf8) else {
            throw ShelfError.message("删除暂存归属变化")
          }
        }
        try verifyRecovery(record, hashes: hashes, fs: src, path: path, original: original)
        // The rename itself must reject a target created after preflight.
        if try src.stamp(path).regular {
          try src.renameClaimingFile(path, toRoot: dst, to: original)
        } else {
          try src.rename(path, toRoot: dst, to: original)
        }
        try verifyRecovery(record, hashes: hashes, fs: dst, path: original, original: original)
        next.recoveryActions?[original] = .movedByApplication
      }
      next.staged?.removeValue(forKey: original)
      next.trash.removeValue(forKey: original)
      next.trashIntents?.removeValue(forKey: original)
      if !next.hasRecoverableItems {
        // Do not leave a final journal with no recovery entry yet restored=false
        // if the process exits between this item write and the final save.
        next.restored = true
        next.error = nil
      }
      // Keep the old entry in result until its removal is durable. If the write
      // fails after a filesystem rename, retry can verify the original path.
      try saveRecovery(next)
      result = next
    }
    if try dst.exists(owned), try dst.names(owned) == ["owner"],
      try dst.read(owned + "/owner") == Data(record.id.utf8)
    {
      try dst.unlink(owned + "/owner")
      try dst.unlink(owned, directory: true)
    }
    result.restored = true
    result.error = nil
    try saveRecovery(result)
  }
  private func pendingIntentError(_ record: DeletionRecord, original: String, cause: Error,
    context: String = "") -> DeletionRecoveryError {
    DeletionRecoveryError(cause, context:
      "删除结果待核对，不能确认文件已删除或可直接恢复。保留删除意图与原路径：\(join(record.root.path, original))。"
        + "请手动核对系统废纸篓；若已放回原路径，可再次执行恢复以核验。未绕过系统权限。" + context)
  }
  public func records() throws -> [DeletionRecord] {
    let fs = try SafeRoot(path: store.path)
    return try fs.names().filter { $0.hasPrefix("deletion-") && $0.hasSuffix(".json") }.sorted {
      try fs.stamp($0).date < fs.stamp($1).date
    }.map { try store.read(DeletionRecord.self, name: $0) }
  }
}
