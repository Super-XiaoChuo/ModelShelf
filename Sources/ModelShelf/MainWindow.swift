import AppKit
import ModelShelfCore
import ModelShelfDesktop
import UserNotifications

final class MainWindow: NSWindowController, NSSearchFieldDelegate {
  let model: Coordinator, rootView = FlippedView(), backdrop = BackdropView(),
    search = NSSearchField(), brandIcon = LedView(),
    heading = label("MODELSHELF", size: 12.5, bold: true),
    notice = label(
      L("校验通过后才删除原文件", "Originals are deleted only after verification"),
      size: ShelfStyle.captionSize, color: .tertiaryLabelColor),
    noticeIcon = NSImageView()
  var panels = [LibraryPanel](), panelKeys = ["", ""], detailsWindows = [NSWindowController]()
  /// Open task details, by task.
  var taskDetailWindows = [String: TaskDetailsWindow]()
  private var taskCountAtLastLayout = -1, locationTabKey = "-"
  /// Free space of each NAS location, for the tabs' tooltips. Read off the
  /// main thread: a share that answers slowly must not stall the window.
  private var locationSpace = [String: (free: UInt64, total: UInt64)](), locationSpaceRead = Date.distantPast,
    readingLocationSpace = false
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
  let taskHeading = label(L("任务", "Tasks"), size: 13.5, bold: true), taskCount = Pill()
  var clearButton: ActionButton!, statsButton: ActionButton!
  private(set) var dashboard: DashboardView!
  private var lastActivity = Date(), idleTimer: Timer?, eventMonitor: Any?
  private var jobStates = [String: JobState]()
  let taskHint = label(
    "", size: ShelfStyle.captionSize, color: .tertiaryLabelColor)
  let taskEmpty = label(L("把模型拖到另一层，就会搬过去。", "Drag a model to the other shelf to move it."), color: .secondaryLabelColor)
  private var taskRows = [String: TaskRowView]()
  var refreshButton: ActionButton!, settingsButton: ActionButton!, connectButton: ActionButton!,
    sortButton: ActionButton!, updatesButton: ActionButton!
  /// The update check; set by the app delegate.
  var updates: UpdateService? {
    didSet { updatesChanged() }
  }
  private var updatesController: NSWindowController?
  private var settingsController: NSWindowController?
  /// "name", "size", "date", "type" or "use"; remembered between launches.
  private var sortKey: String {
    get { UserDefaults.standard.string(forKey: "packageSort") ?? "name" }
    set { UserDefaults.standard.set(newValue, forKey: "packageSort") }
  }
  private var sortReversed: Bool {
    get { UserDefaults.standard.bool(forKey: "packageSortReversed") }
    set { UserDefaults.standard.set(newValue, forKey: "packageSortReversed") }
  }
  /// Show only one category. Not remembered, so a new launch shows everything.
  private var onlyCategory: String? {
    didSet {
      sortButton.title = onlyCategory ?? L("排序", "Sort")
      sortButton.look = onlyCategory == nil ? .soft : .tinted
      layout()
    }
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
    search.placeholderString = L("搜索", "Search")
    search.delegate = self
    search.controlSize = .large
    rootView.addSubview(search)
    refreshButton = ActionButton("", symbol: "arrow.clockwise") { [weak self] in
      self?.model.refresh()
      self?.model.refreshUsage()
    }
    refreshButton.toolTip = L("重新扫描", "Rescan")
    refreshButton.setAccessibilityLabel(L("刷新", "Refresh"))
    settingsButton = ActionButton("", symbol: "gearshape") { [weak self] in self?.settings() }
    settingsButton.toolTip = L("设置", "Settings")
    settingsButton.setAccessibilityLabel(L("设置", "Settings"))
    connectButton = ActionButton(L("连接 NAS", "Connect NAS"), symbol: "network") { [weak self] in self?.connectNAS() }
    sortButton = ActionButton(L("排序", "Sort"), symbol: "arrow.up.arrow.down") { [weak self] in self?.showSortMenu() }
    sortButton.toolTip = L("排序方式", "Sort order")
    updatesButton = ActionButton(L("更新", "Updates"), symbol: "arrow.up.circle") { [weak self] in self?.showUpdates() }
    updatesButton.toolTip = L("模型的新版本和升级建议", "Newer model versions and upgrade advice")
    updatesButton.isHidden = true
    [refreshButton!, settingsButton!, connectButton!, sortButton!, updatesButton!].forEach { rootView.addSubview($0) }
    for side in 0...1 {
      let p = LibraryPanel(
        side: side, choose: { [weak self] in self?.choose(side) },
        register: { [weak self] in self?.register(side) })
      p.drop = { [weak self] token, dest in self?.performDrop(token, destination: dest) }
      p.preview = { [weak self] token, dest in self?.preview(token, destination: dest) }
      p.rejectionReason = { [weak self] token, dest in self?.dropRejection(token, destination: dest) }
      p.selectLocation = { [weak self] id in self?.model.selectRemote(id: id) }
      p.removeLocation = { [weak self] id in self?.confirmRemoveLocation(id) }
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
    clearButton = ActionButton(L("清空", "Clear"), symbol: "trash") { [weak self] in self?.model.clearFinishedJobs() }
    clearButton.toolTip = L("清除已结束的任务记录，不动模型文件", "Clear finished task records; model files are untouched")
    clearButton.setAccessibilityLabel(L("清空任务记录", "Clear task records"))
    for view in [taskHeading, taskCount, taskHint, clearButton] as [NSView] { rootView.addSubview(view) }
    NotificationCenter.default.addObserver(
      self, selector: #selector(layout), name: NSWindow.didResizeNotification, object: window)
    NotificationCenter.default.addObserver(
      self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
    // A share that is mounted or unmounted while the app is open shows up
    // right away instead of at the next manual refresh.
    for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(volumesChanged), name: name, object: nil)
    }
    model.onChange = { [weak self] in self?.refreshUI() }

    model.errorHandler = { [weak self] in self?.alert($0) }
    model.noticeHandler = { [weak self] in self?.alert($0) }
    statsButton = ActionButton("CPU –  MEM –", symbol: "gauge.with.dots.needle.33percent") { [weak self] in
      self?.showDashboard()
    }
    statsButton.toolTip = L("查看状态页", "Show status page")
    statsButton.setAccessibilityLabel(L("打开状态页", "Open status page"))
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
      "CPU \(percentText(s.cpu))  MEM \(percentText(s.memoryTotal > 0 ? Double(s.memoryUsed) / Double(s.memoryTotal) : 0))"
    if statsButton.title != title {
      let old = statsButton.fittingWidth
      statsButton.title = title
      if abs(statsButton.fittingWidth - old) > 0.5 { layout() }
    }
    if dashboardSeen {
      // While the status page is up, keep the list of running programs current.
      model.refreshUsage(cooldown: 10)
      dashboard.needsDisplay = true
    }
  }
  /// The status page is up and can be seen: the window is not covered,
  /// minimised, on another desktop or behind a sleeping display. Only then is
  /// the page kept current (it also comes up by itself when the app is left
  /// alone, and then stays up for as long as nobody touches the app).
  private var dashboardSeen: Bool {
    !dashboard.isHidden && window?.occlusionState.contains(.visible) == true
  }
  @objc private func visibilityChanged() {
    StatsHub.shared.detail = dashboardSeen
    if dashboardSeen { statsChanged() }
  }
  func showDashboard() {
    guard dashboard.isHidden else { return }
    model.refreshUsage()
    dashboard.frame = rootView.bounds
    dashboard.alphaValue = 0
    dashboard.isHidden = false
    StatsHub.shared.detail = dashboardSeen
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
        content.title = L("搬运完成", "Move finished")
        content.body = L("\(job.package.name) 已移到 \(job.sourceSide == 1 ? "Mac" : "NAS")，校验通过。", "\(job.package.name) moved to \(job.sourceSide == 1 ? "Mac" : "NAS") and verified.")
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
    for button in [settingsButton!, refreshButton!, connectButton!, sortButton!, updatesButton!] where !button.isHidden {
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
    taskHeading.frame = NSRect(
      x: inset + 6, y: taskTop, width: ceil(taskHeading.attributedStringValue.size().width) + 6, height: 20)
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
      panel.ledgeView.needsDisplay = true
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
    func reload() {
      panelKeys = ["", ""]
      refreshUI()
    }
    let keys = [
      ("name", L("按名称", "By name")), ("size", L("按大小", "By size")),
      ("date", L("按日期", "By date")), ("type", L("按类型", "By type")),
      ("use", L("使用中优先", "In use first")),
    ]
    for (key, title) in keys {
      let item = ActionItem(title) { [weak self] in
        self?.sortKey = key
        reload()
      }
      item.state = sortKey == key ? .on : .off
      menu.addItem(item)
    }
    menu.addItem(.separator())
    let reversed = ActionItem(L("倒序", "Reversed")) { [weak self] in
      self?.sortReversed.toggle()
      reload()
    }
    reversed.state = sortReversed ? .on : .off
    menu.addItem(reversed)
    // Only show: the categories found on either shelf.
    let all = model.packagesForDisplay(0) + model.packagesForDisplay(1)
    let found = Set(all.map(category)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    if found.count > 1 || onlyCategory != nil {
      menu.addItem(.separator())
      let header = NSMenuItem(title: L("只看", "Show only"), action: nil, keyEquivalent: "")
      header.isEnabled = false
      menu.addItem(header)
      let everything = ActionItem(L("全部", "All")) { [weak self] in
        self?.onlyCategory = nil
        reload()
      }
      everything.state = onlyCategory == nil ? .on : .off
      menu.addItem(everything)
      for name in found {
        let count = all.filter { category($0) == name }.count
        let item = ActionItem("\(name)  (\(count))") { [weak self] in
          self?.onlyCategory = name
          reload()
        }
        item.state = onlyCategory == name ? .on : .off
        menu.addItem(item)
      }
    }
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sortButton.bounds.height + 4), in: sortButton)
  }
  private func sorted(_ packages: [ModelPackage]) -> [ModelPackage] {
    func byName(_ a: ModelPackage, _ b: ModelPackage) -> Bool {
      a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
    let result: [ModelPackage]
    switch sortKey {
    // Largest and newest first, as that is what one usually looks for.
    case "size": result = packages.sorted { $0.size != $1.size ? $0.size > $1.size : byName($0, $1) }
    case "date": result = packages.sorted { $0.modified != $1.modified ? $0.modified > $1.modified : byName($0, $1) }
    case "type":
      result = packages.sorted {
        let a = category($0), b = category($1)
        if a != b { return a.localizedStandardCompare(b) == .orderedAscending }
        if $0.kind != $1.kind { return $0.kind < $1.kind }
        return byName($0, $1)
      }
    case "use":
      // In use first, then those a program may have loaded, then the rest.
      // Uses what the app already knows; nothing is checked more often.
      func rank(_ p: ModelPackage) -> Int {
        !model.users(of: p).isEmpty ? 0 : !model.loadedBy(p).isEmpty ? 1 : 2
      }
      let ranks = Dictionary(uniqueKeysWithValues: packages.map { ($0.id, rank($0)) })
      result = packages.sorted {
        let a = ranks[$0.id] ?? 2, b = ranks[$1.id] ?? 2
        return a != b ? a < b : byName($0, $1)
      }
    default: result = packages.sorted(by: byName)
    }
    return sortReversed ? result.reversed() : result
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
        panel.statusPill.set(L("未配置", "Not set"), .systemGray)
      } else if model.status[side].hasPrefix(L("扫描中", "Scanning")) {
        panel.statusPill.set(L("扫描中", "Scanning"), .systemOrange)
      } else if online {
        panel.statusPill.set(L("已连接", "Connected"), .systemGreen)
      } else {
        panel.statusPill.set(L("未连接", "Offline"), .systemRed)
      }
      panel.statusPill.toolTip = model.status[side]
      panel.pathField.stringValue = root.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? L("未选择文件夹", "No folder selected")
      panel.pathField.toolTip = online ? root.map { tilde($0.path) } : tilde(model.status[side])
      if side == 1 {
        // What was last seen in each location, for the tab's tooltip.
        var counts = UserDefaults.standard.dictionary(forKey: "locationCounts") as? [String: Int] ?? [:]
        if online, let id = root?.id, counts[id] != model.packagesForDisplay(1).count {
          counts[id] = model.packagesForDisplay(1).count
          UserDefaults.standard.set(counts, forKey: "locationCounts")
        }
        // A tab is named after its folder; when two folders share a name,
        // the share and then the server are added to tell them apart.
        let folders = model.remoteLocations.map { ($0.path as NSString).lastPathComponent }
        func tabTitle(_ location: LibraryRoot) -> String {
          let folder = (location.path as NSString).lastPathComponent
          guard folders.filter({ $0 == folder }).count > 1 else { return folder }
          let named = model.remoteLocations.filter { $0.displayName == location.displayName }
          guard named.count > 1, let host = URL(string: "smb:" + location.volume.source)?.host else {
            return location.displayName
          }
          return "\(host) · \(location.displayName)"
        }
        if Date().timeIntervalSince(locationSpaceRead) > 30, !readingLocationSpace {
          readingLocationSpace = true
          let paths = model.remoteLocations.map(\.path)
          DispatchQueue.global(qos: .utility).async { [weak self] in
            var found = [String: (free: UInt64, total: UInt64)]()
            for path in paths { found[path] = volumeSpace(path) }
            DispatchQueue.main.async {
              guard let self else { return }
              self.locationSpace = found
              self.locationSpaceRead = Date()
              self.readingLocationSpace = false
              self.refreshUI()
            }
          }
        }
        let tabs = model.remoteLocations.map { location -> LibraryPanel.LocationTab in
          var lines = [tilde(location.path)]
          if let space = locationSpace[location.path], space.total > 0 {
            lines.append(L("可用 \(bytesText(Int64(space.free))) / \(bytesText(Int64(space.total)))", "\(bytesText(Int64(space.free))) free / \(bytesText(Int64(space.total)))"))
          } else {
            lines.append(L("未连接", "Offline"))
          }
          if let count = counts[location.id] { lines.append(L("上次看到 \(count) 个模型", "\(count) models when last seen")) }
          return LibraryPanel.LocationTab(
            id: location.id, title: tabTitle(location), tip: lines.joined(separator: "\n"),
            current: location.id == root?.id)
        }
        let tabKey = tabs.map { $0.id + $0.title + $0.tip + String($0.current) }.joined()
        if tabKey != locationTabKey {
          locationTabKey = tabKey
          panel.setLocations(tabs)
        }
      }
      if side == 1 {
        let twins = online ? model.twins() : []
        let title = twins.isEmpty ? "" : L("\(twins.count) 个与 Mac 重复 · \(bytesText(Int64(twins.reduce(0) { $0 + $1.copy.size })))",
          "\(twins.count) also on the Mac · \(bytesText(Int64(twins.reduce(0) { $0 + $1.copy.size })))")
        if panel.duplicatesButton.title != title || panel.duplicatesButton.isHidden != twins.isEmpty {
          panel.duplicatesButton.title = title
          panel.duplicatesButton.isHidden = twins.isEmpty
          panel.duplicatesButton.toolTip = L("搬回 Mac 时保留在 NAS 上的同一份文件。点这里可以删掉 NAS 上的，腾出空间。", "Files kept on the NAS when the models were brought back. Click to delete the NAS copies and free space.")
          panel.removeDuplicates = { [weak self] in self?.confirmDeleteNASCopies() }
          panel.needsLayout = true
        }
      }
      let shown = model.packagesForDisplay(side)
      if let v = model.volumes[side], online {
        panel.capacityField.stringValue =
          L("可用 \(bytesText(Int64(v.available)))", "\(bytesText(Int64(v.available))) free")
          + (v.total == 0 ? "" : " / \(bytesText(Int64(v.total)))")
        let used = v.total == 0 ? 0 : 1 - Double(v.available) / Double(v.total)
        panel.capacityBar.fraction = used
        panel.capacityBar.color =
          used > 0.92 ? .systemRed : (used > 0.8 ? .systemOrange : .secondaryLabelColor)
      } else {
        panel.capacityField.stringValue = ""
        panel.capacityBar.fraction = 0
      }
      panel.capacityField.toolTip = model.status[side]
      panel.countField.stringValue =
        root == nil
        ? ""
        : (shown.isEmpty
          ? L("空", "Empty")
          : L("\(shown.count) 个 · \(bytesText(Int64(shown.reduce(0) { $0 + $1.size })))", "\(shown.count) \(shown.count == 1 ? "model" : "models") · \(bytesText(Int64(shown.reduce(0) { $0 + $1.size })))"))
      let q = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      // Moves that ended a moment ago, for the pull-out and push-in effects.
      let fresh = model.jobs.filter { $0.state == .completed && Date().timeIntervalSince($0.updated) < 4 }
      // What a finished move took away is gone, even before the next scan says so.
      let gone = Set(fresh.filter { $0.source.id == root?.id && $0.keptSource != true }.map(\.package.id))
      let filtered = sorted(
        shown.filter {
          (q.isEmpty || $0.name.localizedCaseInsensitiveContains(q))
            && (onlyCategory == nil || category($0) == onlyCategory) && !gone.contains($0.id)
        })
      // Copy progress on the two outlines of a package that is being moved.
      // Known before the shelf is redrawn, so that it can tell a module in
      // transit from one that stands in its slot.
      func applyProgress(_ cards: [CardView]) {
        for card in cards {
          let job = model.jobs.first {
            !$0.state.terminal && $0.package.id == card.package.id
              && ($0.source.id == root?.id || $0.destination.id == root?.id)
          }
          if let job, !job.published {
            card.setProgress(
              Double(job.completedBytes) / Double(max(1, job.package.size)), color: tone(job).color)
          } else if let job, model.activeID == job.id {
            // Placed; the originals are being removed. Still on its way out.
            card.setProgress(1, color: tone(job).color)
          } else {
            card.setProgress(nil)
          }
        }
      }
      // Moves into this library. One that is in place keeps its slot until the
      // next reading of the library shows the model itself, so that it never
      // vanishes in between.
      let landed = Set(shown.map(\.name))
      let incoming = model.jobs.filter { job in
        guard job.destination.id == root?.id, q.isEmpty || job.package.name.localizedCaseInsensitiveContains(q) else {
          return false
        }
        if !job.state.terminal && !job.published { return true }
        let placed = (job.published && !job.state.terminal) || fresh.contains { $0.id == job.id }
        return placed && !landed.contains((job.targetName as NSString).lastPathComponent)
      }
      // "Also on the NAS" and "new version" after the state of a card.
      var badges = [String: String]()
      var flags = Set<String>()
      for p in filtered where online {
        var badge = ""
        if model.twin(of: p, side: side) != nil {
          badge += side == 0 ? L(" · NAS 也有", " · also on the NAS") : L(" · Mac 上也有", " · also on the Mac")
        }
        if let updates {
          let findings = updates.findings(for: p)
          if findings.contains(where: \.certain), let advice = updates.advice(for: p, side: side), advice.level != .skip {
            badge += L(" · 有新版本", " · new version")
            flags.insert(p.id)
          } else if let next = findings.first(where: { $0.kind == .newGeneration }),
            let advice = updates.generationAdvice(for: p, side: side), advice.level != .skip
          {
            let name = String(next.repo.split(separator: "/").last ?? "")
            badge += L(" · 有新一代：\(name)（值得一看）", " · newer generation: \(name) (worth a look)")
            flags.insert(p.id)
          }
        }
        if !badge.isEmpty { badges[p.id] = badge }
      }
      let key =
        badges.sorted { $0.key < $1.key }.map { $0.key + $0.value }.joined() +
        filtered.map { $0.id + String($0.size) + $0.issues.joined() }.joined()
        + incoming.map { $0.id + $0.state.rawValue }.joined()
        + model.jobs.map { $0.id + $0.state.rawValue + $0.displayStateLabel(active: model.activeID == $0.id) }.joined() + String(online) + String(model.online[1 - side])
        + String(model.operationBusy) + q + (root?.id ?? "") + sortKey + String(sortReversed) + (onlyCategory ?? "")
        + gone.sorted().joined() + (model.activeID ?? "")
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
          let own = p.issues.first.map(coreText) ?? L("完整", "Complete")
          let users = job == nil ? model.users(of: p) : []
          let loaded = job == nil && side == 0 && users.isEmpty ? model.loadedBy(p).first?.name : nil
          let phase =
            !online
            ? L("离线", "Offline")
            : bystander
              ? (p.issues.isEmpty ? L("同名任务进行中", "Same-name task running") : L("\(own) · 同名任务进行中", "\(own) · same-name task running"))
              : job.map { $0.displayStateLabel(active: model.activeID == $0.id) }
                ?? (!users.isEmpty
                  ? L("\(users.joined(separator: "、")) 使用中", "\(users.joined(separator: ", ")) in use")
                  : (p.issues.first.map(coreText) ?? (loaded.map { L("可能 \($0)", "Maybe \($0)") } ?? L("可移动", "Ready"))))
          let state = phase + (cleanup == nil ? "" : L(" · 原文件待删除", " · originals pending deletion"))
            + (job == nil ? badges[p.id] ?? "" : "")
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
          card.flagged = job == nil && flags.contains(p.id)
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
            state: L("接收中 · \(j.displayStateLabel(active: model.activeID == j.id))", "Receiving · \(j.displayStateLabel(active: model.activeID == j.id))"),
            tone: tone(j),
            enabled: false, details: { [weak self] in self?.taskDetails(j.id) }, delete: {}, move: {})
          slot.receiving = true
          slot.arrival = (active: model.activeID == j.id, done: j.published || j.state == .completed)
          cards.append(slot)
        }
        // An outline waits where the module will stand once it has arrived.
        let places = Dictionary(
          sorted(cards.map(\.package)).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        cards.sort { (places[$0.package.id] ?? 0) < (places[$1.package.id] ?? 0) }
        applyProgress(cards)
        let message: String, symbol: String
        if root == nil {
          message = side == 0 ? L("选择放模型的文件夹", "Choose the folder that holds your models") : L("先连接 NAS，再选择放模型的文件夹", "Connect the NAS, then choose the folder that holds your models")
          symbol = side == 0 ? "laptopcomputer" : "externaldrive.badge.plus"
        } else if !online {
          message = model.status[side]
          symbol = "wifi.slash"
        } else if q.isEmpty, let only = onlyCategory, !shown.isEmpty {
          message = L("这里没有“\(only)”", "No “\(only)” here")
          symbol = "line.3.horizontal.decrease.circle"
        } else if q.isEmpty {
          message = L("这里还没有模型", "No models here yet")
          symbol = "tray"
        } else {
          message = L("没有找到“\(q)”", "No match for “\(q)”")
          symbol = "magnifyingglass"
        }
        panel.arrivedNames = Set(
          fresh.filter { $0.destination.id == root?.id }.map { ($0.targetName as NSString).lastPathComponent })
        panel.departedIDs = Set(fresh.filter { $0.source.id == root?.id && $0.keptSource != true }.map(\.package.id))
        panel.replaceCards(cards, message: message, symbol: symbol, offerChoose: root == nil)
      }
      applyProgress(panel.cards)
      // The arrival state is fixed when the shelf is drawn; progress and task state may move on.
      for card in panel.cards where card.receiving {
        if let job = model.jobs.first(where: { $0.destination.id == root?.id && $0.package.name == card.package.name && (!$0.state.terminal || $0.state == .completed) }) {
          card.arrival = (active: model.activeID == job.id, done: job.published || job.state == .completed)
        }
      }
      panel.syncStages()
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
      pending.isEmpty ? L("空闲", "Idle") : running ? L("\(pending.count) 个进行中", "\(pending.count) running") : L("\(pending.count) 个待处理", "\(pending.count) waiting"),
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
        verifyEstimate: model.verifyEstimate(for: job),
        details: { [weak self] in self?.taskDetails(job.id) },
        pauseOrResume: { [weak self] in
          if active { self?.model.pause(job) } else { self?.model.resume(job) }
        },
        cancel: { [weak self] in self?.model.cancel(job) },
        rename: { [weak self] in self?.rename(job) })
      row.frame = NSRect(x: 2, y: nextY, width: width - 4, height: TaskRowView.height(job))
      nextY += TaskRowView.height(job) + ShelfStyle.taskRowGap
    }
    // Open task details follow their task.
    for (id, window) in taskDetailWindows {
      if let job = model.jobs.first(where: { $0.id == id }) {
        window.update(job, active: model.activeID == id, direction: direction(of: job))
      }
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
    guard let (side, package) = parse(token) else { return L("模型有变化，请刷新后再试", "The model changed; refresh and try again") }
    if side == destination { return L("已在这一侧", "Already on this side") }
    if !model.online[side] || !model.online[destination] { return L("有一侧未连接", "One side is offline") }
    if model.busy(package) { return L("这个模型已有任务在进行", "This model already has a task") }
    let users = model.users(of: package)
    if !users.isEmpty { return L("\(users.joined(separator: "、")) 正在使用，不能移动", "In use by \(users.joined(separator: ", ")); cannot move") }
    if !package.movable { return package.issues.first.map(coreText) ?? L("文件不完整，不能移动", "Files incomplete; cannot move") }
    if model.root(destination) == nil { return L("请先选择另一侧的文件夹", "Choose a folder on the other side first") }
    return nil
  }
  func preview(_ token: String, destination: Int) -> String? {
    guard let (side, p) = parse(token), side != destination, model.online[side],
      model.online[destination], !model.busy(p), p.movable, model.users(of: p).isEmpty,
      model.root(destination) != nil
    else { return nil }
    return L("移到 \(destination == 0 ? "Mac" : "NAS")", "Move to \(destination == 0 ? "Mac" : "NAS")")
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
      a.messageText = L("\(runtime.name) 可能正在使用“\(p.name)”", "\(runtime.name) may be using “\(p.name)”")
      a.informativeText = L("搬走不影响正在跑的任务，但 \(all) 下次加载会找不到它。", "Moving it will not affect the running job, but \(all) will not find it on the next load.")
      a.addButton(withTitle: L("取消", "Cancel"))
      a.addButton(withTitle: L("仍然移动", "Move Anyway"))
      guard a.runModal().rawValue == 1001 else { return }
    }
    model.enqueue(p, from: side)
  }
  func confirmRemoveLocation(_ id: String) {
    guard let location = model.remoteLocations.first(where: { $0.id == id }) else { return }
    let a = NSAlert()
    a.messageText = L("移除这个位置？", "Remove this location?")
    a.informativeText = tilde(L("\(location.path)\n\nNAS 上的文件不受影响。", "\(location.path)\n\nFiles on the NAS are not affected."))
    a.addButton(withTitle: L("移除位置", "Remove Location"))
    a.addButton(withTitle: L("取消", "Cancel"))
    if a.runModal() == .alertFirstButtonReturn { model.removeRemote(id: id) }
  }
  func choose(_ side: Int, from start: URL? = nil) {
    let dialog = NSOpenPanel()
    dialog.title = side == 0 ? L("选择 Mac 上放模型的文件夹", "Choose the model folder on this Mac") : L("选择 NAS 上放模型的文件夹", "Choose the model folder on the NAS")
    dialog.canChooseDirectories = true
    dialog.canChooseFiles = false
    dialog.canCreateDirectories = true
    if let start { dialog.directoryURL = start }
    guard dialog.runModal() == .OK, let url = dialog.url else { return }
    // Every folder in the chosen folder becomes a model on the shelf, so the
    // top of a share or disk would put everything else there on it too.
    guard (try? url.resourceValues(forKeys: [.isVolumeKey]).isVolume) == true else {
      model.configure(side, path: url.path)
      return
    }
    let a = NSAlert()
    a.messageText = side == 0 ? L("这是整个磁盘的最上层", "This is the top of the whole disk") : L("这是整个共享的最上层", "This is the top of the whole share")
    a.informativeText = L("ModelShelf 会把所选文件夹里的每个文件夹都当成一个模型，摆在架子上，这里的其他文件也会出现。建议在里面新建一个只放模型的文件夹（比如“AI Models”），再选择它。", "ModelShelf shows every folder inside the chosen folder as a model, so everything else here would show up too. Make a folder just for models inside it (for example “AI Models”) and choose that instead.")
    a.addButton(withTitle: L("重新选择", "Choose Again"))
    a.addButton(withTitle: L("仍然使用", "Use Anyway"))
    if a.runModal() == .alertFirstButtonReturn {
      choose(side, from: url)
    } else {
      model.configure(side, path: url.path, checkContents: false)
    }
  }
  func register(_ side: Int) {
    guard let root = model.root(side) else {
      choose(side)
      return
    }
    let p = NSOpenPanel()
    p.title = L("选择一个文件夹，或同一文件夹里的几个文件", "Choose a folder, or several files in one folder")
    p.directoryURL = URL(fileURLWithPath: root.path)
    p.canChooseDirectories = true
    p.canChooseFiles = true
    p.allowsMultipleSelection = true
    p.canCreateDirectories = false
    guard p.runModal() == .OK, !p.urls.isEmpty else { return }
    let defaultName = p.urls.count == 1 ? p.urls[0].lastPathComponent : L("新模型", "New Model")
    let alert = NSAlert()
    alert.messageText = L("添加为一个模型", "Add as one model")
    alert.informativeText = L("已选 \(p.urls.count) 项。请确认权重、配置等相关文件都选上了。", "\(p.urls.count) selected. Make sure weights, config and related files are all included.")
    let field = NSTextField(string: defaultName)
    field.frame = NSRect(x: 0, y: 0, width: 420, height: 26)
    alert.accessoryView = field
    alert.addButton(withTitle: L("添加", "Add"))
    alert.addButton(withTitle: L("取消", "Cancel"))
    if alert.runModal() == .alertFirstButtonReturn {
      model.register(p.urls.map(\.path), name: field.stringValue, side: side)
    }
  }
  /// The update check found something or started or finished checking.
  func updatesChanged() {
    let count = updates?.newsCount ?? 0
    let checking = updates?.checking ?? false
    let title = checking ? L("检查中", "Checking") : (count > 0 ? L("更新 \(count)", "Updates \(count)") : L("更新", "Updates"))
    let hidden = updates == nil || (count == 0 && !checking && updatesController?.window?.isVisible != true)
    if updatesButton.title != title || updatesButton.isHidden != hidden {
      updatesButton.title = title
      updatesButton.isHidden = hidden
      updatesButton.look = count > 0 ? .tinted : .soft
      layout()
    }
    (updatesController?.window?.contentView as? UpdatesView)?.reload()
    panelKeys = ["", ""]
    refreshUI()
    (NSApp.delegate as? AppDelegate)?.menuBar?.update()
  }
  func showUpdates() {
    guard let updates else { return }
    if let existing = updatesController?.window, existing.isVisible {
      (existing.contentView as? UpdatesView)?.reload()
      existing.makeKeyAndOrderFront(nil)
      return
    }
    let view = UpdatesView(main: self, updates: updates)
    let panel = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 720, height: 640),
      styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    panel.title = L("模型更新", "Model Updates")
    panel.titlebarAppearsTransparent = true
    panel.isReleasedWhenClosed = false
    panel.minSize = NSSize(width: 720, height: 360)
    panel.contentView = view
    let controller = NSWindowController(window: panel)
    updatesController = controller
    panel.center()
    controller.showWindow(nil)
  }
  /// The details window's line about where a model came from, whether a
  /// newer version is known, and whether the other side has the same files.
  func sourceText(_ p: ModelPackage, side: Int) -> String {
    var parts = [String]()
    if let copy = model.twin(of: p, side: side) {
      let f = DateFormatter()
      f.dateFormat = "yyyy-MM-dd"
      let day = f.string(from: copy.created)
      parts.append(side == 0
        ? L("NAS 上有同一份：\(day) 搬回时核对过 SHA-256，之后两边的大小和修改时间都没变", "The NAS has the same files: SHA-256 checked when brought back on \(day), sizes and times unchanged since")
        : L("Mac 上有同一份：\(day) 搬回时核对过 SHA-256，之后两边的大小和修改时间都没变", "The Mac has the same files: SHA-256 checked when brought back on \(day), sizes and times unchanged since"))
    } else if model.staleCopy(of: p, side: side) != nil {
      parts.append(L("另一边同名的那份是搬回时保留的，但之后有文件变了；点“核对两边”确认是否还相同", "The same-named copy on the other side was kept when it was brought back, but files changed since; click Check Both Sides to see whether it is still the same"))
    }
    if let updates, let source = updates.source(for: p) {
      var line = L("来源：", "Source: ") + source.repo
      if let commit = source.commit { line += L(" · 本地版本 ", " · local version ") + String(commit.prefix(7)) }
      if source.how == "manual" { line += L("（手动设置）", " (set by hand)") }
      let findings = updates.findings(for: p)
      if let news = findings.first(where: { $0.isNews && $0.kind != .newGeneration }) {
        line += " · " + (news.certain ? L("有新版本", "newer version available") : L("可能有新版本", "maybe a newer version"))
      } else if findings.contains(where: \.unsure) {
        line += L(" · 只能按大小比较，看不出是否最新", " · only sizes could be compared; cannot tell if it is the latest")
      } else if let branch = findings.first(where: { $0.comparedBy == "branch" })?.files.first {
        line += L(" · 是 \(branch) 分支的最新版本", " · latest on the \(branch) branch")
      } else if findings.contains(where: { $0.kind == .current || $0.kind == .docsOnly }) {
        line += L(" · 已是最新", " · up to date")
      }
      if source.how == "manual" && source.verified != true { line += L(" · 来源未核实", " · source not verified") }
      parts.append(line)
    } else if updates != nil {
      parts.append(L("来源：未知", "Source: unknown"))
    }
    // The model it was made from, and whether a newer generation is out.
    if let updates {
      let findings = updates.findings(for: p)
      if let next = findings.first(where: { $0.kind == .newGeneration }), let from = next.generation?.from.repo {
        parts.append(L("上游：\(from) · 有新一代：\(next.repo)", "Made from \(from) · newer generation: \(next.repo)"))
      } else if let latest = findings.first(where: { $0.kind == .latestGeneration }) {
        parts.append(L("上游：\(latest.repo) · 还是最新一代", "Made from \(latest.repo) · still the latest generation"))
      }
    }
    return parts.joined(separator: "\n")
  }
  /// Asks which Hugging Face repository a model came from.
  func askSource(_ package: ModelPackage, side: Int) {
    guard let updates else { return }
    let a = NSAlert()
    a.messageText = L("“\(package.name)”来自哪个 Hugging Face 仓库？", "Which Hugging Face repository is “\(package.name)” from?")
    a.informativeText = L("填 org/name，或粘贴 huggingface.co 上的链接。文件夹里有下载记录时，会核对这个仓库里有没有那个提交。", "Type org/name or paste a huggingface.co link. When the folder has a download record, the repository is checked for that commit.")
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
    field.placeholderString = "org/name"
    field.stringValue = updates.source(for: package)?.repo ?? ""
    a.accessoryView = field
    a.addButton(withTitle: L("保存", "Save"))
    a.addButton(withTitle: L("取消", "Cancel"))
    a.window.initialFirstResponder = field
    guard a.runModal() == .alertFirstButtonReturn else { return }
    updates.setSource(package, side: side, repo: field.stringValue) { [weak self] result in
      switch result {
      case .success(let source):
        self?.alert(source.verified == true
          ? L("已记下：\(source.repo)，本地文件和这个仓库对得上。下次检查时会查它有没有新版本。", "Saved: \(source.repo); the local files match this repository. The next check looks for newer versions of it.")
          : L("已记下：\(source.repo)。不过本地文件和这个仓库的最新版本还没对上，所以只会提示新版本，不会给原地更新的命令。", "Saved: \(source.repo). The local files do not match the repository's latest version yet, so newer versions are shown but no in-place update command is given."))
      case .failure(let error): self?.alert(error.localizedDescription)
      }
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
    panel.title = L("设置", "Settings")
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
      alert(L("有任务在进行，结束后再看。", "A task is running; try again when it finishes."))
      return
    }
    model.loadRecoveryRecords { [weak self] records in
      guard let self else { return }
      guard !records.isEmpty else { self.alert(L("没有待恢复记录。", "Nothing to restore.")); return }
      let entries = Array(records.reversed())
      let dialog = NSAlert()
      dialog.messageText = L("选择要恢复的模型", "Choose a model to restore")
      dialog.informativeText = L("恢复前会再核对一遍文件。", "Files are checked again before restoring.")
      let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 560, height: 28))
      let menu = NSMenu(title: L("待恢复记录", "Restorable deletions"))
      menu.autoenablesItems = false
      picker.menu = menu
      for record in entries {
        // addItem(withTitle:) coalesces identical titles. Persisted IDs must
        // remain the selection authority even for repeated deletions of a name.
        let item = NSMenuItem(title: "\(record.package.name) · \(tilde(record.root.path)) · \(record.id.prefix(4))",
          action: nil, keyEquivalent: "")
        item.representedObject = record.id
        item.toolTip = tilde("\(record.id)\n\(record.root.path)\n\(record.recoverySummary)")
        menu.addItem(item)
      }
      picker.selectItem(at: 0)
      picker.setAccessibilityLabel(L("待恢复的模型", "Model to restore"))
      dialog.accessoryView = picker
      dialog.addButton(withTitle: L("恢复", "Restore"))
      dialog.addButton(withTitle: L("取消", "Cancel"))
      guard dialog.runModal() == .alertFirstButtonReturn,
        let selectedID = picker.selectedItem?.representedObject as? String,
        entries.contains(where: { $0.id == selectedID }) else { return }
      self.model.restoreRecord(id: selectedID)
    }
  }
  func connectNAS() {
    let a = NSAlert()
    a.messageText = L("连接 NAS", "Connect NAS")
    a.informativeText = L("输入 smb://服务器/共享，密码由系统处理。", "Enter smb://server/share. macOS handles the password.")
    let field = NSTextField(string: model.config.smbURL)
    field.placeholderString = "smb://nas/Models"
    field.frame = NSRect(x: 0, y: 0, width: 440, height: 26)
    a.accessoryView = field
    a.addButton(withTitle: L("连接", "Connect"))
    a.addButton(withTitle: L("取消", "Cancel"))
    guard a.runModal() == .alertFirstButtonReturn else { return }
    guard let u = URL(string: field.stringValue), u.scheme == "smb", u.host != nil, u.user == nil,
      u.password == nil, u.query == nil
    else {
      alert(L("地址格式：smb://服务器/共享，不带用户名和密码。", "Use the form smb://server/share, without user name or password."))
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
      alert(L("这个任务快完成了，不能改名。请先核对结果。", "This task is nearly done and cannot be renamed. Check the result first."))
      return
    }
    let a = NSAlert()
    a.messageText = L("改名后移动", "Rename and move")
    a.informativeText = L("只改目标文件夹的名字，不会覆盖已有的同名模型。", "Only the destination folder is renamed; an existing model with the same name is never overwritten.")
    let f = NSTextField(string: (job.targetName as NSString).lastPathComponent + L("-副本", "-copy"))
    f.frame = NSRect(x: 0, y: 0, width: 420, height: 26)
    a.accessoryView = f
    a.addButton(withTitle: L("改名并继续", "Rename and Continue"))
    a.addButton(withTitle: L("取消", "Cancel"))
    if a.runModal() == .alertFirstButtonReturn {
      // Only the model's own name changes; it stays in the same folders.
      model.resume(job, targetName: join(parentPath(job.targetName), f.stringValue))
    }
  }
  func confirmDelete(_ p: ModelPackage, side: Int) {
    guard let root = model.root(side) else { return }
    let permanent = side == 1
    let recycle = model.config.nasRecycle ?? false
    let a = NSAlert()
    a.alertStyle = .warning
    a.messageText = permanent ? (recycle ? L("删除 NAS 上的这个模型？", "Delete this model from the NAS?") : L("永久删除 NAS 上的这个模型？", "Permanently delete this model from the NAS?")) : L("把这个模型移入废纸篓？", "Move this model to the Trash?")
    a.informativeText = tilde(
      L("\(p.name) · \(p.members.count) 个文件 · \(bytesText(Int64(p.size)))\n\(root.path)\n\(p.spec.paths.joined(separator:"\n"))\n\n", "\(p.name) · \(p.members.count) files · \(bytesText(Int64(p.size)))\n\(root.path)\n\(p.spec.paths.joined(separator:"\n"))\n\n")
      + (side == 0 ? (model.loadedBy(p).first.map { L("\($0.name) 可能正在使用它。\n", "\($0.name) may be using it.\n") } ?? "") : "")
      + (model.twin(of: p, side: side) == nil ? "" : (side == 0
        ? L("NAS 上还有同名同大小的一份（搬回时核对过 SHA-256，之后没变过）。想放回 NAS 的话，拖过去更稳：会先把 NAS 上的完整读一遍再删 Mac 上的。\n", "The NAS still has a copy with the same names and sizes (SHA-256 checked when brought back, unchanged since). To put it back on the NAS, drag it there instead: the NAS copy is read in full before the Mac copy is deleted.\n")
        : L("Mac 上还有同名同大小的一份（搬回时核对过 SHA-256，之后没变过）。\n", "The Mac still has a copy with the same names and sizes (SHA-256 checked when brought back, unchanged since).\n")))
      + (permanent ? (recycle ? L("NAS 开了回收站就留在那里，否则直接删除。", "Kept in the NAS recycle bin if it is enabled; otherwise deleted.") : L("不可恢复，NAS 回收站里的也会清掉。", "Cannot be undone; the copy in the NAS recycle bin is removed too.")) : L("可从废纸篓恢复。", "Can be restored from the Trash.")))
    a.addButton(withTitle: L("取消", "Cancel"))
    a.addButton(withTitle: permanent ? (recycle ? L("删除", "Delete") : L("永久删除", "Delete Permanently")) : L("移入废纸篓", "Move to Trash"))
    if a.runModal().rawValue == 1001 { model.delete(p, side: side, permanent: permanent) }
  }
  func confirmDeleteNASCopies() {
    let twins = model.twins()
    guard !twins.isEmpty else { return }
    let total = twins.reduce(UInt64(0)) { $0 + $1.copy.size }
    let a = NSAlert()
    a.alertStyle = .warning
    a.messageText = L("删除 NAS 上与 Mac 重复的 \(twins.count) 个副本？", "Delete the \(twins.count) NAS copies that are also on the Mac?")
    a.informativeText = tilde(
      twins.map { "\($0.nas.name) · \(bytesText(Int64($0.copy.size)))" }.joined(separator: "\n")
        + L("\n\n共 \(bytesText(Int64(total)))。删除前会把 Mac 上的每个文件重新算一遍 SHA-256，与记录一致才删 NAS 上的；Mac 上的不动。NAS 上的文件在删除时也会逐个核对，大模型可能要几分钟。", "\n\n\(bytesText(Int64(total))) in all. Before deleting, every Mac file is hashed again and must match the record; the Mac copies are left alone. The NAS files are also checked one by one as they are deleted, which can take minutes for large models.")
        + ((model.config.nasRecycle ?? false) ? L("NAS 开了回收站就留在那里。", " Kept in the NAS recycle bin if it is enabled.") : L("NAS 回收站里的也会清掉。", " The copies in the NAS recycle bin are removed too.")))
    a.addButton(withTitle: L("取消", "Cancel"))
    a.addButton(withTitle: L("删除 NAS 上的", "Delete NAS Copies"))
    if a.runModal().rawValue == 1001 { model.deleteNASCopies(twins.map(\.mac.target)) }
  }
  func details(_ p: ModelPackage, side: Int) {
    let cleanup = model.sourceCleanupJob(for: p)
    let recorded = cleanup == nil ? "" : L("原文件删除中\n", "Deleting originals\n")
    let content = MemberDetailsView(
      package: p,
      locationText:
        tilde(recorded + "\(side == 0 ? "Mac" : "NAS")：\(model.root(side)?.path ?? "") / \(p.spec.paths.joined(separator: ", "))"),
      side: side, enabled: model.online[side] && !model.busy(p) && p.movable,
      sourceText: sourceText(p, side: side),
      setSource: updates == nil ? nil : { [weak self] in self?.askSource(p, side: side) },
      recheck: model.staleCopy(of: p, side: side) == nil ? nil : { [weak self] in self?.model.recheckCopy(p, side: side) },
      move: { [weak self] in self?.move(p, from: side) },
      delete: { [weak self] in self?.confirmDelete(p, side: side) })
    if let cleanup {
      let notice = L("这是原来的全部文件，已删除 \(cleanup.cleaned.count)/\(cleanup.package.members.count)。", "These are all the original files; \(cleanup.cleaned.count)/\(cleanup.package.members.count) deleted.")
      content.integrity.stringValue = notice
      content.integrity.toolTip = notice
      content.integrity.textColor = .systemOrange
    }
    let detail = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 680),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    detail.title = p.name
    detail.minSize = NSSize(width: 720, height: 560)
    detail.contentView = content
    let controller = NSWindowController(window: detail)
    detailsWindows.append(controller)
    detail.center()
    controller.showWindow(nil)
  }
  /// Opens (or brings forward) the details of a task.
  func taskDetails(_ id: String) {
    guard let job = model.jobs.first(where: { $0.id == id }) else { return }
    let window = taskDetailWindows[id] ?? {
      let made = TaskDetailsWindow(job: job)
      made.onClose = { [weak self] in self?.taskDetailWindows[id] = nil }
      taskDetailWindows[id] = made
      return made
    }()
    window.show(job, active: model.activeID == id, direction: direction(of: job))
    window.window?.makeKeyAndOrderFront(nil)
  }
  private func direction(of job: TransferJob) -> String {
    job.direction(localID: model.config.local?.id, remoteID: model.config.remote?.id)
  }
  func alert(_ text: String) {
    let a = NSAlert()
    a.messageText = "ModelShelf"
    a.informativeText = tilde(text)
    a.addButton(withTitle: L("好", "OK"))
    a.runModal()
  }
}
