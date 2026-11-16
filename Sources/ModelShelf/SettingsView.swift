import AppKit
import ModelShelfCore

/// Settings window: library locations, verification strength, recovery.
final class SettingsView: FlippedView {
  private weak var main: MainWindow?
  private(set) var preferredHeight: CGFloat = 400
  private let width: CGFloat = 560, inset: CGFloat = 24
  init(main: MainWindow) {
    self.main = main
    super.init(frame: NSRect(x: 0, y: 0, width: 560, height: 400))
    reload()
  }
  required init?(coder: NSCoder) { fatalError() }

  private func section(_ title: String, _ y: inout CGFloat) {
    let field = label(title, size: 12, bold: true, color: .secondaryLabelColor)
    field.frame = NSRect(x: inset, y: y, width: width - inset * 2, height: 16)
    addSubview(field)
    y += 24
  }
  private func note(_ text: String, _ y: inout CGFloat, indent: CGFloat = 0) {
    let field = multilineLabel(text, size: ShelfStyle.captionSize, lines: 6, color: .secondaryLabelColor)
    let w = width - inset * 2 - indent
    field.preferredMaxLayoutWidth = w
    let h = ceil(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: w, height: 400)).height ?? 32)
    field.frame = NSRect(x: inset + indent, y: y, width: w, height: h)
    addSubview(field)
    y += h + 10
  }
  /// One location row inside a rounded group.
  private func row(
    _ group: SurfaceView, _ index: Int, tile: (NSColor, NSColor, String), title: String,
    path: String, current: Bool, buttons: [ActionButton]
  ) {
    let y = CGFloat(index) * 52
    let w = group.bounds.width
    let icon = IconTile()
    icon.set(tile.0, tile.1, tile.2)
    icon.frame = NSRect(x: 12, y: y + 11, width: 30, height: 30)
    group.addSubview(icon)
    var right = w - 10
    for button in buttons {
      let bw = button.fittingWidth
      button.frame = NSRect(x: right - bw, y: y + 13, width: bw, height: 26)
      group.addSubview(button)
      right -= bw + 6
    }
    let name = label(title, size: 13, bold: true)
    name.lineBreakMode = .byTruncatingMiddle
    name.toolTip = title
    let nameWidth = min(ceil(name.attributedStringValue.size().width) + 6, right - 60 - 60)
    name.frame = NSRect(x: 52, y: y + 8, width: nameWidth, height: 18)
    group.addSubview(name)
    if current {
      let pill = Pill()
      pill.showsDot = false
      pill.set("当前", ShelfStyle.accent)
      pill.frame = NSRect(x: name.frame.maxX + 6, y: y + 8, width: pill.fittingWidth, height: 18)
      group.addSubview(pill)
    }
    let detail = label(path, size: ShelfStyle.captionSize, color: .secondaryLabelColor)
    detail.lineBreakMode = .byTruncatingMiddle
    detail.toolTip = path
    detail.frame = NSRect(x: 52, y: y + 28, width: right - 60, height: 15)
    group.addSubview(detail)
    if index > 0 {
      let line = SurfaceView(frame: NSRect(x: 52, y: y, width: w - 52, height: 1))
      line.fill = ShelfStyle.hairline
      group.addSubview(line)
    }
  }
  private var shown = ""
  private func signature() -> String {
    guard let model = main?.model else { return "" }
    return ([model.config.local?.path ?? "", model.root(1)?.id ?? "",
      "\(model.config.strictRecheck ?? false)"] + model.remoteLocations.map { $0.id + $0.path })
      .joined(separator: "|")
  }
  /// Configuration changes land asynchronously; the main window calls this on
  /// every model refresh so the list never shows a stale set of locations.
  func reloadIfChanged() { if signature() != shown { reload() } }
  func reload() {
    subviews.forEach { $0.removeFromSuperview() }
    guard let main else { return }
    let model = main.model
    shown = signature()
    var y: CGFloat = 20
    section("模型库位置", &y)
    let locations = model.remoteLocations
    let rows = 1 + max(1, locations.count)
    let group = SurfaceView(
      frame: NSRect(x: inset, y: y, width: width - inset * 2, height: CGFloat(rows) * 52))
    group.radius = 12
    group.fill = ShelfStyle.surface
    group.stroke = ShelfStyle.hairline
    addSubview(group)
    row(
      group, 0, tile: (.systemBlue, .systemIndigo, "laptopcomputer"), title: "Mac 模型库",
      path: model.config.local?.path ?? "尚未选择", current: false,
      buttons: [
        ActionButton(model.config.local == nil ? "选择…" : "更改…") { [weak main] in
          main?.choose(0)
          main?.settingsChanged()
        }
      ])
    if locations.isEmpty {
      row(
        group, 1, tile: (.systemTeal, .systemBlue, "externaldrive.fill"), title: "NAS 位置",
        path: "尚未添加；先在访达连接 NAS 共享", current: false, buttons: [])
    }
    let currentID = model.root(1)?.id
    for (i, location) in locations.enumerated() {
      var buttons = [ActionButton]()
      if location.id != currentID {
        buttons.append(
          ActionButton("移除", look: .danger) { [weak main] in
            let a = NSAlert()
            a.messageText = "不再显示这个 NAS 位置？"
            a.informativeText = "\(location.path)\n\n只移除 ModelShelf 里保存的位置，NAS 上的文件不会被改动或删除。"
            a.addButton(withTitle: "移除位置")
            a.addButton(withTitle: "取消")
            if a.runModal() == .alertFirstButtonReturn {
              main?.model.removeRemote(id: location.id)
              main?.settingsChanged()
            }
          })
        buttons.append(
          ActionButton("设为当前") { [weak main] in
            main?.model.selectRemote(id: location.id)
            main?.settingsChanged()
          })
      }
      row(
        group, 1 + i, tile: (.systemTeal, .systemBlue, "externaldrive.fill"),
        title: location.displayName, path: location.path, current: location.id == currentID,
        buttons: buttons)
    }
    y += group.frame.height + 10
    let add = ActionButton("添加 NAS 位置…", symbol: "plus") { [weak main] in
      main?.choose(1)
      main?.settingsChanged()
    }
    add.frame = NSRect(x: inset, y: y, width: add.fittingWidth, height: 28)
    addSubview(add)
    let connect = ActionButton("连接 NAS 共享…", symbol: "network") { [weak main] in main?.connectNAS() }
    connect.frame = NSRect(x: add.frame.maxX + 8, y: y, width: connect.fittingWidth, height: 28)
    addSubview(connect)
    y += 38
    note("可以保存多个 NAS 位置（例如 SSD 卷和 HDD 卷上的目录）。拖到 NAS 的模型进入“当前”位置；已有任务保持创建时的位置。密码由系统保管，应用不保存。", &y)

    y += 6
    section("校验", &y)
    let strict = NSButton(checkboxWithTitle: "清理源之前，把目标和源再各完整哈希一遍（更慢）", target: self, action: #selector(toggleStrict(_:)))
    strict.state = (model.config.strictRecheck ?? false) ? .on : .off
    strict.font = .systemFont(ofSize: 13)
    strict.frame = NSRect(x: inset, y: y, width: width - inset * 2, height: 20)
    addSubview(strict)
    y += 26
    note("无论是否开启：每个文件写入后都会从目标真正读回（不经本机缓存）做 SHA-256 校验，全部通过并发布完整目标后才清理源。默认在清理前再确认两侧的大小和修改时间没有变化；不一致时自动改为重新哈希。", &y, indent: 20)

    y += 6
    section("外观", &y)
    let skinLabel = label("皮肤", size: 13)
    skinLabel.frame = NSRect(x: inset, y: y + 4, width: 40, height: 18)
    addSubview(skinLabel)
    let skinPicker = NSPopUpButton(frame: NSRect(x: inset + 44, y: y, width: 150, height: 26))
    skinPicker.addItems(withTitles: Skin.allCases.map(\.title))
    skinPicker.selectItem(at: Skin.allCases.firstIndex(of: Skin.current) ?? 0)
    skinPicker.target = self
    skinPicker.action = #selector(pickSkin(_:))
    skinPicker.setAccessibilityLabel("皮肤")
    addSubview(skinPicker)
    y += 34
    let tint = label("底色", size: 13)
    tint.frame = NSRect(x: inset, y: y + 4, width: 40, height: 18)
    addSubview(tint)
    let picker = NSPopUpButton(frame: NSRect(x: inset + 44, y: y, width: 150, height: 26))
    picker.addItems(withTitles: Backdrop.allCases.map(\.title))
    picker.selectItem(at: Backdrop.allCases.firstIndex(of: Backdrop.current) ?? 0)
    picker.target = self
    picker.action = #selector(pickBackdrop(_:))
    picker.setAccessibilityLabel("底色")
    addSubview(picker)
    y += 38

    func check(_ title: String, _ on: Bool, _ action: Selector, x: CGFloat = 0, width: CGFloat? = nil, tag: Int = 0) -> NSButton {
      let box = NSButton(checkboxWithTitle: title, target: self, action: action)
      box.state = on ? .on : .off
      box.font = .systemFont(ofSize: 13)
      box.tag = tag
      box.frame = NSRect(x: inset + x, y: y, width: width ?? (self.width - inset * 2 - x), height: 20)
      addSubview(box)
      return box
    }
    y += 6
    section("启动与空闲", &y)
    _ = check("启动时播放开场动画", Prefs.launchAnimation, #selector(toggleLaunch(_:)), width: 160)
    let preview = ActionButton("预览", symbol: "play.fill") { [weak main] in
      main?.window?.makeKeyAndOrderFront(nil)
      main?.playLaunch(preview: true)
    }
    preview.toolTip = "在主窗口播放一次当前皮肤的开场动画"
    preview.frame = NSRect(x: inset + 170, y: y - 4, width: preview.fittingWidth, height: 26)
    addSubview(preview)
    y += 28
    _ = check("空闲时自动显示仪表页", Prefs.idleDashboard, #selector(toggleIdle(_:)), width: 170)
    let idle = NSPopUpButton(frame: NSRect(x: inset + 178, y: y - 3, width: 110, height: 26))
    let minutes: [Double] = [1, 3, 5, 10, 30]
    idle.addItems(withTitles: minutes.map { "\(Int($0)) 分钟后" })
    idle.selectItem(at: minutes.firstIndex(of: Prefs.idleMinutes) ?? 1)
    idle.target = self
    idle.action = #selector(pickIdle(_:))
    idle.isEnabled = Prefs.idleDashboard
    idle.setAccessibilityLabel("空闲多久后显示仪表页")
    addSubview(idle)
    y += 26
    note("有任务在搬运时不会自动切换。在仪表页点任意空白处回到书架。", &y, indent: 20)

    y += 6
    section("菜单栏", &y)
    _ = check("在菜单栏显示 ModelShelf", Prefs.menuBar, #selector(toggleMenuBar(_:)))
    y += 26
    let keep = check("关闭窗口后继续在菜单栏运行", Prefs.keepRunning, #selector(toggleKeep(_:)))
    keep.isEnabled = Prefs.menuBar
    y += 28
    let showing = label("显示内容", size: 13, color: Prefs.menuBar ? .labelColor : .tertiaryLabelColor)
    showing.frame = NSRect(x: inset, y: y, width: 80, height: 18)
    addSubview(showing)
    y += 24
    for (i, choice) in Prefs.menuChoices.enumerated() {
      let box = check(
        choice.title, Prefs.menuItems.contains(choice.key), #selector(toggleMenuChoice(_:)),
        x: CGFloat(i % 3) * 160, width: 156, tag: i)
      box.isEnabled = Prefs.menuBar
      if i % 3 == 2 { y += 24 }
    }
    y += 4
    note("有搬运任务时，菜单栏还会显示进度。关闭“继续运行”后，关掉窗口就退出应用。", &y)

    y += 6
    section("删除与恢复", &y)
    let recover = ActionButton("查看待恢复记录…", symbol: "arrow.uturn.backward") { [weak main] in main?.recoveryPicker() }
    recover.frame = NSRect(x: inset, y: y, width: recover.fittingWidth, height: 28)
    addSubview(recover)
    y += 38
    note("Mac 侧删除进入系统废纸篓；NAS 侧删除每次确认后永久删除。拖拽或“移到…”执行的是移动：目标校验通过后源会被清理。", &y)

    preferredHeight = y + 14
    if let window, abs(window.contentLayoutRect.height - preferredHeight) > 0.5 {
      var frame = window.frame
      let target = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: preferredHeight))
      frame.origin.y += frame.height - target.height
      frame.size = target.size
      window.setFrame(frame, display: true)
    }
    setFrameSize(NSSize(width: width, height: preferredHeight))
  }
  @objc private func toggleLaunch(_ sender: NSButton) { Prefs.launchAnimation = sender.state == .on }
  @objc private func toggleIdle(_ sender: NSButton) {
    Prefs.idleDashboard = sender.state == .on
    reload()
  }
  @objc private func pickIdle(_ sender: NSPopUpButton) {
    Prefs.idleMinutes = [1, 3, 5, 10, 30][max(0, sender.indexOfSelectedItem)]
  }
  @objc private func toggleMenuBar(_ sender: NSButton) {
    Prefs.menuBar = sender.state == .on
    (NSApp.delegate as? AppDelegate)?.menuBar?.update()
    reload()
  }
  @objc private func toggleKeep(_ sender: NSButton) { Prefs.keepRunning = sender.state == .on }
  @objc private func toggleMenuChoice(_ sender: NSButton) {
    let key = Prefs.menuChoices[sender.tag].key
    var chosen = Prefs.menuItems.filter { $0 != key }
    if sender.state == .on { chosen.append(key) }
    Prefs.menuItems = chosen
    (NSApp.delegate as? AppDelegate)?.menuBar?.update()
  }
  @objc private func pickSkin(_ sender: NSPopUpButton) {
    Skin.current = Skin.allCases[max(0, sender.indexOfSelectedItem)]
    main?.applySkin()
  }
  @objc private func pickBackdrop(_ sender: NSPopUpButton) {
    Backdrop.current = Backdrop.allCases[max(0, sender.indexOfSelectedItem)]
    main?.applyBackdrop()
  }
  @objc private func toggleStrict(_ sender: NSButton) {
    guard let main else { return }
    main.model.config.strictRecheck = sender.state == .on
    do { try main.model.store.saveConfig(main.model.config) } catch {
      main.alert(error.localizedDescription)
    }
  }
}
