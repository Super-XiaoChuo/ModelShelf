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
    outHistory = [Double]()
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
        self.listeners.forEach { $0() }
      }
    }
  }
}
/// The full-window page that shows the state of this Mac and of the libraries.
final class DashboardView: NSView {
  let model: Coordinator
  var dismiss: (() -> Void)?, reveal: ((ModelPackage) -> Void)?
  private var revealRows = [(rect: NSRect, package: ModelPackage)]()
  private let bg = hex(0x131c29), tileColor = hex(0x1c2939), ink = hex(0xe8eef6), dim = hex(0x8ea2bc),
    blue1 = hex(0xa9c6e2), blue2 = hex(0x7d9fc6), blue3 = hex(0x4f6b92), sage = hex(0x9bb8ad),
    sand = hex(0xe6dcc8), track = hex(0x2a3a50)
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
  // MARK: drawing helpers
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
  private func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    .monospacedSystemFont(ofSize: size, weight: weight)
  }
  private func digits(_ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> NSFont {
    .monospacedDigitSystemFont(ofSize: size, weight: weight)
  }
  /// Draws the tile and returns its content area below the title.
  private func tile(_ rect: NSRect, _ title: String) -> NSRect {
    tileColor.setFill()
    NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12).fill()
    text(title, NSRect(x: rect.minX + 16, y: rect.minY + 12, width: rect.width - 32, height: 14), mono(10.5, .medium), dim, kern: 1.6)
    return NSRect(x: rect.minX + 16, y: rect.minY + 34, width: rect.width - 32, height: rect.height - 48)
  }
  /// An open ring that fills clockwise from the lower left.
  private func gauge(_ center: NSPoint, _ radius: CGFloat, _ fraction: Double, _ color: NSColor, _ value: String, _ unit: String) {
    let width = max(8, radius * 0.2)
    func arc(_ from: CGFloat, _ to: CGFloat) -> NSBezierPath {
      let path = NSBezierPath()
      // The view is flipped, so angles run clockwise on screen.
      path.appendArc(withCenter: center, radius: radius, startAngle: from, endAngle: to, clockwise: false)
      path.lineWidth = width
      path.lineCapStyle = .round
      return path
    }
    track.setStroke()
    arc(135, 405).stroke()
    let f = CGFloat(min(1, max(0, fraction)))
    if f > 0.005 {
      color.setStroke()
      arc(135, 135 + 270 * f).stroke()
    }
    text(value, NSRect(x: center.x - radius, y: center.y - radius * 0.36, width: radius * 2, height: radius * 0.6), digits(radius * 0.46), ink, align: .center)
    text(unit, NSRect(x: center.x - radius, y: center.y + radius * 0.3, width: radius * 2, height: 14), mono(10), dim, align: .center)
  }
  /// A ring (or, with `hole` 0, a pie) split into coloured parts.
  private func donut(_ center: NSPoint, _ radius: CGFloat, _ parts: [(Double, NSColor)], hole: CGFloat = 0.58) {
    let total = parts.reduce(0) { $0 + max(0, $1.0) }
    guard total > 0 else {
      track.setFill()
      NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)).fill()
      return
    }
    var angle: CGFloat = -90
    for (value, color) in parts where value > 0 {
      let sweep = CGFloat(value / total) * 360
      let path = NSBezierPath()
      path.move(to: center)
      path.appendArc(withCenter: center, radius: radius, startAngle: angle, endAngle: angle + sweep, clockwise: false)
      path.close()
      color.setFill()
      path.fill()
      // A thin gap between neighbours.
      tileColor.setStroke()
      path.lineWidth = 1.5
      path.stroke()
      angle += sweep
    }
    if hole > 0 {
      tileColor.setFill()
      let r = radius * hole
      NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)).fill()
    }
  }
  private func legend(_ rect: NSRect, _ rows: [(NSColor, String, String)]) {
    let step = min(22, rect.height / CGFloat(max(1, rows.count)))
    var y = rect.minY + (rect.height - step * CGFloat(rows.count)) / 2
    for (color, name, value) in rows {
      color.setFill()
      NSBezierPath(roundedRect: NSRect(x: rect.minX, y: y + 4, width: 8, height: 8), xRadius: 2, yRadius: 2).fill()
      text(name, NSRect(x: rect.minX + 14, y: y, width: rect.width - 14, height: 15), .systemFont(ofSize: 11.5), dim)
      text(value, NSRect(x: rect.minX + 14, y: y, width: rect.width - 14, height: 15), digits(11.5, .medium), ink, align: .right)
      y += step
    }
  }
  private func line(_ values: [Double], _ rect: NSRect, _ color: NSColor, top: Double, fill: Bool) {
    guard values.count > 1, top > 0 else { return }
    let path = NSBezierPath()
    for (i, value) in values.enumerated() {
      let point = NSPoint(
        x: rect.minX + rect.width * CGFloat(i) / CGFloat(max(1, values.count - 1)),
        y: rect.maxY - rect.height * CGFloat(min(1, max(0, value / top))))
      if i == 0 { path.move(to: point) } else { path.line(to: point) }
    }
    if fill, let area = path.copy() as? NSBezierPath {
      area.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
      area.line(to: NSPoint(x: rect.minX, y: rect.maxY))
      area.close()
      color.withAlphaComponent(0.16).setFill()
      area.fill()
    }
    color.setStroke()
    path.lineWidth = 1.8
    path.lineJoinStyle = .round
    path.stroke()
  }
  private func gb(_ bytes: UInt64) -> String { bytesText(Int64(min(bytes, UInt64(Int64.max)))) }
  // MARK: page
  override func draw(_ dirtyRect: NSRect) {
    bg.setFill()
    bounds.fill()
    revealRows = []
    let hub = StatsHub.shared, s = hub.latest
    let w = bounds.width, h = bounds.height
    ShelfStyle.accent.setFill()
    NSBezierPath(ovalIn: NSRect(x: 90, y: 20, width: 10, height: 10)).fill()
    text("MODELSHELF · 系统状态", NSRect(x: 108, y: 17, width: 400, height: 16), mono(12, .semibold), ink, kern: 2.2)
    text("点任意空白处回到书架", NSRect(x: w - 328, y: 18, width: 300, height: 16), .systemFont(ofSize: 12), dim, align: .right)
    let margin: CGFloat = 28, gap: CGFloat = 14, top: CGFloat = 56
    let columnWidth = (w - margin * 2 - gap * 3) / 4
    let rowHeight = (h - top - margin - gap * 2) / 3
    func cell(_ column: Int, _ row: Int, span: Int = 1) -> NSRect {
      NSRect(
        x: margin + CGFloat(column) * (columnWidth + gap), y: top + CGFloat(row) * (rowHeight + gap),
        width: columnWidth * CGFloat(span) + gap * CGFloat(span - 1), height: rowHeight)
    }
    // CPU: gauge and one bar per core.
    var area = tile(cell(0, 0), "CPU")
    var radius = min(area.height * 0.46, area.width * 0.24)
    gauge(NSPoint(x: area.minX + radius + 6, y: area.midY - 4), radius, s.cpu, s.cpu > 0.85 ? ShelfStyle.accent : blue1, percentText(s.cpu), "总占用")
    let coreArea = NSRect(x: area.minX + radius * 2 + 28, y: area.minY + 6, width: area.maxX - (area.minX + radius * 2 + 28), height: area.height - 34)
    if !s.cores.isEmpty {
      let step = coreArea.width / CGFloat(s.cores.count)
      for (i, load) in s.cores.enumerated() {
        let x = coreArea.minX + CGFloat(i) * step
        track.setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: coreArea.minY, width: max(2, step - 2), height: coreArea.height), xRadius: 1.5, yRadius: 1.5).fill()
        let filled = coreArea.height * CGFloat(min(1, max(0.02, load)))
        (load > 0.85 ? ShelfStyle.accent : blue2).setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: coreArea.maxY - filled, width: max(2, step - 2), height: filled), xRadius: 1.5, yRadius: 1.5).fill()
      }
    }
    let average = hub.cpuHistory.suffix(30)
    text(
      "\(s.cores.count) 核 · 1 分钟均值 \(percentText(average.isEmpty ? 0 : average.reduce(0, +) / Double(average.count)))",
      NSRect(x: coreArea.minX, y: area.maxY - 18, width: coreArea.width, height: 14), .systemFont(ofSize: 11), dim)
    // Memory: what it is made of.
    area = tile(cell(1, 0), "内存")
    radius = min(area.height * 0.44, area.width * 0.22)
    let free = s.memoryTotal > s.memoryUsed ? s.memoryTotal - s.memoryUsed : 0
    var center = NSPoint(x: area.minX + radius + 4, y: area.midY - 6)
    donut(center, radius, [(Double(s.memoryApp), blue1), (Double(s.memoryWired), blue3), (Double(s.memoryCompressed), sand), (Double(free), track)])
    text(
      percentText(s.memoryTotal > 0 ? Double(s.memoryUsed) / Double(s.memoryTotal) : 0),
      NSRect(x: center.x - radius, y: center.y - radius * 0.25, width: radius * 2, height: radius * 0.7), digits(radius * 0.36), ink, align: .center)
    legend(
      NSRect(x: center.x + radius + 18, y: area.minY, width: area.maxX - center.x - radius - 18, height: area.height - 22),
      [(blue1, "应用", gb(s.memoryApp)), (blue3, "联动", gb(s.memoryWired)), (sand, "压缩", gb(s.memoryCompressed)), (track, "可用", gb(free))])
    let pressure = s.pressure >= 4 ? "紧张" : s.pressure == 2 ? "偏高" : "正常"
    text(
      "共 \(gb(s.memoryTotal)) · 压力\(pressure) · 交换 \(gb(s.swapUsed))",
      NSRect(x: area.minX, y: area.maxY - 18, width: area.width, height: 14), .systemFont(ofSize: 11),
      s.pressure >= 2 ? ShelfStyle.accent : dim)
    // GPU and uptime.
    area = tile(cell(2, 0), "GPU")
    radius = min(area.height * 0.46, area.width * 0.24)
    if let gpu = s.gpu {
      gauge(NSPoint(x: area.minX + radius + 6, y: area.midY - 4), radius, gpu, gpu > 0.85 ? ShelfStyle.accent : sage, percentText(gpu), "占用")
    } else {
      text("读不到 GPU 占用", NSRect(x: area.minX, y: area.midY - 10, width: radius * 2 + 12, height: 16), .systemFont(ofSize: 12), dim)
    }
    let days = Int(s.uptime) / 86400, hours = Int(s.uptime) % 86400 / 3600, minutes = Int(s.uptime) % 3600 / 60
    let sideX = area.minX + radius * 2 + 30
    text("已开机", NSRect(x: sideX, y: area.midY - 30, width: area.maxX - sideX, height: 14), .systemFont(ofSize: 11.5), dim)
    text(
      days > 0 ? "\(days) 天 \(hours) 小时" : "\(hours) 小时 \(minutes) 分",
      NSRect(x: sideX, y: area.midY - 12, width: area.maxX - sideX, height: 24), digits(17), ink)
    // Network: two lines over the last two minutes.
    area = tile(cell(3, 0), "网络")
    text("↑ \(rateText(s.netOut))B/s", NSRect(x: area.minX, y: area.minY, width: area.width / 2, height: 22), digits(17), blue1)
    text("↓ \(rateText(s.netIn))B/s", NSRect(x: area.midX, y: area.minY, width: area.width / 2, height: 22), digits(17), sage, align: .right)
    let peak = max(1e5, (hub.inHistory + hub.outHistory).max() ?? 0)
    let chart = NSRect(x: area.minX, y: area.minY + 34, width: area.width, height: area.height - 58)
    track.setFill()
    NSRect(x: chart.minX, y: chart.maxY, width: chart.width, height: 1).fill()
    line(hub.inHistory, chart, sage, top: peak, fill: false)
    line(hub.outHistory, chart, blue1, top: peak, fill: true)
    text("最近 2 分钟 · 峰值 \(rateText(peak))B/s", NSRect(x: area.minX, y: area.maxY - 16, width: area.width, height: 14), .systemFont(ofSize: 11), dim)
    // Disks: models, other data, free.
    for side in 0...1 {
      area = tile(cell(side, 1), side == 0 ? "MAC 磁盘" : "NAS 存储")
      radius = min(area.height * 0.44, area.width * 0.22)
      center = NSPoint(x: area.minX + radius + 4, y: area.midY - 6)
      let packages = side == 0 ? model.localPackages : model.remotePackages
      let models = packages.reduce(UInt64(0)) { $0 + UInt64($1.size) }
      if model.online[side], let space = hub.space[side], space.total > 0 {
        let used = space.total - min(space.total, space.free)
        let other = used > models ? used - models : 0
        donut(center, radius, [(Double(min(models, used)), blue1), (Double(other), blue3), (Double(space.free), track)], hole: 0)
        legend(
          NSRect(x: center.x + radius + 18, y: area.minY, width: area.maxX - center.x - radius - 18, height: area.height - 22),
          [(blue1, "模型", gb(models)), (blue3, "其他", gb(other)), (track, "可用", gb(space.free))])
        text(
          "共 \(gb(space.total)) · \(packages.count) 个模型包",
          NSRect(x: area.minX, y: area.maxY - 18, width: area.width, height: 14), .systemFont(ofSize: 11), dim)
      } else {
        donut(center, radius, [], hole: 0)
        text(
          model.root(side) == nil ? "还没有选择目录" : "未连接",
          NSRect(x: center.x + radius + 18, y: area.midY - 14, width: area.maxX - center.x - radius - 18, height: 16), .systemFont(ofSize: 12.5), dim)
      }
    }
    // Models: by type, and the largest.
    area = tile(cell(2, 1, span: 2), "模型构成")
    let everything = model.localPackages.map { ($0, 0) } + model.remotePackages.map { ($0, 1) }
    radius = min(area.height * 0.44, area.width * 0.11)
    center = NSPoint(x: area.minX + radius + 4, y: area.midY - 6)
    var kinds = [(String, NSColor, Double)]()
    for (name, color, match) in [("MLX", sage, "MLX"), ("GGUF 分片", blue3, "分片"), ("GGUF", blue1, "GGUF")] {
      kinds.append((name, color, 0))
      _ = match
    }
    kinds.append(("其他", sand, 0))
    for (package, _) in everything {
      let kind = package.kind
      let index = kind.contains("MLX") ? 0 : kind.contains("分片") ? 1 : kind.contains("GGUF") ? 2 : 3
      kinds[index].2 += Double(package.size)
    }
    donut(center, radius, kinds.map { ($0.2, $0.1) })
    text("\(everything.count)", NSRect(x: center.x - radius, y: center.y - radius * 0.27, width: radius * 2, height: radius * 0.7), digits(radius * 0.4), ink, align: .center)
    let legendWidth = min(170, area.width * 0.24)
    legend(
      NSRect(x: center.x + radius + 18, y: area.minY, width: legendWidth, height: area.height - 22),
      kinds.map { ($0.1, $0.0, gb(UInt64($0.2))) })
    text(
      "两侧共 \(everything.count) 个 · \(gb(UInt64(everything.reduce(0.0) { $0 + Double($1.0.size) })))",
      NSRect(x: area.minX, y: area.maxY - 18, width: radius * 2 + legendWidth + 20, height: 14), .systemFont(ofSize: 11), dim)
    let barsX = center.x + radius + 18 + legendWidth + 26
    let largest = everything.sorted { $0.0.size > $1.0.size }.prefix(4)
    if let biggest = largest.first?.0.size, biggest > 0, area.maxX - barsX > 120 {
      let step = min(30, area.height / CGFloat(largest.count))
      var y = area.minY + (area.height - step * CGFloat(largest.count)) / 2
      for (package, side) in largest {
        text(package.name, NSRect(x: barsX, y: y, width: area.maxX - barsX - 90, height: 14), .systemFont(ofSize: 11.5), ink)
        text("\(side == 0 ? "Mac" : "NAS") · \(gb(UInt64(package.size)))", NSRect(x: area.maxX - 150, y: y, width: 150, height: 14), digits(11, .regular), dim, align: .right)
        track.setFill()
        NSBezierPath(roundedRect: NSRect(x: barsX, y: y + 17, width: area.maxX - barsX, height: 5), xRadius: 2.5, yRadius: 2.5).fill()
        (side == 0 ? blue1 : sage).setFill()
        NSBezierPath(
          roundedRect: NSRect(x: barsX, y: y + 17, width: max(5, (area.maxX - barsX) * CGFloat(Double(package.size) / Double(biggest))), height: 5),
          xRadius: 2.5, yRadius: 2.5
        ).fill()
        y += step
      }
    }
    // Models other programs hold.
    area = tile(cell(0, 2, span: 3), "使用中的模型")
    let held = model.localPackages.compactMap { package -> (ModelPackage, [ProcessUse])? in
      let processes = model.processes(of: package)
      return processes.isEmpty ? nil : (package, processes)
    }
    if held.isEmpty {
      text(
        model.localPackages.isEmpty ? "Mac 层还没有模型包。" : "没有模型被其他程序占用，Mac 层的模型都可以移动。",
        NSRect(x: area.minX, y: area.midY - 10, width: area.width, height: 18), .systemFont(ofSize: 13), dim)
    } else {
      let step = min(34, (area.height - 20) / CGFloat(held.count))
      var y = area.minY + 2
      for (package, processes) in held.prefix(max(1, Int((area.height - 20) / 26))) {
        let row = NSRect(x: area.minX - 6, y: y - 3, width: area.width + 12, height: step - 2)
        track.withAlphaComponent(0.45).setFill()
        NSBezierPath(roundedRect: row, xRadius: 6, yRadius: 6).fill()
        ShelfStyle.accent.setFill()
        NSBezierPath(ovalIn: NSRect(x: area.minX + 2, y: row.midY - 3.5, width: 7, height: 7)).fill()
        text(package.name, NSRect(x: area.minX + 18, y: row.midY - 8, width: area.width * 0.42, height: 16), .systemFont(ofSize: 13, weight: .medium), ink)
        let who = processes.map { process -> String in
          InUseScanner.footprint(pid: process.pid).map { "\(process.name) · \(gb($0))" } ?? process.name
        }.joined(separator: "，")
        text(who, NSRect(x: area.minX + area.width * 0.45, y: row.midY - 8, width: area.width * 0.37, height: 16), digits(12, .regular), hex(0xf2a071))
        text("在书架上显示 →", NSRect(x: area.maxX - 130, y: row.midY - 8, width: 126, height: 16), .systemFont(ofSize: 12, weight: .medium), blue1, align: .right)
        revealRows.append((row, package))
        y += step
      }
    }
    text(
      held.isEmpty ? "只能看到本机当前用户的程序" : "共 \(held.count) 个在使用 · 这些模型现在不能移动或删除",
      NSRect(x: area.minX, y: area.maxY - 16, width: area.width, height: 14), .systemFont(ofSize: 11), dim)
    // Load over time.
    area = tile(cell(3, 2), "负载曲线")
    let curve = NSRect(x: area.minX, y: area.minY + 4, width: area.width, height: area.height - 30)
    track.setFill()
    for fraction in [0.0, 0.5, 1.0] {
      NSRect(x: curve.minX, y: curve.minY + curve.height * CGFloat(fraction), width: curve.width, height: 1).fill()
    }
    line(hub.memoryHistory, curve, sand, top: 1, fill: false)
    line(hub.cpuHistory, curve, blue1, top: 1, fill: true)
    legendDot(NSPoint(x: area.minX, y: area.maxY - 12), blue1, "CPU")
    legendDot(NSPoint(x: area.minX + 58, y: area.maxY - 12), sand, "内存")
    text("最近 2 分钟", NSRect(x: area.minX, y: area.maxY - 16, width: area.width, height: 14), .systemFont(ofSize: 11), dim, align: .right)
  }
  private func legendDot(_ point: NSPoint, _ color: NSColor, _ name: String) {
    color.setFill()
    NSBezierPath(roundedRect: NSRect(x: point.x, y: point.y, width: 8, height: 8), xRadius: 2, yRadius: 2).fill()
    text(name, NSRect(x: point.x + 12, y: point.y - 4, width: 44, height: 14), .systemFont(ofSize: 11), dim)
  }
}
