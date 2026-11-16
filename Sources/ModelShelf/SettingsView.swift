import AppKit
import ModelShelfCore

/// A word that is on or off: a dot and a name, toggled by a click.
final class WordToggle: NSView {
  var on: Bool { didSet { needsDisplay = true } }
  var enabled = true
  private let title: String, changed: (Bool) -> Void
  init(_ title: String, on: Bool, _ changed: @escaping (Bool) -> Void) {
    self.title = title
    self.on = on
    self.changed = changed
    super.init(frame: .zero)
    setAccessibilityElement(true)
    setAccessibilityRole(.checkBox)
    setAccessibilityLabel(title)
  }
  required init?(coder: NSCoder) { fatalError() }
  override var isFlipped: Bool { true }
  override func accessibilityValue() -> Any? { on ? 1 : 0 }
  override func accessibilityPerformPress() -> Bool {
    toggle()
    return true
  }
  private func toggle() {
    guard enabled else { return }
    on.toggle()
    changed(on)
  }
  override func mouseDown(with event: NSEvent) { toggle() }
  override func draw(_ dirtyRect: NSRect) {
    let active = on && enabled
    let dot = NSBezierPath(ovalIn: NSRect(x: 1, y: bounds.midY - 3.5, width: 7, height: 7))
    if active {
      ShelfStyle.accent.setFill()
      dot.fill()
    } else {
      NSColor.tertiaryLabelColor.setStroke()
      dot.lineWidth = 1
      dot.stroke()
    }
    (title as NSString).draw(
      at: NSPoint(x: 16, y: bounds.midY - 9),
      withAttributes: [
        .font: NSFont.systemFont(ofSize: 13),
        .foregroundColor: active ? NSColor.labelColor : enabled ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor,
      ])
  }
}

/// Settings window, in the same quiet style as the status page: captions,
/// plain rows and hairlines on the window's own background.
final class SettingsView: FlippedView {
  private weak var main: MainWindow?
  private(set) var preferredHeight: CGFloat = 400
  private let width: CGFloat = 560, inset: CGFloat = 44, rowHeight: CGFloat = 36
  private var rules = [CGFloat]()
  init(main: MainWindow) {
    self.main = main
    super.init(frame: NSRect(x: 0, y: 0, width: 560, height: 400))
    reload()
  }
  required init?(coder: NSCoder) { fatalError() }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    ShelfStyle.page.setFill()
    bounds.fill()
    let dark = effectiveAppearance.isDark
    let grid = NSImage(size: NSSize(width: 6, height: 6), flipped: false) { _ in
      (dark ? NSColor(white: 1, alpha: 0.06) : NSColor(white: 0, alpha: 0.10)).setFill()
      NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: 1.4, height: 1.4)).fill()
      return true
    }
    NSColor(patternImage: grid).setFill()
    bounds.fill(using: .sourceOver)
    ShelfStyle.accent.setFill()
    NSBezierPath(ovalIn: NSRect(x: 84, y: 20, width: 9, height: 9)).fill()
    ("设置" as NSString).draw(
      at: NSPoint(x: 102, y: 15),
      withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor, .kern: 3])
    ShelfStyle.hairline.setFill()
    for y in rules { NSRect(x: inset, y: y, width: width - inset * 2, height: 1).fill() }
  }
  private func section(_ title: String, _ y: inout CGFloat) {
    if !rules.isEmpty || y > 60 { rules.append(y) }
    y += 20
    let field = NSTextField(labelWithAttributedString: NSAttributedString(
      string: title,
      attributes: [.font: ShelfStyle.mono(10.5, .medium), .foregroundColor: NSColor.secondaryLabelColor, .kern: 2.2]))
    field.frame = NSRect(x: inset, y: y, width: width - inset * 2, height: 14)
    addSubview(field)
    y += 24
  }
  /// A row: a name on the left, an optional detail after it, controls on the right.
  private func row(
    _ title: String, detail: String? = nil, marked: Bool = false, tip: String? = nil,
    controls: [NSView], _ y: inout CGFloat
  ) {
    var right = width - inset
    for control in controls {
      let size: NSSize
      if let button = control as? ActionButton {
        size = NSSize(width: button.fittingWidth, height: 24)
      } else if control is NSPopUpButton {
        size = NSSize(width: 132, height: 24)
      } else {
        size = control.fittingSize
      }
      control.frame = NSRect(x: right - size.width, y: y + (rowHeight - size.height) / 2, width: size.width, height: size.height)
      addSubview(control)
      right -= size.width + 6
    }
    var x = inset
    if marked {
      let dot = SurfaceView(frame: NSRect(x: inset, y: y + rowHeight / 2 - 3.5, width: 7, height: 7))
      dot.radius = 3.5
      dot.fill = ShelfStyle.accent
      dot.toolTip = "当前位置"
      addSubview(dot)
      x += 14
    }
    let name = label(title, size: 14)
    name.lineBreakMode = .byTruncatingMiddle
    let nameWidth = min(ceil(name.attributedStringValue.size().width) + 6, detail == nil ? right - x - 8 : 150)
    name.frame = NSRect(x: x, y: y + rowHeight / 2 - 10, width: nameWidth, height: 20)
    name.toolTip = tip ?? title
    addSubview(name)
    if let detail {
      let field = label(detail, size: 12, color: .secondaryLabelColor)
      field.lineBreakMode = .byTruncatingMiddle
      field.toolTip = detail
      field.frame = NSRect(x: name.frame.maxX + 8, y: y + rowHeight / 2 - 8, width: max(0, right - name.frame.maxX - 16), height: 16)
      addSubview(field)
    }
    y += rowHeight
  }
  private func toggle(_ on: Bool, _ action: Selector, enabled: Bool = true, named: String) -> NSSwitch {
    let control = NSSwitch()
    control.controlSize = .small
    control.state = on ? .on : .off
    control.target = self
    control.action = action
    control.isEnabled = enabled
    control.setAccessibilityLabel(named)
    return control
  }
  private func popup(_ titles: [String], selected: Int, _ action: Selector, named: String) -> NSPopUpButton {
    let control = NSPopUpButton(frame: .zero)
    control.controlSize = .small
    control.font = .systemFont(ofSize: 12)
    control.addItems(withTitles: titles)
    control.selectItem(at: selected)
    control.target = self
    control.action = action
    control.setAccessibilityLabel(named)
    return control
  }
  private var shown = ""
  private func signature() -> String {
    guard let model = main?.model else { return "" }
    return ([model.config.local?.path ?? "", model.root(1)?.id ?? "",
      "\(model.config.strictRecheck ?? false)", "\(model.config.nasRecycle ?? false)"] + model.remoteLocations.map { $0.id + $0.path })
      .joined(separator: "|")
  }
  /// Configuration changes land asynchronously; the main window calls this on
  /// every model refresh so the list never shows a stale set of locations.
  func reloadIfChanged() { if signature() != shown { reload() } }
  private let idleChoices: [Double] = [1, 3, 5, 10, 30]
  func reload() {
    subviews.forEach { $0.removeFromSuperview() }
    rules = []
    guard let main else { return }
    let model = main.model
    shown = signature()
    var y: CGFloat = 44
    section("位置", &y)
    row(
      "Mac", detail: model.config.local?.path ?? "未选择",
      controls: [
        ActionButton(model.config.local == nil ? "选择" : "更改", look: .bare) { [weak main] in
          main?.choose(0)
          main?.settingsChanged()
        }
      ], &y)
    let locations = model.remoteLocations
    let currentID = model.root(1)?.id
    if locations.isEmpty { row("NAS", detail: "未添加", controls: [], &y) }
    for location in locations {
      var buttons = [NSView]()
      if location.id != currentID {
        buttons.append(
          ActionButton("移除", look: .bare) { [weak main] in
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
          ActionButton("设为当前", look: .bare) { [weak main] in
            main?.model.selectRemote(id: location.id)
            main?.settingsChanged()
          })
      }
      row(location.displayName, detail: location.path, marked: location.id == currentID, controls: buttons, &y)
    }
    let add = ActionButton("添加 NAS 位置", symbol: "plus", look: .bare) { [weak main] in
      main?.choose(1)
      main?.settingsChanged()
    }
    add.toolTip = "可以保存多个 NAS 位置；拖到 NAS 的模型进入带橙点的当前位置。"
    add.frame = NSRect(x: inset - 8, y: y + 4, width: add.fittingWidth, height: 24)
    addSubview(add)
    let connect = ActionButton("连接共享", symbol: "network", look: .bare) { [weak main] in main?.connectNAS() }
    connect.toolTip = "密码由系统保管，应用不保存。"
    connect.frame = NSRect(x: add.frame.maxX + 6, y: y + 4, width: connect.fittingWidth, height: 24)
    addSubview(connect)
    y += 44

    section("校验", &y)
    row(
      "清理源之前再完整哈希一遍",
      tip: "无论是否开启：每个文件写入后都会从目标读回做 SHA-256 校验，全部通过并发布后才清理源。开启后在清理前把两侧再各哈希一遍，更慢。",
      controls: [toggle(model.config.strictRecheck ?? false, #selector(toggleStrict(_:)), named: "清理源之前再完整哈希一遍")], &y)
    y += 12

    section("外观", &y)
    row("皮肤", controls: [popup(Skin.allCases.map(\.title), selected: Skin.allCases.firstIndex(of: Skin.current) ?? 0, #selector(pickSkin(_:)), named: "皮肤")], &y)
    row("底色", controls: [popup(Backdrop.allCases.map(\.title), selected: Backdrop.allCases.firstIndex(of: Backdrop.current) ?? 0, #selector(pickBackdrop(_:)), named: "底色")], &y)
    let preview = ActionButton("预览", look: .bare) { [weak main] in
      main?.window?.makeKeyAndOrderFront(nil)
      main?.playLaunch(preview: true)
    }
    preview.toolTip = "在主窗口播放一次当前皮肤的开场动画"
    row("开场动画", controls: [toggle(Prefs.launchAnimation, #selector(toggleLaunch(_:)), named: "开场动画"), preview], &y)
    row(
      "空闲时显示状态页", tip: "有任务在搬运时不会自动切换。",
      controls: [
        popup(
          ["不显示"] + idleChoices.map { "\(Int($0)) 分钟后" },
          selected: Prefs.idleDashboard ? 1 + (idleChoices.firstIndex(of: Prefs.idleMinutes) ?? 1) : 0,
          #selector(pickIdle(_:)), named: "空闲时显示状态页")
      ], &y)
    y += 12

    section("菜单栏", &y)
    row("显示", controls: [toggle(Prefs.menuBar, #selector(toggleMenuBar(_:)), named: "在菜单栏显示")], &y)
    row(
      "关闭窗口后继续运行", tip: "关闭后，关掉窗口就退出应用。",
      controls: [toggle(Prefs.keepRunning, #selector(toggleKeep(_:)), enabled: Prefs.menuBar, named: "关闭窗口后继续运行")], &y)
    y += 8
    let column = (width - inset * 2) / 3
    for (i, choice) in Prefs.menuChoices.enumerated() {
      let word = WordToggle(choice.title, on: Prefs.menuItems.contains(choice.key)) { on in
        var chosen = Prefs.menuItems.filter { $0 != choice.key }
        if on { chosen.append(choice.key) }
        Prefs.menuItems = chosen
        (NSApp.delegate as? AppDelegate)?.menuBar?.update()
      }
      word.enabled = Prefs.menuBar
      word.frame = NSRect(x: inset + CGFloat(i % 3) * column, y: y + CGFloat(i / 3) * 28, width: column - 8, height: 24)
      addSubview(word)
    }
    y += CGFloat((Prefs.menuChoices.count + 2) / 3) * 28 + 14

    section("删除", &y)
    row(
      "NAS 上删除的文件",
      tip: "包括删除的模型，以及搬回 Mac 后在 NAS 上清掉的原文件。直接删除会把 NAS 回收站里的副本也清掉，空间立即释放；NAS 没开回收站时两种选择没有区别。",
      controls: [popup(["直接删除", "留在 NAS 回收站"], selected: (model.config.nasRecycle ?? false) ? 1 : 0, #selector(pickRecycle(_:)), named: "NAS 上删除的文件")], &y)
    row(
      "待恢复记录", tip: "在 Mac 上删除的模型进入系统废纸篓，可以从这里放回原位。",
      controls: [ActionButton("查看", look: .bare) { [weak main] in main?.recoveryPicker() }], &y)

    preferredHeight = y + 24
    if let window, abs(window.contentLayoutRect.height - preferredHeight) > 0.5 || abs(frame.height - preferredHeight) > 0.5 {
      var frame = window.frame
      let target = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: preferredHeight))
      frame.origin.y += frame.height - target.height
      frame.size = target.size
      window.setFrame(frame, display: true)
    }
    setFrameSize(NSSize(width: width, height: preferredHeight))
    needsDisplay = true
  }
  @objc private func toggleLaunch(_ sender: NSSwitch) { Prefs.launchAnimation = sender.state == .on }
  @objc private func pickIdle(_ sender: NSPopUpButton) {
    let index = sender.indexOfSelectedItem
    Prefs.idleDashboard = index > 0
    if index > 0 { Prefs.idleMinutes = idleChoices[index - 1] }
  }
  @objc private func toggleMenuBar(_ sender: NSSwitch) {
    Prefs.menuBar = sender.state == .on
    (NSApp.delegate as? AppDelegate)?.menuBar?.update()
    reload()
  }
  @objc private func toggleKeep(_ sender: NSSwitch) { Prefs.keepRunning = sender.state == .on }
  @objc private func pickSkin(_ sender: NSPopUpButton) {
    Skin.current = Skin.allCases[max(0, sender.indexOfSelectedItem)]
    main?.applySkin()
  }
  @objc private func pickBackdrop(_ sender: NSPopUpButton) {
    Backdrop.current = Backdrop.allCases[max(0, sender.indexOfSelectedItem)]
    main?.applyBackdrop()
    needsDisplay = true
  }
  @objc private func pickRecycle(_ sender: NSPopUpButton) {
    guard let main else { return }
    main.model.config.nasRecycle = sender.indexOfSelectedItem == 1
    do { try main.model.store.saveConfig(main.model.config) } catch {
      main.alert(error.localizedDescription)
    }
  }
  @objc private func toggleStrict(_ sender: NSSwitch) {
    guard let main else { return }
    main.model.config.strictRecheck = sender.state == .on
    do { try main.model.store.saveConfig(main.model.config) } catch {
      main.alert(error.localizedDescription)
    }
  }
}
