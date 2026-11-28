import AppKit
import ModelShelfControl
import ModelShelfCore
import ModelShelfDesktop

/// The list of newer versions found and what the app suggests for each.
final class UpdatesView: FlippedView {
  weak var main: MainWindow?
  let updates: UpdateService
  private let width: CGFloat = 720, inset: CGFloat = 28
  private let document = FlippedView()
  private let scroll = NSScrollView()
  init(main: MainWindow, updates: UpdateService) {
    self.main = main
    self.updates = updates
    super.init(frame: NSRect(x: 0, y: 0, width: 720, height: 640))
    ShelfStyle.configureScroll(scroll)
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.documentView = document
    scroll.autoresizingMask = [.width, .height]
    scroll.frame = bounds
    addSubview(scroll)
    reload()
  }
  required init?(coder: NSCoder) { fatalError() }

  private var y: CGFloat = 0
  private func add(_ view: NSView, height: CGFloat, x: CGFloat? = nil, width: CGFloat? = nil) {
    let left = x ?? inset
    view.frame = NSRect(x: left, y: y, width: width ?? (self.width - left - inset), height: height)
    document.addSubview(view)
  }
  private func text(_ value: String, size: CGFloat = ShelfStyle.bodySize, color: NSColor = .labelColor, bold: Bool = false, indent: CGFloat = 0) {
    let field = multilineLabel(value, size: size, lines: 6, bold: bold, color: color)
    field.isSelectable = true
    let available = width - inset * 2 - indent
    field.preferredMaxLayoutWidth = available
    let height = ceil(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: available, height: 1000)).height ?? 18)
    add(field, height: height, x: inset + indent, width: available)
    y += height + 4
  }
  private func heading(_ title: String) {
    y += 14
    let field = NSTextField(labelWithAttributedString: NSAttributedString(
      string: title, attributes: [.font: ShelfStyle.mono(10.5, .medium), .foregroundColor: NSColor.secondaryLabelColor, .kern: 2.2]))
    add(field, height: 14)
    y += 22
  }
  private func buttons(_ list: [ActionButton], indent: CGFloat = 0) {
    var x = inset + indent - 8
    for button in list {
      let w = button.fittingWidth
      button.frame = NSRect(x: x, y: y, width: w, height: 24)
      document.addSubview(button)
      x += w + 4
    }
    y += 30
  }
  private func day(_ date: Date) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f.string(from: date)
  }
  private func gb(_ bytes: UInt64) -> String { bytesText(Int64(clamping: bytes)) }

  func reload() {
    document.subviews.forEach { $0.removeFromSuperview() }
    y = 24
    let info = updates.info()
    let h = info.hardware
    var hardware = "\(h.chip) · " + L("内存 \(h.memoryBytes >> 30) GB", "\(h.memoryBytes >> 30) GB memory")
    if let cores = h.gpuCores { hardware += L(" · GPU \(cores) 核", " · \(cores)-core GPU") }
    if let set = h.gpuWorkingSetBytes { hardware += L("，模型最多可用约 \(gb(set))", ", up to about \(gb(set)) for models") }
    text(L("模型更新", "Model updates"), size: ShelfStyle.sectionSize, bold: true)
    text(L("这台 Mac：", "This Mac: ") + hardware, size: ShelfStyle.captionSize, color: .secondaryLabelColor)
    let schedule = ["daily": L("每天", "daily"), "weekly": L("每周", "weekly")][info.updateChecks]
    let since = info.usageSince.map { L("使用记录从 \(day($0)) 开始", "Usage recorded since \(day($0))") } ?? ""
    let last = info.checking ? L("正在检查 Hugging Face…", "Checking Hugging Face…")
      : L("上次检查：", "Last checked: ") + (info.lastCheck.map(day) ?? L("还没有", "never"))
    text([since, last, schedule.map { L("定期检查：\($0)", "Checks: \($0)") } ?? L("没有打开定期检查", "Scheduled checks are off")].joined(separator: " · "),
      size: ShelfStyle.captionSize, color: .secondaryLabelColor)
    let check = ActionButton(info.checking ? L("检查中…", "Checking…") : L("立即检查", "Check Now"), symbol: "arrow.clockwise", look: .bare) { [weak self] in
      self?.updates.check()
      self?.reload()
    }
    check.isEnabled = !info.checking
    check.toolTip = L("会访问 huggingface.co，只发送模型卡里写着的仓库名、提交号和由仓库名得出的搜索词；不发送文件夹名、路径或本机信息。", "Contacts huggingface.co, sending only repository names written in model cards, commits, and search words taken from those names; never folder names, paths or anything else about this Mac.")
    let settings = ActionButton(L("设置…", "Settings…"), look: .bare) { [weak self] in self?.main?.settings() }
    buttons([check, settings])

    let groups: [(UpgradeAdvice.Level, String, NSColor)] = [
      (.upgrade, L("建议升级", "UPGRADE"), .systemGreen), (.consider, L("可以考虑", "WORTH A LOOK"), ShelfStyle.accent),
      (.skip, L("暂不需要", "NOT NOW"), .secondaryLabelColor),
    ]
    var any = false
    // A model kept on both sides is listed once, the Mac copy first.
    var distinctSeen = Set<String>()
    let distinct = info.models.sorted { $0.side == "mac" && $1.side != "mac" }.filter { distinctSeen.insert($0.relativePath.lowercased()).inserted }
    for (level, title, color) in groups {
      let models = distinct.filter { $0.advice?.level == level }
      guard !models.isEmpty else { continue }
      any = true
      heading(title)
      for m in models { row(m, color: color) }
    }
    if !any {
      y += 12
      text(info.lastCheck == nil
        ? L("还没有检查过。点“立即检查”，或在设置里打开定期检查。", "Nothing checked yet. Click Check Now, or turn on scheduled checks in Settings.")
        : L("没有发现需要处理的新版本。", "No newer versions that need attention."), color: .secondaryLabelColor)
    }
    let current = distinct.filter { $0.advice == nil && $0.findings.contains { ($0.kind == .current || $0.kind == .docsOnly) && !$0.unsure } }
    if !current.isEmpty {
      heading(L("已是最新", "UP TO DATE"))
      text(current.map { "\($0.name)（\($0.side == "mac" ? "Mac" : "NAS")）" }.joined(separator: L("、", ", ")), size: ShelfStyle.captionSize, color: .secondaryLabelColor)
    }
    let unsure = distinct.filter { $0.advice == nil && $0.findings.contains(where: \.unsure) }
    if !unsure.isEmpty {
      heading(L("看不出是否最新", "CANNOT TELL"))
      text(L("这些模型没有下载记录，只能按文件大小比较；大小相同不代表内容相同（重新训练的版本常常大小不变）。", "These models have no download record, so only file sizes could be compared; equal sizes do not mean equal content (a retrained version often keeps its size).")
        + "\n" + unsure.map(\.name).joined(separator: L("、", ", ")), size: ShelfStyle.captionSize, color: .secondaryLabelColor)
    }
    let locked = distinct.filter { $0.findings.contains { $0.kind == .loginNeeded } }
    if !locked.isEmpty {
      heading(L("需要登录才能查", "NEEDS A SIGN-IN"))
      text(locked.map(\.name).joined(separator: L("、", ", ")), size: ShelfStyle.captionSize, color: .secondaryLabelColor)
    }
    var seen = Set<String>()
    let unknown = info.models.filter { $0.source == nil && seen.insert($0.relativePath.lowercased()).inserted }
    if !unknown.isEmpty {
      heading(L("没认出来源", "SOURCE UNKNOWN"))
      text(L("能自动认出来的，是用 hf download --local-dir 下载、文件夹里留有下载记录、模型卡里写着自己仓库名的模型。知道来自哪个仓库时可以手动设置，或者让 Claude 帮忙找（/modelshelf:upgrades）。",
        "Recognised by themselves are models downloaded with hf download --local-dir, which leaves a record in the folder, whose model card names their repository. Set the repository when you know it, or ask Claude to find it (/modelshelf:upgrades)."),
        size: ShelfStyle.captionSize, color: .secondaryLabelColor)
      for m in unknown {
        let side = m.side == "mac" ? 0 : 1
        let place = m.alsoOnOtherSide == true ? L("两边都有", "on both sides") : (m.side == "mac" ? "Mac" : "NAS")
        let line = label("\(m.name)  ·  \(place)  ·  \(gb(m.sizeBytes))", size: ShelfStyle.captionSize)
        add(line, height: 18, width: width - inset * 2 - 110)
        let set = ActionButton(L("设置来源…", "Set Source…"), look: .bare) { [weak self] in
          guard let package = self?.updates.model.packages(side).first(where: { $0.target == m.relativePath }) else { return }
          self?.main?.askSource(package, side: side)
        }
        set.frame = NSRect(x: width - inset - set.fittingWidth + 8, y: y - 3, width: set.fittingWidth, height: 24)
        document.addSubview(set)
        y += 24
      }
    }
    y += 24
    document.frame = NSRect(x: 0, y: 0, width: width, height: max(y, bounds.height))
  }
  private func row(_ m: ModelAdvice, color: NSColor) {
    let where_ = m.alsoOnOtherSide == true ? L("两边都有", "Both sides") : (m.side == "mac" ? "Mac" : "NAS")
    let pill = Pill()
    pill.showsDot = true
    pill.set(where_, color)
    add(pill, height: 20, width: pill.fittingWidth)
    let name = label(m.name, size: ShelfStyle.bodySize, bold: true)
    name.lineBreakMode = .byTruncatingMiddle
    add(name, height: 20, x: inset + pill.fittingWidth + 8, width: width - inset * 2 - pill.fittingWidth - 8)
    y += 24
    for reason in m.advice?.reasons ?? [] { text("· " + reason, size: ShelfStyle.captionSize, color: .secondaryLabelColor, indent: 12) }
    var list = [ActionButton]()
    if let finding = m.findings.first(where: \.isNews) {
      list.append(ActionButton(L("打开页面", "Open Page"), symbol: "safari", look: .bare) {
        if let url = URL(string: "https://huggingface.co/" + finding.repo) { NSWorkspace.shared.open(url) }
      })
      if let command = m.advice?.command {
        let copy = ActionButton(L("复制下载命令", "Copy Download Command"), symbol: "doc.on.doc", look: .bare) { [weak self] in
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(command, forType: .string)
          self?.main?.alert(L("已复制，在终端里运行：\n\n", "Copied. Run it in a terminal:\n\n") + command)
        }
        copy.toolTip = command
        list.append(copy)
      }
      list.append(ActionButton(L("忽略这个版本", "Ignore This Version"), look: .bare) { [weak self] in
        for f in m.findings where f.isNews { self?.updates.ignore(f) }
        self?.reload()
      })
    }
    buttons(list, indent: 12)
    y += 4
  }
}
