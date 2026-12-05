import AppKit
import ModelShelfControl
import ModelShelfCore
import ModelShelfDesktop

/// Colours of the update window, light and dark.
private enum Ink {
  static let muted = NSColor.secondaryLabelColor
  static let card = dynamicColor(light: .white, dark: NSColor(white: 1, alpha: 0.06))
  static let border = dynamicColor(light: hex(0xd5dfeb), dark: NSColor(white: 1, alpha: 0.12))
  static let rule = dynamicColor(light: hex(0xe3eaf2), dark: NSColor(white: 1, alpha: 0.08))
  static let well = dynamicColor(light: hex(0xf2f6fa), dark: NSColor(white: 1, alpha: 0.05))
  static let head = dynamicColor(light: hex(0xf7fafd), dark: NSColor(white: 1, alpha: 0.04))
  static let code = dynamicColor(light: hex(0x22344e), dark: hex(0xc9d6e4))
  static let warm = dynamicColor(light: hex(0xfff6f1), dark: ShelfStyle.accent.withAlphaComponent(0.12))
  static let warmBorder = dynamicColor(light: hex(0xf6cdb8), dark: ShelfStyle.accent.withAlphaComponent(0.4))
  static let warmFill = dynamicColor(light: hex(0xfde7dc), dark: ShelfStyle.accent.withAlphaComponent(0.26))
  static let warmText = dynamicColor(light: hex(0x8f310b), dark: hex(0xffb795))
  static let greenFill = dynamicColor(light: hex(0xdcefe4), dark: NSColor.systemGreen.withAlphaComponent(0.22))
  static let greenText = dynamicColor(light: hex(0x1b6340), dark: hex(0x8fd9b0))
  static let grayFill = dynamicColor(light: hex(0xe3e9f0), dark: NSColor(white: 1, alpha: 0.10))
  static let grayText = dynamicColor(light: hex(0x3b4a5e), dark: NSColor(white: 1, alpha: 0.75))
  static let radio = dynamicColor(light: hex(0x8a9bb0), dark: NSColor(white: 1, alpha: 0.45))
}

/// A capsule with a short text; a button when it has an action.
private final class Capsule: NSView {
  let text: String, fill: NSColor, color: NSColor, size: CGFloat
  var action: (() -> Void)?
  init(_ text: String, fill: NSColor, color: NSColor, size: CGFloat = 12, action: (() -> Void)? = nil) {
    self.text = text
    self.fill = fill
    self.color = color
    self.size = size
    self.action = action
    super.init(frame: .zero)
    setAccessibilityElement(true)
    setAccessibilityRole(action == nil ? .staticText : .button)
    setAccessibilityLabel(text)
  }
  required init?(coder: NSCoder) { fatalError() }
  private var attributes: [NSAttributedString.Key: Any] {
    [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: color]
  }
  var fitting: NSSize {
    let s = (text as NSString).size(withAttributes: attributes)
    return NSSize(width: ceil(s.width) + 20, height: ceil(s.height) + 6)
  }
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    fill.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    let s = (text as NSString).size(withAttributes: attributes)
    (text as NSString).draw(at: NSPoint(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2), withAttributes: attributes)
  }
  override func mouseDown(with event: NSEvent) { action?() }
  override func resetCursorRects() { if action != nil { addCursorRect(bounds, cursor: .pointingHand) } }
  override func accessibilityPerformPress() -> Bool {
    action?()
    return action != nil
  }
}

/// One copy in the table of copies of a new generation: picked by clicking.
private final class CopyRow: FlippedView {
  struct Cells {
    var repo: String, note: String, quant: String, size: String, fit: String, fitColor: NSColor, date: String
  }
  static let fixed: [CGFloat] = [96, 60, 64, 50]
  static let radio: CGFloat = 26, gap: CGFloat = 8, pad: CGFloat = 10
  let cells: Cells?
  var selected = false
  var last = false
  var choose: (() -> Void)?
  /// The header when `cells` is nil.
  init(_ cells: Cells?) {
    self.cells = cells
    super.init(frame: .zero)
    if let cells {
      setAccessibilityElement(true)
      setAccessibilityRole(.radioButton)
      setAccessibilityLabel("\(cells.repo), \(cells.quant), \(cells.size), \(cells.fit)")
    }
  }
  required init?(coder: NSCoder) { fatalError() }
  static func flexible(_ width: CGFloat) -> CGFloat {
    width - pad * 2 - radio - fixed.reduce(0, +) - gap * CGFloat(fixed.count + 1)
  }
  static let repoFont = NSFont.systemFont(ofSize: 12, weight: .semibold), noteFont = NSFont.systemFont(ofSize: 11)
  static func measure(_ text: String, _ font: NSFont, _ width: CGFloat) -> CGFloat {
    guard !text.isEmpty else { return 0 }
    return ceil((text as NSString).boundingRect(
      with: NSSize(width: width, height: 1000), options: [.usesLineFragmentOrigin], attributes: [.font: font]).height)
  }
  static func height(_ cells: Cells?, width: CGFloat) -> CGFloat {
    guard let cells else { return 26 }
    let w = flexible(width)
    return max(34, measure(cells.repo, repoFont, w) + measure(cells.note, noteFont, w) + 16)
  }
  override func draw(_ dirtyRect: NSRect) {
    (cells == nil ? Ink.head : selected ? Ink.warm : Ink.card).setFill()
    bounds.fill()
    if !last {
      Ink.rule.setFill()
      NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }
    let w = Self.flexible(bounds.width)
    let x = Self.pad + Self.radio + Self.gap
    var columns = [CGFloat](), left = x + w + Self.gap
    for width in Self.fixed {
      columns.append(left)
      left += width + Self.gap
    }
    func draw(_ text: String, _ font: NSFont, _ color: NSColor, at point: NSPoint, width: CGFloat) {
      (text as NSString).draw(
        with: NSRect(x: point.x, y: point.y, width: width, height: 1000), options: [.usesLineFragmentOrigin],
        attributes: [.font: font, .foregroundColor: color])
    }
    guard let cells else {
      let small = NSFont.systemFont(ofSize: 11)
      let titles = [L("量化", "Quant"), L("大小", "Size"), L("放得下", "Fits"), L("发布", "Date")]
      draw(L("仓库", "Repository"), small, Ink.muted, at: NSPoint(x: x, y: 6), width: w)
      for (i, title) in titles.enumerated() { draw(title, small, Ink.muted, at: NSPoint(x: columns[i], y: 6), width: Self.fixed[i]) }
      return
    }
    // The radio button.
    let circle = NSRect(x: Self.pad + 2, y: bounds.midY - 7, width: 14, height: 14)
    let ring = NSBezierPath(ovalIn: circle.insetBy(dx: 0.75, dy: 0.75))
    ring.lineWidth = 1.5
    (selected ? ShelfStyle.accent : Ink.radio).setStroke()
    ring.stroke()
    if selected {
      ShelfStyle.accent.setFill()
      NSBezierPath(ovalIn: circle.insetBy(dx: 3.5, dy: 3.5)).fill()
    }
    let repoHeight = Self.measure(cells.repo, Self.repoFont, w)
    draw(cells.repo, Self.repoFont, .labelColor, at: NSPoint(x: x, y: 8), width: w)
    draw(cells.note, Self.noteFont, Ink.muted, at: NSPoint(x: x, y: 8 + repoHeight), width: w)
    let body = NSFont.systemFont(ofSize: 12)
    let y = bounds.midY - 8
    for (i, (text, color)) in [(cells.quant, NSColor.labelColor), (cells.size, .labelColor), (cells.fit, cells.fitColor), (cells.date, .labelColor)].enumerated() {
      draw(text, body, color, at: NSPoint(x: columns[i], y: y), width: Self.fixed[i])
    }
  }
  override func mouseDown(with event: NSEvent) { choose?() }
  override func resetCursorRects() { if cells != nil { addCursorRect(bounds, cursor: .pointingHand) } }
  override func accessibilityValue() -> Any? { selected ? 1 : 0 }
  override func accessibilityPerformPress() -> Bool {
    choose?()
    return choose != nil
  }
}

/// The results of the upgrade check: which local models have a newer
/// generation upstream, which repositories have updates, and what the app
/// suggests for each. Laid out from `AdviceInfo` alone.
final class UpdatesView: FlippedView {
  weak var main: MainWindow?
  let updates: UpdateService
  private let inset: CGFloat = 28
  private let document = FlippedView()
  private let scroll = NSScrollView()
  /// The row picked in each model's table of copies.
  private var chosen = [String: Int]()
  /// Sections opened by the user: "same", "unknown".
  private var opened = Set<String>()
  /// Where each section starts, for the counts at the top.
  private var anchors = [String: CGFloat]()
  /// The model whose command was just copied.
  private var copied: String?
  private var laidWidth: CGFloat = 0
  init(main: MainWindow, updates: UpdateService) {
    self.main = main
    self.updates = updates
    super.init(frame: NSRect(x: 0, y: 0, width: 760, height: 720))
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
  override func layout() {
    super.layout()
    if abs(bounds.width - laidWidth) > 0.5 { reload() }
  }

  // MARK: layout helpers

  private var width: CGFloat { max(640, bounds.width) }
  private var y: CGFloat = 0
  private func place(_ view: NSView, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, in parent: NSView? = nil) {
    view.frame = NSRect(x: x, y: y, width: width, height: height)
    (parent ?? document).addSubview(view)
  }
  /// A wrapping text at `x`, `width` wide, at the cursor; returns its height.
  @discardableResult
  private func text(
    _ value: String, x: CGFloat, width: CGFloat, size: CGFloat = 12, color: NSColor = .labelColor,
    weight: NSFont.Weight = .regular, mono: Bool = false, at top: CGFloat? = nil, advance: Bool = true
  ) -> CGFloat {
    let field = NSTextField(wrappingLabelWithString: value)
    field.font = mono ? ShelfStyle.mono(size, weight) : .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.isSelectable = true
    field.preferredMaxLayoutWidth = width
    let height = ceil(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10000)).height ?? 16)
    place(field, x: x - 2, y: top ?? y, width: width + 4, height: height)
    if advance { y = (top ?? y) + height }
    return height
  }
  private func surface(_ fill: NSColor, stroke: NSColor? = nil, radius: CGFloat) -> SurfaceView {
    let view = SurfaceView()
    view.fill = fill
    view.stroke = stroke ?? .clear
    view.strokeWidth = stroke == nil ? 0 : 1
    view.radius = radius
    return view
  }
  private func caps(_ title: String, id: String? = nil) {
    y += 10
    if let id { anchors[id] = y - 10 }
    let field = NSTextField(labelWithAttributedString: NSAttributedString(
      string: title, attributes: [.font: ShelfStyle.mono(11, .medium), .foregroundColor: Ink.muted, .kern: 2]))
    place(field, x: inset, y: y, width: width - inset * 2, height: 15)
    y += 23
  }
  private func row(_ buttons: [NSView], x: CGFloat, height: CGFloat = 28) {
    var left = x
    for b in buttons {
      let w = (b as? ActionButton)?.fittingWidth ?? (b as? Capsule)?.fitting.width ?? b.frame.width
      place(b, x: left, y: y, width: w, height: height)
      left += w + 6
    }
    y += height
  }
  private func day(_ date: Date) -> String { format(date, "yyyy-MM-dd") }
  private func short(_ date: Date) -> String {
    Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? format(date, "MM-dd") : format(date, "yyyy-MM-dd")
  }
  private func when(_ date: Date) -> String {
    Calendar.current.isDateInToday(date) ? L("今天 ", "today ") + format(date, "HH:mm") : short(date) + " " + format(date, "HH:mm")
  }
  private func format(_ date: Date, _ pattern: String) -> String {
    let f = DateFormatter()
    f.dateFormat = pattern
    return f.string(from: date)
  }
  private func gb(_ bytes: UInt64) -> String { bytesText(Int64(clamping: bytes)) }
  private func repoName(_ repo: String) -> String { String(repo.split(separator: "/").last ?? "") }
  private func place(of m: ModelAdvice) -> (String, NSColor) {
    m.alsoOnOtherSide == true ? (L("两边都有", "Both"), .systemPurple)
      : m.side == "mac" ? ("Mac", .systemBlue) : ("NAS", .systemGray)
  }

  // MARK: the page

  func reload() {
    let keep = scroll.contentView.bounds.origin
    document.subviews.forEach { $0.removeFromSuperview() }
    laidWidth = bounds.width
    anchors = [:]
    y = 30
    let info = updates.info()
    let inner = width - inset * 2
    header(info, inner: inner)
    status(info, inner: inner)

    // A model kept on both sides is listed once, the Mac copy first.
    var seen = Set<String>()
    let models = info.models.sorted { $0.side == "mac" && $1.side != "mac" }.filter { seen.insert($0.relativePath.lowercased()).inserted }
    let generations = models.filter { $0.findings.contains { $0.kind == .newGeneration } }
    let repos = models.filter { $0.findings.contains { $0.isNews && $0.kind != .newGeneration } }
    let rest = models.filter { m in !m.findings.contains(where: \.isNews) }
    let unknown = rest.filter { $0.source == nil && !$0.findings.contains { $0.kind == .latestGeneration } && !ignoredGeneration($0) }
    let same = rest.filter { m in !unknown.contains { $0.relativePath == m.relativePath } }
    let skipped = Set(info.lastRun?.skipped ?? [])

    if info.lastCheck == nil && !info.checking {
      y += 16
      text(L("还没有检查过。点“检查升级”：只查 Hugging Face，只发送模型卡里写的公开仓库名。", "Nothing checked yet. Click Check for Upgrades: only Hugging Face is asked, and only public repository names from model cards are sent."),
        x: inset, width: inner, size: 13, color: Ink.muted)
      finish(keep)
      return
    }
    // The counts, which jump to their sections.
    y += 14
    var chips = [NSView]()
    func chip(_ title: String, _ count: Int, _ id: String, _ fill: NSColor, _ color: NSColor) {
      guard count > 0 else { return }
      chips.append(Capsule("\(title) \(count)", fill: fill, color: color) { [weak self] in self?.jump(id) })
    }
    chip(L("有新一代", "New generation"), generations.count, "new", Ink.warmFill, Ink.warmText)
    chip(L("仓库有更新", "Repository updated"), repos.count, "repo", Ink.warmFill, Ink.warmText)
    chip(L("没有新一代", "No new generation"), same.count, "same", Ink.greenFill, Ink.greenText)
    chip(L("认不出来源", "Source unknown"), unknown.count, "unknown", Ink.grayFill, Ink.grayText)
    if !chips.isEmpty { row(chips, x: inset, height: 24) }
    y += 8

    if !generations.isEmpty {
      caps(L("有新一代 · \(generations.count)", "NEW GENERATION · \(generations.count)"), id: "new")
      for m in generations { generationCard(m, info: info, inner: inner, stale: skipped.contains(m.side)) }
    }
    if !repos.isEmpty {
      caps(L("仓库有更新 · \(repos.count)", "REPOSITORY UPDATED · \(repos.count)"), id: "repo")
      for m in repos { repoCard(m, inner: inner, stale: skipped.contains(m.side)) }
    }
    if !same.isEmpty { sameSection(same, inner: inner) }
    if !unknown.isEmpty { unknownSection(unknown, inner: inner) }
    finish(keep)
  }
  private func finish(_ keep: NSPoint) {
    y += 30
    document.frame = NSRect(x: 0, y: 0, width: width, height: max(y, bounds.height))
    let top = min(keep.y, max(0, document.frame.height - scroll.contentView.bounds.height))
    scroll.contentView.scroll(to: NSPoint(x: 0, y: top))
    scroll.reflectScrolledClipView(scroll.contentView)
  }
  private func jump(_ id: String) {
    guard let top = anchors[id] else { return }
    let limit = max(0, document.frame.height - scroll.contentView.bounds.height)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: min(top, limit)))
    scroll.reflectScrolledClipView(scroll.contentView)
  }
  private func ignoredGeneration(_ m: ModelAdvice) -> Bool {
    (updates.book.findings[m.relativePath] ?? []).contains { $0.kind == .newGeneration && updates.book.ignored.contains($0.ignoreKey) }
  }

  private func header(_ info: AdviceInfo, inner: CGFloat) {
    text(L("模型更新", "Model Updates"), x: inset, width: inner, size: 20, weight: .bold)
    y += 2
    let h = info.hardware
    var hardware = "\(h.chip) · " + L("内存 \(h.memoryBytes >> 30) GB", "\(h.memoryBytes >> 30) GB memory")
    if let cores = h.gpuCores { hardware += L(" · GPU \(cores) 核", " · \(cores)-core GPU") }
    if let set = h.gpuWorkingSetBytes { hardware += L("，模型最多可用约 \(gb(set))", ", up to about \(gb(set)) for models") }
    text(hardware, x: inset, width: inner, size: 12, color: Ink.muted)
    var room = [String]()
    if let mac = info.macFreeBytes { room.append(L("Mac 可用 \(gb(mac))", "Mac \(gb(mac)) free")) }
    if let nas = info.nasFreeBytes { room.append(L("NAS 可用 \(gb(nas))", "NAS \(gb(nas)) free")) }
    if let since = info.usageSince { room.append(L("使用记录从 \(day(since)) 开始", "usage recorded since \(day(since))")) }
    if !room.isEmpty { text(room.joined(separator: " · "), x: inset, width: inner, size: 12, color: Ink.muted) }
    y += 12
    let check = ActionButton(info.checking ? L("检查中…", "Checking…") : L("检查升级", "Check for Upgrades"), symbol: "arrow.clockwise", look: .accent) { [weak self] in
      self?.updates.check()
      self?.reload()
    }
    check.isEnabled = !info.checking
    check.toolTip = L("只连接 huggingface.co，只发送模型卡里写着的公开仓库名和由它们得出的搜索词。", "Contacts huggingface.co only, sending public repository names from model cards and search words taken from them.")
    let settings = ActionButton(L("设置…", "Settings…"), look: .bare) { [weak self] in self?.main?.settings() }
    row([check, settings], x: inset)
    y += 14
  }

  /// When it last checked, or how far it is, and what it sends.
  private func status(_ info: AdviceInfo, inner: CGFloat) {
    let box = surface(Ink.card, stroke: Ink.border, radius: 10)
    place(box, x: inset, y: y, width: inner, height: 0)
    let top = y
    y += 10
    let x = inset + 14, w = inner - 28
    let models = info.lastRun?.models ?? 0, done = info.lastRun?.checked ?? 0
    if info.checking {
      let p = info.progress
      text(L("检查中…", "Checking…"), x: x, width: w, size: 12, weight: .semibold)
      y += 4
      let bar = BarView()
      bar.fraction = p.map { $0.total > 0 ? Double($0.done) / Double($0.total) : 0 } ?? 0
      place(bar, x: x, y: y, width: w, height: 5)
      y += 11
      var line = p.map { L("已查 \($0.done) / \($0.total)", "Checked \($0.done) of \($0.total)") } ?? L("正在读本地的模型卡", "Reading local model cards")
      if let current = p?.current { line += L(" · 正在查 \(current)", " · checking \(current)") }
      if let found = p?.found, found > 0 { line += L(" · 已找到 \(found) 个新一代", " · \(found) new generation(s) so far") }
      text(line + L("。查到的会先列在下面，可以关掉窗口，查完工具栏的“更新”会亮。", ". Results appear below as they come; you can close the window, and the toolbar's Updates lights up when it is done."),
        x: x, width: w, size: 12, color: Ink.muted)
    } else if let run = info.lastRun, let stopped = run.stopped {
      let retry = ActionButton(L("重试", "Retry"), symbol: "arrow.clockwise", look: .soft) { [weak self] in
        self?.updates.check()
        self?.reload()
      }
      let line: String
      switch stopped {
      case "offline":
        let last = info.models.compactMap(\.checked).filter { $0 < run.at }.max()
        line = L("连不上 huggingface.co（15 秒没有回应）。", "Cannot reach huggingface.co (no answer in 15 seconds). ")
          + (last.map { L("下面是 \(short($0)) 那次检查的结果。", "Below are the results of the check on \(short($0)).") } ?? "")
      case "too_many":
        line = L("Hugging Face 说请求太多，先停了。已查 \(done) 个，剩下 \(models - done) 个稍后再查。查到的已经列出来。",
          "Hugging Face asked for fewer requests, so the check stopped. \(done) checked, \(models - done) left for later; what was found is listed.")
      default:
        line = L("这次的请求数到了上限：已查 \(done) 个，剩下 \(models - done) 个下次再查。",
          "This check used up its requests: \(done) checked, \(models - done) left for next time.")
      }
      let h = text(line, x: x, width: w - retry.fittingWidth - 10, size: 12, weight: .semibold, advance: false)
      place(retry, x: inset + inner - 14 - retry.fittingWidth, y: y + max(0, (h - 28) / 2), width: retry.fittingWidth, height: 28)
      y += max(h, 28)
    } else {
      let last = info.lastCheck.map { L("上次检查：", "Last checked: ") + when($0) } ?? L("还没有检查过", "Not checked yet")
      var rest = [String]()
      if let run = info.lastRun {
        rest.append(L("查了 \(run.models) 个模型，用了 \(Int(run.seconds.rounded())) 秒", "\(run.models) models in \(Int(run.seconds.rounded())) s"))
      }
      rest.append(L("不会自动下载，也不会替换或删除文件", "nothing is downloaded, replaced or deleted by itself"))
      let field = NSTextField(wrappingLabelWithString: "")
      let string = NSMutableAttributedString(string: last, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor])
      string.append(NSAttributedString(string: " · " + rest.joined(separator: " · "), attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Ink.muted]))
      field.attributedStringValue = string
      field.preferredMaxLayoutWidth = w
      let h = ceil(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: w, height: 1000)).height ?? 16)
      place(field, x: x - 2, y: y, width: w + 4, height: h)
      y += h
    }
    y += 5
    let lock = NSImageView(image: NSImage(systemSymbolName: "lock", accessibilityDescription: nil) ?? NSImage())
    lock.contentTintColor = Ink.muted
    lock.symbolConfiguration = .init(pointSize: 10.5, weight: .regular)
    place(lock, x: x, y: y + 1, width: 13, height: 13)
    text(L("只连接 huggingface.co，只发送公开的模型名（模型卡里写的仓库名）。文件夹名、文件名、路径和这台 Mac 的信息都不发送。",
      "Only huggingface.co is contacted, and only public model names (repository names written in model cards) are sent. Folder names, file names, paths and anything about this Mac are not."),
      x: x + 18, width: w - 18, size: 12, color: Ink.muted)
    // A library that was not connected: its models show the last results.
    if let run = info.lastRun, run.skipped.contains("nas"), !info.checking {
      y += 8
      let rule = surface(Ink.rule, radius: 0)
      place(rule, x: x, y: y, width: w, height: 1)
      y += 9
      let connect = ActionButton(L("连接 NAS", "Connect NAS"), symbol: "network", look: .soft) { [weak self] in self?.main?.connectNAS() }
      let count = info.models.filter { $0.side == "nas" }.count
      let tag = Capsule(L("NAS 未连接", "NAS not connected"), fill: Ink.grayFill, color: Ink.grayText, size: 11)
      place(tag, x: x, y: y + 2, width: tag.fitting.width, height: 20)
      let h = text(L("NAS 上的 \(count) 个模型这次没查，读不到它们的模型卡。下面列的是上次的结果，标着“上次”。", "The \(count) models on the NAS were not checked: their model cards could not be read. They show the last results, marked Last."),
        x: x + tag.fitting.width + 8, width: w - tag.fitting.width - connect.fittingWidth - 18, size: 12, color: Ink.muted, advance: false)
      place(connect, x: inset + inner - 14 - connect.fittingWidth, y: y, width: connect.fittingWidth, height: 28)
      y += max(h, 28)
    }
    y += 10
    box.frame.size.height = y - top
  }

  // MARK: a new generation

  private func levelCapsule(_ level: UpgradeAdvice.Level?) -> Capsule? {
    switch level {
    case .upgrade: return Capsule(L("建议升级", "Upgrade"), fill: Ink.greenFill, color: Ink.greenText)
    case .consider: return Capsule(L("值得一看", "Worth a look"), fill: Ink.warmFill, color: Ink.warmText)
    case .skip: return Capsule(L("暂不需要", "Not now"), fill: Ink.grayFill, color: Ink.grayText)
    case nil: return nil
    }
  }
  /// The place, the name, a "last time" tag and the level, on one line.
  private func titleLine(_ m: ModelAdvice, level: UpgradeAdvice.Level?, x: CGFloat, width: CGFloat, stale: Bool) {
    let (where_, color) = place(of: m)
    let pill = Pill()
    pill.set(where_, color)
    place(pill, x: x, y: y + 1, width: pill.fittingWidth, height: 20)
    var right = x + width
    if let badge = levelCapsule(level) {
      right -= badge.fitting.width
      place(badge, x: right, y: y, width: badge.fitting.width, height: 22)
      right -= 8
    }
    if stale {
      let tag = Capsule(L("上次", "Last") + (m.checked.map { " · " + short($0) } ?? ""), fill: Ink.grayFill, color: Ink.grayText, size: 11)
      right -= tag.fitting.width
      place(tag, x: right, y: y + 1, width: tag.fitting.width, height: 20)
      right -= 8
    }
    let left = x + pill.fittingWidth + 8
    let h = text(m.name, x: left, width: right - left, size: 14, weight: .semibold, at: y + 1, advance: false)
    y += max(22, h + 2) + 6
  }
  private func usageText(_ m: ModelAdvice, since: Date?) -> String {
    let u = m.usage
    if u.daysUsed30 > 0 {
      var line = L("最近 30 天用了 \(u.daysUsed30) 天", "used on \(u.daysUsed30) of the last 30 days")
      if let last = u.lastUsed { line += L("，最近一次 \(short(last))", ", last on \(short(last))") }
      if let app = u.apps.first { line += L("（\(app)）", " (\(app))") }
      return line
    }
    let tracked = u.daysSampled90 ?? since.map { max(0, Int(Date().timeIntervalSince($0) / 86400)) } ?? 0
    if tracked < 1 { return L("还没有使用记录", "no usage recorded yet") }
    return L("最近 30 天没用过", "not used in the last 30 days") + (tracked < 30 ? L("（使用记录只有 \(tracked) 天）", " (only \(tracked) days recorded)") : "")
  }
  /// "Qwen 3.8 · Coder-Next · 1800 亿参数 · MLX-Serve 混合 4/8 bit".
  private func recognised(_ g: Generation) -> String {
    var parts = [String]()
    if let name = ModelName.parse(g.from.name) {
      parts.append(name.familyText + " " + name.versionText)
      let rest = Advisor.generationLabel(g.from.name).rest
      if !rest.isEmpty { parts.append(rest) }
    } else {
      parts.append(g.from.name)
    }
    if let n = g.from.parameters { parts.append(Advisor.parameters(n)) }
    let shape = [g.format.map(Advisor.formatName), g.quant.map(Advisor.quantName)].compactMap { $0 }.joined(separator: " ")
    if !shape.isEmpty { parts.append(shape) }
    return L("认出：", "Recognised: ") + parts.joined(separator: " · ")
  }
  private func factsLine(_ f: RepoFacts, otherTask: String?) -> String {
    var parts = [String]()
    if let date = f.created { parts.append(day(date)) }
    if let task = f.task, let other = otherTask, task != other { parts.append(Advisor.taskName(task)) }
    if let n = f.parameters { parts.append(Advisor.parameters(n)) }
    if let license = f.license { parts.append(license) }
    return parts.joined(separator: " · ")
  }
  private func copyCells(_ c: Conversion, g: Generation, hardware: HardwareInfo) -> CopyRow.Cells {
    var notes = [String]()
    if c.sameQuant { notes.append(L("量化和你这份一样", "same quantisation as yours")) }
    if !c.sameFormat {
      let theirs = c.format.map(Advisor.formatName) ?? L("别的", "another")
      notes.append(L("\(theirs) 格式，不是 \(g.format.map(Advisor.formatName) ?? "") 的", "\(theirs) format, not \(g.format.map(Advisor.formatName) ?? "")"))
    }
    switch c.maker {
    case "converter": notes.append(L("你这份的转换者", "who made your copy"))
    case "upstream": notes.append(L("原作者发布", "from the original author"))
    case "community": notes.append(L("社区转换", "community conversion"))
    default: notes.append(L("个人转换", "personal conversion") + (c.license == nil ? L("，没写许可证", ", no licence given") : ""))
    }
    if !c.others.isEmpty { notes.append(L("同一处还有 \(c.others.joined(separator: "、"))", "also \(c.others.joined(separator: ", ")) there")) }
    if c.gated == true { notes.append(L("要登录并接受许可", "sign-in and licence needed")) }
    let fit = Advisor.fit(c.bytes, hardware)
    let (fitText, fitColor): (String, NSColor) =
      fit == "fits" ? (L("放得下", "Fits"), .systemGreen) : fit == "tight" ? (L("偏紧", "Tight"), .systemOrange)
      : fit == "too_big" ? (L("放不下", "Too big"), .systemRed) : ("—", Ink.muted)
    return CopyRow.Cells(
      repo: c.repo, note: notes.joined(separator: L("；", "; ")), quant: c.quant.map(Advisor.quantName) ?? "—",
      size: c.bytes.map(gb) ?? "—", fit: fitText, fitColor: fitColor, date: c.created.map(short) ?? "—")
  }

  private func generationCard(_ m: ModelAdvice, info: AdviceInfo, inner: CGFloat, stale: Bool) {
    guard let finding = m.findings.first(where: { $0.kind == .newGeneration }), let g = finding.generation else { return }
    let advice = m.generationAdvice
    let card = surface(Ink.card, stroke: Ink.border, radius: 12)
    place(card, x: inset, y: y, width: inner, height: 0)
    let top = y
    let x = inset + 18, w = inner - 36
    y += 18
    titleLine(m, level: advice?.level, x: x, width: w, stale: stale)
    text([gb(m.sizeBytes), usageText(m, since: info.usageSince), recognised(g)].joined(separator: " · "), x: x, width: w, size: 12, color: Ink.muted)
    y += 12

    // From the model it was made from to the new one.
    let arrow: CGFloat = 22, boxW = (w - arrow - 20) / 2
    func box(_ caption: String, _ facts: RepoFacts, other: RepoFacts, warm: Bool, at left: CGFloat) -> SurfaceView {
      let view = surface(warm ? Ink.warm : Ink.well, stroke: warm ? Ink.warmBorder : nil, radius: 8)
      place(view, x: left, y: y, width: boxW, height: 0)
      let start = y
      y += 10
      text(caption, x: left + 12, width: boxW - 24, size: 11, color: warm ? Ink.warmText : Ink.muted)
      y += 1
      text(facts.repo, x: left + 12, width: boxW - 24, size: 13, weight: .semibold)
      y += 1
      text(factsLine(facts, otherTask: other.task), x: left + 12, width: boxW - 24, size: 12, color: Ink.muted)
      y += 10
      view.frame.size.height = y - start
      y = start
      return view
    }
    let start = y
    let a = box(L("现在的上游", "Made from"), g.from, other: g.to, warm: false, at: x)
    let b = box(g.renamed ? L("新一代（改了名字）", "New generation (renamed)") : L("新一代", "New generation"), g.to, other: g.from, warm: true, at: x + boxW + arrow + 20)
    let height = max(a.frame.height, b.frame.height)
    a.frame.size.height = height
    b.frame.size.height = height
    let icon = NSImageView(image: NSImage(systemSymbolName: "arrow.right", accessibilityDescription: nil) ?? NSImage())
    icon.contentTintColor = ShelfStyle.accent
    icon.symbolConfiguration = .init(pointSize: 16, weight: .semibold)
    place(icon, x: x + boxW + 10, y: start + height / 2 - 11, width: arrow, height: 22)
    y = start + height + 12

    // Why, or why not.
    for reason in advice?.reasons ?? [] {
      let bullet = label("•", size: 12.5, color: Ink.muted)
      place(bullet, x: x + 4, y: y, width: 10, height: 17)
      text(reason, x: x + 18, width: w - 18, size: 12.5)
      y += 3
    }
    y += 9

    // The copies to choose from, and the command for the chosen one.
    let copies = g.conversions
    var command: String?
    if !copies.isEmpty {
      let index = min(chosen[m.relativePath] ?? 0, copies.count - 1)
      let format = g.format.map(Advisor.formatName)
      text(format.map { L("和你现在同格式的版本（\($0)）", "Copies in your format (\($0))") } ?? L("可以下载的版本", "Copies to download"),
        x: x, width: w, size: 12, weight: .semibold)
      y += 6
      let table = surface(Ink.card, stroke: Ink.border, radius: 8)
      table.layer?.masksToBounds = true
      place(table, x: x, y: y, width: w, height: 0)
      var rowY: CGFloat = 0
      let rows: [CopyRow] = [CopyRow(nil)] + copies.map { CopyRow(copyCells($0, g: g, hardware: info.hardware)) }
      for (i, row) in rows.enumerated() {
        let h = CopyRow.height(row.cells, width: w)
        row.selected = i - 1 == index
        row.last = i == rows.count - 1
        if i > 0 {
          row.choose = { [weak self] in
            self?.chosen[m.relativePath] = i - 1
            self?.reload()
          }
        }
        place(row, x: 0, y: rowY, width: w, height: h, in: table)
        rowY += h
      }
      table.frame.size.height = rowY
      y += rowY + 6
      let budget = UInt64(Double(info.hardware.weightBudget) * 0.7)
      text(L("放得下：权重不超过 GPU 可用内存的 70%（约 \(gb(budget))）。只列原作者、社区组织和你这份的转换者发布的版本；没有同量化的版本时，才列个人转换的。",
        "Fits: the weights take at most 70% of the GPU memory (about \(gb(budget))). Only copies by the original author, community groups and whoever made your copy are listed; personal conversions only when none of those has your quantisation."),
        x: x, width: w, size: 11, color: Ink.muted)
      y += 10
      let pick = copies[index]
      command = Advisor.download(pick, macLibrary: updates.model.root(0)?.path, target: m.relativePath)
      let well = surface(Ink.well, radius: 8)
      place(well, x: x, y: y, width: w, height: 0)
      let wellTop = y
      y += 10
      text(command ?? L("先在 Mac 上选择放模型的文件夹，才能给出下载命令。", "Choose the model folder on the Mac first to get a download command."),
        x: x + 12, width: w - 24, size: 11.5, color: Ink.code, mono: command != nil)
      if let bytes = pick.bytes {
        y += 3
        var free = info.macFreeBytes.map { L("，现在可用 \(gb($0))", "; \(gb($0)) free now") } ?? ""
        if let room = info.macFreeBytes, room < bytes { free += L("，不够，要先腾出 \(gb(bytes - room))", ": not enough, \(gb(bytes - room)) more needed") }
        text(L("下载到 Mac 要 \(gb(bytes))\(free)。", "Downloading to the Mac takes \(gb(bytes))\(free)."), x: x + 12, width: w - 24, size: 12, color: Ink.muted)
      }
      y += 10
      well.frame.size.height = y - wellTop
      y += 10
    }
    // Keep the old one until the new one works.
    let old = Advisor.generationLabel(g.from.name).label
    let side = m.side == "mac" ? "Mac" : "NAS"
    text(m.side == "mac" && m.usage.daysUsed30 > 0
      ? L("旧版先留着：新版用顺手以后，可以把 \(old) 移到 NAS。", "Keep the old one for now: once the new one works for you, \(old) can move to the NAS.")
      : L("旧版先别删：新版跑通以后，再决定要不要删掉 \(side) 上的 \(old)（\(gb(m.sizeBytes))）。", "Keep the old one until the new one runs; then decide whether to delete \(old) on the \(side) (\(gb(m.sizeBytes)))."),
      x: x, width: w, size: 12, color: Ink.muted)
    y += 12
    var buttons: [NSView] = [ActionButton(L("在 Hugging Face 打开", "Open on Hugging Face"), symbol: "safari", look: .soft) {
      if let url = URL(string: "https://huggingface.co/" + g.to.repo) { NSWorkspace.shared.open(url) }
    }]
    if let command {
      let done = copied == m.relativePath
      buttons.append(ActionButton(done ? L("已复制", "Copied") : L("复制下载命令", "Copy Download Command"), symbol: done ? "checkmark" : "doc.on.doc", look: .soft) { [weak self] in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        self?.copied = m.relativePath
        self?.reload()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
          guard self?.copied == m.relativePath else { return }
          self?.copied = nil
          self?.reload()
        }
      })
    }
    buttons.append(ActionButton(L("忽略这个版本", "Ignore This Version"), look: .bare) { [weak self] in
      self?.updates.ignore(finding)
      self?.reload()
    })
    row(buttons, x: x - 2)
    y += 18
    card.frame.size.height = y - top
    y += 14
  }

  // MARK: an update of the same repository

  private func repoCard(_ m: ModelAdvice, inner: CGFloat, stale: Bool) {
    let card = surface(Ink.card, stroke: Ink.border, radius: 12)
    place(card, x: inset, y: y, width: inner, height: 0)
    let top = y
    let x = inset + 18, w = inner - 36
    y += 18
    titleLine(m, level: m.advice?.level, x: x, width: w, stale: stale)
    let news = m.findings.filter { $0.isNews && $0.kind != .newGeneration }
    text(([gb(m.sizeBytes)] + news.map(Advisor.describe)).joined(separator: " · "), x: x, width: w, size: 12, color: Ink.muted)
    y += 8
    for reason in m.advice?.reasons ?? [] {
      let bullet = label("•", size: 12.5, color: Ink.muted)
      place(bullet, x: x + 4, y: y, width: 10, height: 17)
      text(reason, x: x + 18, width: w - 18, size: 12.5)
      y += 3
    }
    if let command = m.advice?.command {
      y += 9
      let well = surface(Ink.well, radius: 8)
      place(well, x: x, y: y, width: w, height: 0)
      let wellTop = y
      y += 10
      text(command, x: x + 12, width: w - 24, size: 11.5, color: Ink.code, mono: true)
      y += 10
      well.frame.size.height = y - wellTop
    }
    y += 12
    var buttons = [NSView]()
    if let first = news.first {
      buttons.append(ActionButton(L("在 Hugging Face 打开", "Open on Hugging Face"), symbol: "safari", look: .soft) {
        if let url = URL(string: "https://huggingface.co/" + first.repo) { NSWorkspace.shared.open(url) }
      })
    }
    if let command = m.advice?.command {
      let key = "repo:" + m.relativePath, done = copied == key
      buttons.append(ActionButton(done ? L("已复制", "Copied") : L("复制下载命令", "Copy Download Command"), symbol: done ? "checkmark" : "doc.on.doc", look: .soft) { [weak self] in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        self?.copied = key
        self?.reload()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
          guard self?.copied == key else { return }
          self?.copied = nil
          self?.reload()
        }
      })
    }
    buttons.append(ActionButton(L("忽略这个版本", "Ignore This Version"), look: .bare) { [weak self] in
      for f in news { self?.updates.ignore(f) }
      self?.reload()
    })
    row(buttons, x: x - 2)
    y += 18
    card.frame.size.height = y - top
    y += 14
  }

  // MARK: nothing new, and not recognised

  /// Why a model has nothing new: the same commit, the latest generation.
  private func sameReason(_ m: ModelAdvice) -> String {
    var parts = [String]()
    if let f = m.findings.first(where: { $0.kind == .current || $0.kind == .docsOnly }) {
      if f.unsure {
        parts.append(L("没有下载记录，只能比文件大小，看不出是不是 \(f.repo) 最新的提交", "no download record: only sizes could be compared, so it cannot tell whether this is the latest commit of \(f.repo)"))
      } else if f.comparedBy == "branch", let branch = f.files.first {
        parts.append(L("是 \(f.repo) 的 \(branch) 分支的最新版本", "the latest on the \(branch) branch of \(f.repo)"))
      } else {
        let commit = f.commit.map { L("（\($0.prefix(7))）", " (\($0.prefix(7)))") } ?? ""
        parts.append(L("和 \(f.repo) 最新提交一致\(commit)", "the same as the latest commit of \(f.repo)\(commit)")
          + (f.kind == .docsOnly ? L("，只有说明文件有更新", "; only its documents changed") : ""))
      }
    }
    if let f = m.findings.first(where: { $0.kind == .loginNeeded }) {
      parts.append(L("\(f.repo) 要登录 Hugging Face 才能查", "\(f.repo) needs a Hugging Face sign-in"))
    }
    if let g = m.findings.first(where: { $0.kind == .latestGeneration }) {
      parts.append(L("上游 \(g.repo)", "upstream \(g.repo)") + (g.date.map { L("（\(short($0))）", " (\(short($0)))") } ?? "") + L("还是最新一代", " is still the latest generation"))
    } else if ignoredGeneration(m) {
      parts.append(L("新一代已忽略", "the new generation was ignored"))
    } else if m.source != nil {
      parts.append(L("上游的名字里没有版本号，看不出有没有新一代", "the upstream name has no version, so a newer generation cannot be told"))
    }
    return parts.joined(separator: L("。", ". ")) + L("。", ".")
  }
  /// A section that lists names, and explains each when opened.
  private func foldable(_ id: String, title: String, names: [String], intro: String? = nil) -> Bool {
    caps(title, id: id)
    let isOpen = opened.contains(id)
    let toggle = ActionButton(isOpen ? L("收起", "Hide") : L("展开说明", "Show Details"), symbol: isOpen ? "chevron.up" : "chevron.down", look: .bare) { [weak self] in
      guard let self else { return }
      if self.opened.contains(id) { self.opened.remove(id) } else { self.opened.insert(id) }
      self.reload()
    }
    place(toggle, x: width - inset - toggle.fittingWidth, y: y - 28, width: toggle.fittingWidth, height: 24)
    if let intro {
      text(intro, x: inset, width: width - inset * 2, size: 12, color: Ink.muted)
      y += 6
    }
    if !isOpen { text(names.joined(separator: L("、", ", ")), x: inset, width: width - inset * 2, size: 12, color: Ink.muted) }
    return isOpen
  }
  private func sameSection(_ models: [ModelAdvice], inner: CGFloat) {
    y += 6
    guard foldable("same", title: L("没有新一代 · \(models.count)", "NO NEW GENERATION · \(models.count)"), names: models.map(\.name)) else { return }
    for m in models {
      let start = y
      let name = text(m.name, x: inset, width: inner * 0.38 - 12, size: 12, weight: .semibold, advance: false)
      let reason = text(sameReason(m), x: inset + inner * 0.38, width: inner * 0.62, size: 12, color: Ink.muted, advance: false)
      y = start + max(name, reason) + 8
    }
  }
  private func unknownSection(_ models: [ModelAdvice], inner: CGFloat) {
    y += 14
    let intro = L("这些模型没有模型卡，或模型卡里没写来源。文件夹名和文件名不会发出去，所以查不了。知道来源的可以设置；也可以在 Claude 里说“帮我找这几个的来源”（/modelshelf:upgrades），它同样只查 Hugging Face，找到后交给应用核对。",
      "These models have no model card, or a card that does not say where they come from. Folder and file names are not sent, so they cannot be looked up. Set the source when you know it, or ask Claude to find it (/modelshelf:upgrades): it also asks only Hugging Face, and the app checks what it finds.")
    let isOpen = foldable("unknown", title: L("认不出来源 · \(models.count)", "SOURCE UNKNOWN · \(models.count)"), names: models.map(\.name), intro: intro)
    guard isOpen else { return }
    y += 6
    for m in models {
      let side = m.side == "mac" ? 0 : 1
      let (where_, _) = place(of: m)
      let set = ActionButton(L("设置来源…", "Set Source…"), look: .soft) { [weak self] in
        guard let package = self?.updates.model.packages(side).first(where: { $0.target == m.relativePath }) else { return }
        self?.main?.askSource(package, side: side)
      }
      let h = text("\(m.name)  ·  \(where_)  ·  \(gb(m.sizeBytes))", x: inset, width: inner - set.fittingWidth - 12, size: 12, at: y + 5, advance: false)
      place(set, x: inset + inner - set.fittingWidth, y: y, width: set.fittingWidth, height: 26)
      y += max(h + 10, 30)
    }
  }
}
