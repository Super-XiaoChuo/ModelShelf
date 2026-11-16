import AppKit
import ModelShelfCore
import ModelShelfDesktop
import UserNotifications

final class MainWindow: NSWindowController, NSSearchFieldDelegate {
  let model: Coordinator, rootView = FlippedView(), backdrop = BackdropView(),
    search = NSSearchField(), brandIcon = LedView(),
    heading = label("MODELSHELF", size: 12.5, bold: true),
    notice = label(
      "逐文件 SHA-256 校验并发布完整目标后才清理源 · 显示逻辑大小，不代表实际释放空间",
      size: ShelfStyle.captionSize, color: .tertiaryLabelColor),
    noticeIcon = NSImageView()
  var panels = [LibraryPanel](), panelKeys = ["", ""], detailsWindows = [NSWindowController]()
  private var taskCountAtLastLayout = -1
  private var visibleTasks: [TransferJob] {
    let pending = model.jobs.filter { !$0.state.terminal }.sorted { $0.created < $1.created }
    // Keep the shelves tall: little history while something is still running.
    return pending
      + model.jobs.filter { $0.state.terminal }.sorted { $0.updated > $1.updated }
      .prefix(pending.isEmpty ? 2 : 1)
  }
  /// Changes whenever the task strip needs a different height.
  private var visibleTaskCount: Int {
    visibleTasks.reduce(0) { $0 + Int(TaskRowView.height($1)) + 1000 }
  }
  let taskScroll = NSScrollView(), taskDocument = FlippedView()
  let taskHeading = label("传输任务", size: 13.5, bold: true), taskCount = Pill()
  var clearButton: ActionButton!, statsButton: ActionButton!
  private(set) var dashboard: DashboardView!
  private var lastActivity = Date(), idleTimer: Timer?, eventMonitor: Any?
  private var jobStates = [String: JobState]()
  let taskHint = label(
    "单包顺序搬运 · 未完成成员从头重传", size: ShelfStyle.captionSize, color: .tertiaryLabelColor)
  let taskEmpty = label("把一块模块拖到另一层，或把鼠标停在模块上点箭头按钮，移动整个模型包。", color: .secondaryLabelColor)
  private var taskRows = [String: TaskRowView]()
  var refreshButton: ActionButton!, settingsButton: ActionButton!, connectButton: ActionButton!,
    sortButton: ActionButton!
  private var settingsController: NSWindowController?
  /// "name", "size" or "date"; remembered between launches.
  private var sortKey: String {
    get { UserDefaults.standard.string(forKey: "packageSort") ?? "name" }
    set { UserDefaults.standard.set(newValue, forKey: "packageSort") }
  }
  init(model: Coordinator) {
    self.model = model
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1440, height: 960),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false
    )
    window.title = "ModelShelf · 模型库"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    // An empty unified toolbar gives the taller title bar that centers the
    // window buttons on the header row.
    window.toolbar = NSToolbar(identifier: "main")
    window.toolbarStyle = .unified
    window.minSize = NSSize(width: 1200, height: 780)
    window.isReleasedWhenClosed = false
    super.init(window: window)
    window.contentView = rootView
    rootView.addSubview(backdrop)
    heading.attributedStringValue = NSAttributedString(
      string: "MODELSHELF",
      attributes: [.font: ShelfStyle.mono(12.5, .semibold), .kern: 2.6])
    rootView.addSubview(brandIcon)
    rootView.addSubview(heading)
    search.placeholderString = "搜索两侧模型包"
    search.delegate = self
    search.controlSize = .large
    rootView.addSubview(search)
    refreshButton = ActionButton("", symbol: "arrow.clockwise") { [weak self] in
      self?.model.refresh()
      self?.model.refreshUsage()
    }
    refreshButton.toolTip = "重新扫描两侧模型库，并检查哪些模型正在被其他程序使用"
    refreshButton.setAccessibilityLabel("刷新")
    settingsButton = ActionButton("", symbol: "gearshape") { [weak self] in self?.settings() }
    settingsButton.toolTip = "设置"
    settingsButton.setAccessibilityLabel("设置")
    connectButton = ActionButton("连接 NAS", symbol: "network") { [weak self] in self?.connectNAS() }
    sortButton = ActionButton("排序", symbol: "arrow.up.arrow.down") { [weak self] in self?.showSortMenu() }
    sortButton.toolTip = "模型包排序方式"
    [refreshButton!, settingsButton!, connectButton!, sortButton!].forEach { rootView.addSubview($0) }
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
    taskDocument.addSubview(taskEmpty)
    rootView.addSubview(taskScroll)
    noticeIcon.image = NSImage(systemSymbolName: "checkmark.shield", accessibilityDescription: nil)
    noticeIcon.contentTintColor = .tertiaryLabelColor
    rootView.addSubview(noticeIcon)
    rootView.addSubview(notice)
    notice.toolTip = notice.stringValue
    taskHint.alignment = .right
    taskCount.showsDot = false
    clearButton = ActionButton("清理", symbol: "trash") { [weak self] in self?.model.clearFinishedJobs() }
    clearButton.toolTip = "清除已完成和已取消的任务记录；进行中、暂停和待处理的任务不受影响，模型文件不会被动"
    clearButton.setAccessibilityLabel("清理任务记录")
    for view in [taskHeading, taskCount, taskHint, clearButton] as [NSView] { rootView.addSubview(view) }
    NotificationCenter.default.addObserver(
      self, selector: #selector(layout), name: NSWindow.didResizeNotification, object: window)
    // A share that is mounted or unmounted while the app is open shows up
    // right away instead of at the next manual refresh.
    for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(volumesChanged), name: name, object: nil)
    }
    model.onChange = { [weak self] in self?.refreshUI() }

    model.errorHandler = { [weak self] in self?.alert($0) }
    model.noticeHandler = { [weak self] in self?.alert($0) }
    statsButton = ActionButton("CPU –  内存 –", symbol: "gauge.with.dots.needle.33percent") { [weak self] in
      self?.showDashboard()
    }
    statsButton.toolTip = "这台 Mac 的 CPU 和内存占用；点开查看仪表页"
    statsButton.setAccessibilityLabel("打开仪表页")
    rootView.addSubview(statsButton)
    dashboard = DashboardView(model: model)
    dashboard.isHidden = true
    dashboard.dismiss = { [weak self] in self?.hideDashboard() }
    dashboard.reveal = { [weak self] in self?.reveal($0) }
    rootView.addSubview(dashboard)
    StatsHub.shared.listeners.append { [weak self] in self?.statsChanged() }
    // The dashboard appears by itself when the app has been left alone.
    window.acceptsMouseMovedEvents = true
    eventMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel, .mouseMoved]
    ) { [weak self] event in
      self?.lastActivity = Date()
      return event
    }
    let idleTimer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.checkIdle() }
    RunLoop.main.add(idleTimer, forMode: .common)
    self.idleTimer = idleTimer
    for job in model.jobs { jobStates[job.id] = job.state }
    window.center()
    applyBackdrop()
    layout()
    refreshUI()
  }
  private func statsChanged() {
    let s = StatsHub.shared.latest
    StatsHub.shared.paths = (0...1).map { model.online[$0] ? model.root($0)?.path : nil }
    let title =
      "CPU \(percentText(s.cpu))  内存 \(percentText(s.memoryTotal > 0 ? Double(s.memoryUsed) / Double(s.memoryTotal) : 0))"
    if statsButton.title != title {
      let old = statsButton.fittingWidth
      statsButton.title = title
      if abs(statsButton.fittingWidth - old) > 0.5 { layout() }
    }
    if !dashboard.isHidden {
      // While the status page is up, keep the list of running programs current.
      model.refreshUsage(cooldown: 10)
      dashboard.needsDisplay = true
    }
  }
  func showDashboard() {
    guard dashboard.isHidden else { return }
    StatsHub.shared.detail = true
    model.refreshUsage()
    dashboard.frame = rootView.bounds
    dashboard.alphaValue = 0
    dashboard.isHidden = false
    dashboard.needsDisplay = true
    window?.makeFirstResponder(dashboard)
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.28
      dashboard.animator().alphaValue = 1
    }
  }
  func hideDashboard() {
    guard !dashboard.isHidden else { return }
    StatsHub.shared.detail = false
    lastActivity = Date()
    NSAnimationContext.runAnimationGroup(
      { context in
        context.duration = 0.22
        dashboard.animator().alphaValue = 0
      },
      completionHandler: { [weak self] in
        self?.dashboard.isHidden = true
        self?.window?.makeFirstResponder(nil)
      })
  }
  private func checkIdle() {
    guard Prefs.idleDashboard, dashboard.isHidden, let window, window.isVisible, !window.isMiniaturized,
      window.attachedSheet == nil, model.activeID == nil, NSApp.modalWindow == nil,
      rootView.subviews.allSatisfy({ !($0 is LaunchOverlay) }),
      Date().timeIntervalSince(lastActivity) >= max(0.1, Prefs.idleMinutes) * 60
    else { return }
    showDashboard()
  }
  /// Goes back to the shelves and points out one package.
  func reveal(_ package: ModelPackage) {
    hideDashboard()
    for panel in panels {
      guard let card = panel.cards.first(where: { $0.package.id == package.id && !$0.receiving }) else { continue }
      card.scrollToVisible(card.bounds.insetBy(dx: 0, dy: -30))
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { card.flash() }
      return
    }
  }
  /// Plays the opening animation over the window, once, at launch.
  func playLaunch(preview: Bool = false) {
    guard preview || (Prefs.launchAnimation && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion),
      rootView.subviews.allSatisfy({ !($0 is LaunchOverlay) })
    else { return }
    hideDashboard()
    let overlay = LaunchOverlay(frame: rootView.bounds)
    overlay.autoresizingMask = [.width, .height]
    overlay.onSkip = { [weak self] in self?.panels.forEach { $0.playEntrance(after: 0) } }
    rootView.addSubview(overlay)
    window?.makeFirstResponder(overlay)
    overlay.play(skin: Skin.current)
    // The modules wait above the shelves and fall as the cover clears them.
    lastActivity = Date()
    panels.forEach { $0.playEntrance(after: LaunchOverlay.clearAfter(Skin.current)) }
  }
  /// Tells the user about a finished move when the app is not in front.
  private func noteFinishedJobs() {
    for job in model.jobs {
      let before = jobStates[job.id]
      jobStates[job.id] = job.state
      guard job.state == .completed, let before, before != .completed, !NSApp.isActive else { continue }
      let center = UNUserNotificationCenter.current()
      center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
        guard granted else { return }
        let content = UNMutableNotificationContent()
        content.title = "搬运完成"
        content.body = "\(job.package.name) 已移到 \(job.sourceSide == 1 ? "Mac" : "NAS")，校验通过。"
        center.add(UNNotificationRequest(identifier: job.id, content: content, trigger: nil))
      }
    }
    let known = Set(model.jobs.map(\.id))
    jobStates = jobStates.filter { known.contains($0.key) }
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc func layout() {
    let w = rootView.bounds.width
    let h = rootView.bounds.height
    let inset = ShelfStyle.pageInset
    backdrop.frame = rootView.bounds
    // Header row, vertically centered on the window buttons.
    let rowY: CGFloat = 12
    brandIcon.frame = NSRect(x: 88, y: rowY + 7, width: 14, height: 14)
    heading.frame = NSRect(x: 108, y: rowY + 5, width: 150, height: 18)
    let statsWidth = statsButton.fittingWidth
    statsButton.frame = NSRect(x: 240, y: rowY, width: statsWidth, height: ShelfStyle.buttonHeight)
    if dashboard.superview != nil { dashboard.frame = rootView.bounds }
    var right = w - inset
    for button in [settingsButton!, refreshButton!, connectButton!, sortButton!] {
      let width = button.title.isEmpty ? 32 : button.fittingWidth
      button.frame = NSRect(x: right - width, y: rowY, width: width, height: ShelfStyle.buttonHeight)
      right -= width + 8
    }
    let searchWidth = min(360, max(240, w * 0.24))
    search.frame = NSRect(x: right - 4 - searchWidth, y: rowY - 1, width: searchWidth, height: 30)
    let taskCount = visibleTaskCount
    taskCountAtLastLayout = taskCount
    let rows = visibleTasks
    let taskContentHeight: CGFloat =
      rows.isEmpty
      ? 44
      : rows.reduce(0) { $0 + TaskRowView.height($1) + ShelfStyle.taskRowGap } - ShelfStyle.taskRowGap
    // Give unused task space back to the libraries; multiple tasks still scroll.
    let taskBodyHeight = min(
      taskContentHeight, min(2 * ShelfStyle.taskRowHeight + ShelfStyle.taskRowGap + 24, max(ShelfStyle.taskRowHeight, h * 0.27)))
    let footerTop = h - 30
    let taskTop = footerTop - 10 - taskBodyHeight - 30
    // Mac shelf above, NAS shelf below.
    // A shelf with few packages gives its spare height to the fuller one.
    let shelfWidth = w - inset * 2 + 12
    let total = taskTop - 12 - ShelfStyle.headerHeight - 6
    let needs = panels.map { $0.neededHeight(width: shelfWidth) }
    var heights = [total / 2, total / 2]
    for side in 0...1 where needs[side] < total / 2 && needs[1 - side] > total / 2 {
      heights[side] = needs[side]
      heights[1 - side] = total - needs[side]
    }
    var shelfY = ShelfStyle.headerHeight
    for side in 0...1 {
      panels[side].frame = NSRect(x: inset - 6, y: shelfY, width: shelfWidth, height: heights[side])
      shelfY += heights[side] + 6
    }
    taskHeading.frame = NSRect(x: inset + 6, y: taskTop, width: 62, height: 20)
    self.taskCount.frame = NSRect(
      x: taskHeading.frame.maxX + 4, y: taskTop + 1, width: max(24, self.taskCount.fittingWidth), height: 18)
    clearButton.isHidden = !model.jobs.contains { $0.state.terminal }
    let clearWidth = clearButton.fittingWidth
    clearButton.frame = NSRect(x: w - inset - 6 - clearWidth, y: taskTop - 3, width: clearWidth, height: 24)
    let hintRight = clearButton.isHidden ? w - inset - 6 : clearButton.frame.minX - 10
    taskHint.frame = NSRect(x: 320, y: taskTop + 3, width: max(0, hintRight - 320), height: 16)
    taskScroll.frame = NSRect(x: inset, y: taskTop + 30, width: w - inset * 2, height: taskBodyHeight)
    let noticeWidth = min(w - inset * 2 - 24, ceil(notice.attributedStringValue.size().width) + 8)
    let noticeX = (w - noticeWidth - 20) / 2
    noticeIcon.frame = NSRect(x: noticeX, y: footerTop + 2, width: 14, height: 14)
    notice.frame = NSRect(x: noticeX + 20, y: footerTop, width: noticeWidth, height: 18)
    renderTasks()
  }
  func controlTextDidChange(_ obj: Notification) { refreshUI() }
  /// Applies the background preset chosen in settings.
  func applyBackdrop() {
    window?.appearance = Backdrop.current.dark.map { NSAppearance(named: $0 ? .darkAqua : .aqua) } ?? nil
    backdrop.needsDisplay = true
    for panel in panels {
      panel.document.ledgeView.needsDisplay = true
      panel.cards.forEach { $0.needsDisplay = true }
    }
  }
  /// Rebuilds the shelves in the skin chosen in settings.
  func applySkin() {
    panelKeys = ["", ""]
    refreshUI()
  }
  @objc private func volumesChanged() {
    // Let the system finish the mount table change before rescanning.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.model.refresh() }
  }
  private func showSortMenu() {
    let menu = NSMenu()
    for (key, title) in [("name", "按名称"), ("size", "按大小（大的在前）"), ("date", "按修改时间（新的在前）")] {
      let item = ActionItem(title) { [weak self] in
        self?.sortKey = key
        self?.panelKeys = ["", ""]
        self?.refreshUI()
      }
      item.state = sortKey == key ? .on : .off
      menu.addItem(item)
    }
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sortButton.bounds.height + 4), in: sortButton)
  }
  private func sorted(_ packages: [ModelPackage]) -> [ModelPackage] {
    switch sortKey {
    case "size": return packages.sorted { ($0.size, $1.name) > ($1.size, $0.name) }
    case "date": return packages.sorted { $0.modified > $1.modified }
    default: return packages
    }
  }
  private func tone(_ job: TransferJob) -> CardTone {
    if job.state == .failed || job.state == .sourceChanged { return .error }
    if job.state == .paused || job.state == .publicationUnknown || job.state == .cleanupPending
      || job.state == .temporaryCleanupPending
    { return .attention }
    return .busy
  }
  func refreshUI() {
    (settingsController?.window?.contentView as? SettingsView)?.reloadIfChanged()
    for side in 0...1 {
      let panel = panels[side]
      let root = model.root(side)
      let online = model.online[side]
      panel.statusField.stringValue = model.status[side]
      if root == nil {
        panel.statusPill.set("未配置", .systemGray)
      } else if model.status[side].hasPrefix("扫描中") {
        panel.statusPill.set("扫描中", .systemOrange)
      } else if online {
        panel.statusPill.set("已连接", .systemGreen)
      } else {
        panel.statusPill.set("未连接", .systemRed)
      }
      panel.statusPill.toolTip = model.status[side]
      panel.pathField.stringValue = root?.path ?? (side == 0 ? "尚未选择 Mac 模型库" : "尚未选择 NAS 上的目录")
      panel.pathField.toolTip = online ? root?.path : model.status[side]
      if side == 1 {
        let count = model.remoteLocations.count
        panel.titleField.stringValue =
          count > 1
          ? "NAS · \(((root?.path ?? "") as NSString).lastPathComponent) · 位置 \((model.remoteLocations.firstIndex { $0.id == root?.id } ?? 0) + 1)/\(count)"
          : "NAS"
        panel.titleField.toolTip = count > 1 ? "用右侧“位置”在已保存的 NAS 位置间切换" : nil
      }
      let shown = model.packagesForDisplay(side)
      if let v = model.volumes[side], online {
        let total = v.total == 0 ? "总容量未提供" : "共 \(bytesText(Int64(v.total)))"
        panel.capacityField.stringValue =
          "\(v.type.uppercased()) · 可用 \(bytesText(Int64(v.available))) · \(total)"
        let used = v.total == 0 ? 0 : 1 - Double(v.available) / Double(v.total)
        panel.capacityBar.fraction = used
        panel.capacityBar.color =
          used > 0.92 ? .systemRed : (used > 0.8 ? .systemOrange : .secondaryLabelColor)
      } else {
        panel.capacityField.stringValue = root == nil ? "容量：尚未选择目录" : "容量：未连接"
        panel.capacityBar.fraction = 0
      }
      panel.capacityField.toolTip = model.status[side]
      panel.countField.stringValue =
        root == nil
        ? ""
        : (shown.isEmpty
          ? "暂无模型包"
          : "\(shown.count) 个模型包 · \(bytesText(Int64(shown.reduce(0) { $0 + $1.size })))")
      let q = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      let filtered = sorted(
        shown.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) })
      let incoming = model.jobs.filter {
        !$0.state.terminal && !$0.published && $0.destination.id == root?.id
          && (q.isEmpty || $0.package.name.localizedCaseInsensitiveContains(q))
      }
      let key =
        filtered.map { $0.id + String($0.size) + $0.issues.joined() }.joined()
        + incoming.map { $0.id + $0.state.rawValue }.joined()
        + model.jobs.map { $0.id + $0.state.rawValue + $0.displayStateLabel(active: model.activeID == $0.id) }.joined() + String(online) + String(model.online[1 - side])
        + String(model.operationBusy) + q + (root?.id ?? "") + sortKey
        + filtered.map { model.users(of: $0).joined(separator: ",") + "/" + (model.loadedBy($0).first?.name ?? "") }.joined(separator: ";")
      if key != panelKeys[side] {
        panelKeys[side] = key
        var cards = [CardView]()
        for p in filtered {
          let job = model.pendingJob(for: p)
          let cleanup = model.sourceCleanupJob(for: p)
          // A package that merely shares its name with an unfinished task on
          // the other side is not that task's package: keep its own state and
          // only say why it is locked.
          let bystander = job.map { $0.source.id != p.rootID && !$0.published } ?? false
          let own = p.issues.first ?? "完整"
          let users = job == nil ? model.users(of: p) : []
          let loaded = job == nil && side == 0 && users.isEmpty ? model.loadedBy(p).first?.name : nil
          let phase =
            !online
            ? "离线缓存 · 禁止操作"
            : bystander
              ? "\(own) · 同名任务未结束，暂不可操作"
              : job.map { $0.displayStateLabel(active: model.activeID == $0.id) }
                ?? (!users.isEmpty
                  ? "\(users.joined(separator: "、")) 使用中 · 不能移动或删除"
                  : (p.issues.first ?? (loaded.map { "可能已载入 \($0)" } ?? "完整 · 可移动")))
          let state = phase + (cleanup == nil ? "" : " · 原整包清单 · 剩余源/暂存待核对")
          let tone: CardTone =
            !online
            ? .offline
            : bystander
              ? (p.issues.isEmpty ? .attention : .error)
              : job.map { self.tone($0) }
                ?? (!users.isEmpty || (loaded != nil && p.issues.isEmpty) ? .attention : (p.issues.isEmpty ? .ready : .error))
          let card = CardView(
            package: p, side: side, state: state, tone: tone,
            enabled: online && model.online[1 - side] && model.root(1 - side) != nil
              && !model.busy(p) && p.movable && users.isEmpty,
            details: { [weak self] in self?.details(p, side: side) },
            delete: { [weak self] in self?.confirmDelete(p, side: side) },
            move: { [weak self] in self?.move(p, from: side) })
          // Pointing at a module is a hint that it is about to be moved.
          card.hovered = { [weak self] in self?.model.refreshUsage(cooldown: 8) }
          if online, let root, let first = p.spec.paths.first {
            card.reveal = {
              NSWorkspace.shared.activateFileViewerSelecting([
                URL(fileURLWithPath: join(root.path, first))
              ])
            }
          }
          cards.append(card)
        }
        // Nothing has been written for a task stopped by a name conflict;
        // a second card with the same name would only confuse.
        for j in incoming
        where !(j.completedBytes == 0 && shown.contains { $0.name == j.package.name }) {
          let slot = CardView(
            package: j.package, side: side,
            state: "正在接收 · \(j.displayStateLabel(active: model.activeID == j.id)) · 尚未完成",
            tone: tone(j),
            enabled: false, details: { [weak self] in self?.taskDetails(j) }, delete: {}, move: {})
          slot.receiving = true
          cards.insert(slot, at: 0)
        }
        let message: String, symbol: String
        if root == nil {
          message = side == 0 ? "选择 Mac 上存放模型的目录。" : "先在访达连接 NAS 共享，再选择共享里存放模型的目录。"
          symbol = side == 0 ? "laptopcomputer" : "externaldrive.badge.plus"
        } else if !online {
          message = model.status[side]
          symbol = "wifi.slash"
        } else if q.isEmpty {
          message = "这一层还没有模型包。从另一层拖一块模块过来即可移动。"
          symbol = "tray"
        } else {
          message = "没有匹配“\(q)”的模型包"
          symbol = "magnifyingglass"
        }
        panel.replaceCards(cards, message: message, symbol: symbol, offerChoose: root == nil)
      }
      // Live copy progress on the cards of the package being moved.
      for card in panel.cards {
        let job =
          model.jobs.first {
            !$0.state.terminal && $0.package.id == card.package.id
              && ($0.source.id == root?.id || $0.destination.id == root?.id)
          }
        if let job, !job.published {
          card.setProgress(
            Double(job.completedBytes) / Double(max(1, job.package.size)), color: tone(job).color)
        } else {
          card.setProgress(nil)
        }
      }
      panel.needsLayout = true
    }
    layout()
  }
  func renderTasks() {
    noteFinishedJobs()
    let visible = visibleTasks
    let pending = visible.filter { !$0.state.terminal }
    let running = pending.contains { $0.id == model.activeID }
    taskCount.set(
      pending.isEmpty ? "空闲" : running ? "\(pending.count) 个进行中" : "\(pending.count) 个待处理",
      pending.isEmpty ? .systemGray : running ? ShelfStyle.accent : .systemOrange)
    taskCount.frame.size.width = max(24, taskCount.fittingWidth)
    let width = taskScroll.contentSize.width
    taskDocument.frame = NSRect(
      x: 0, y: 0, width: width,
      height: max(
        taskScroll.contentSize.height,
        visible.reduce(0) { $0 + TaskRowView.height($1) + ShelfStyle.taskRowGap } - ShelfStyle.taskRowGap))
    var nextY: CGFloat = 0
    taskEmpty.isHidden = !visible.isEmpty
    taskEmpty.frame = NSRect(x: 8, y: 10, width: width - 16, height: 20)
    // Rows are reused by task so hover and pressed buttons survive progress updates.
    let ids = Set(visible.map(\.id))
    for (id, row) in taskRows where !ids.contains(id) {
      row.removeFromSuperview()
      taskRows[id] = nil
    }
    for job in visible {
      let active = model.activeID == job.id
      let row: TaskRowView
      if let existing = taskRows[job.id] {
        row = existing
      } else {
        row = TaskRowView()
        taskRows[job.id] = row
        taskDocument.addSubview(row)
      }
      row.configure(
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
      row.frame = NSRect(x: 2, y: nextY, width: width - 4, height: TaskRowView.height(job))
      nextY += TaskRowView.height(job) + ShelfStyle.taskRowGap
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
    let users = model.users(of: package)
    if !users.isEmpty { return "\(users.joined(separator: "、")) 正在使用这个模型，不能移动" }
    if !package.movable { return package.issues.first ?? "模型包成员不完整，禁止移动" }
    if model.root(destination) == nil { return "请先选择目标模型库" }
    return nil
  }
  func preview(_ token: String, destination: Int) -> String? {
    guard let (side, p) = parse(token), side != destination, model.online[side],
      model.online[destination], !model.busy(p), p.movable, model.users(of: p).isEmpty,
      let root = model.root(destination)
    else { return nil }
    return "移动 \(p.name)（\(bytesText(Int64(p.size)))）到 \(destination == 0 ? "Mac" : "NAS") · \((root.path as NSString).lastPathComponent)"
  }
  func performDrop(_ token: String, destination: Int) {
    guard preview(token, destination: destination) != nil, let (side, p) = parse(token) else {
      return
    }
    move(p, from: side)
  }
  /// Moves the package, asking first when a running program has probably
  /// loaded it into memory.
  func move(_ p: ModelPackage, from side: Int) {
    let runtimes = side == 0 ? model.loadedBy(p) : []
    if let runtime = runtimes.first {
      let a = NSAlert()
      let all = runtimes.prefix(3).map { "\($0.name)（\(bytesText(Int64($0.footprint)))）" }.joined(separator: "、")
      a.messageText = "“\(p.name)”可能已被 \(runtime.name) 载入内存"
      a.informativeText = "它的文件最近被整个读过，现在还在内存缓存里；正在运行的推理程序：\(all)。现在搬走不影响正在跑的任务，但程序下次加载时会找不到它。"
      a.addButton(withTitle: "取消")
      a.addButton(withTitle: "仍然移动")
      guard a.runModal().rawValue == 1001 else { return }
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
    if let existing = settingsController?.window, existing.isVisible {
      existing.makeKeyAndOrderFront(nil)
      return
    }
    let view = SettingsView(main: self)
    let panel = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 560, height: view.preferredHeight),
      styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
    panel.title = "ModelShelf 设置"
    panel.titlebarAppearsTransparent = true
    panel.titleVisibility = .hidden
    panel.isReleasedWhenClosed = false
    panel.contentView = view
    let controller = NSWindowController(window: panel)
    settingsController = controller
    panel.center()
    controller.showWindow(nil)
  }
  /// Called by the settings window after it changed something.
  func settingsChanged() {
    if let view = settingsController?.window?.contentView as? SettingsView { view.reload() }
  }
  func recoveryPicker() {
    guard model.activeID == nil, !model.operationBusy else {
      alert("有任务或操作正在进行，结束后再查看待恢复记录。")
      return
    }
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
    let recycle = model.config.nasRecycle ?? false
    let a = NSAlert()
    a.alertStyle = .warning
    a.messageText = permanent ? (recycle ? "删除 NAS 上的整个模型包？" : "永久删除 NAS 上的整个模型包？") : "将本地整个模型包移入废纸篓？"
    a.informativeText =
      "位置：\(side==0 ? "Mac":"NAS") · \(root.path)\n模型：\(p.name)\n\(p.members.count) 个文件 · \(bytesText(Int64(p.size)))\n成员路径：\n\(p.spec.paths.joined(separator:"\n"))\n\n"
      + (side == 0 ? (model.loadedBy(p).first.map { "注意：它可能已被 \($0.name) 载入内存，删除后该程序下次加载会找不到它。\n" } ?? "") : "")
      + (permanent ? (recycle ? "NAS 开了回收站时文件会留在那里，否则直接删除。应用不能恢复。" : "不可恢复；NAS 回收站里的副本也会清掉。") : "可从系统废纸篓恢复；废纸篓失败时保留剩余源，不自动永久删除。")
    a.addButton(withTitle: "取消")
    a.addButton(withTitle: permanent ? (recycle ? "确认删除" : "确认永久删除") : "移入废纸篓")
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
      move: { [weak self] in self?.move(p, from: side) },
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
