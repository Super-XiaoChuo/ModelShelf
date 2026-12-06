import Darwin
import Foundation
import ModelShelfControl

/// What a command produced: an exit code, text for people, JSON for programs.
struct Outcome {
  var exit: Int32
  var text: [String]
  var json: Data?
  init(_ exit: Int32, _ text: [String], json: Data? = nil) {
    self.exit = exit
    self.text = text
    self.json = json
  }
  static func encode<V: Encodable>(_ value: V) -> Data? { try? ControlJSON.encoder(pretty: true).encode(value) }
}

enum Format {
  static func size(_ bytes: UInt64) -> String {
    bytes == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
  }
  static func short(_ id: String) -> String { String(id.prefix(8)).lowercased() }
  static func side(_ side: String) -> String { side == "mac" ? "Mac" : "NAS" }
  static func access(_ raw: String) -> String {
    switch raw {
    case "off": return T("关闭", "off")
    case "read": return T("只能查看", "look only")
    case "all": return T("两边都可以（搬到 NAS 要确认）", "both ways (moves to the NAS are confirmed)")
    default: return T("可以搬回 Mac", "bring back to the Mac")
    }
  }
  static func quoted(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
  static func progress(_ job: JobInfo) -> String {
    // While verifying, how much of the copy has been read back and checked.
    let done = job.verifiedBytes ?? job.bytesDone
    let percent = job.bytesTotal > 0 ? Int(Double(done) / Double(job.bytesTotal) * 100) : 0
    var text = "\(job.model) · \(side(job.from)) → \(side(job.to)) · \(job.stateLabel) · \(percent)%"
    if job.bytesPerSecond > 0 { text += " · \(size(UInt64(job.bytesPerSecond)))/s" }
    return text
  }
  static func model(_ m: ModelInfo) -> String {
    var line = "\(side(m.side))\(m.location.map { "（\($0)）" } ?? "")  \(size(m.sizeBytes))  \(m.path)"
    if m.name != (m.relativePath as NSString).lastPathComponent { line += "  [\(m.name)]" }
    if !m.inUseBy.isEmpty { line += T("  · 正在被 \(m.inUseBy.joined(separator: "、")) 使用", "  · in use by \(m.inUseBy.joined(separator: ", "))") }
    if let state = m.jobState { line += T("  · 任务：\(state)", "  · task: \(state)") }
    if !m.issues.isEmpty { line += T("  · 不能搬：", "  · cannot move: ") + m.issues.joined(separator: "; ") }
    return line
  }
  static func day(_ date: Date) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f.string(from: date)
  }
  static func advice(_ info: AdviceInfo) -> [String] {
    let h = info.hardware
    // Memory as Apple states it ("256 GB" is 256 GiB).
    var hardware = "\(h.chip) · " + T("内存 \(h.memoryBytes >> 30) GB", "\(h.memoryBytes >> 30) GB memory")
    if let cores = h.gpuCores { hardware += T(" · GPU \(cores) 核", " · \(cores)-core GPU") }
    if let set = h.gpuWorkingSetBytes { hardware += T("，可用约 \(size(set))", ", about \(size(set)) usable") }
    hardware += " · macOS \(h.macOS)"
    var lines = [T("这台 Mac：", "This Mac: ") + hardware]
    var space = [String]()
    if let free = info.macFreeBytes { space.append(T("Mac 剩余 \(size(free))", "Mac \(size(free)) free")) }
    if let free = info.nasFreeBytes { space.append(T("NAS 剩余 \(size(free))", "NAS \(size(free)) free")) }
    if !space.isEmpty { lines.append(space.joined(separator: " · ")) }
    let schedule = ["daily": T("每天", "daily"), "weekly": T("每周", "weekly")][info.updateChecks] ?? T("未打开", "off")
    lines.append(
      (info.usageSince.map { T("使用记录从 \(day($0)) 开始", "Usage recorded since \(day($0))") } ?? "") + " · "
        + T("上次检查：", "Last check: ") + (info.lastCheck.map(day) ?? T("还没有", "never")) + T("（定期检查：\(schedule)）", " (scheduled: \(schedule))")
        + (info.checking ? T(" · 正在检查", " · checking") : ""))
    // Sources found online and every finding come from a check: before the
    // first one nothing can be said about them.
    if info.lastCheck == nil, !info.checking, !info.models.contains(where: { $0.checked != nil }) {
      lines.append("")
      lines.append(T("还没有检查过升级。", "Nothing checked yet."))
      lines.append(
        info.updateChecks == "off"
          ? T("  在 ModelShelf 的“更新”窗口里点“检查升级”。定期检查没打开，命令行和 AI 工具不会自己去查。",
            "  Click Check for Upgrades in ModelShelf's Updates window. Scheduled checks are off, so the command line and AI tools do not check by themselves.")
          : T("  运行 modelshelf advice --refresh，或在“更新”窗口里点“检查升级”。", "  Run modelshelf advice --refresh, or click Check for Upgrades in the Updates window."))
      return lines
    }
    let levels:[UpgradeAdvice.Level: String] = [.upgrade: T("建议升级", "upgrade"), .consider: T("值得一看", "worth a look"), .skip: T("暂不需要", "not now")]
    // A model kept on both sides is listed once, the Mac copy first.
    let distinct: [ModelAdvice] = {
      var seen = Set<String>()
      return info.models.sorted { $0.side == "mac" && $1.side != "mac" }.filter { seen.insert($0.relativePath.lowercased()).inserted }
    }()
    func place(_ m: ModelAdvice) -> String { m.alsoOnOtherSide == true ? T("两边都有", "both sides") : side(m.side) }
    // A newer generation of the model it was made from.
    let generations = distinct.filter { $0.findings.contains { $0.kind == .newGeneration } }
    if !generations.isEmpty {
      lines.append("")
      lines.append(T("有新一代：", "Newer generation:"))
      for m in generations {
        let found = m.findings.first { $0.kind == .newGeneration }!
        let from = found.generation.map { $0.from.repo + " → " } ?? ""
        let level = m.generationAdvice.flatMap { levels[$0.level] }.map { T("（\($0)）", " (\($0))") } ?? ""
        lines.append("  \(m.name)（\(place(m))）：\(from)\(found.repo)\(level)")
        for reason in m.generationAdvice?.reasons ?? [] { lines.append("    · " + reason) }
        for copy in found.generation?.conversions ?? [] {
          let bytes = copy.bytes.map { " · " + size($0) } ?? ""
          lines.append("    - \(copy.repo)\(copy.quant.map { " · " + $0 } ?? "")\(bytes)")
        }
        if let command = m.generationAdvice?.command { lines.append(T("    下载：", "    Download: ") + command) }
      }
    }
    // Updates of the repository it was downloaded from.
    let repoNews: (ModelAdvice) -> Bool = { $0.findings.contains { $0.isNews && $0.kind != .newGeneration } }
    for level in [UpgradeAdvice.Level.upgrade, .consider, .skip] {
      let models = distinct.filter { repoNews($0) && $0.advice?.level == level }
      guard !models.isEmpty else { continue }
      lines.append("")
      lines.append(T("仓库有更新 · \(levels[level]!)：", "Repository updated · \(levels[level]!):"))
      for m in models {
        lines.append("  \(m.name)（\(place(m))）")
        for reason in m.advice?.reasons ?? [] { lines.append("    · " + reason) }
        if let command = m.advice?.command { lines.append(T("    下载：", "    Download: ") + command) }
      }
    }
    let current = distinct.filter { !repoNews($0) && $0.findings.contains { ($0.kind == .current || $0.kind == .docsOnly) && !$0.unsure } }
    let unsure = distinct.filter { !repoNews($0) && $0.findings.contains(where: \.unsure) }
    let latest = distinct.filter { m in m.findings.contains { $0.kind == .latestGeneration } }
    // A model on both sides is one model. During the first check, only the
    // models already looked at can be said to have no known source.
    var seen = Set<String>()
    let unknown = info.models.filter { m in
      (info.lastCheck != nil || m.checked != nil)
        && m.source == nil && !m.findings.contains { $0.kind == .newGeneration || $0.kind == .latestGeneration }
        && seen.insert(m.relativePath.lowercased()).inserted
    }
    lines.append("")
    if !current.isEmpty { lines.append(T("和来源仓库的最新提交一致：", "Same as the latest commit of their repository: ") + current.map(\.name).joined(separator: T("、", ", "))) }
    if !unsure.isEmpty {
      lines.append(T("看不出是否最新（没有下载记录，只比了大小）：", "Cannot tell (no download record, only sizes compared): ") + unsure.map(\.name).joined(separator: T("、", ", ")))
    }
    if !latest.isEmpty { lines.append(T("上游还是最新一代：", "Upstream still the latest generation: ") + latest.map(\.name).joined(separator: T("、", ", "))) }
    if !unknown.isEmpty {
      lines.append(T("没认出来源：", "Source unknown: ") + unknown.map(\.name).joined(separator: T("、", ", ")))
      lines.append(T("  知道来自哪个仓库时：modelshelf source <模型> <org/name>", "  When you know the repository: modelshelf source <model> <org/name>"))
    }
    return lines
  }
  static func failure(_ reply: ControlReply) -> [String] {
    var lines = ["✗ " + (reply.error ?? T("失败", "Failed")) + (reply.code.map { " [\($0)]" } ?? "")]
    if let hint = reply.hint { lines.append("  " + hint) }
    return lines
  }
}

/// The commands, shared by the command line and the MCP server.
struct Commands {
  let conn: Connection
  /// Progress lines while waiting (stderr on the command line; nil in MCP).
  var progress: ((String) -> Void)?

  private func failure(_ reply: ControlReply) -> Outcome {
    // Already where it was asked to go: done, not a failure.
    if reply.code == ControlCode.alreadyThere { return Outcome(Exit.ok, ["✓ " + (reply.error ?? "")], json: Outcome.encode(reply)) }
    return Outcome(Exit.code(for: reply.code), Format.failure(reply), json: Outcome.encode(reply))
  }

  func status() throws -> Outcome {
    let reply = try conn.send(ControlRequest(op: "status"))
    guard reply.ok, let s = reply.status else { return failure(reply) }
    var lines = ["ModelShelf \(s.version) · " + T("AI 工具权限：", "AI tool access: ") + Format.access(s.access)]
    for (label, side) in [("Mac", s.mac), ("NAS", s.nas)] {
      guard let side else {
        lines.append("\(label)：" + T("未选择文件夹", "no folder chosen"))
        continue
      }
      var line = "\(label)：\(side.path) · \(side.status)"
      if let free = side.freeBytes, let total = side.totalBytes { line += T(" · 可用 \(Format.size(free)) / \(Format.size(total))", " · \(Format.size(free)) free of \(Format.size(total))") }
      lines.append(line)
    }
    let others = s.locations.filter { !$0.current }
    if !others.isEmpty { lines.append(T("其他 NAS 位置：", "Other NAS locations: ") + others.map { "\($0.name)（\($0.path)）" }.joined(separator: T("、", ", "))) }
    if s.activeJobs > 0 { lines.append(T("进行中的任务：\(s.activeJobs)", "Tasks in progress: \(s.activeJobs)")) }
    if !s.ready { lines.append(T("（还在读取文件夹）", "(still reading the folders)")) }
    return Outcome(Exit.ok, lines, json: Outcome.encode(reply))
  }

  func list(filter: String?, side: String?) throws -> Outcome {
    let reply = try conn.send(ControlRequest(op: "list", query: filter, side: side), timeout: 60)
    guard reply.ok, let models = reply.models else { return failure(reply) }
    var lines = models.map(Format.model)
    if lines.isEmpty { lines = [T("没有模型。", "No models.")] }
    return Outcome(Exit.ok, lines, json: Outcome.encode(reply))
  }

  func locate(_ query: String) throws -> Outcome {
    let reply = try conn.send(ControlRequest(op: "where", query: query), timeout: 60)
    guard reply.ok, let models = reply.models else { return failure(reply) }
    var lines = models.map(Format.model)
    if !models.contains(where: { $0.side == "mac" }), let nas = models.first(where: { $0.side == "nas" }) {
      lines.append(T("不在 Mac 上。取回：modelshelf ensure \(Format.quoted(nas.relativePath)) --wait", "Not on the Mac. To bring it back: modelshelf ensure \(Format.quoted(nas.relativePath)) --wait"))
    }
    return Outcome(Exit.ok, lines, json: Outcome.encode(reply))
  }

  func ensure(_ inputs: [String], wait: Bool, timeout: Double) throws -> Outcome {
    let reply = try conn.send(ControlRequest(op: "ensure", paths: inputs), timeout: 60)
    guard let results = reply.results else { return failure(reply) }
    var lines = [String]()
    var exit = Exit.ok
    var jobs = [String]()
    var notes = [String]()
    for r in results {
      switch r.status {
      case "local":
        lines.append("✓ " + T("已在 Mac 上：", "On the Mac: ") + (r.model?.side == "mac" ? r.model!.path : r.input))
      case "started", "moving":
        let name = r.model?.name ?? r.input
        if let job = r.job {
          jobs.append(job.id)
          let verb = r.status == "started" ? T("开始取回", "Bringing back") : T("已在取回", "Already coming back")
          lines.append("↓ \(verb) \(name)（\(Format.size(job.bytesTotal))）" + T(" · 任务 ", " · task ") + Format.short(job.id))
          if job.needsUser {
            lines.append("  " + T("任务需要用户处理：", "The task needs the user: ") + job.stateLabel + (job.error.map { " · \($0)" } ?? ""))
            exit = Exit.worst(exit, Exit.needsUser)
          }
        } else {
          lines.append("↓ \(name)")
        }
        // It arrives, but not at the path asked for: the caller has to
        // change the path, so this does not end in success.
        if r.actualPath != nil, let hint = r.hint { notes.append(hint) }
      default:
        lines.append("✗ \(r.input)：\(r.error ?? T("失败", "failed"))" + (r.code.map { " [\($0)]" } ?? ""))
        if let hint = r.hint { lines.append("  " + hint) }
        exit = Exit.worst(exit, Exit.code(for: r.code))
      }
    }
    let elsewhere = notes.isEmpty ? Exit.ok : Exit.notFound
    if wait && !jobs.isEmpty && exit == Exit.ok {
      let waited = try waitJobs(jobs, timeout: timeout)
      return Outcome(Exit.worst(waited.exit, elsewhere), lines + waited.text + notes, json: waited.json ?? Outcome.encode(reply))
    }
    if !jobs.isEmpty && !wait && exit == Exit.ok {
      lines.append(T("等待完成：modelshelf wait ", "To wait: modelshelf wait ") + jobs.map(Format.short).joined(separator: " "))
      // Not there yet: `modelshelf ensure x && run` must not run.
      exit = Exit.stillRunning
    }
    return Outcome(Exit.worst(exit, elsewhere), lines + notes, json: Outcome.encode(reply))
  }

  func move(_ query: String, to: String, wait: Bool, timeout: Double) throws -> Outcome {
    // Bringing back is what ensure does, with the same checks.
    if to == "mac" { return try ensure([query], wait: wait, timeout: timeout) }
    let reply = try conn.send(ControlRequest(op: "move", query: query, to: to), timeout: 60)
    guard reply.ok, let request = reply.request else { return failure(reply) }
    var lines = [T(
      "已请求用户在 ModelShelf 里确认把“\(request.model)”搬到 NAS（请求 \(request.id)，2 分钟内有效）。",
      "Asked the user in ModelShelf to allow moving “\(request.model)” to the NAS (request \(request.id), valid for 2 minutes).")]
    guard wait else {
      lines.append(T("查看结果：modelshelf request \(request.id)", "To check: modelshelf request \(request.id)"))
      return Outcome(Exit.stillRunning, lines, json: Outcome.encode(reply))
    }
    progress?(lines[0])
    let answered = try waitRequest(request.id, timeout: timeout)
    return Outcome(answered.exit, lines + answered.text, json: answered.json)
  }

  func request(_ id: String, wait: Bool, timeout: Double) throws -> Outcome {
    if wait { return try waitRequest(id, timeout: timeout) }
    let reply = try conn.send(ControlRequest(op: "request", id: id))
    guard reply.ok, let request = reply.request else { return failure(reply) }
    return describe(request, reply)
  }

  private func describe(_ request: ApprovalInfo, _ reply: ControlReply) -> Outcome {
    switch request.state {
    case "pending":
      return Outcome(Exit.stillRunning, [T("还在等用户确认（请求 \(request.id)）。", "Still waiting for the user (request \(request.id)).")], json: Outcome.encode(reply))
    case "allowed":
      var lines = [T("用户已同意，开始把“\(request.model)”搬到 NAS。", "The user allowed it; moving “\(request.model)” to the NAS.")]
      if let job = request.job { lines.append(Format.progress(job) + T(" · 任务 ", " · task ") + Format.short(job.id)) }
      return Outcome(Exit.ok, lines, json: Outcome.encode(reply))
    case "denied":
      return Outcome(Exit.needsUser, [T("✗ 用户没有同意把“\(request.model)”搬到 NAS。", "✗ The user did not allow moving “\(request.model)” to the NAS.")], json: Outcome.encode(reply))
    case "expired":
      return Outcome(Exit.needsUser, [T("✗ 用户 2 分钟内没有回应，请求已作废。", "✗ The user did not answer within 2 minutes; the request lapsed.")], json: Outcome.encode(reply))
    default:
      return Outcome(Exit.failed, ["✗ " + (request.error ?? T("用户同意了，但没能开始搬运。", "Allowed, but the move could not start."))], json: Outcome.encode(reply))
    }
  }

  func waitRequest(_ id: String, timeout: Double) throws -> Outcome {
    conn.mayLaunch = false
    let deadline = timeout > 0 ? Date().addingTimeInterval(timeout) : Date.distantFuture
    while true {
      let reply = try conn.send(ControlRequest(op: "request", id: id))
      guard reply.ok, let request = reply.request else { return failure(reply) }
      if request.state != "pending" || Date() >= deadline {
        var outcome = describe(request, reply)
        if request.state == "pending" {
          outcome.text.append(T("再查一次：modelshelf request \(id) --wait", "Check again: modelshelf request \(id) --wait"))
        }
        return outcome
      }
      usleep(1_000_000)
    }
  }

  func jobs(all: Bool) throws -> Outcome {
    let reply = try conn.send(ControlRequest(op: "jobs", all: all))
    guard reply.ok, let jobs = reply.jobs else { return failure(reply) }
    var lines = jobs.map { job in
      Format.short(job.id) + "  " + Format.progress(job) + (job.requestedBy.map { T(" · 来自 \($0)", " · from \($0)") } ?? "")
    }
    if lines.isEmpty { lines = [T("没有任务。", "No tasks.")] }
    return Outcome(Exit.ok, lines, json: Outcome.encode(reply))
  }

  func job(_ id: String) throws -> Outcome {
    let reply = try conn.send(ControlRequest(op: "job", id: id))
    guard reply.ok, let job = reply.job else { return failure(reply) }
    var lines = [Format.short(job.id) + "  " + Format.progress(job), T("目标：", "Target: ") + job.targetPath]
    if let error = job.error { lines.append(error) }
    if job.needsUser { lines.append(T("需要用户在 ModelShelf 里处理。", "Needs the user in ModelShelf.")) }
    return Outcome(job.needsUser ? Exit.needsUser : Exit.ok, lines, json: Outcome.encode(reply))
  }

  func cancel(_ id: String) throws -> Outcome {
    let reply = try conn.send(ControlRequest(op: "cancel", id: id))
    guard reply.ok, let job = reply.job else { return failure(reply) }
    return Outcome(Exit.ok, [T("正在取消：", "Cancelling: ") + Format.progress(job)], json: Outcome.encode(reply))
  }

  func space() throws -> Outcome {
    let reply = try conn.send(ControlRequest(op: "space"))
    guard reply.ok, let space = reply.space else { return failure(reply) }
    var lines = [String]()
    for (label, volume) in [("Mac", space.mac), ("NAS", space.nas)] {
      guard let volume else { continue }
      lines.append("\(label)：" + T("可用 \(Format.size(volume.freeBytes)) / \(Format.size(volume.totalBytes))", "\(Format.size(volume.freeBytes)) free of \(Format.size(volume.totalBytes))") + "  \(volume.path)")
    }
    if !space.suggestions.isEmpty {
      lines.append(T("Mac 上可以搬到 NAS 的模型（没在用，从大到小）：", "Mac models that could go to the NAS (not in use, largest first):"))
      lines += space.suggestions.map { "  " + Format.size($0.sizeBytes) + "  " + $0.path }
    }
    return Outcome(Exit.ok, lines, json: Outcome.encode(reply))
  }

  func advice(query: String?, refresh: Bool, timeout: Double) throws -> Outcome {
    var request = ControlRequest(op: "advice", query: query)
    request.refresh = refresh
    var reply = try conn.send(request)
    var notes = [String]()
    if !reply.ok {
      guard reply.code == ControlCode.updatesOff, reply.advice != nil else { return failure(reply) }
      notes = Format.failure(reply)
    } else if refresh {
      conn.mayLaunch = false
      let deadline = timeout > 0 ? Date().addingTimeInterval(timeout) : Date.distantFuture
      var reported = false
      while reply.advice?.checking == true, Date() < deadline {
        if !reported { progress?(T("正在检查 Hugging Face…", "Checking Hugging Face…")); reported = true }
        usleep(1_000_000)
        reply = try conn.send(ControlRequest(op: "advice", query: query), timeout: 20)
      }
      if reply.advice?.checking == true {
        return Outcome(Exit.stillRunning, [T("检查还在进行，稍后再运行 modelshelf advice。", "Still checking; run modelshelf advice again shortly.")], json: Outcome.encode(reply))
      }
    }
    guard let info = reply.advice else { return failure(reply) }
    // Checks are off: what the Mac knows is shown, and the user has to act.
    return Outcome(notes.isEmpty ? Exit.ok : Exit.needsUser, notes + Format.advice(info), json: Outcome.encode(reply))
  }
  func setSource(_ model: String, repo: String) throws -> Outcome {
    var request = ControlRequest(op: "set_source", query: model)
    request.repo = repo
    let reply = try conn.send(request, timeout: 60)
    guard reply.ok, let source = reply.source else { return failure(reply) }
    let commit = source.commit.map { T("，本地文件来自提交 \(String($0.prefix(7)))", "; the files here are from commit \(String($0.prefix(7)))") } ?? ""
    var lines = ["✓ " + T("已记下来源：\(source.url)\(commit)", "Source saved: \(source.url)\(commit)")]
    if source.verified != true {
      lines.append(T("  本地文件和这个仓库的最新版本还没对上：会提示新版本，但不给原地更新的命令。", "  The local files do not match the repository's latest version yet: newer versions are shown, but no in-place update command."))
    }
    return Outcome(Exit.ok, lines, json: Outcome.encode(reply))
  }

  /// Waits until every task has finished (or needs the user), or the time is up.
  func waitJobs(_ ids: [String], timeout: Double) throws -> Outcome {
    conn.mayLaunch = false
    let deadline = timeout > 0 ? Date().addingTimeInterval(timeout) : Date.distantFuture
    let interactive = isatty(STDERR_FILENO) != 0
    var lastReport = Date()
    var latest = [String: JobInfo]()
    var hiccups = 0
    while true {
      do {
        for id in ids where latest[id]?.finished != true {
          let reply = try conn.send(ControlRequest(op: "job", id: id), timeout: 20)
          guard reply.ok, let job = reply.job else { return failure(reply) }
          latest[id] = job
        }
        hiccups = 0
      } catch let error as ControlError {
        // A slow reply now and then is no reason to stop waiting; the app
        // being gone is.
        if case .unreachable = error { throw error }
        hiccups += 1
        if hiccups >= 3 { throw error }
        usleep(1_000_000)
        continue
      }
      let open = ids.compactMap { latest[$0] }.filter { !$0.finished }
      if open.isEmpty { break }
      if Date() >= deadline {
        var lines = open.map { "… " + Format.progress($0) }
        lines.append(T(
          "还在搬，这不是错误；任务会继续。稍后再运行：modelshelf wait \(open.map { Format.short($0.id) }.joined(separator: " "))",
          "Still moving; this is not an error and the task goes on. Run again later: modelshelf wait \(open.map { Format.short($0.id) }.joined(separator: " "))"))
        return Outcome(Exit.stillRunning, lines, json: Outcome.encode(ids.compactMap { latest[$0] }))
      }
      if Date().timeIntervalSince(lastReport) >= (interactive ? 2 : 15) {
        lastReport = Date()
        for job in open { progress?("… " + Format.progress(job)) }
      }
      usleep(1_000_000)
    }
    var lines = [String]()
    var exit = Exit.ok
    for id in ids {
      guard let job = latest[id] else { continue }
      let arrived = job.placed && (job.to != "mac" || FileManager.default.fileExists(atPath: job.targetPath))
      if arrived {
        lines.append("✓ " + T("\(job.model) 已在 \(Format.side(job.to)) 上：", "\(job.model) is on the \(Format.side(job.to)): ") + job.targetPath)
        if !job.succeeded {
          lines.append("  " + T("原位置的文件还待删除，需要用户在 ModelShelf 里处理。", "The originals still need deleting; the user can finish that in ModelShelf."))
        }
      } else if job.state == "cancelled" {
        lines.append("✗ " + T("\(job.model) 的任务已取消。", "The task for \(job.model) was cancelled."))
        exit = Exit.worst(exit, Exit.failed)
      } else {
        lines.append("✗ \(job.model)：\(job.stateLabel)" + (job.error.map { " · \($0)" } ?? ""))
        lines.append("  " + T("需要用户在 ModelShelf 里处理这个任务。", "The user needs to handle this task in ModelShelf."))
        exit = Exit.worst(exit, Exit.needsUser)
      }
    }
    return Outcome(exit, lines, json: Outcome.encode(ids.compactMap { latest[$0] }))
  }
}
