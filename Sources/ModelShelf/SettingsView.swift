import AppKit
import ModelShelfControl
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
    (L("设置", "Settings") as NSString).draw(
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
      dot.toolTip = L("当前位置", "Current location")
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
      "\(model.config.strictRecheck ?? false)", "\(model.config.fastMoves ?? false)", "\(model.config.nasRecycle ?? false)", model.config.aiAccess ?? "",
      model.config.nasCopies ?? "", model.config.updateChecks ?? ""] + model.remoteLocations.map { $0.id + $0.path })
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
    section(L("位置", "Locations"), &y)
    row(
      "Mac", detail: model.config.local.map { tilde($0.path) } ?? L("未选择", "Not selected"),
      controls: [
        ActionButton(model.config.local == nil ? L("选择", "Choose") : L("更改", "Change"), look: .bare) { [weak main] in
          main?.choose(0)
          main?.settingsChanged()
        }
      ], &y)
    let locations = model.remoteLocations
    let currentID = model.root(1)?.id
    if locations.isEmpty { row("NAS", detail: L("未添加", "None added"), controls: [], &y) }
    for location in locations {
      var buttons = [NSView]()
      if location.id != currentID {
        buttons.append(
          ActionButton(L("移除", "Remove"), look: .bare) { [weak main] in
            let a = NSAlert()
            a.messageText = L("移除这个位置？", "Remove this location?")
            a.informativeText = tilde(L("\(location.path)\n\nNAS 上的文件不受影响。", "\(location.path)\n\nFiles on the NAS are not affected."))
            a.addButton(withTitle: L("移除位置", "Remove Location"))
            a.addButton(withTitle: L("取消", "Cancel"))
            if a.runModal() == .alertFirstButtonReturn {
              main?.model.removeRemote(id: location.id)
              main?.settingsChanged()
            }
          })
        buttons.append(
          ActionButton(L("设为当前", "Make Current"), look: .bare) { [weak main] in
            main?.model.selectRemote(id: location.id)
            main?.settingsChanged()
          })
      }
      row(location.displayName, detail: tilde(location.path), marked: location.id == currentID, controls: buttons, &y)
    }
    let add = ActionButton(L("添加 NAS 位置", "Add NAS Location"), symbol: "plus", look: .bare) { [weak main] in
      main?.choose(1)
      main?.settingsChanged()
    }
    add.toolTip = L("可以保存多个 NAS 位置；拖到 NAS 的模型进入带橙点的当前位置。", "Several NAS locations can be saved; models dropped on the NAS go to the current one (orange dot).")
    add.frame = NSRect(x: inset - 8, y: y + 4, width: add.fittingWidth, height: 24)
    addSubview(add)
    let connect = ActionButton(L("连接共享", "Connect Share"), symbol: "network", look: .bare) { [weak main] in main?.connectNAS() }
    connect.toolTip = L("密码由系统保管，应用不保存。", "macOS keeps the password; the app does not store it.")
    connect.frame = NSRect(x: add.frame.maxX + 6, y: y + 4, width: connect.fittingWidth, height: 24)
    addSubview(connect)
    y += 44

    section(L("校验", "Verification"), &y)
    let strict = model.config.strictRecheck ?? false
    row(
      L("快速搬运（不读回校验）", "Fast moves (no read-back)"),
      tip: L("关闭时（默认）：每个文件写入后都从目标整份读回做 SHA-256 校验，全部通过才删除原文件；搬到 NAS 时校验和复制差不多一样久。开启后只核对大小和修改时间，校验几秒就完；但 NAS 写坏了而大小和时间没变时查不出来，原文件照样删除。开着“删除原文件前再完整校验一遍”时不起作用。", "Off (default): every file is read back from the destination in full and checked with SHA-256, and originals are deleted only when all pass; moving to the NAS, this takes about as long as the copy. On: only sizes and modification times are checked, which takes seconds; but a bad write on the NAS that keeps both is not found, and the originals are deleted anyway. Has no effect while \u{201C}Verify everything again before deleting originals\u{201D} is on."),
      controls: [toggle(model.config.fastMoves ?? false, #selector(toggleFast(_:)), enabled: !strict, named: L("快速搬运（不读回校验）", "Fast moves (no read-back)"))], &y)
    row(
      L("删除原文件前再完整校验一遍", "Verify everything again before deleting originals"),
      tip: L("开启后在删除原文件前把两侧再各校验一遍，更慢。", "When on, both sides are hashed once more before the originals are deleted, which is slower."),
      controls: [toggle(strict, #selector(toggleStrict(_:)), named: L("删除原文件前再完整校验一遍", "Verify everything again before deleting originals"))], &y)
    y += 12

    section(L("NAS 副本", "NAS copies"), &y)
    let copyChoices = ["delete", "roomy", "keep"]
    row(
      L("搬回 Mac 后，NAS 上的那份", "After bringing a model back, the NAS copy"),
      tip: L("保留时，Mac 和 NAS 上是同一份文件；以后再把它放回 NAS，只需核对后删掉 Mac 上的，不用再复制。空间充裕指 NAS 剩余不少于 20% 且不少于 100 GB。NAS 变满时，可以在 NAS 一栏上方删除与 Mac 重复的副本。", "When kept, the Mac and the NAS hold the same files; putting the model back on the NAS later only checks and deletes the Mac copy, with no copying. Room means at least 20% and at least 100 GB free on the NAS. When the NAS fills up, delete the copies that are also on the Mac from the top of the NAS shelf."),
      controls: [popup([L("删除", "Delete it"), L("NAS 空间充裕时保留", "Keep while the NAS has room"), L("保留", "Keep it")],
        selected: copyChoices.firstIndex(of: model.config.nasCopies ?? "roomy") ?? 1, #selector(pickCopies(_:)), named: L("搬回 Mac 后，NAS 上的那份", "After bringing a model back, the NAS copy"))], &y)
    y += 12

    section(L("模型更新", "Model updates"), &y)
    let scheduleChoices = ["off", "daily", "weekly"]
    row(
      L("定期检查新版本", "Check for newer versions"),
      tip: L("只检查从 Hugging Face 下载、能认出来源的模型。会访问 huggingface.co，只发送模型卡里写着的仓库名、提交号和由仓库名得出的搜索词，不发送文件夹名、路径或其他本机信息。使用记录和硬件信息存在这台 Mac 上；AI 工具读取升级建议时会看到它们的摘要。", "Only models downloaded from Hugging Face whose source is recognised are checked. Contacts huggingface.co, sending only repository names written in model cards, commits and search words taken from those names, never folder names, paths or anything else about this Mac. Usage and hardware are kept on this Mac; AI tools reading the upgrade advice see a summary of them."),
      controls: [popup([L("关闭", "Off"), L("每天", "Daily"), L("每周", "Weekly")],
        selected: scheduleChoices.firstIndex(of: model.config.updateChecks ?? "off") ?? 0, #selector(pickSchedule(_:)), named: L("定期检查新版本", "Check for newer versions"))], &y)
    let last = main.updates?.book.lastCheck.map { date -> String in
      let f = DateFormatter()
      f.dateFormat = "yyyy-MM-dd HH:mm"
      return L("上次检查 ", "Last checked ") + f.string(from: date)
    } ?? L("还没有检查过", "Not checked yet")
    row(
      L("升级建议", "Upgrade advice"), detail: last,
      tip: L("按这台 Mac 的 GPU 可用内存、各模型最近的使用情况和剩余空间给出建议。", "Advice from this Mac's GPU memory, how each model has been used lately, and free space."),
      controls: [
        ActionButton(L("查看", "View"), look: .bare) { [weak main] in main?.showUpdates() },
        ActionButton(L("检查升级", "Check for Upgrades"), look: .bare) { [weak main] in
          main?.updates?.check()
          main?.showUpdates()
        },
      ], &y)
    y += 12

    section(L("外观", "Appearance"), &y)
    row(L("语言", "Language"), tip: L("切换后应用会重新打开。", "The app reopens after switching."), controls: [popup(["中文", "English"], selected: Prefs.language == "en" ? 1 : 0, #selector(pickLanguage(_:)), named: L("语言", "Language"))], &y)
    row(L("皮肤", "Skin"), controls: [popup(Skin.allCases.map(\.title), selected: Skin.allCases.firstIndex(of: Skin.current) ?? 0, #selector(pickSkin(_:)), named: L("皮肤", "Skin"))], &y)
    row(L("底色", "Background"), controls: [popup(Backdrop.allCases.map(\.title), selected: Backdrop.allCases.firstIndex(of: Backdrop.current) ?? 0, #selector(pickBackdrop(_:)), named: L("底色", "Background"))], &y)
    let preview = ActionButton(L("预览", "Preview"), look: .bare) { [weak main] in
      main?.window?.makeKeyAndOrderFront(nil)
      main?.playLaunch(preview: true)
    }
    preview.toolTip = L("在主窗口播放一次当前皮肤的开场动画", "Play the opening animation of the current skin once")
    row(L("开场动画", "Opening animation"), controls: [toggle(Prefs.launchAnimation, #selector(toggleLaunch(_:)), named: L("开场动画", "Opening animation")), preview], &y)
    let listen = ActionButton(L("试听", "Listen"), look: .bare) {
      Clack.play(.eject)
      Clack.play(.insert, after: 0.5)
    }
    row(
      L("插拔音效", "Slot sounds"), tip: L("模型被拔出和插入时的“咔哒”声。", "The click when a model is pulled out or pushed in."),
      controls: [toggle(Prefs.moveSound, #selector(toggleMoveSound(_:)), named: L("插拔音效", "Slot sounds")), listen], &y)
    row(
      L("空闲时显示状态页", "Show status page when idle"), tip: L("有任务在搬运时不会自动切换。", "Never switches while a task is running."),
      controls: [
        popup(
          [L("不显示", "Never")] + idleChoices.map { L("\(Int($0)) 分钟后", "After \(Int($0)) min") },
          selected: Prefs.idleDashboard ? 1 + (idleChoices.firstIndex(of: Prefs.idleMinutes) ?? 1) : 0,
          #selector(pickIdle(_:)), named: L("空闲时显示状态页", "Show status page when idle"))
      ], &y)
    y += 12

    section(L("菜单栏", "Menu bar"), &y)
    row(L("显示", "Show"), controls: [toggle(Prefs.menuBar, #selector(toggleMenuBar(_:)), named: L("在菜单栏显示", "Show in menu bar"))], &y)
    row(
      L("关闭窗口后继续运行", "Keep running after the window closes"), tip: L("关闭后，关掉窗口就退出应用。", "When off, closing the window quits the app."),
      controls: [toggle(Prefs.keepRunning, #selector(toggleKeep(_:)), enabled: Prefs.menuBar, named: L("关闭窗口后继续运行", "Keep running after the window closes"))], &y)
    y += 8
    let column = (width - inset * 2) / 3
    for (i, choice) in Prefs.menuChoices.enumerated() {
      let word = WordToggle(choice.title, on: Prefs.menuItems.contains(choice.key)) { on in
        var chosen = Prefs.menuItems.filter { $0 != choice.key }
        if on { chosen.append(choice.key) }
        Prefs.menuItems = chosen
        (NSApp.delegate as? AppDelegate)?.menuBar?.update()
      }
      word.toolTip = Prefs.menuHelp[choice.key]
      word.enabled = Prefs.menuBar
      word.frame = NSRect(x: inset + CGFloat(i % 3) * column, y: y + CGFloat(i / 3) * 28, width: column - 8, height: 24)
      addSubview(word)
    }
    y += CGFloat((Prefs.menuChoices.count + 2) / 3) * 28 + 14

    section(L("删除", "Deletion"), &y)
    row(
      L("NAS 上删除的文件", "Files deleted on the NAS"),
      tip: L("包括删除的模型，以及搬回 Mac 后在 NAS 上清掉的原文件。直接删除会把 NAS 回收站里的副本也清掉，空间立即释放；NAS 没开回收站时两种选择没有区别。", "Covers deleted models and originals removed from the NAS after moving to the Mac. Deleting outright also clears the copy in the NAS recycle bin and frees the space at once; without a NAS recycle bin the two choices are the same."),
      controls: [popup([L("直接删除", "Delete outright"), L("留在 NAS 回收站", "Keep in NAS recycle bin")], selected: (model.config.nasRecycle ?? false) ? 1 : 0, #selector(pickRecycle(_:)), named: L("NAS 上删除的文件", "Files deleted on the NAS"))], &y)
    row(
      L("待恢复记录", "Restorable deletions"), tip: L("在 Mac 上删除的模型进入系统废纸篓，可以从这里放回原位。", "Models deleted on the Mac go to the Trash and can be put back from here."),
      controls: [ActionButton(L("查看", "View"), look: .bare) { [weak main] in main?.recoveryPicker() }], &y)

    section(L("AI 工具", "AI tools"), &y)
    let levels: [(AIAccess, String)] = [
      (.off, L("关闭", "Off")), (.read, L("只能查看", "Look only")),
      (.fetch, L("可以搬回 Mac", "Bring back")), (.all, L("两边都可以", "Both ways")),
    ]
    let access = model.config.aiAccess.flatMap(AIAccess.init(rawValue:)) ?? .standard
    let problem = (NSApp.delegate as? AppDelegate)?.controlProblem
    row(
      L("允许 AI 工具", "Allow AI tools"), detail: problem.map { L("接口没有启动：", "Interface not started: ") + $0 },
      tip: L("Claude Code 等 AI 工具和 modelshelf 命令能做什么。搬到 NAS 每次都要在应用里确认；AI 工具不能删除模型，也不能改位置和设置。", "What Claude Code and other AI tools, and the modelshelf command, may do. Every move to the NAS is confirmed in the app; AI tools cannot delete models or change locations and settings."),
      controls: [popup(levels.map(\.1), selected: levels.firstIndex { $0.0 == access } ?? 2, #selector(pickAIAccess(_:)), named: L("允许 AI 工具", "Allow AI tools"))], &y)
    row(
      L("命令行工具", "Command-line tool"),
      detail: CommandLineTool.installed ? tilde(CommandLineTool.link) : L("未安装", "Not installed"),
      tip: L("在终端和 AI 工具里用 modelshelf 命令查模型、取回模型。安装会在 ~/.local/bin 建一个链接。", "Use the modelshelf command in a terminal or an AI tool to find and fetch models. Installing adds a link in ~/.local/bin."),
      controls: [ActionButton(CommandLineTool.installed ? L("重新安装", "Reinstall") : L("安装", "Install"), look: .bare) { [weak self] in self?.installCommand() }], &y)
    row(
      L("Claude Code 插件", "Claude Code plugin"),
      tip: L("插件让 Claude 在运行用到模型的命令前先检查模型在不在 Mac 上，并能查询和取回模型。", "The plugin lets Claude check that the models a command uses are on the Mac before running it, and find and fetch models."),
      controls: [ActionButton(L("复制安装命令", "Copy Install Commands"), look: .bare) { [weak main] in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(CommandLineTool.pluginCommands, forType: .string)
        main?.alert(L("已复制。在 Claude Code 里依次粘贴运行这两行：\n\n", "Copied. Paste and run these two lines in Claude Code:\n\n") + CommandLineTool.pluginCommands)
      }], &y)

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
  @objc private func toggleMoveSound(_ sender: NSSwitch) { Prefs.moveSound = sender.state == .on }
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
  @objc private func pickLanguage(_ sender: NSPopUpButton) {
    let chosen = sender.indexOfSelectedItem == 1 ? "en" : "zh"
    guard chosen != Prefs.language else { return }
    Prefs.language = chosen
    (NSApp.delegate as? AppDelegate)?.relaunch()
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
  @objc private func pickCopies(_ sender: NSPopUpButton) {
    guard let main else { return }
    main.model.config.nasCopies = ["delete", "roomy", "keep"][max(0, min(2, sender.indexOfSelectedItem))]
    do { try main.model.store.saveConfig(main.model.config) } catch { main.alert(error.localizedDescription) }
  }
  @objc private func pickSchedule(_ sender: NSPopUpButton) {
    guard let main else { return }
    main.model.config.updateChecks = ["off", "daily", "weekly"][max(0, min(2, sender.indexOfSelectedItem))]
    do { try main.model.store.saveConfig(main.model.config) } catch { main.alert(error.localizedDescription) }
    main.updates?.checkIfDue()
  }
  @objc private func pickAIAccess(_ sender: NSPopUpButton) {
    guard let main else { return }
    let levels: [AIAccess] = [.off, .read, .fetch, .all]
    main.model.config.aiAccess = levels[max(0, min(levels.count - 1, sender.indexOfSelectedItem))].rawValue
    do { try main.model.store.saveConfig(main.model.config) } catch {
      main.alert(error.localizedDescription)
    }
    // The Claude Code hook reads the level from its index.
    (NSApp.delegate as? AppDelegate)?.controlService?.writeIndex()
  }
  private func installCommand() {
    guard let main else { return }
    do {
      try CommandLineTool.install()
      main.alert(L(
        "已安装：~/.local/bin/modelshelf\n\n如果终端里提示找不到 modelshelf，把下面这行加到 ~/.zshrc：\nexport PATH=\"$HOME/.local/bin:$PATH\"",
        "Installed: ~/.local/bin/modelshelf\n\nIf the terminal cannot find modelshelf, add this line to ~/.zshrc:\nexport PATH=\"$HOME/.local/bin:$PATH\""))
    } catch { main.alert(error.localizedDescription) }
    reload()
  }
  @objc private func toggleStrict(_ sender: NSSwitch) {
    guard let main else { return }
    main.model.config.strictRecheck = sender.state == .on
    do { try main.model.store.saveConfig(main.model.config) } catch {
      main.alert(error.localizedDescription)
    }
    reload()
  }
  @objc private func toggleFast(_ sender: NSSwitch) {
    guard let main else { return }
    main.model.config.fastMoves = sender.state == .on
    do { try main.model.store.saveConfig(main.model.config) } catch {
      main.alert(error.localizedDescription)
    }
  }
}
