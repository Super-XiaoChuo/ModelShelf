import Foundation
import ModelShelfControl
import ModelShelfCore
import os

let controlLog = Logger(subsystem: "local.modelshelf.app", category: "control")

/// What the app asks the user before an AI tool may take a model off the Mac.
public struct MoveApproval {
  public var id: String
  public var client: String
  public var model: String
  public var size: UInt64
  public var location: String
  /// Programs that have probably loaded the model.
  public var maybeLoadedBy: [String]
  /// The NAS already has the same files: only the Mac copy is deleted.
  public var alreadyOnNAS: Bool = false
}

/// Answers control requests from the command line and AI tools. Runs on the
/// main queue, next to the Coordinator, and moves only through it, with the
/// same checks as a drag in the window.
public final class ControlService {
  public weak var model: Coordinator?
  public let version: String
  public let state: String
  /// Shows a request to move a model to the NAS. The answer (on any queue)
  /// is true to allow, false to deny, nil when nobody answered in time.
  public var present: (MoveApproval, @escaping (Bool?) -> Void) -> Void
  /// How long requests that look models up wait for the first scan after
  /// the app started.
  public var readyTimeout: Double = 20
  /// Free space a fetch started by an AI tool must leave on the Mac, given
  /// the size of the Mac volume.
  public var spaceFloor: (UInt64) -> UInt64 = { total in max(30 * 1_073_741_824, total / 10) }
  /// The app bundle and the command inside it, written to the hook index.
  public var appPath: String?, cliPath: String?
  /// The update check, for the advice requests.
  public var updates: UpdateService?
  private struct Approval {
    var info: ApprovalInfo
    var packageID: String
    /// The NAS location the user was shown.
    var locationID: String
    var created = Date()
  }
  /// How long the user has to answer; the panel says the same.
  public static let approvalLifetime: TimeInterval = 120
  /// Requests nobody answered in time count as expired here too, in case the
  /// panel could not count down (a dialog was open, for example).
  private func expireApprovals() {
    let limit = Date().addingTimeInterval(-(Self.approvalLifetime + 5))
    for (id, record) in approvals where record.info.state == "pending" && record.created < limit {
      approvals[id]?.info.state = "expired"
    }
  }
  private var approvals = [String: Approval]()
  /// Recent tasks started by AI tools, kept after the user clears them.
  private var remembered = [String: JobInfo]()
  private var indexScheduled = false
  private let indexQueue = DispatchQueue(label: "modelshelf.control.index", qos: .utility)

  public init(model: Coordinator, version: String, state: String, present: @escaping (MoveApproval, @escaping (Bool?) -> Void) -> Void) {
    self.model = model
    self.version = version
    self.state = state
    self.present = present
  }

  public var access: AIAccess {
    model?.config.aiAccess.flatMap(AIAccess.init(rawValue:)) ?? .standard
  }

  /// Keeps the hook index and the remembered tasks up to date.
  public func libraryChanged() {
    guard let model else { return }
    for job in model.jobs where job.requestedBy != nil { remembered[job.id] = info(model, job) }
    if remembered.count > 200 {
      for id in remembered.values.sorted(by: { $0.updated < $1.updated }).prefix(remembered.count - 200).map(\.id) {
        remembered[id] = nil
      }
    }
    scheduleIndex()
  }

  public func handle(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
    let client = request.client.flatMap { $0.isEmpty ? nil : String($0.prefix(60)) } ?? L("AI 工具", "AI tool")
    let op = request.op
    let answer: (ControlReply) -> Void = { r in
      controlLog.info("\(op, privacy: .public) from \(client, privacy: .public): \(r.ok ? "ok" : (r.code ?? "failed"), privacy: .public)")
      reply(r)
    }
    guard let model else { return answer(.failure(ControlCode.internalError, L("ModelShelf 正在退出。", "ModelShelf is quitting."))) }
    let needed: AIAccess
    switch op {
    case "status": return answer(status(model))
    case "list", "where", "jobs", "job", "space", "request", "advice": needed = .read
    case "ensure", "cancel", "set_source": needed = .fetch
    case "move": needed = request.to == "nas" ? .all : .fetch
    default: return answer(.failure(ControlCode.badRequest, L("不认识的操作：\(op)", "Unknown operation: \(op)")))
    }
    if access == .off {
      return answer(.failure(
        ControlCode.disabled, L("ModelShelf 已关闭 AI 工具访问。", "ModelShelf has AI tool access turned off."),
        hint: L("请用户在 ModelShelf 的 设置 → AI 工具 里打开。", "Ask the user to turn it on in ModelShelf Settings → AI tools.")))
    }
    guard access.allows(needed) else {
      let what = needed == .all ? L("把模型搬到 NAS", "move models to the NAS") : L("搬运模型", "move models")
      return answer(.failure(
        ControlCode.forbidden, L("ModelShelf 的设置不允许 AI 工具\(what)。", "ModelShelf's settings do not let AI tools \(what)."),
        hint: L("请用户在 ModelShelf 窗口里拖动这个模型，或在 设置 → AI 工具 里放宽权限。", "Ask the user to drag the model in the ModelShelf window, or to allow more in Settings → AI tools.")))
    }
    switch op {
    case "list": whenReady { answer(self.list(model, request)) }
    case "jobs": answer(jobs(model, all: request.all ?? false))
    case "job": answer(job(model, request.id))
    case "request": answer(approvalReply(model, request.id))
    case "space": answer(space(model))
    case "cancel": answer(cancel(model, request.id))
    case "where": whenReady { answer(self.locate(model, request)) }
    case "ensure": whenReady { answer(self.ensure(model, request, client: client)) }
    case "advice": whenReady { answer(self.advice(model, request)) }
    case "set_source": whenReady { self.setSource(model, request, answer) }
    default: whenReady { answer(self.move(model, request, client: client)) }
    }
  }

  // MARK: Advice

  private func advice(_ model: Coordinator, _ request: ControlRequest) -> ControlReply {
    guard let updates else { return .failure(ControlCode.internalError, L("更新检查没有启动。", "The update check is not running.")) }
    var reply = ControlReply()
    if request.refresh == true {
      if updates.schedule == "off" {
        reply = .failure(
          ControlCode.updatesOff, L("ModelShelf 没有打开模型更新检查，这次只给出本机记录的信息。", "ModelShelf's update check is off; this answer has only what the Mac knows."),
          hint: L("请用户在 ModelShelf 的 设置 → 模型更新 里打开定期检查，或在“更新”窗口里点“检查升级”。", "Ask the user to turn on the update check in ModelShelf Settings → Model updates, or to click Check for Upgrades in the Updates window."))
      } else {
        updates.check()
      }
    }
    var info = updates.info()
    if let query = request.query.map(PathKey.normal), !query.isEmpty {
      info.models = info.models.filter { PathKey.normal($0.name).contains(query) || PathKey.normal($0.relativePath).contains(query) }
    }
    reply.advice = info
    return reply
  }
  private func setSource(_ model: Coordinator, _ request: ControlRequest, _ answer: @escaping (ControlReply) -> Void) {
    guard let updates else { return answer(.failure(ControlCode.internalError, L("更新检查没有启动。", "The update check is not running."))) }
    guard let query = request.query, !query.trimmingCharacters(in: .whitespaces).isEmpty,
      let repo = request.repo, !repo.isEmpty
    else { return answer(.failure(ControlCode.badRequest, L("要给出模型和仓库。", "Give the model and the repository."))) }
    let finder = locator(model, others: false)
    if case .unmanaged(let path) = finder.classify(query, cwd: request.cwd) {
      return answer(.failure(ControlCode.notManaged, L("\(path) 不在 ModelShelf 管理的文件夹里。", "\(path) is not in a folder ModelShelf manages."), hint: notManagedHint(model)))
    }
    var matches = [ModelLocator.Match]()
    for match in finder.find(query, cwd: request.cwd) where !matches.contains(where: { $0.package.target == match.package.target }) {
      matches.append(match)
    }
    guard matches.count == 1, let found = matches.first else {
      return answer(matches.isEmpty
        ? .failure(ControlCode.notFound, L("Mac 和 NAS 上都没有找到“\(query)”。", "“\(query)” is neither on the Mac nor on the NAS."))
        : .failure(ControlCode.ambiguous, L("有 \(matches.count) 个模型符合“\(query)”。", "\(matches.count) models match “\(query)”."),
          hint: L("用完整路径再试一次。", "Try again with the full path."), models: matches.map { info(model, $0.package, $0.shelf) }))
    }
    updates.setSource(found.package, side: found.shelf.side, repo: repo) { result in
      switch result {
      case .success(let source):
        var reply = ControlReply()
        reply.source = source
        answer(reply)
      case .failure(let error):
        let code: String
        switch error as? UpdateService.SourceProblem {
        case .badName?: code = ControlCode.badRequest
        case .notFound?: code = ControlCode.notFound
        case .otherCommit?: code = ControlCode.conflict
        default: code = ControlCode.offline
        }
        answer(.failure(code, error.localizedDescription))
      }
    }
  }

  // MARK: Reading

  private func status(_ model: Coordinator) -> ControlReply {
    var reply = ControlReply()
    let current = model.root(1)?.id
    reply.status = StatusInfo(
      app: "ModelShelf", version: version, access: access.rawValue,
      mac: side(model, 0), nas: side(model, 1),
      locations: model.remoteLocations.map {
        LocationInfo(id: $0.id, name: $0.displayName, path: $0.path, current: $0.id == current)
      },
      activeJobs: model.jobs.filter { active($0, model) }.count,
      ready: model.scanned(0) && model.scanned(1))
    return reply
  }
  private func side(_ model: Coordinator, _ side: Int) -> SideInfo? {
    guard let root = model.root(side) else { return nil }
    let volume = model.volumes[side] ?? root.volume
    return SideInfo(
      path: root.path, online: model.online[side], status: model.status[side],
      models: model.packages(side).filter { !$0.leftover }.count,
      freeBytes: volume.available, totalBytes: volume.total)
  }
  private func list(_ model: Coordinator, _ request: ControlRequest) -> ControlReply {
    var shelves = locator(model, others: false).shelves
    if let side = request.side { shelves = shelves.filter { ($0.side == 0 ? "mac" : "nas") == side } }
    let query = PathKey.normal(request.query ?? "")
    var reply = ControlReply()
    reply.models = shelves.flatMap { shelf in
      shelf.packages
        .filter { query.isEmpty || PathKey.normal($0.name).contains(query) || PathKey.normal($0.target).contains(query) }
        .map { info(model, $0, shelf) }
    }
    return reply
  }
  private func locate(_ model: Coordinator, _ request: ControlRequest) -> ControlReply {
    guard let query = request.query, !query.trimmingCharacters(in: .whitespaces).isEmpty else {
      return .failure(ControlCode.badRequest, L("缺少要找的名字或路径。", "Give a name or a path to look for."))
    }
    let finder = locator(model, others: true)
    if case .unmanaged(let path) = finder.classify(query, cwd: request.cwd) {
      return .failure(ControlCode.notManaged, L("\(path) 不在 ModelShelf 管理的文件夹里。", "\(path) is not in a folder ModelShelf manages."), hint: notManagedHint(model))
    }
    let matches = finder.find(query, cwd: request.cwd)
    guard !matches.isEmpty else {
      let ready = model.scanned(0) && model.scanned(1)
      return .failure(
        ready ? ControlCode.notFound : ControlCode.notReady,
        ready ? L("Mac 和 NAS 上都没有找到“\(query)”。", "“\(query)” is neither on the Mac nor on the NAS.")
          : L("ModelShelf 还没读完两侧的文件夹。", "ModelShelf has not finished reading both folders."),
        hint: ready ? nil : L("稍等几秒再试。", "Try again in a few seconds."))
    }
    var reply = ControlReply()
    reply.models = matches.map { info(model, $0.package, $0.shelf) }
    return reply
  }
  private func jobs(_ model: Coordinator, all: Bool) -> ControlReply {
    var list = model.jobs.sorted { $0.created > $1.created }
    if !all {
      let open = list.filter { !$0.state.terminal }
      list = open + list.filter(\.state.terminal).prefix(10)
    }
    var reply = ControlReply()
    reply.jobs = list.map { info(model, $0) }
    return reply
  }
  private func findJob(_ model: Coordinator, _ id: String?) -> TransferJob? {
    guard let id, !id.isEmpty else { return nil }
    if let exact = model.jobs.first(where: { $0.id == id }) { return exact }
    let prefixed = model.jobs.filter { $0.id.lowercased().hasPrefix(id.lowercased()) }
    return id.count >= 6 && prefixed.count == 1 ? prefixed[0] : nil
  }
  private func job(_ model: Coordinator, _ id: String?) -> ControlReply {
    var reply = ControlReply()
    if let job = findJob(model, id) {
      reply.job = info(model, job)
    } else if let id, let kept = remembered[id] ?? remembered.values.first(where: { id.count >= 6 && $0.id.lowercased().hasPrefix(id.lowercased()) }) {
      reply.job = kept
    } else {
      return .failure(ControlCode.notFound, L("没有这个任务：\(id ?? "")", "No such task: \(id ?? "")"))
    }
    return reply
  }
  private func space(_ model: Coordinator) -> ControlReply {
    var reply = ControlReply()
    let volume: (Int) -> VolumeSpace? = { side in
      guard let root = model.root(side) else { return nil }
      let stored = model.volumes[side] ?? root.volume
      let v = Self.freshVolume(root.path) ?? (stored.available, stored.total)
      return VolumeSpace(path: root.path, freeBytes: v.free, totalBytes: v.total)
    }
    var suggestions = [ModelInfo]()
    if let mac = model.root(0), model.root(1) != nil {
      let shelf = ModelLocator.Shelf(side: 0, root: mac, packages: model.localPackages, current: true)
      suggestions = shelf.packages
        .filter { $0.movable && model.pendingJob(for: $0) == nil && model.users(of: $0).isEmpty && model.loadedBy($0).isEmpty }
        .sorted { $0.size > $1.size }
        .prefix(10)
        .map { info(model, $0, shelf) }
    }
    reply.space = SpaceInfo(mac: volume(0), nas: volume(1), suggestions: suggestions)
    return reply
  }

  // MARK: Moving

  private func cancel(_ model: Coordinator, _ id: String?) -> ControlReply {
    guard let job = findJob(model, id) else { return .failure(ControlCode.notFound, L("没有这个任务：\(id ?? "")", "No such task: \(id ?? "")")) }
    guard job.requestedBy != nil else {
      return .failure(
        ControlCode.forbidden, L("这个任务是用户在应用里发起的，AI 工具不能取消。", "The user started this task in the app; AI tools cannot cancel it."),
        hint: L("请用户在应用里操作。", "Ask the user to do it in the app."))
    }
    guard !job.state.terminal else { return .failure(ControlCode.badRequest, L("任务已经结束：\(job.state.label)", "The task has already ended: \(job.state.label)")) }
    guard !job.published, !job.publishIntent else {
      return .failure(
        ControlCode.needsUser, L("模型已经放到目的地，取消要由用户在应用里决定。", "The model is already at its destination; cancelling is up to the user in the app."))
    }
    guard !Coordinator.publicationUncertain(job) else {
      return .failure(
        ControlCode.needsUser, L("这个任务的结果要先核对，不能取消。", "The result of this task has to be checked first; it cannot be cancelled."),
        hint: L("请用户在 ModelShelf 里处理。", "Ask the user to handle it in ModelShelf."))
    }
    let (_, problem) = quietly(model) { model.cancel(job) }
    if let problem { return .failure(ControlCode.needsUser, problem, hint: L("请用户在 ModelShelf 里处理。", "Ask the user to handle it in ModelShelf.")) }
    var reply = ControlReply()
    reply.job = info(model, model.jobs.first { $0.id == job.id } ?? job)
    return reply
  }
  private func ensure(_ model: Coordinator, _ request: ControlRequest, client: String) -> ControlReply {
    let inputs = (request.paths ?? []) + (request.query.map { [$0] } ?? [])
    guard !inputs.isEmpty else { return .failure(ControlCode.badRequest, L("缺少要取回的路径或名字。", "Give the paths or names to bring back.")) }
    var reply = ControlReply()
    var planned: UInt64 = 0
    var results = [EnsureResult]()
    for input in inputs.prefix(50) {
      var result = ensureOne(model, input, client: client, cwd: request.cwd, planned: &planned)
      result.input = input
      results.append(result)
    }
    reply.results = results
    // What AI tools ask for is part of how a model is used.
    for target in Set(results.compactMap { $0.model?.relativePath }) { model.usageLog.noteRequest(target) }
    if let failed = results.first(where: { $0.status == "failed" }) {
      reply.ok = false
      reply.code = failed.code
      reply.error = results.count == 1 ? failed.error : L("有的模型没能开始取回，见 results。", "Some models could not be brought back; see results.")
      reply.hint = results.count == 1 ? failed.hint : nil
    }
    return reply
  }
  private func fromMac(_ job: TransferJob, _ model: Coordinator) -> Bool {
    (job.sourceSide ?? (job.source.id == model.root(0)?.id ? 0 : 1)) == 0
  }
  /// Runs a coordinator call that may report a problem through the app's
  /// alert, and returns the problem instead: a request from a tool must not
  /// leave a dialog behind, nor wait for one.
  private func quietly<T>(_ model: Coordinator, _ body: () throws -> T) rethrows -> (T, String?) {
    let saved = model.errorHandler
    var problem: String?
    model.errorHandler = { problem = $0 }
    defer { model.errorHandler = saved }
    return (try body(), problem)
  }
  /// Fetching `bytes` more would leave the Mac under the floor.
  private func spaceRefusal(_ model: Coordinator, _ macRoot: LibraryRoot, _ package: ModelPackage, bytes: UInt64, planned: UInt64, input: String, here: ModelInfo, job: JobInfo? = nil) -> EnsureResult? {
    guard let volume = Self.freshVolume(macRoot.path) else { return nil }
    let incoming = model.jobs.filter { active($0, model) && !fromMac($0, model) }
      .reduce(UInt64(0)) { $0 + ($1.package.size > $1.completedBytes ? $1.package.size - $1.completedBytes : 0) }
    let floor = spaceFloor(volume.total)
    guard volume.free < bytes + planned + incoming + floor else { return nil }
    return EnsureResult(
      input: input, status: "failed", model: here, job: job, code: ControlCode.noSpace,
      error: L(
        "Mac 空间不够：取回“\(package.name)”还需要 \(bytesText(Int64(bytes)))，搬完后剩余空间会低于 \(bytesText(Int64(floor)))（现在可用 \(bytesText(Int64(volume.free)))）。",
        "Not enough space on the Mac: “\(package.name)” needs \(bytesText(Int64(bytes))) more, which would leave less than \(bytesText(Int64(floor))) free (\(bytesText(Int64(volume.free))) free now)."),
      hint: L("请用户决定先把哪些模型搬到 NAS，或在应用里手动取回。", "Ask the user which models to move to the NAS first, or to bring it back in the app."))
  }
  private func ensureOne(_ model: Coordinator, _ input: String, client: String, cwd: String?, planned: inout UInt64) -> EnsureResult {
    let files = FileManager.default
    let finder = locator(model, others: true)
    let query = finder.classify(input, cwd: cwd)
    if case .unmanaged(let path) = query {
      // A path outside the libraries: fine if it is there, otherwise not ours.
      if files.fileExists(atPath: path) { return EnsureResult(input: input, status: "local") }
      return EnsureResult(
        input: input, status: "failed", code: ControlCode.notManaged,
        error: L("\(path) 不在 ModelShelf 管理的文件夹里。", "\(path) is not in a folder ModelShelf manages."), hint: notManagedHint(model))
    }
    guard let macRoot = model.root(0) else {
      return EnsureResult(input: input, status: "failed", code: ControlCode.offline, error: L("ModelShelf 还没有选择 Mac 上的文件夹。", "ModelShelf has no Mac folder yet."))
    }
    let ready = model.scanned(0) && model.scanned(1)
    // The place in the library the caller named, when a path was given.
    var asked: String?
    if case .path(_, let relative) = query { asked = relative }
    let macShelf = ModelLocator.Shelf(side: 0, root: macRoot, packages: [], current: true)
    let onMac: (ModelPackage) -> Bool = { package in
      (package.spec.paths + [package.target]).contains { files.fileExists(atPath: join(macRoot.path, $0)) }
    }
    /// Where the model is, or will be, on the Mac, relative to the library.
    let macPlace: (ModelPackage, Int, String?) -> String = { package, side, target in
      side == 0 ? (package.spec.paths.count == 1 ? package.spec.paths[0] : package.target) : (target ?? package.target)
    }
    /// The asked-for path is (or will be) where the model is on the Mac.
    let samePlace: (ModelPackage, Int, String?) -> Bool = { package, side, target in
      guard let asked else { return true }
      return side == 0 ? package.spec.paths.contains { PathKey.covers($0, asked) } : PathKey.covers(target ?? package.target, asked)
    }
    let moved: (ModelPackage, Int, String?) -> String = { package, side, target in
      let place = join(macRoot.path, macPlace(package, side, target))
      return L(
        "注意：“\(package.name)”在 Mac 上的位置是 \(place)，不是 \(join(macRoot.path, asked ?? ""))（ModelShelf 把散放的文件放进了以模型命名的文件夹）。代码里请改用这个路径。",
        "Note: on the Mac “\(package.name)” is at \(place), not \(join(macRoot.path, asked ?? "")) (ModelShelf keeps loose files in a folder named after the model). Use that path in the code.")
    }
    /// On the Mac: fine when what was asked for is there too.
    let local: (ModelPackage, Int) -> EnsureResult = { package, side in
      let here = self.info(model, package, macShelf)
      guard let asked else { return EnsureResult(input: input, status: "local", model: here) }
      let wanted = join(macRoot.path, asked)
      if files.fileExists(atPath: wanted) { return EnsureResult(input: input, status: "local", model: here) }
      let same = samePlace(package, side, nil)
      var result = EnsureResult(
        input: input, status: "failed", model: here, code: ControlCode.pathMissing,
        error: same
          ? L("\(wanted) 不存在：“\(package.name)”在 Mac 上（\(here.path)），但里面没有这个文件。", "\(wanted) does not exist: “\(package.name)” is on the Mac (\(here.path)) but has no such file.")
          : L("\(wanted) 不存在。", "\(wanted) does not exist."),
        hint: same ? L("检查路径；如果模型不完整，请用户在 ModelShelf 里查看。", "Check the path; if the model is incomplete, ask the user to look in ModelShelf.") : moved(package, side, nil))
      if !same { result.actualPath = join(macRoot.path, macPlace(package, side, nil)) }
      return result
    }
    let matches = finder.find(input, cwd: cwd)

    // A task decides first: a model on its way to the NAS is not "on the Mac"
    // while its files are still there, and one coming back is not there yet.
    var checked = Set<String>()
    for match in matches where match.shelf.current && checked.insert(match.shelf.root.id + "/" + match.package.id).inserted {
      guard let job = model.pendingJob(for: match.package) else { continue }
      let here = info(model, match.package, match.shelf)
      if fromMac(job, model) {
        let running = active(job, model)
        return EnsureResult(
          input: input, status: "failed", model: here, job: info(model, job), code: running ? ControlCode.busy : ControlCode.needsUser,
          error: running
            ? L("“\(match.package.name)”正在被搬到 NAS。", "“\(match.package.name)” is being moved to the NAS.")
            : L("“\(match.package.name)”有一个搬到 NAS 的任务没有结束（\(job.state.label)）。", "“\(match.package.name)” has an unfinished move to the NAS (\(job.state.label))."),
          hint: running
            ? L("要留在 Mac 上，请用户在应用里取消这个任务。", "To keep it on the Mac, ask the user to cancel that task in the app.")
            : L("请用户在 ModelShelf 里处理这个任务。", "Ask the user to handle that task in ModelShelf."))
      }
      // Placed on the Mac already; only the originals on the NAS are left.
      if job.published { continue }
      var result = EnsureResult(input: input, status: "moving", model: here, job: info(model, job))
      if job.state == .paused, !active(job, model) {
        guard model.online[0], model.online[1] else {
          return EnsureResult(
            input: input, status: "failed", model: here, job: info(model, job), code: ready ? ControlCode.offline : ControlCode.notReady,
            error: L("取回“\(match.package.name)”的任务已暂停，现在没法继续：两侧没有都连上。", "The task bringing back “\(match.package.name)” is paused and cannot go on now: both sides are not connected."),
            hint: Self.hint(for: ready ? ControlCode.offline : ControlCode.notReady))
        }
        let left = job.package.size > job.completedBytes ? job.package.size - job.completedBytes : 0
        if let refusal = spaceRefusal(model, macRoot, job.package, bytes: left, planned: planned, input: input, here: here, job: info(model, job)) {
          return refusal
        }
        let (_, problem) = quietly(model) { model.resume(job) }
        planned += left
        if let problem { result.hint = problem }
        result.job = info(model, model.jobs.first { $0.id == job.id } ?? job)
      }
      if !samePlace(match.package, 1, job.targetName) {
        result.hint = moved(match.package, 1, job.targetName)
        result.actualPath = join(macRoot.path, job.targetName)
      }
      return result
    }

    // The lists can be a scan behind: what is on the Mac is checked on disk.
    if let mac = matches.first(where: { $0.shelf.side == 0 && onMac($0.package) }) {
      return local(mac.package, 0)
    }
    if case .path(let absolute?, _) = query, PathKey.relative(absolute, under: macRoot.path) != nil, files.fileExists(atPath: absolute) {
      // On the Mac, though not a model of its own (a note next to the models).
      return EnsureResult(input: input, status: "local")
    }
    var current = [ModelLocator.Match]()
    for match in matches where match.shelf.side == 1 && match.shelf.current && !current.contains(where: { $0.package.id == match.package.id }) {
      current.append(match)
    }
    // Arrived on the Mac already, the NAS list not read again yet.
    if let arrived = current.first(where: { onMac($0.package) }) {
      return local(arrived.package, 1)
    }
    if current.count > 1 {
      return EnsureResult(
        input: input, status: "failed", code: ControlCode.ambiguous,
        error: L("NAS 上有 \(current.count) 个模型符合“\(input)”：", "\(current.count) models on the NAS match “\(input)”: ")
          + current.map { $0.package.target }.joined(separator: L("、", ", ")),
        hint: L("用完整路径再试一次。", "Try again with the full path."))
    }
    guard let found = current.first else {
      if let elsewhere = matches.first(where: { $0.shelf.side == 1 }) {
        return EnsureResult(
          input: input, status: "failed", model: info(model, elsewhere.package, elsewhere.shelf), code: ControlCode.otherLocation,
          error: L("“\(elsewhere.package.name)”在 NAS 的另一个位置“\(elsewhere.shelf.root.displayName)”。", "“\(elsewhere.package.name)” is in another NAS location, “\(elsewhere.shelf.root.displayName)”."),
          hint: L("请用户在 ModelShelf 里切换到这个位置后再试。", "Ask the user to switch to that location in ModelShelf, then try again."))
      }
      return EnsureResult(
        input: input, status: "failed", code: ready ? ControlCode.notFound : ControlCode.notReady,
        error: ready ? L("Mac 和 NAS 上都没有找到“\(input)”。", "“\(input)” is neither on the Mac nor on the NAS.")
          : L("ModelShelf 还没读完两侧的文件夹，暂时找不到“\(input)”。", "ModelShelf has not finished reading both folders and cannot find “\(input)” yet."),
        hint: ready ? nil : L("稍等几秒再试。", "Try again in a few seconds."))
    }
    let here = info(model, found.package, found.shelf)
    // Leave room on the Mac: the floor plus everything already on its way.
    if let refusal = spaceRefusal(model, macRoot, found.package, bytes: found.package.size, planned: planned, input: input, here: here) {
      return refusal
    }
    do {
      let job = try model.requestMove(found.package, from: 1, requestedBy: client)
      planned += found.package.size
      var result = EnsureResult(input: input, status: "started", model: here, job: info(model, job))
      if !samePlace(found.package, 1, job.targetName) {
        result.hint = moved(found.package, 1, job.targetName)
        result.actualPath = join(macRoot.path, job.targetName)
      }
      return result
    } catch let refusal as Coordinator.MoveRefusal {
      let code = refusal.code == ControlCode.offline && !ready ? ControlCode.notReady : refusal.code
      return EnsureResult(input: input, status: "failed", model: here, code: code, error: refusal.message, hint: Self.hint(for: code))
    } catch {
      return EnsureResult(input: input, status: "failed", model: here, code: ControlCode.internalError, error: error.localizedDescription)
    }
  }
  private func move(_ model: Coordinator, _ request: ControlRequest, client: String) -> ControlReply {
    guard let query = request.query, !query.isEmpty, let to = request.to, to == "mac" || to == "nas" else {
      return .failure(ControlCode.badRequest, L("需要模型名或路径，以及目的地 mac 或 nas。", "Give a model name or path, and the destination mac or nas."))
    }
    if to == "mac" {
      // Bringing back is what ensure does, with the same checks.
      var reply = ensure(model, ControlRequest(op: "ensure", client: client, paths: [query], cwd: request.cwd), client: client)
      if let result = reply.results?.first {
        if result.status == "local" && result.model != nil && reply.ok {
          return .failure(ControlCode.alreadyThere, L("“\(query)”已经在 Mac 上。", "“\(query)” is already on the Mac."), models: result.model.map { [$0] })
        }
        reply.job = result.job
        reply.models = result.model.map { [$0] }
      }
      return reply
    }
    let finder = locator(model, others: true)
    if case .unmanaged(let path) = finder.classify(query, cwd: request.cwd) {
      return .failure(ControlCode.notManaged, L("\(path) 不在 ModelShelf 管理的文件夹里。", "\(path) is not in a folder ModelShelf manages."), hint: notManagedHint(model))
    }
    guard let macRoot = model.root(0), let nasRoot = model.root(1) else {
      return .failure(ControlCode.offline, L("请先在 ModelShelf 里选择两侧的文件夹。", "Choose both folders in ModelShelf first."))
    }
    let files = FileManager.default
    let matches = finder.find(query, cwd: request.cwd)
    var candidates = [ModelLocator.Match]()
    for match in matches where match.shelf.side == 0
      && (match.package.spec.paths + [match.package.target]).contains(where: { files.fileExists(atPath: join(macRoot.path, $0)) })
      && !candidates.contains(where: { $0.package.id == match.package.id })
    {
      candidates.append(match)
    }
    guard candidates.count == 1, let found = candidates.first else {
      if candidates.count > 1 {
        return .failure(
          ControlCode.ambiguous, L("Mac 上有 \(candidates.count) 个模型符合“\(query)”。", "\(candidates.count) models on the Mac match “\(query)”."),
          hint: L("用完整路径再试一次。", "Try again with the full path."), models: candidates.map { info(model, $0.package, $0.shelf) })
      }
      if matches.contains(where: { $0.shelf.side == 1 && $0.shelf.current }) {
        return .failure(ControlCode.alreadyThere, L("“\(query)”已经在 NAS 上。", "“\(query)” is already on the NAS."))
      }
      let ready = model.scanned(0) && model.scanned(1)
      return .failure(
        ready ? ControlCode.notFound : ControlCode.notReady,
        L("Mac 上没有找到“\(query)”。", "“\(query)” is not on the Mac."),
        hint: ready ? nil : L("ModelShelf 还没读完两侧的文件夹，稍等几秒再试。", "ModelShelf has not finished reading both folders; try again in a few seconds."))
    }
    if let refusal = model.moveRefusal(found.package, from: 0) {
      let code = refusal.code == ControlCode.offline && !(model.scanned(0) && model.scanned(1)) ? ControlCode.notReady : refusal.code
      return .failure(code, refusal.message, hint: Self.hint(for: code), job: model.pendingJob(for: found.package).map { info(model, $0) })
    }
    // The kept NAS copy of this very model is not a conflict: the move only
    // removes the Mac files.
    if model.twin(of: found.package, side: 0) == nil, let conflict = conflict(found.package, at: nasRoot) { return conflict }
    expireApprovals()
    if let existing = approvals.values.first(where: { $0.packageID == found.package.id && $0.info.state == "pending" }) {
      var reply = ControlReply()
      reply.request = existing.info
      return reply
    }
    guard approvals.values.filter({ $0.info.state == "pending" }).count < 3 else {
      return .failure(ControlCode.busy, L("应用里已有好几个等待确认的请求。", "Several requests are already waiting for the user in the app."), hint: L("等用户处理完再试。", "Wait until the user has answered them."))
    }
    approvals = approvals.filter { $0.value.info.state == "pending" || $0.value.created > Date().addingTimeInterval(-3600) }
    let id = String(UUID().uuidString.prefix(8)).lowercased()
    let record = Approval(
      info: ApprovalInfo(id: id, state: "pending", model: found.package.name, client: client), packageID: found.package.id,
      locationID: nasRoot.id)
    approvals[id] = record
    let approval = MoveApproval(
      id: id, client: client, model: found.package.name, size: found.package.size,
      location: nasRoot.displayName, maybeLoadedBy: model.loadedBy(found.package).map(\.name),
      alreadyOnNAS: model.twin(of: found.package, side: 0) != nil)
    present(approval) { [weak self] allowed in
      DispatchQueue.main.async { self?.resolve(id, allowed) }
    }
    var reply = ControlReply()
    reply.request = record.info
    reply.hint = L(
      "已在 ModelShelf 里请用户确认（2 分钟内有效）。用 request 操作查询结果。",
      "ModelShelf is asking the user (for 2 minutes). Check the answer with the request operation.")
    return reply
  }
  private func resolve(_ id: String, _ allowed: Bool?) {
    guard var record = approvals[id], record.info.state == "pending", let model else { return }
    defer {
      approvals[id] = record
      controlLog.info("move request \(id, privacy: .public): \(record.info.state, privacy: .public)")
    }
    guard let allowed else { record.info.state = "expired"; return }
    guard allowed else { record.info.state = "denied"; return }
    record.info.state = "failed"
    guard let package = model.localPackages.first(where: { $0.id == record.packageID }), let nas = model.root(1) else {
      record.info.error = L("模型已经不在 Mac 的列表里了。", "The model is no longer listed on the Mac.")
      return
    }
    guard nas.id == record.locationID else {
      record.info.error = L("NAS 位置在确认期间换了，没有搬。", "The NAS location changed while the user was asked; nothing was moved.")
      return
    }
    if let refusal = model.moveRefusal(package, from: 0) { record.info.error = refusal.message; return }
    if let conflict = conflict(package, at: nas) { record.info.error = conflict.error; return }
    do {
      let job = try model.requestMove(package, from: 0, requestedBy: record.info.client)
      record.info.state = "allowed"
      record.info.job = info(model, job)
    } catch let refusal as Coordinator.MoveRefusal {
      record.info.error = refusal.message
    } catch { record.info.error = error.localizedDescription }
  }
  private func approvalReply(_ model: Coordinator, _ id: String?) -> ControlReply {
    expireApprovals()
    guard let id, var record = approvals[id.lowercased()] else {
      return .failure(ControlCode.notFound, L("没有这个请求：\(id ?? "")", "No such request: \(id ?? "")"))
    }
    if let jobID = record.info.job?.id {
      if let job = model.jobs.first(where: { $0.id == jobID }) { record.info.job = info(model, job) }
      else if let kept = remembered[jobID] { record.info.job = kept }
    }
    var reply = ControlReply()
    reply.request = record.info
    return reply
  }
  /// The destination already has something at the model's place.
  private func conflict(_ package: ModelPackage, at root: LibraryRoot) -> ControlReply? {
    guard !root.path.hasPrefix("smb://") else { return nil }
    let target = join(root.path, package.target)
    let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: target)) != nil
    guard FileManager.default.fileExists(atPath: target) || isLink else { return nil }
    return .failure(
      ControlCode.conflict, L("目的地已经有同名的“\(package.target)”，不会覆盖。", "The destination already has “\(package.target)”; it is not overwritten."),
      hint: L("请用户在应用里处理（改名或删掉其中一个）。", "Ask the user to sort it out in the app (rename or remove one)."))
  }

  // MARK: Helpers

  /// What to do about a move the coordinator refused.
  static func hint(for code: String) -> String? {
    switch code {
    case ControlCode.offline:
      return L("NAS 或 Mac 文件夹没有连接：请用户在访达里连接 NAS（或在 ModelShelf 里重新连接）后再试。", "The NAS or the Mac folder is not connected: ask the user to connect the NAS in Finder (or in ModelShelf), then try again.")
    case ControlCode.inUse:
      return L("先关掉正在使用它的程序再试。", "Quit the program using it, then try again.")
    case ControlCode.busy:
      return L("等当前任务结束再试（modelshelf jobs 查看）。", "Wait for the current task to end (see modelshelf jobs).")
    case ControlCode.notReady:
      return L("ModelShelf 刚启动，还在读取文件夹；稍等几秒再试。", "ModelShelf has just started and is still reading the folders; try again in a few seconds.")
    case ControlCode.notMovable:
      return L("模型的文件不完整或有问题，请用户在 ModelShelf 里查看。", "The model's files are incomplete or have problems; ask the user to look in ModelShelf.")
    default: return nil
    }
  }

  /// Runs now, or once both sides have been read (at most `readyTimeout`).
  private func whenReady(_ body: @escaping () -> Void, waited: Double = 0) {
    guard let model, !(model.scanned(0) && model.scanned(1)), waited < readyTimeout else { return body() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.whenReady(body, waited: waited + 0.25) }
  }
  private func notManagedHint(_ model: Coordinator) -> String {
    let none = L("（未选择）", "(none)")
    return L("ModelShelf 管理的文件夹：Mac \(model.root(0)?.path ?? none)，NAS \(model.root(1)?.path ?? none)。",
      "Folders ModelShelf manages: Mac \(model.root(0)?.path ?? none), NAS \(model.root(1)?.path ?? none).")
  }
  static func freshVolume(_ path: String) -> (free: UInt64, total: UInt64)? {
    guard let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]),
      let free = values.volumeAvailableCapacity, let total = values.volumeTotalCapacity
    else { return nil }
    return (UInt64(max(0, free)), UInt64(max(0, total)))
  }
  func locator(_ model: Coordinator, others: Bool) -> ModelLocator {
    var shelves = [ModelLocator.Shelf]()
    if let mac = model.root(0) { shelves.append(.init(side: 0, root: mac, packages: model.localPackages, current: true)) }
    if let nas = model.root(1) { shelves.append(.init(side: 1, root: nas, packages: model.remotePackages, current: true)) }
    if others {
      for location in model.remoteLocations where location.id != model.root(1)?.id {
        let cached = (try? model.store.read([ModelPackage].self, name: "cache-\(location.id).json")) ?? []
        shelves.append(.init(side: 1, root: location, packages: cached, current: false))
      }
    }
    return ModelLocator(shelves: shelves, origins: model.origins)
  }
  /// Queued, running or being cancelled: more will happen without the user.
  private func active(_ job: TransferJob, _ model: Coordinator) -> Bool {
    model.activeID == job.id || model.finishingJobs.contains(job.id) || job.state == .queued
  }
  func info(_ model: Coordinator, _ package: ModelPackage, _ shelf: ModelLocator.Shelf) -> ModelInfo {
    let job = model.pendingJob(for: package)
    let relative = package.spec.paths.count == 1 ? package.spec.paths[0] : package.target
    return ModelInfo(
      id: package.id, name: package.name, side: shelf.side == 0 ? "mac" : "nas",
      location: shelf.side == 1 ? shelf.root.displayName : nil,
      path: join(shelf.root.path, relative), relativePath: relative,
      sizeBytes: package.size, kind: package.kind, files: package.members.count, movable: package.movable,
      issues: package.issues, inUseBy: shelf.current ? model.users(of: package) : [],
      maybeLoadedBy: shelf.side == 0 ? model.loadedBy(package).map(\.name) : [],
      jobID: job?.id, jobState: job?.state.rawValue)
  }
  func info(_ model: Coordinator, _ job: TransferJob) -> JobInfo {
    let fromMac = (job.sourceSide ?? (job.source.id == model.root(0)?.id ? 0 : 1)) == 0
    let running = active(job, model)
    return JobInfo(
      id: job.id, model: job.package.name, from: fromMac ? "mac" : "nas", to: fromMac ? "nas" : "mac",
      state: job.state.rawValue, stateLabel: job.displayStateLabel(active: model.activeID == job.id),
      finished: !running, succeeded: job.state == .completed, needsUser: !running && !job.state.terminal,
      placed: job.state == .completed || job.published,
      bytesDone: job.state == .completed ? job.package.size : job.completedBytes, bytesTotal: job.package.size,
      bytesPerSecond: job.state == .copying || job.state == .verifying ? job.rate : 0, error: job.error, requestedBy: job.requestedBy,
      targetPath: job.finalPath, created: job.created, updated: job.updated,
      verifiedBytes: job.state == .verifying ? job.verifiedBytes : nil)
  }

  // MARK: Hook index

  private func scheduleIndex() {
    guard !indexScheduled else { return }
    indexScheduled = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
      guard let self else { return }
      self.indexScheduled = false
      self.writeIndex()
    }
  }
  private static func indexModels(_ packages: [ModelPackage]) -> [AIIndex.Model] {
    packages.filter { !$0.leftover }.map { AIIndex.Model(name: $0.name, target: $0.target, paths: $0.spec.paths, size: $0.size) }
  }
  /// Writes `<state>/ai-index.json`. The current shelves come from memory;
  /// other NAS locations from their caches, read off the main queue.
  /// `stopping`: the app is quitting, so nothing is moving any more, and the
  /// file is written before this returns.
  public func writeIndex(stopping: Bool = false) {
    guard let model else { return }
    let mac = model.root(0).map {
      AIIndex.Shelf(id: $0.id, name: $0.displayName, path: $0.path, current: true, models: Self.indexModels(model.localPackages))
    }
    let current = model.root(1).map {
      AIIndex.Shelf(id: $0.id, name: $0.displayName, path: $0.path, current: true, models: Self.indexModels(model.remotePackages))
    }
    let others = model.remoteLocations.filter { $0.id != model.root(1)?.id }
    let moving = stopping ? [] : model.jobs.filter { active($0, model) }.map {
      AIIndex.Moving(
        job: $0.id, model: $0.package.name, paths: $0.package.spec.paths, target: $0.targetName,
        to: ($0.sourceSide ?? 0) == 0 ? "nas" : "mac")
    }
    let base = AIIndex(
      app: appPath, cli: cliPath, access: access.rawValue, mac: mac, nas: current.map { [$0] } ?? [],
      origins: model.origins, moving: moving)
    let store = model.store
    let path = ControlPaths.index(state: state)
    let write = {
      var index = base
      for location in others {
        let cached = (try? store.read([ModelPackage].self, name: "cache-\(location.id).json")) ?? []
        index.nas.append(AIIndex.Shelf(id: location.id, name: location.displayName, path: location.path, current: false, models: Self.indexModels(cached)))
      }
      guard let data = try? ControlJSON.encoder().encode(index) else { return }
      try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
      chmod(path, 0o600)
    }
    if stopping { indexQueue.sync(execute: write) } else { indexQueue.async(execute: write) }
  }
}
