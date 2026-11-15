import AppKit
import ModelShelfCore
import ModelShelfDesktop

final class MainWindow: NSWindowController, NSSearchFieldDelegate {
  let model: Coordinator, rootView = FlippedView(), search = NSSearchField(),
    heading = label("模型库", size: ShelfStyle.titleSize, bold: true),
    notice = label(
      "逐文件校验并发布完整目标后才清源 · 显示逻辑大小，不代表实际释放空间", size: ShelfStyle.captionSize,
      color: .secondaryLabelColor)
  var panels = [LibraryPanel](), panelKeys = ["", ""], detailsWindows = [NSWindowController]()
  private var taskCountAtLastLayout = -1
  private var visibleTaskCount: Int {
    model.jobs.filter { !$0.state.terminal }.count
      + min(3, model.jobs.filter { $0.state.terminal }.count)
  }
  let taskScroll = NSScrollView(), taskDocument = FlippedView(), taskDivider = NSBox()
  let taskHeading = label("传输任务", bold: true)
  let taskHint = label(
    "单包顺序搬运 · 未完成成员从头重传", size: ShelfStyle.captionSize, color: .secondaryLabelColor)
  var refreshButton: ActionButton!, settingsButton: ActionButton!, connectButton: ActionButton!
  init(model: Coordinator) {
    self.model = model
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1440, height: 960),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    window.title = "ModelShelf · 模型库"
    window.minSize = NSSize(width: 1200, height: 780)
    window.isReleasedWhenClosed = false
    super.init(window: window)
    window.contentView = rootView
    rootView.wantsLayer = true
    rootView.layer?.backgroundColor = NSColor(calibratedWhite: 0.985, alpha: 1).cgColor
    window.appearance = NSAppearance(named: .aqua)
    rootView.addSubview(heading)
    search.placeholderString = "搜索两侧模型包"
    search.delegate = self
    rootView.addSubview(search)
    refreshButton = ActionButton("刷新") { [weak self] in self?.model.refresh() }
    settingsButton = ActionButton("设置") { [weak self] in self?.settings() }
    connectButton = ActionButton("连接 NAS") { [weak self] in self?.connectNAS() }
    [refreshButton!, settingsButton!, connectButton!].forEach { rootView.addSubview($0) }
    for side in 0...1 {
      let p = LibraryPanel(
        side: side, choose: { [weak self] in self?.choose(side) },
        register: { [weak self] in self?.register(side) })
      p.drop = { [weak self] token, dest in self?.performDrop(token, destination: dest) }
      p.preview = { [weak self] token, dest in self?.preview(token, destination: dest) }
      p.rejectionReason = { [weak self] token, dest in self?.dropRejection(token, destination: dest) }
      p.locationMenu = { [weak self] in self?.locationMenu() ?? NSMenu() }
      panels.append(p)
      rootView.addSubview(p)
    }
    ShelfStyle.configureScroll(taskScroll)
    taskScroll.documentView = taskDocument
    rootView.addSubview(taskScroll)
    rootView.addSubview(notice)
    notice.toolTip = notice.stringValue
    taskDivider.boxType = .separator
    taskHint.alignment = .right
    for view in [taskHeading, taskHint, taskDivider] { rootView.addSubview(view) }
    NotificationCenter.default.addObserver(
      self, selector: #selector(layout), name: NSWindow.didResizeNotification, object: window)
    model.onChange = { [weak self] in self?.refreshUI() }
    model.errorHandler = { [weak self] in self?.alert($0) }
    model.noticeHandler = { [weak self] in self?.alert($0) }
    window.center()
    layout()
    refreshUI()
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc func layout() {
    let w = rootView.bounds.width
    let h = rootView.bounds.height
    let inset = ShelfStyle.pageInset
    heading.frame = NSRect(x: inset, y: 20, width: 180, height: 32)
    settingsButton.frame = NSRect(
      x: w - inset - 88, y: 20, width: 88, height: ShelfStyle.buttonHeight)
    refreshButton.frame = NSRect(
      x: settingsButton.frame.minX - 84, y: 20, width: 72, height: ShelfStyle.buttonHeight)
    connectButton.frame = NSRect(
      x: refreshButton.frame.minX - 116, y: 20, width: 104, height: ShelfStyle.buttonHeight)
    let searchWidth = min(380, max(280, w * 0.25))
    search.frame = NSRect(
      x: connectButton.frame.minX - 16 - searchWidth, y: 22,
      width: searchWidth, height: 28)
    let taskCount = visibleTaskCount
    taskCountAtLastLayout = taskCount
    let taskContentHeight: CGFloat = taskCount == 0 ? 48
      : CGFloat(taskCount) * (ShelfStyle.taskRowHeight + ShelfStyle.taskRowGap) - ShelfStyle.taskRowGap
    // Give unused task space back to the libraries; multiple tasks still scroll.
    let taskBodyHeight = min(taskContentHeight, min(256, max(ShelfStyle.taskRowHeight, h * 0.24)))
    let footerTop = h - 40
    let taskTop = footerTop - 16 - taskBodyHeight - 32
    let panelWidth = (w - 48 - ShelfStyle.columnGap) / 2
    for side in 0...1 {
      panels[side].frame = NSRect(
        x: 24 + CGFloat(side) * (panelWidth + ShelfStyle.columnGap),
        y: 72, width: panelWidth, height: taskTop - 92)
    }
    taskDivider.frame = NSRect(x: inset, y: taskTop - 10, width: w - inset * 2, height: 1)
    taskHeading.frame = NSRect(x: inset, y: taskTop, width: 220, height: 24)
    taskHint.frame = NSRect(x: 260, y: taskTop + 2, width: w - 260 - inset, height: 20)
    taskScroll.frame = NSRect(x: 24, y: taskTop + 32, width: w - 48, height: taskBodyHeight)
    notice.frame = NSRect(x: inset, y: footerTop, width: w - inset * 2, height: 20)
    renderTasks()
  }
  func controlTextDidChange(_ obj: Notification) { refreshUI() }
  func refreshUI() {
    for side in 0...1 {
      let panel = panels[side]
      let root = model.root(side)
      panel.statusField.stringValue = model.status[side]
      panel.statusField.toolTip = model.status[side]
      panel.pathField.stringValue = root?.path ?? "尚未选择模型库"
      if side == 1 {
        let count = model.remoteLocations.count
        panel.titleField.stringValue =
          count > 1
          ? "NAS 模型库 · \(((root?.path ?? "") as NSString).lastPathComponent) · 位置 \((model.remoteLocations.firstIndex { $0.id == root?.id } ?? 0) + 1)/\(count)"
          : "NAS 模型库"
        panel.titleField.toolTip = count > 1 ? "用下方“切换位置”在已保存的 NAS 位置间切换" : nil
      }
      panel.pathField.toolTip = root?.path
      if let v = model.volumes[side], model.online[side] {
        let total = v.total == 0 ? "总容量未提供" : "总容量 \(bytesText(Int64(v.total)))"
        panel.capacityField.stringValue =
          "可用 \(bytesText(Int64(v.available))) · \(total)"
      } else {
        panel.capacityField.stringValue = "容量：未连接或尚未读取"
      }
      let q = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      let filtered = model.packagesForDisplay(side).filter {
        q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)
      }
      let incoming = model.jobs.filter {
        !$0.state.terminal && !$0.published && $0.destination.id == root?.id
          && (q.isEmpty || $0.package.name.localizedCaseInsensitiveContains(q))
      }
      let key =
        filtered.map { $0.id + String($0.size) + $0.issues.joined() }.joined()
        + incoming.map { $0.id + $0.state.rawValue }.joined()
        + model.jobs.map { $0.id + $0.state.rawValue + $0.displayStateLabel(active: model.activeID == $0.id) }.joined() + String(model.online[side])
        + String(model.operationBusy) + q + (root?.id ?? "")
      if key != panelKeys[side] {
        panelKeys[side] = key
        var cards = [CardView]()
        for p in filtered {
          let job = model.pendingJob(for: p)
          let cleanup = model.sourceCleanupJob(for: p)
          let phase =
            !model.online[side]
            ? "离线缓存 · 禁止操作" : job.map { $0.displayStateLabel(active: model.activeID == $0.id) }
              ?? (p.issues.first ?? "完整成员清单 · 可移动")
          let state = phase + (cleanup == nil ? "" : " · 原整包清单 · 剩余源/暂存待核对")
          cards.append(
            CardView(
              package: p, side: side, state: state,
              enabled: model.online[side] && !model.busy(p) && p.movable,
              details: { [weak self] in self?.details(p, side: side) },
              delete: { [weak self] in self?.confirmDelete(p, side: side) },
              move: { [weak self] in self?.model.enqueue(p, from: side) }))
        }
        for j in incoming {
          cards.insert(
            CardView(
              package: j.package, side: side, state: "正在接收 · \(j.displayStateLabel(active: model.activeID == j.id)) · 尚未完成",
              enabled: false, details: { [weak self] in self?.taskDetails(j) }, delete: {}, move: {}
            ), at: 0)
        }
        panel.replaceCards(
          cards,
          message: root == nil
            ? "选择模型库后，这里会显示真实模型包。"
            : (!model.online[side]
              ? model.status[side] : (q.isEmpty ? "模型库为空，可从另一侧拖入完整模型包。" : "没有匹配的模型包")))
      }
    }
    if taskCountAtLastLayout != visibleTaskCount { layout() }
    else { renderTasks() }
  }
  func renderTasks() {
    taskDocument.subviews.forEach { $0.removeFromSuperview() }
    let pending = model.jobs.filter { !$0.state.terminal }.sorted { $0.created < $1.created }
    let recent = model.jobs.filter { $0.state.terminal }.sorted { $0.updated > $1.updated }.prefix(
      3)
    let visible = pending + recent
    taskHeading.stringValue = "传输任务 · \(pending.count)"
    let width = taskScroll.contentSize.width
    let stride = ShelfStyle.taskRowHeight + ShelfStyle.taskRowGap
    taskDocument.frame = NSRect(
      x: 0, y: 0, width: width,
      height: max(
        taskScroll.contentSize.height, CGFloat(visible.count) * stride - ShelfStyle.taskRowGap))
    if visible.isEmpty {
      let text = label("将一张卡片拖到另一侧，移动整个模型包。", color: .secondaryLabelColor)
      text.frame = NSRect(x: 4, y: 20, width: width - 8, height: 24)
      taskDocument.addSubview(text)
    }
    for (i, job) in visible.enumerated() {
      let active = model.activeID == job.id
      let row = TaskRowView(
        job: job,
        direction: job.direction(
          localID: model.config.local?.id, remoteID: model.config.remote?.id),
        active: active, finishing: model.finishingJobs.contains(job.id),
        details: { [weak self] in self?.taskDetails(job) },
        pauseOrResume: { [weak self] in
          if active { self?.model.pause(job) } else { self?.model.resume(job) }
        },
        cancel: { [weak self] in self?.model.cancel(job) },
        rename: { [weak self] in self?.rename(job) })
      row.frame = NSRect(
        x: 0, y: CGFloat(i) * stride, width: width, height: ShelfStyle.taskRowHeight)
      taskDocument.addSubview(row)
    }
  }
  func parse(_ token: String) -> (Int, ModelPackage)? {
    let p = token.split(separator: "|", maxSplits: 1).map(String.init)
    guard p.count == 2, let side = Int(p[0]), [0, 1].contains(side),
      let package = model.packages(side).first(where: { $0.id == p[1] })
    else { return nil }
    return (side, package)
  }
  func dropRejection(_ token: String, destination: Int) -> String? {
    guard let (side, package) = parse(token) else { return "源模型包已变化；请刷新后重新拖动" }
    if side == destination { return "同侧拖拽不搬运" }
    if !model.online[side] || !model.online[destination] { return "模型库离线；连接两侧目录后再移动" }
    if model.busy(package) { return "该模型包已有待处理任务；请先处理现有任务" }
    if !package.movable { return package.issues.first ?? "模型包成员不完整，禁止移动" }
    if model.root(destination) == nil { return "请先选择目标模型库" }
    return nil
  }
  func preview(_ token: String, destination: Int) -> String? {
    guard let (side, p) = parse(token), side != destination, model.online[side],
      model.online[destination], !model.busy(p), p.movable, let root = model.root(destination)
    else { return nil }
    return "移动 \(p.name) · \(bytesText(Int64(p.size))) → \(join(root.path,p.name))"
  }
  func performDrop(_ token: String, destination: Int) {
    guard preview(token, destination: destination) != nil, let (side, p) = parse(token) else {
      return
    }
    model.enqueue(p, from: side)
  }
  /// Saved NAS locations, so models can be sent to a chosen volume (for
  /// example an SSD share instead of an HDD share).
  func locationMenu() -> NSMenu {
    let menu = NSMenu(title: "NAS 位置")
    menu.autoenablesItems = false
    let current = model.root(1)?.id
    for location in model.remoteLocations {
      let item = ActionItem(location.displayName) { [weak self] in
        self?.model.selectRemote(id: location.id)
      }
      item.toolTip = location.path
      item.state = location.id == current ? .on : .off
      menu.addItem(item)
    }
    if !model.remoteLocations.isEmpty { menu.addItem(.separator()) }
    menu.addItem(ActionItem("添加 NAS 位置…") { [weak self] in self?.choose(1) })
    let removable = model.remoteLocations.filter { $0.id != current }
    if !removable.isEmpty {
      let parent = NSMenuItem(title: "移除已保存的位置", action: nil, keyEquivalent: "")
      let sub = NSMenu(title: "移除已保存的位置")
      sub.autoenablesItems = false
      for location in removable {
        sub.addItem(ActionItem(location.displayName) { [weak self] in
          guard let self else { return }
          let a = NSAlert()
          a.messageText = "不再显示这个 NAS 位置？"
          a.informativeText = "\(location.path)\n\n只移除 ModelShelf 里保存的位置，NAS 上的文件不会被改动或删除。"
          a.addButton(withTitle: "移除位置")
          a.addButton(withTitle: "取消")
          if a.runModal() == .alertFirstButtonReturn { self.model.removeRemote(id: location.id) }
        })
      }
      parent.submenu = sub
      menu.addItem(parent)
    }
    return menu
  }
  func choose(_ side: Int) {
    let dialog = NSOpenPanel()
    dialog.title = side == 0 ? "选择 Mac 本地模型库" : "添加 NAS 位置：选择已挂载 SMB / 外置卷里的目录"
    dialog.canChooseDirectories = true
    dialog.canChooseFiles = false
    dialog.canCreateDirectories = false
    if dialog.runModal() == .OK, let url = dialog.url { model.configure(side, path: url.path) }
  }
  func register(_ side: Int) {
    guard let root = model.root(side) else {
      choose(side)
      return
    }
    let p = NSOpenPanel()
    p.title = "登记独立目录，或同一目录内的全部成员"
    p.directoryURL = URL(fileURLWithPath: root.path)
    p.canChooseDirectories = true
    p.canChooseFiles = true
    p.allowsMultipleSelection = true
    p.canCreateDirectories = false
    guard p.runModal() == .OK, !p.urls.isEmpty else { return }
    let defaultName = p.urls.count == 1 ? p.urls[0].lastPathComponent : "人工登记模型包"
    let alert = NSAlert()
    alert.messageText = "确认完整模型包"
    alert.informativeText = "已选择 \(p.urls.count) 个路径。请确保包含权重、配置、tokenizer、索引和附件。明确缺片或索引缺失仍会阻止移动。"
    let field = NSTextField(string: defaultName)
    field.frame = NSRect(x: 0, y: 0, width: 420, height: 26)
    alert.accessoryView = field
    alert.addButton(withTitle: "登记全部所选成员")
    alert.addButton(withTitle: "取消")
    if alert.runModal() == .alertFirstButtonReturn {
      model.register(p.urls.map(\.path), name: field.stringValue, side: side)
    }
  }
  func settings() {
    let a = NSAlert()
    a.messageText = "ModelShelf 设置"
    a.informativeText =
      "左侧固定 Mac，右侧固定 NAS。日常拖拽执行移动：所有成员复制并逐文件 SHA-256 校验、完整目标发布后，才永久清理源。\n\n本地手动删除使用系统废纸篓；NAS 手动删除每次确认永久删除。\n\nNAS 侧可以保存多个位置（例如 SSD 卷和 HDD 卷上的目录），在 NAS 面板下方“切换位置”选择；拖到 NAS 的模型进入当前显示的位置。\n\n选择已挂载共享；系统保管认证信息，应用不保存密码。"
    a.addButton(withTitle: "选择本地库")
    a.addButton(withTitle: "添加 NAS 位置")
    a.addButton(withTitle: "查看待恢复记录")
    a.addButton(withTitle: "关闭")
    let response = a.runModal()
    if response == .alertFirstButtonReturn {
      choose(0)
    } else if response.rawValue == 1001 {
      choose(1)
    } else if response.rawValue == 1002 {
      recoveryPicker()
    }
  }
  func recoveryPicker() {
    model.loadRecoveryRecords { [weak self] records in
      guard let self else { return }
      guard !records.isEmpty else { self.alert("没有待恢复记录。"); return }
      let entries = Array(records.reversed())
      let dialog = NSAlert()
      dialog.messageText = "选择待恢复的模型包"
      dialog.informativeText = "恢复前仍会核对目录身份、完整成员和内容。权限受限时保留记录；原路径已存在的内容会单独核验，不计为应用移动恢复。"
      let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 560, height: 28))
      let menu = NSMenu(title: "待恢复记录")
      menu.autoenablesItems = false
      picker.menu = menu
      for record in entries {
        // addItem(withTitle:) coalesces identical titles. Persisted IDs must
        // remain the selection authority even for repeated deletions of a name.
        let item = NSMenuItem(title: "\(record.package.name) · 记录 \(record.id.prefix(8)) · \(record.root.path) · \(record.recoverySummary)",
          action: nil, keyEquivalent: "")
        item.representedObject = record.id
        item.toolTip = "\(record.id)\n\(record.root.path)\n\(record.recoverySummary)"
        menu.addItem(item)
      }
      picker.selectItem(at: 0)
      picker.setAccessibilityLabel("待恢复模型包与位置")
      dialog.accessoryView = picker
      dialog.addButton(withTitle: "核对并恢复所选记录")
      dialog.addButton(withTitle: "取消")
      guard dialog.runModal() == .alertFirstButtonReturn,
        let selectedID = picker.selectedItem?.representedObject as? String,
        entries.contains(where: { $0.id == selectedID }) else { return }
      self.model.restoreRecord(id: selectedID)
    }
  }
  func connectNAS() {
    let a = NSAlert()
    a.messageText = "通过 macOS 连接 NAS"
    a.informativeText = "输入 smb://服务器/共享。密码由系统处理；连接后返回本应用刷新。挂载点或共享身份改变时重新选择正确目录。"
    let field = NSTextField(string: model.config.smbURL)
    field.placeholderString = "smb://nas/Models"
    field.frame = NSRect(x: 0, y: 0, width: 440, height: 26)
    a.accessoryView = field
    a.addButton(withTitle: "连接")
    a.addButton(withTitle: "取消")
    guard a.runModal() == .alertFirstButtonReturn else { return }
    guard let u = URL(string: field.stringValue), u.scheme == "smb", u.host != nil, u.user == nil,
      u.password == nil, u.query == nil
    else {
      alert("请输入不含用户名和密码的 smb://服务器/共享 地址。")
      return
    }
    model.config.smbURL = field.stringValue
    do {
      try model.store.saveConfig(model.config)
      NSWorkspace.shared.open(u)
    } catch { alert(error.localizedDescription) }
  }
  func rename(_ job: TransferJob) {
    guard !TaskRowView.publicationUncertain(job), !job.published else {
      alert("发布已开始或结果待核对；请保留原目标名称，先核对发布结果。")
      return
    }
    let a = NSAlert()
    a.messageText = "改名后移动"
    a.informativeText = "只改变目标包外层目录名；成员文件名保持不变。不会覆盖或合并已有目录。"
    let f = NSTextField(string: job.targetName + "-副本")
    f.frame = NSRect(x: 0, y: 0, width: 420, height: 26)
    a.accessoryView = f
    a.addButton(withTitle: "改名并重试")
    a.addButton(withTitle: "取消")
    if a.runModal() == .alertFirstButtonReturn { model.resume(job, targetName: f.stringValue) }
  }
  func confirmDelete(_ p: ModelPackage, side: Int) {
    guard let root = model.root(side) else { return }
    let permanent = side == 1
    let a = NSAlert()
    a.alertStyle = .warning
    a.messageText = permanent ? "永久删除 NAS 上的整个模型包？" : "将本地整个模型包移入废纸篓？"
    a.informativeText =
      "位置：\(side==0 ? "Mac":"NAS") · \(root.path)\n模型：\(p.name)\n\(p.members.count) 个文件 · \(bytesText(Int64(p.size)))\n成员路径：\n\(p.spec.paths.joined(separator:"\n"))\n\n"
      + (permanent ? "未确认 NAS 回收机制。本次操作不可由应用恢复。" : "可从系统废纸篓恢复；废纸篓失败时保留剩余源，不自动永久删除。")
    a.addButton(withTitle: "取消")
    a.addButton(withTitle: permanent ? "确认永久删除" : "移入废纸篓")
    if a.runModal().rawValue == 1001 { model.delete(p, side: side, permanent: permanent) }
  }
  func details(_ p: ModelPackage, side: Int) {
    let cleanup = model.sourceCleanupJob(for: p)
    let recorded = cleanup == nil ? "" : "清源处理中 · 原整包清单\n"
    let content = MemberDetailsView(
      package: p,
      locationText:
        recorded + "\(side == 0 ? "Mac" : "NAS")：\(model.root(side)?.path ?? "") / \(p.spec.paths.joined(separator: ", "))",
      side: side, enabled: model.online[side] && !model.busy(p) && p.movable,
      move: { [weak self] in self?.model.enqueue(p, from: side) },
      delete: { [weak self] in self?.confirmDelete(p, side: side) })
    if let cleanup {
      let notice = "原整包成员，不是剩余实存数量；已清理 \(cleanup.cleaned.count)/\(cleanup.package.members.count)。剩余成员可能在源目录或清源暂存，见任务详情。"
      content.integrity.stringValue = notice
      content.integrity.toolTip = notice
      content.integrity.textColor = .systemOrange
    }
    let detail = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 680),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    detail.title = "模型成员 · \(p.name)"
    detail.minSize = NSSize(width: 720, height: 560)
    detail.appearance = window?.appearance
    detail.contentView = content
    let controller = NSWindowController(window: detail)
    detailsWindows.append(controller)
    detail.center()
    controller.showWindow(nil)
  }
  func taskDetails(_ j: TransferJob) {
    let remaining = j.package.members.filter { !j.cleaned.contains($0.relative) }.map(\.relative)
    alert(
      "\(j.package.name) · \(j.displayStateLabel(active: model.activeID == j.id))\n\n目标：\(j.finalPath)\n临时载荷：\(join(j.destination.path,j.payload))\n源清理暂存：\(join(j.source.path,j.quarantine))\n复制累计：\(String(format:"%.3f",j.copySeconds)) 秒\n校验累计：\(String(format:"%.3f",j.verifySeconds)) 秒\n续用已校验文件：\(j.reused.count)\n\(j.memberProgressDescription ?? "")\n\(j.recoveryPolicyDescription)\n尚未记录清理完成：\n\(remaining.joined(separator:"\n"))\n\n\(j.error ?? "")"
    )
  }
  func alert(_ text: String) {
    let a = NSAlert()
    a.messageText = "ModelShelf"
    a.informativeText = text
    a.addButton(withTitle: "好")
    a.runModal()
  }
}
