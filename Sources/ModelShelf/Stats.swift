import AppKit
import ModelShelfCore
import ModelShelfDesktop

/// Preferences added with the launch animation, the dashboard and the menu bar item.
enum Prefs {
  private static func flag(_ key: String, default value: Bool) -> Bool {
    UserDefaults.standard.object(forKey: key) == nil ? value : UserDefaults.standard.bool(forKey: key)
  }
  static var launchAnimation: Bool {
    get { flag("launchAnimation", default: true) }
    set { UserDefaults.standard.set(newValue, forKey: "launchAnimation") }
  }
  /// Show the dashboard by itself after the app has been left alone for a while.
  static var idleDashboard: Bool {
    get { flag("idleDashboard", default: true) }
    set { UserDefaults.standard.set(newValue, forKey: "idleDashboard") }
  }
  static var idleMinutes: Double {
    get { UserDefaults.standard.object(forKey: "idleMinutes") == nil ? 3 : UserDefaults.standard.double(forKey: "idleMinutes") }
    set { UserDefaults.standard.set(newValue, forKey: "idleMinutes") }
  }
  static var menuBar: Bool {
    get { flag("menuBar", default: true) }
    set { UserDefaults.standard.set(newValue, forKey: "menuBar") }
  }
  /// Closing the window leaves the app running behind its menu bar item.
  static var keepRunning: Bool {
    get { flag("keepRunning", default: true) }
    set { UserDefaults.standard.set(newValue, forKey: "keepRunning") }
  }
  static let menuChoices: [(key: String, title: String)] = [
    ("cpu", "CPU 占用"), ("mem", "内存占用"), ("net", "网络速度"), ("mac", "Mac 可用空间"),
    ("nas", "NAS 可用空间"), ("use", "使用中的模型数"),
  ]
  static var menuItems: [String] {
    get { UserDefaults.standard.stringArray(forKey: "menuItems") ?? ["cpu", "mem"] }
    set { UserDefaults.standard.set(newValue, forKey: "menuItems") }
  }
}
func percentText(_ fraction: Double) -> String { "\(Int((min(1, max(0, fraction)) * 100).rounded()))%" }
/// "182M", "3.2K": bytes per second in the least space.
func rateText(_ bytesPerSecond: Double) -> String {
  let v = max(0, bytesPerSecond)
  if v >= 1e9 { return String(format: "%.1fG", v / 1e9) }
  if v >= 1e6 { return String(format: v >= 1e7 ? "%.0fM" : "%.1fM", v / 1e6) }
  if v >= 1e3 { return String(format: "%.0fK", v / 1e3) }
  return "0K"
}
/// Samples the system every two seconds and keeps two minutes of history.
final class StatsHub {
  static let shared = StatsHub()
  private(set) var latest = SystemSnapshot()
  private(set) var cpuHistory = [Double](), memoryHistory = [Double](), inHistory = [Double](),
    outHistory = [Double](), gpuHistory = [Double]()
  /// Library folders whose volumes are measured (nil while a side is offline).
  var paths: [String?] = [nil, nil]
  private(set) var space: [(free: UInt64, total: UInt64)?] = [nil, nil]
  var listeners = [() -> Void]()
  private let sampler = SystemSampler(), queue = DispatchQueue(label: "modelshelf.stats")
  private var timer: Timer?, sampling = false
  func start() {
    guard timer == nil else { return }
    let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    tick()
  }
  private func tick() {
    guard !sampling else { return }
    sampling = true
    let paths = self.paths
    queue.async {
      let snapshot = self.sampler.sample()
      // A share that has gone away can make this slow; it is off the main thread.
      let space = paths.map { $0.flatMap(volumeSpace) }
      DispatchQueue.main.async {
        self.sampling = false
        self.latest = snapshot
        self.space = space
        func push(_ list: inout [Double], _ value: Double) {
          list.append(value)
          if list.count > 60 { list.removeFirst(list.count - 60) }
        }
        push(&self.cpuHistory, snapshot.cpu)
        push(
          &self.memoryHistory,
          snapshot.memoryTotal > 0 ? Double(snapshot.memoryUsed) / Double(snapshot.memoryTotal) : 0)
        push(&self.inHistory, snapshot.netIn)
        push(&self.outHistory, snapshot.netOut)
        push(&self.gpuHistory, snapshot.gpu ?? 0)
        self.listeners.forEach { $0() }
      }
    }
  }
}
/// The quiet full-window page: a few figures in type, each followed by a
/// thin line of its last two minutes. It uses the window's own background.
final class DashboardView: NSView {
  let model: Coordinator
  var dismiss: (() -> Void)?, reveal: ((ModelPackage) -> Void)?
  private var revealRows = [(rect: NSRect, package: ModelPackage)]()
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  /// A click returns to the shelves even when the app was in the background.
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  init(model: Coordinator) {
    self.model = model
    super.init(frame: .zero)
    setAccessibilityLabel("系统状态")
  }
  required init?(coder: NSCoder) { fatalError() }
  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    if let row = revealRows.first(where: { $0.rect.contains(point) }) {
      reveal?(row.package)
    } else {
      dismiss?()
    }
  }
  override func keyDown(with event: NSEvent) { dismiss?() }
  override func cancelOperation(_ sender: Any?) { dismiss?() }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
  private func text(
    _ string: String, _ rect: NSRect, _ font: NSFont, _ color: NSColor,
    align: NSTextAlignment = .left, kern: CGFloat = 0
  ) {
    let style = NSMutableParagraphStyle()
    style.alignment = align
    style.lineBreakMode = .byTruncatingMiddle
    (string as NSString).draw(
      with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
      attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style, .kern: kern])
  }
  private func caption(_ string: String, _ point: NSPoint, width: CGFloat = 300) {
    text(string, NSRect(x: point.x, y: point.y, width: width, height: 14), ShelfStyle.mono(10.5, .medium), .secondaryLabelColor, kern: 2.2)
  }
  private func gb(_ bytes: UInt64) -> String { bytesText(Int64(min(bytes, UInt64(Int64.max)))) }
  /// A thin line of the history, ending in a dot at the current value.
  private func trace(_ values: [Double], _ rect: NSRect, top: Double, color: NSColor = .labelColor, dot: Bool = true) {
    ShelfStyle.hairline.setFill()
    NSRect(x: rect.minX, y: rect.maxY, width: rect.width, height: 1).fill()
    guard values.count > 1, top > 0 else { return }
    // Sixty samples fill the width; a shorter history grows in from the right.
    let step = rect.width / 59
    let path = NSBezierPath()
    var last = NSPoint.zero
    for (i, value) in values.enumerated() {
      last = NSPoint(
        x: rect.maxX - step * CGFloat(values.count - 1 - i),
        y: rect.maxY - rect.height * CGFloat(min(1, max(0, value / top))))
      if i == 0 { path.move(to: last) } else { path.line(to: last) }
    }
    color.withAlphaComponent(0.75).setStroke()
    path.lineWidth = 1.2
    path.lineJoinStyle = .round
    path.stroke()
    if dot {
      ShelfStyle.accent.setFill()
      NSBezierPath(ovalIn: NSRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)).fill()
    }
  }
  /// A hairline with the used part drawn heavier.
  private func proportion(_ fraction: Double, _ rect: NSRect) {
    ShelfStyle.hairline.setFill()
    NSRect(x: rect.minX, y: rect.midY, width: rect.width, height: 1).fill()
    NSColor.labelColor.withAlphaComponent(0.75).setFill()
    NSRect(x: rect.minX, y: rect.midY - 1, width: rect.width * CGFloat(min(1, max(0, fraction))), height: 3).fill()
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
    revealRows = []
    let hub = StatsHub.shared, s = hub.latest
    let w = bounds.width, h = bounds.height
    let left: CGFloat = 108, right = w - 72
    ShelfStyle.accent.setFill()
    NSBezierPath(ovalIn: NSRect(x: 90, y: 21, width: 9, height: 9)).fill()
    text("MODELSHELF", NSRect(x: 108, y: 17, width: 200, height: 16), ShelfStyle.mono(12.5, .semibold), .labelColor, kern: 2.6)
    text("点任意处回到书架", NSRect(x: right - 300, y: 18, width: 300, height: 16), .systemFont(ofSize: 12), .tertiaryLabelColor, align: .right)
    // Four readings, each a number in type and a line.
    let memory = s.memoryTotal > 0 ? Double(s.memoryUsed) / Double(s.memoryTotal) : 0
    let average = hub.cpuHistory.suffix(30)
    let pressure = s.pressure >= 4 ? "紧张" : s.pressure == 2 ? "偏高" : "正常"
    let peak = max(1e5, (hub.inHistory + hub.outHistory).max() ?? 0)
    let days = Int(s.uptime) / 86400, hours = Int(s.uptime) % 86400 / 3600, minutes = Int(s.uptime) % 3600 / 60
    var rows: [(String, String, String, String, [Double], Double, [Double]?)] = [
      ("CPU", "\(Int((s.cpu * 100).rounded()))", "%",
        "\(s.cores.count) 核 · 一分钟平均 \(percentText(average.isEmpty ? 0 : average.reduce(0, +) / Double(average.count)))",
        hub.cpuHistory, 1, nil),
      ("内存", "\(Int((memory * 100).rounded()))", "%",
        "\(gb(s.memoryUsed)) / \(gb(s.memoryTotal)) · 压力\(pressure)", hub.memoryHistory, 1, nil),
    ]
    if let gpu = s.gpu {
      rows.append(("GPU", "\(Int((gpu * 100).rounded()))", "%",
        "已开机 " + (days > 0 ? "\(days) 天 \(hours) 小时" : "\(hours) 小时 \(minutes) 分"), hub.gpuHistory, 1, nil))
    }
    rows.append(("网络", rateText(s.netOut), "B/s ↑", "↓ \(rateText(s.netIn))B/s · 两分钟内最高 \(rateText(peak))B/s", hub.outHistory, peak, hub.inHistory))
    let top: CGFloat = 76, lower = max(170, h * 0.24)
    let rowHeight = (h - top - lower - 20) / CGFloat(rows.count)
    let numberSize = min(58, rowHeight * 0.44)
    let chartLeft = left + 330
    for (i, row) in rows.enumerated() {
      let y = top + CGFloat(i) * rowHeight
      caption(row.0, NSPoint(x: left, y: y + 8))
      let number = NSFont.monospacedDigitSystemFont(ofSize: numberSize, weight: .light)
      let numberWidth = (row.1 as NSString).size(withAttributes: [.font: number]).width
      text(row.1, NSRect(x: left - 2, y: y + 24, width: 300, height: numberSize * 1.25), number, .labelColor)
      text(row.2, NSRect(x: left + numberWidth + 6, y: y + 24 + numberSize * 0.62, width: 100, height: 18), .systemFont(ofSize: 14), .secondaryLabelColor)
      text(row.3, NSRect(x: left, y: y + 30 + numberSize * 1.2, width: 310, height: 16), .systemFont(ofSize: 12), .secondaryLabelColor)
      let chart = NSRect(x: chartLeft, y: y + 26, width: right - chartLeft, height: rowHeight - 52)
      if let second = row.6 { trace(second, chart, top: row.5, color: .tertiaryLabelColor, dot: false) }
      trace(row.4, chart, top: row.5)
    }
    // Storage, models and what is in use, as plain lines of type.
    let baseY = h - lower
    ShelfStyle.hairline.setFill()
    NSRect(x: left, y: baseY, width: right - left, height: 1).fill()
    let column = (right - left) / 3
    caption("存储", NSPoint(x: left, y: baseY + 22))
    for side in 0...1 {
      let y = baseY + 48 + CGFloat(side) * 46
      let name = side == 0 ? "Mac" : "NAS"
      if model.online[side], let space = hub.space[side], space.total > 0 {
        text("\(name)　\(gb(space.free)) 可用", NSRect(x: left, y: y, width: column - 50, height: 18), .systemFont(ofSize: 14), .labelColor)
        text("共 \(gb(space.total))", NSRect(x: left, y: y, width: column - 50, height: 18), .systemFont(ofSize: 12), .secondaryLabelColor, align: .right)
        proportion(1 - Double(space.free) / Double(space.total), NSRect(x: left, y: y + 22, width: column - 50, height: 8))
      } else {
        text("\(name)　\(model.root(side) == nil ? "还没有选择目录" : "未连接")", NSRect(x: left, y: y, width: column - 50, height: 18), .systemFont(ofSize: 14), .secondaryLabelColor)
      }
    }
    let middle = left + column
    caption("模型", NSPoint(x: middle, y: baseY + 22))
    for side in 0...1 {
      let packages = side == 0 ? model.localPackages : model.remotePackages
      let size = packages.reduce(UInt64(0)) { $0 + UInt64($1.size) }
      text(
        "\(side == 0 ? "Mac" : "NAS")　\(packages.count) 个 · \(gb(size))",
        NSRect(x: middle, y: baseY + 48 + CGFloat(side) * 26, width: column - 50, height: 18), .systemFont(ofSize: 14),
        model.online[side] ? .labelColor : .secondaryLabelColor)
    }
    if let largest = (model.localPackages + model.remotePackages).max(by: { $0.size < $1.size }) {
      text("最大　\(largest.name) · \(gb(UInt64(largest.size)))", NSRect(x: middle, y: baseY + 100, width: column - 50, height: 16), .systemFont(ofSize: 12), .secondaryLabelColor)
    }
    let third = left + column * 2
    caption("使用中", NSPoint(x: third, y: baseY + 22))
    let held = model.localPackages.compactMap { package -> (ModelPackage, [ProcessUse])? in
      let processes = model.processes(of: package)
      return processes.isEmpty ? nil : (package, processes)
    }
    if held.isEmpty {
      text("没有模型被其他程序占用", NSRect(x: third, y: baseY + 48, width: column, height: 18), .systemFont(ofSize: 14), .secondaryLabelColor)
    } else {
      let fits = max(1, Int((lower - 60) / 40))
      for (i, entry) in held.prefix(fits).enumerated() {
        let y = baseY + 48 + CGFloat(i) * 40
        text(entry.0.name, NSRect(x: third, y: y, width: column - 70, height: 18), .systemFont(ofSize: 14), .labelColor)
        text("显示 →", NSRect(x: right - 70, y: y, width: 70, height: 18), .systemFont(ofSize: 12, weight: .medium), ShelfStyle.accent, align: .right)
        let who = entry.1.map { process -> String in
          InUseScanner.footprint(pid: process.pid).map { "\(process.name) · \(gb($0))" } ?? process.name
        }.joined(separator: "，")
        text(who, NSRect(x: third, y: y + 19, width: column, height: 15), .systemFont(ofSize: 12), .secondaryLabelColor)
        revealRows.append((NSRect(x: third - 6, y: y - 4, width: right - third + 12, height: 40), entry.0))
      }
      if held.count > fits {
        text("另有 \(held.count - fits) 个", NSRect(x: third, y: baseY + 48 + CGFloat(fits) * 40, width: column, height: 15), .systemFont(ofSize: 12), .tertiaryLabelColor)
      }
    }
  }
}
