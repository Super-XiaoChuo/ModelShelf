import AppKit
import ModelShelfCore
import ModelShelfDesktop

/// Preferences added with the launch animation, the dashboard and the menu bar item.
enum Prefs {
  /// "zh" or "en"; until chosen, follows the system language.
  static var language: String {
    get {
      UserDefaults.standard.string(forKey: "language")
        ?? ((Locale.preferredLanguages.first ?? "zh").hasPrefix("zh") ? "zh" : "en")
    }
    set { UserDefaults.standard.set(newValue, forKey: "language") }
  }
  /// What each menu bar abbreviation stands for.
  static var menuHelp: [String: String] {
    [
      "cpu": L("CPU 占用", "CPU load"), "mem": L("内存占用", "Memory used"),
      "net": L("网络速度", "Network speed"), "mac": L("Mac 可用空间", "Free space on the Mac"),
      "nas": L("NAS 可用空间", "Free space on the NAS"), "use": L("使用中的模型数", "Models in use"),
    ]
  }
  private static func flag(_ key: String, default value: Bool) -> Bool {
    UserDefaults.standard.object(forKey: key) == nil ? value : UserDefaults.standard.bool(forKey: key)
  }
  /// The click of a module leaving and entering its slot.
  static var moveSound: Bool {
    get { flag("moveSound", default: true) }
    set { UserDefaults.standard.set(newValue, forKey: "moveSound") }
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
    ("cpu", "CPU"), ("mem", "MEM"), ("net", "NET"), ("mac", "MAC"),
    ("nas", "NAS"), ("use", "USE"),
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
  /// On while the status page is showing: also measure who uses the GPU.
  var detail = false {
    didSet { queue.async { [detail] in self.sampler.detail = detail } }
  }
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
    setAccessibilityLabel(L("系统状态", "System status"))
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
    // Four readings, each a number in type and a line.
    let memory = s.memoryTotal > 0 ? Double(s.memoryUsed) / Double(s.memoryTotal) : 0
    let peak = max(1e5, (hub.inHistory + hub.outHistory).max() ?? 0)
    var rows: [(String, String, String, [Double], Double, [Double]?)] = [
      ("CPU", "\(Int((s.cpu * 100).rounded()))", "%", hub.cpuHistory, 1, nil),
      (L("内存", "MEM"), "\(Int((memory * 100).rounded()))", "%", hub.memoryHistory, 1, nil),
    ]
    if let gpu = s.gpu { rows.append(("GPU", "\(Int((gpu * 100).rounded()))", "%", hub.gpuHistory, 1, nil)) }
    rows.append((L("网络", "NET"), rateText(s.netOut), "B/s", hub.outHistory, peak, hub.inHistory))
    let top: CGFloat = 76, lower = max(190, h * 0.27)
    let rowHeight = (h - top - lower - 20) / CGFloat(rows.count)
    let numberSize = min(58, rowHeight * 0.44)
    let chartLeft = left + 250
    for (i, row) in rows.enumerated() {
      let y = top + CGFloat(i) * rowHeight
      caption(row.0, NSPoint(x: left, y: y + 8))
      let number = NSFont.monospacedDigitSystemFont(ofSize: numberSize, weight: .light)
      let numberWidth = (row.1 as NSString).size(withAttributes: [.font: number]).width
      text(row.1, NSRect(x: left - 2, y: y + 24, width: 300, height: numberSize * 1.25), number, .labelColor)
      text(row.2, NSRect(x: left + numberWidth + 6, y: y + 24 + numberSize * 0.62, width: 100, height: 18), .systemFont(ofSize: 14), .secondaryLabelColor)
      let chart = NSRect(x: chartLeft, y: y + 26, width: right - chartLeft, height: rowHeight - 52)
      if let second = row.5 { trace(second, chart, top: row.4, color: .tertiaryLabelColor, dot: false) }
      trace(row.3, chart, top: row.4)
      if row.0 == "GPU" {
        // Who is using it, busiest first.
        for (n, user) in s.gpuUsers.prefix(3).enumerated() {
          let lineY = y + 30 + numberSize * 1.2 + CGFloat(n) * 17
          guard lineY + 16 < y + rowHeight - 8 else { break }
          text(user.name, NSRect(x: left, y: lineY, width: 150, height: 16), .systemFont(ofSize: 12), .secondaryLabelColor)
          text(percentText(user.share), NSRect(x: left + 150, y: lineY, width: 50, height: 16), .monospacedDigitSystemFont(ofSize: 12, weight: .regular), .secondaryLabelColor, align: .right)
        }
      }
    }
    // Below: the models that are running now, and free space.
    let baseY = h - lower
    ShelfStyle.hairline.setFill()
    NSRect(x: left, y: baseY, width: right - left, height: 1).fill()
    let storageX = left + (right - left) * 0.68
    caption(L("运行中的模型", "Running models"), NSPoint(x: left, y: baseY + 22))
    // One line per program, however many packages it has taken in: a base
    // model and its add-ons share the program's memory, which is one figure.
    // Held open by a program first, then what a running program has probably loaded.
    struct Group { var name: String, footprint: UInt64?, packages: [ModelPackage], sure: Set<String> }
    var groups = [Int32: Group](), order = [Int32]()
    func add(_ package: ModelPackage, pid: Int32, name: String, footprint: UInt64?, sure: Bool) {
      if groups[pid] == nil {
        groups[pid] = Group(name: name, footprint: footprint, packages: [], sure: [])
        order.append(pid)
      }
      groups[pid]?.packages.append(package)
      if sure { groups[pid]?.sure.insert(package.id) }
    }
    for package in model.localPackages {
      let uses = model.processes(of: package).map { ($0, InUseScanner.footprint(pid: $0.pid)) }
      guard let (process, footprint) = uses.max(by: { ($0.1 ?? 0) < ($1.1 ?? 0) }) else { continue }
      let runtime = model.runtimes.first { $0.pid == process.pid }
      add(package, pid: process.pid, name: runtime?.name ?? process.name, footprint: footprint ?? runtime?.footprint, sure: true)
    }
    for package in model.localPackages where model.processes(of: package).isEmpty {
      if let runtime = model.loadedBy(package).first {
        add(package, pid: runtime.pid, name: runtime.name, footprint: runtime.footprint, sure: false)
      }
    }
    // Model, the program that has it, and that program's memory: three columns.
    var held = [(ModelPackage?, String, String, String)]()
    for pid in order {
      guard let group = groups[pid] else { continue }
      // What it certainly holds comes first, then the larger.
      let packages = group.packages.sorted {
        (group.sure.contains($0.id) ? 1 : 0, $0.size) > (group.sure.contains($1.id) ? 1 : 0, $1.size)
      }
      let program = group.sure.isEmpty ? L("\(group.name)（可能）", "\(group.name) (maybe)") : group.name
      held.append((
        packages[0], packages[0].name + (packages.count > 1 ? "  +\(packages.count - 1)" : ""), program,
        group.footprint.map(gb) ?? ""))
    }
    // Programs with an inference runtime whose models are not in this library:
    // which model they hold is unknown, so the program itself is listed.
    for runtime in model.runtimes where groups[runtime.pid] == nil && !held.contains(where: { $0.0 == nil && $0.1 == runtime.name }) {
      let gpu = s.gpuUsers.first { $0.pid == runtime.pid || $0.name == runtime.name }
      held.append((nil, runtime.name, gpu.map { "GPU \(percentText($0.share))" } ?? "", gb(runtime.footprint)))
    }
    if held.isEmpty {
      text(L("无", "None"), NSRect(x: left, y: baseY + 46, width: 200, height: 30), .systemFont(ofSize: 22, weight: .light), .tertiaryLabelColor)
    } else {
      let fits = max(1, Int((lower - 56) / 34))
      let nameWidth = (storageX - left) * 0.58
      // The program names start on one line; the sizes end on one line.
      let programX = left + nameWidth + 12, sizeWidth: CGFloat = 84, sizeX = storageX - 44 - sizeWidth
      for (i, entry) in held.prefix(fits).enumerated() {
        let y = baseY + 46 + CGFloat(i) * 34
        let dot = NSBezierPath(ovalIn: NSRect(x: left, y: y + 10, width: 7, height: 7))
        ShelfStyle.accent.set()
        // A filled dot is a model in this library; a ring is a program only.
        if entry.0 != nil { dot.fill() } else { dot.lineWidth = 1.4; dot.stroke() }
        text(entry.1, NSRect(x: left + 16, y: y, width: nameWidth - 16, height: 28), .systemFont(ofSize: 20, weight: .light), .labelColor)
        text(entry.2, NSRect(x: programX, y: y + 7, width: sizeX - programX - 8, height: 16), .systemFont(ofSize: 12.5), .secondaryLabelColor)
        text(entry.3, NSRect(x: sizeX, y: y + 7, width: sizeWidth, height: 16), .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular), .secondaryLabelColor, align: .right)
        if let package = entry.0 { revealRows.append((NSRect(x: left - 6, y: y - 3, width: storageX - left - 20, height: 32), package)) }
      }
      if held.count > fits {
        text("+\(held.count - fits)", NSRect(x: left + 16, y: baseY + 46 + CGFloat(fits) * 34, width: 100, height: 15), .systemFont(ofSize: 12), .tertiaryLabelColor)
      }
    }
    caption(L("可用空间", "Free space"), NSPoint(x: storageX, y: baseY + 22))
    for side in 0...1 {
      let y = baseY + 46 + CGFloat(side) * 44
      let name = side == 0 ? "Mac" : "NAS"
      text(name, NSRect(x: storageX, y: y + 5, width: 50, height: 18), .systemFont(ofSize: 13), .secondaryLabelColor)
      if model.online[side], let space = hub.space[side], space.total > 0 {
        text(gb(space.free), NSRect(x: storageX + 50, y: y, width: right - storageX - 50, height: 28), .monospacedDigitSystemFont(ofSize: 20, weight: .light), .labelColor)
        proportion(1 - Double(space.free) / Double(space.total), NSRect(x: storageX, y: y + 28, width: right - storageX, height: 8))
      } else {
        text("—", NSRect(x: storageX + 50, y: y, width: 100, height: 28), .systemFont(ofSize: 20, weight: .light), .tertiaryLabelColor)
      }
    }
  }
}
