import AppKit
import ModelShelfCore

/// Window background presets; "auto" follows the system appearance.
enum Backdrop: String, CaseIterable {
  case auto, fog, mist, graphite, forest, ocean
  var title: String {
    switch self {
    case .auto: return L("跟随系统", "System")
    case .fog: return L("雾灰", "Fog")
    case .mist: return L("雾蓝", "Mist")
    case .graphite: return L("石墨", "Graphite")
    case .forest: return L("墨绿", "Forest")
    case .ocean: return L("深海", "Ocean")
    }
  }
  /// nil follows the system; otherwise the window is pinned to light or dark.
  var dark: Bool? {
    switch self {
    case .auto: return nil
    case .fog, .mist: return false
    case .graphite, .forest, .ocean: return true
    }
  }
  static var current: Backdrop {
    get { Backdrop(rawValue: UserDefaults.standard.string(forKey: "backdrop") ?? "") ?? .auto }
    set { UserDefaults.standard.set(newValue.rawValue, forKey: "backdrop") }
  }
  private static func rgb(_ hex: Int) -> NSColor {
    NSColor(
      srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
      blue: CGFloat(hex & 255) / 255, alpha: 1)
  }
  /// The default look: a very pale blue page with a grey-blue shelf, and its dark counterpart.
  private static let skyLight = [0xeef4fa, 0xffffff, 0xf2f6fa, 0xbccde0, 0x9db3cc]
  private static let skyDark = [0x131c2a, 0x2b384d, 0x1f2a3b, 0x6583ad, 0x465f88]
  /// page, module top, module bottom, ledge top, ledge bottom
  private var hexes: [Int] {
    switch self {
    case .auto, .fog: return [0xdfe2e6, 0xf8f9fa, 0xeceef0, 0xc6cbd1, 0xa9b0b8]
    case .mist: return [0xcbd6e2, 0xf7f9fb, 0xe8edf2, 0xb3c1cf, 0x93a4b6]
    case .graphite: return [0x1d1f23, 0x3a3e45, 0x2c2f35, 0x3c4048, 0x131518]
    case .forest: return [0x1b2925, 0x334540, 0x27352f, 0x36483f, 0x101915]
    case .ocean: return [0x142033, 0x2c3a56, 0x212d45, 0x2e3d5a, 0x0b1322]
    }
  }
  func color(_ index: Int) -> NSColor {
    if self == .auto {
      return dynamicColor(
        light: Backdrop.rgb(Backdrop.skyLight[index]), dark: Backdrop.rgb(Backdrop.skyDark[index]))
    }
    return Backdrop.rgb(hexes[index])
  }
}
extension ShelfStyle {
  static let accent = NSColor(srgbRed: 0.95, green: 0.335, blue: 0.11, alpha: 1)
  static var page: NSColor { Backdrop.current.color(0) }
  static var moduleTop: NSColor { Backdrop.current.color(1) }
  static var moduleBottom: NSColor { Backdrop.current.color(2) }
  static var ledgeTop: NSColor { Backdrop.current.color(3) }
  static var ledgeBottom: NSColor { Backdrop.current.color(4) }
  static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    .monospacedSystemFont(ofSize: size, weight: weight)
  }
}
/// Window background: the preset color with a fine dot grid.
final class BackdropView: NSView {
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    ShelfStyle.page.setFill()
    bounds.fill()
    let dark = effectiveAppearance.isDark
    let dot = NSImage(size: NSSize(width: 6, height: 6), flipped: false) { _ in
      (dark ? NSColor(white: 1, alpha: 0.06) : NSColor(white: 0, alpha: 0.10)).setFill()
      NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: 1.4, height: 1.4)).fill()
      return true
    }
    NSColor(patternImage: dot).setFill()
    bounds.fill(using: .sourceOver)
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}
/// Small status light.
final class LedView: NSView {
  var color: NSColor = ShelfStyle.accent { didSet { needsDisplay = true } }
  var glows = true
  override func draw(_ dirtyRect: NSRect) {
    let d = min(bounds.width, bounds.height)
    if glows {
      color.withAlphaComponent(0.28).setFill()
      NSBezierPath(ovalIn: NSRect(x: bounds.midX - d / 2, y: bounds.midY - d / 2, width: d, height: d))
        .fill()
    }
    color.setFill()
    let core = glows ? d * 0.55 : d
    NSBezierPath(
      ovalIn: NSRect(x: bounds.midX - core / 2, y: bounds.midY - core / 2, width: core, height: core)
    ).fill()
  }
}
/// Cover art computed from the package name. The shelf picks the pattern so
/// that modules standing near each other look different.
final class CoverView: NSView {
  static let patternCount = 16
  var pattern = 0 { didSet { if pattern != oldValue { needsDisplay = true } } }
  var name = "" { didSet { needsDisplay = true } }
  var kind = "" { didSet { needsDisplay = true } }
  var gray = false { didSet { needsDisplay = true } }
  override var isFlipped: Bool { true }
  private func hsl(_ h: Double, _ s: Double, _ l: Double) -> NSColor {
    let s = gray ? 0 : s
    let v = l + s * min(l, 1 - l)
    let sv = v == 0 ? 0 : 2 * (1 - l / v)
    return NSColor(
      hue: CGFloat(h.truncatingRemainder(dividingBy: 360) / 360), saturation: CGFloat(sv),
      brightness: CGFloat(v), alpha: 1)
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    var hash: UInt32 = 2_166_136_261
    for scalar in name.unicodeScalars { hash = (hash ^ scalar.value) &* 16_777_619 }
    var seed = hash
    func random() -> Double {
      seed = seed &* 1_664_525 &+ 1_013_904_223
      return Double(seed) / 4_294_967_296
    }
    // A calm family: blues from sky to slate, with sand or a paler blue beside them.
    let hue = 198 + Double(hash % 30)
    let c1 = hsl(hue, 0.46, 0.60)
    let c2 = (hash / 30) % 2 == 0 ? hsl(30, 0.52, 0.78) : hsl(hue - 14, 0.42, 0.80)
    let c3 = hsl(hue + 12, 0.34, 0.33)
    NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).addClip()
    hsl(hue, 0.36, 0.93).setFill()
    bounds.fill()
    // Patterns are laid out in a 120 x 84 design space.
    context.scaleBy(x: bounds.width / 120, y: bounds.height / 84)
    func oval(_ x: Double, _ y: Double, _ r: Double) -> NSBezierPath {
      NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
    func polygon(_ points: [(Double, Double)]) -> NSBezierPath {
      let path = NSBezierPath()
      for (i, point) in points.enumerated() {
        i == 0 ? path.move(to: NSPoint(x: point.0, y: point.1)) : path.line(to: NSPoint(x: point.0, y: point.1))
      }
      path.close()
      return path
    }
    let trio = [c1, c2, c3]
    switch ((pattern % CoverView.patternCount) + CoverView.patternCount) % CoverView.patternCount {
    case 0:  // dot matrix
      for y in 0..<5 {
        for x in 0..<8 {
          (random() > 0.5 ? c1 : c3).setFill()
          oval(11 + Double(x) * 14, 10 + Double(y) * 16, 1.5 + random() * 5).fill()
        }
      }
    case 1:  // bars
      for i in 0..<8 {
        let height = 18 + random() * 60
        [c1, c3, c2][i % 3].setFill()
        NSBezierPath(
          roundedRect: NSRect(x: 6 + Double(i) * 14, y: 84 - height, width: 10, height: height),
          xRadius: 2, yRadius: 2
        ).fill()
      }
    case 2:  // rings
      let cx = 30 + random() * 60, cy = 28 + random() * 28
      for i in stride(from: 6, to: 0, by: -1) {
        trio[i % 3].setFill()
        oval(cx, cy, Double(i) * 11).fill()
      }
    case 3:  // diagonal stripes
      context.translateBy(x: 60, y: 42)
      context.rotate(by: (random() > 0.5 ? 32 : -32) * .pi / 180)
      context.translateBy(x: -60, y: -42)
      for i in -4..<12 {
        (i % 2 != 0 ? c1 : c3).setFill()
        NSRect(x: Double(i) * 16, y: -30, width: 8, height: 160).fill()
      }
    case 4:  // waves
      for row in 0..<6 {
        let path = NSBezierPath(), base = 8 + Double(row) * 14, phase = random() * 6
        path.move(to: NSPoint(x: -4, y: base))
        for x in stride(from: -4.0, through: 124, by: 4) {
          path.line(to: NSPoint(x: x, y: base + sin(x / 9 + phase) * 4.5))
        }
        path.lineWidth = row % 2 == 0 ? 4 : 2.2
        trio[row % 3].setStroke()
        path.stroke()
      }
    case 5:  // mosaic
      for y in 0..<4 {
        for x in 0..<6 {
          let pick = random()
          guard pick > 0.22 else { continue }
          (pick > 0.75 ? c3 : pick > 0.5 ? c1 : c2).setFill()
          NSBezierPath(
            roundedRect: NSRect(x: 5 + Double(x) * 19, y: 5 + Double(y) * 19.5, width: 15, height: 15.5),
            xRadius: 2.5, yRadius: 2.5
          ).fill()
        }
      }
    case 6:  // triangles
      for y in 0..<3 {
        for x in 0..<7 {
          let left = Double(x) * 20 - 10, top = Double(y) * 28, up = (x + y) % 2 == 0
          trio[Int(random() * 3) % 3].setFill()
          polygon(
            up
              ? [(left, top + 28), (left + 20, top), (left + 40, top + 28)]
              : [(left, top), (left + 40, top), (left + 20, top + 28)]
          ).fill()
        }
      }
    case 7:  // rising sun
      let cx = random() > 0.5 ? 0.0 : 120.0
      for i in stride(from: 7, to: 0, by: -1) {
        trio[i % 3].setFill()
        oval(cx, 84, Double(i) * 17).fill()
      }
    case 8:  // mountains
      for layer in 0..<3 {
        var points: [(Double, Double)] = [(0, 84)]
        let base = 22 + Double(layer) * 18
        for x in stride(from: 0.0, through: 120, by: 20) { points.append((x, base + random() * 22)) }
        points.append((120, 84))
        [c2, c1, c3][layer].setFill()
        polygon(points).fill()
      }
      c3.setFill()
      oval(22 + random() * 76, 14, 6).fill()
    case 9:  // bands
      var y = 0.0, i = Int(random() * 3)
      while y < 84 {
        let height = 5 + random() * 16
        trio[i % 3].setFill()
        NSRect(x: 0, y: y, width: 120, height: height).fill()
        y += height + 3
        i += 1
      }
    case 10:  // bubbles
      for _ in 0..<9 {
        let path = oval(random() * 120, random() * 84, 6 + random() * 16)
        path.lineWidth = 2.6
        trio[Int(random() * 3) % 3].setStroke()
        path.stroke()
      }
    case 11:  // chevrons
      for row in 0..<7 {
        let path = NSBezierPath(), base = -6 + Double(row) * 15
        path.move(to: NSPoint(x: -4, y: base + 14))
        for (i, x) in stride(from: -4.0, through: 124, by: 16).enumerated() {
          path.line(to: NSPoint(x: x, y: base + (i % 2 == 0 ? 14 : 0)))
        }
        path.lineWidth = 5
        path.lineJoinStyle = .miter
        trio[row % 3].setStroke()
        path.stroke()
      }
    case 12:  // scallops
      for y in 0..<5 {
        for x in 0..<8 {
          trio[(x + y * 2 + Int(random() * 2)) % 3].setFill()
          oval(Double(x) * 18 + (y % 2 == 0 ? 0 : 9), 84 - Double(y) * 18, 11).fill()
        }
      }
    case 13:  // crosses
      for y in 0..<4 {
        for x in 0..<6 {
          let cx = 10 + Double(x) * 20, cy = 10.5 + Double(y) * 21, arm = 3 + random() * 4
          (random() > 0.5 ? c1 : c3).setFill()
          NSRect(x: cx - arm, y: cy - 1.6, width: arm * 2, height: 3.2).fill()
          NSRect(x: cx - 1.6, y: cy - arm, width: 3.2, height: arm * 2).fill()
        }
      }
    case 14:  // rays
      let cx = 20 + random() * 80, cy = 20 + random() * 44
      for i in 0..<14 {
        let a0 = Double(i) * .pi / 7, a1 = a0 + .pi / 14
        (i % 2 == 0 ? c1 : c2).setFill()
        polygon([(cx, cy), (cx + cos(a0) * 170, cy + sin(a0) * 170), (cx + cos(a1) * 170, cy + sin(a1) * 170)]).fill()
      }
      c3.setFill()
      oval(cx, cy, 9).fill()
    default:  // overlapping discs
      for i in 0..<4 {
        trio[i % 3].withAlphaComponent(0.78).setFill()
        oval(18 + Double(i) * 28 + random() * 8, 26 + random() * 32, 20 + random() * 10).fill()
      }
    }
  }
}
/// Progress shown across the cover of a module that is being moved.
final class ProgressBadge: NSView {
  var fraction: Double = 0 { didSet { needsDisplay = true } }
  var color: NSColor = ShelfStyle.accent { didSet { needsDisplay = true } }
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    let path = NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4)
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    NSColor(white: 0.08, alpha: 0.9).setFill()
    bounds.fill()
    color.setFill()
    NSRect(
      x: 0, y: 0, width: bounds.width * CGFloat(min(1, max(0, fraction))), height: bounds.height
    ).fill()
    NSGraphicsContext.restoreGraphicsState()
    let text = "\(Int((min(1, max(0, fraction)) * 100).rounded(.down)))%" as NSString
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
      .foregroundColor: NSColor.white,
    ]
    let size = text.size(withAttributes: attributes)
    text.draw(
      at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
      withAttributes: attributes)
  }
}
/// How a model package is drawn on the shelf.
enum Skin: String, CaseIterable {
  case books, cartridge
  var title: String {
    switch self {
    case .books: return L("书架", "Books")
    case .cartridge: return L("卡带", "Cartridges")
    }
  }
  static var current: Skin {
    get { Skin(rawValue: UserDefaults.standard.string(forKey: "skin") ?? "") ?? .books }
    set { UserDefaults.standard.set(newValue.rawValue, forKey: "skin") }
  }
  /// Tallest module of this skin.
  var maxHeight: CGFloat { self == .books ? 228 : 214 }
  var gap: CGFloat { self == .books ? 3 : 14 }
  /// Space above the modules; a module being moved is lifted into it.
  var topPad: CGFloat { 26 }
  /// How far a module sinks into the ledge (the cartridge slot).
  var sink: CGFloat { self == .books ? 0 : 9 }
  var ledge: CGFloat { self == .books ? 14 : 20 }
  /// Top of one shelf row to the top of the next.
  var row: CGFloat { topPad + maxHeight - sink + ledge + 14 }
  func size(for package: ModelPackage) -> NSSize {
    switch self {
    case .cartridge: return NSSize(width: 148, height: maxHeight)
    case .books:
      // The thicker the book, the bigger the model.
      let gigabytes = Double(package.size) / 1e9
      return NSSize(
        width: (60 + min(80, gigabytes * 0.8)).rounded(), height: maxHeight)
    }
  }
}
func nameHash(_ name: String) -> UInt32 {
  var hash: UInt32 = 2_166_136_261
  for scalar in name.unicodeScalars { hash = (hash ^ scalar.value) &* 16_777_619 }
  return hash
}
func hslColor(_ h: Double, _ s: Double, _ l: Double) -> NSColor {
  let v = l + s * min(l, 1 - l)
  let sv = v == 0 ? 0 : 2 * (1 - l / v)
  return NSColor(
    hue: CGFloat(h.truncatingRemainder(dividingBy: 360) / 360), saturation: CGFloat(sv),
    brightness: CGFloat(v), alpha: 1)
}
func hex(_ value: Int) -> NSColor {
  NSColor(
    srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
    blue: CGFloat(value & 255) / 255, alpha: 1)
}
/// One model package on a shelf, drawn as a book spine or a cartridge. It can
/// be carried to the other shelf (see `ShelfCarry`).
final class CardView: NSView {
  let package: ModelPackage, side: Int, skin = Skin.current
  let titleField: NSTextField, stateField: NSTextField, sizeField: NSTextField
  let cover = CoverView(), badge = ProgressBadge()
  let detailsButton: ActionButton, menuButton: ActionButton, moveButton: ActionButton
  var dragEnabled = true, showDetails: () -> Void, delete: () -> Void, move: () -> Void
  var reveal: (() -> Void)?
  /// Called when the pointer enters the module.
  var hovered: (() -> Void)?
  var stateText: String
  /// A package that is still arriving: drawn as an empty outlined slot.
  var receiving = false { didSet { restyle() } }
  /// Asks the shelf for stars at this module's slot: (delay, lively).
  var sparks: ((Double, Bool) -> Void)?
  /// A package being moved away is pulled part of the way off the shelf.
  var lifted: Bool { progress != nil && !receiving }
  /// Taken out by hand and not back yet: only its outline is in the slot.
  var pulled: Bool { ShelfCarry.current?.state(of: self) == .away }
  /// In the hand but over its own slot (pressed, or being pushed back in):
  /// the carried picture stands in for it.
  private var held: Bool { ShelfCarry.current?.state(of: self) == .held }
  /// A book on its way here: the shelf draws it as an open book instead.
  var staged = false { didSet { if staged != oldValue { restyle() } } }
  /// Out of sight until the book being pushed into its slot is home.
  var awaitingSeat = false { didSet { if awaitingSeat != oldValue { restyle() } } }
  /// For a module on its way here: its copy is running now; it is in place.
  var arrival = (active: false, done: false)
  /// Copy progress of the task that moves it, if any.
  var progressValue: Double? { progress }
  /// Set while it is drawn as a picture for a carried or opened book.
  private var picturing = false
  /// The coloured outline under the pointer; a layer, so hovering redraws nothing.
  private let ring = CAShapeLayer()
  /// A small orange flag on top: a newer version or generation worth a look.
  var flagged = false { didSet { if flagged != oldValue { restyle() } } }
  private let flag = CAShapeLayer(), flagArrow = CAShapeLayer()
  /// What the last drawing showed, to redraw only when that changes.
  private var drawnKey = ""
  /// The package most recently pulled out by hand: it has already popped.
  static var pulledID: String?
  /// Drawn as an outline only: a module that is on its way, seen at the place
  /// it is leaving and at the place it is going to.
  private var hollow: Bool { (receiving || lifted || pulled) && !picturing }
  let moduleSize: NSSize
  private let tone: CardTone, brief: String, shortKind: String
  private var progress: Double?, progressColor = ShelfStyle.accent
  private var pressed = false, hovering = false, tracking: NSTrackingArea?
  private let shine = CALayer(), shineBand = CAGradientLayer(), shineMask = CAShapeLayer()
  private var pose = CATransform3DIdentity
  private var motion: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
  private static let cream = hex(0xf6f3ea), labelInk = hex(0x1e2a3a), navy = hex(0x22344e)
  /// Book cloth colours: pale to slate blue, with sage and sand for variety.
  private static let cloths: [(color: Int, dark: Bool)] = [
    (0xa9c6e2, false), (0x7d9fc6, true), (0x4f6b92, true), (0xc9d8e8, false), (0x9bb8ad, false),
    (0xe6dcc8, false), (0x6c8fa3, true), (0xd9b9a0, false),
  ]
  override var isFlipped: Bool { true }
  init(
    package: ModelPackage, side: Int, state: String, tone: CardTone, enabled: Bool,
    details: @escaping () -> Void, delete: @escaping () -> Void, move: @escaping () -> Void
  ) {
    self.package = package
    self.side = side
    self.tone = tone
    showDetails = details
    self.delete = delete
    self.move = move
    stateText = state
    dragEnabled = enabled
    moduleSize = skin.size(for: package)
    titleField = multilineLabel(package.name, size: 10, lines: 2, bold: true)
    titleField.font = ShelfStyle.mono(10, .semibold)
    titleField.lineBreakMode = .byCharWrapping
    titleField.cell?.truncatesLastVisibleLine = true
    // There is room for a few characters; the full text is in the tooltip.
    let first = state.components(separatedBy: CharacterSet(charactersIn: "：:·")).first?
      .trimmingCharacters(in: .whitespaces) ?? state
    brief = first
    let kind = package.kind
    shortKind = kindTag(kind)
    stateField = label(first, size: 9.5, color: .white)
    stateField.font = .systemFont(ofSize: 9.5, weight: .semibold)
    stateField.drawsBackground = true
    stateField.backgroundColor = tone.color
    stateField.lineBreakMode = .byTruncatingTail
    sizeField = label(bytesText(Int64(package.size)), size: 12, bold: true)
    sizeField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    sizeField.alignment = .center
    cover.name = package.name
    cover.pattern = Int(nameHash(package.name) % UInt32(CoverView.patternCount))
    cover.kind = package.kind
    cover.gray = !package.issues.isEmpty || tone == .offline
    detailsButton = ActionButton("", symbol: "list.bullet", look: .overlay, details)
    detailsButton.toolTip = L("文件列表", "Files")
    detailsButton.setAccessibilityLabel(L("文件列表", "Files"))
    menuButton = ActionButton("", symbol: "ellipsis", look: .overlay, {})
    menuButton.toolTip = L("更多", "More")
    menuButton.setAccessibilityLabel(L("更多", "More"))
    let compact = skin == .books
    moveButton = ActionButton(
      compact ? "" : (side == 0 ? "NAS" : "Mac"), symbol: side == 0 ? "arrow.right" : "arrow.left",
      look: .accent, move)
    if side == 0 && !compact { moveButton.imagePosition = .imageTrailing }
    moveButton.toolTip = side == 0 ? L("移到 NAS", "Move to NAS") : L("移到 Mac", "Move to Mac")
    moveButton.setAccessibilityLabel(side == 0 ? L("移到 NAS", "Move to NAS") : L("移到 Mac", "Move to Mac"))
    super.init(frame: NSRect(origin: .zero, size: moduleSize))
    wantsLayer = true
    ring.fillColor = nil
    ring.lineWidth = 1.5
    ring.isHidden = true
    ring.zPosition = 90
    layer?.addSublayer(ring)
    flag.fillColor = ShelfStyle.accent.cgColor
    flag.zPosition = 95
    flag.isHidden = true
    flagArrow.fillColor = nil
    flagArrow.strokeColor = NSColor.white.cgColor
    flagArrow.lineWidth = 1.8
    flagArrow.lineCap = .round
    flagArrow.lineJoin = .round
    flag.addSublayer(flagArrow)
    layer?.addSublayer(flag)
    for field in [titleField, stateField, sizeField] {
      field.isSelectable = false
      field.isEditable = false
    }
    badge.isHidden = true
    for button in [detailsButton, menuButton, moveButton] {
      button.isHidden = true
      button.layer?.cornerRadius = 5
    }
    // A spine is drawn entirely by hand; a cartridge carries a label.
    let parts: [NSView] =
      skin == .books
      ? [detailsButton, menuButton, moveButton]
      : [cover, badge, titleField, stateField, sizeField, detailsButton, menuButton, moveButton]
    for v in parts { addSubview(v) }
    menuButton.actionBlock = { [weak self] in self?.showMenu() }
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    // Which folder of the library it sits in, when it is not at the top.
    let place = package.folder.isEmpty ? "" : package.folder + "/"
    toolTip =
      L("\(place)\(package.name)\n\(package.kind) · \(bytesText(Int64(package.size))) · \(package.members.count) 个文件 · \(formatter.string(from: package.modified))\n\(state)", "\(place)\(package.name)\n\(coreText(package.kind)) · \(bytesText(Int64(package.size))) · \(package.members.count) files · \(formatter.string(from: package.modified))\n\(state)")
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(
      L("\(side==0 ? "Mac":"NAS") 模型 \(package.name)，\(package.members.count) 个文件，\(state)", "\(side==0 ? "Mac":"NAS") model \(package.name), \(package.members.count) files, \(state)"))
    restyle()
  }
  required init?(coder: NSCoder) { fatalError() }
  /// Copy progress of the task that currently moves this package, or nil.
  func setProgress(_ fraction: Double?, color: NSColor = ShelfStyle.accent) {
    // Called for every module whenever anything changes; most of the time nothing did.
    guard fraction != progress || color != progressColor else { return }
    progress = fraction
    progressColor = color
    badge.isHidden = fraction == nil || !receiving
    badge.fraction = fraction ?? 0
    badge.color = color
    restyle()
  }
  func restyle() {
    let away = held || awaitingSeat || (staged && skin == .books)
    alphaValue = away ? 0 : (tone == .offline ? 0.55 : 1)
    cover.alphaValue = hollow ? 0.4 : 1
    let showActions = hovering && !hollow
    detailsButton.isHidden = !showActions
    menuButton.isHidden = !showActions
    moveButton.isHidden = !showActions || !dragEnabled
    stateField.isHidden = tone == .ready || hollow
    titleField.textColor = hollow ? .labelColor : CardView.labelInk
    sizeField.textColor = hollow ? .labelColor : shell.ink
    layer?.shadowColor = NSColor.black.cgColor
    layer?.shadowOpacity = hollow ? 0 : (hovering || pressed ? 0.5 : 0.32)
    layer?.shadowRadius = hovering || pressed ? 9 : 5
    layer?.shadowOffset = CGSize(width: 0, height: hovering || pressed ? 9 : 4)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    ring.isHidden = hollow || !(hovering || pressed)
    ring.strokeColor = ShelfStyle.accent.withAlphaComponent(pressed ? 1 : 0.85).cgColor
    flag.isHidden = !flagged || hollow || picturing
    CATransaction.commit()
    let key = "\(hollow)|\(progress.map { Int($0 * 1000) } ?? -1)|\(staged)"
    if key != drawnKey {
      drawnKey = key
      needsDisplay = true
    }
    applyPose(animated: true)
    float()
  }
  /// The module rises under the pointer and dips slightly while pressed.
  private func applyPose(animated: Bool) {
    guard let layer else { return }
    let lift: CGFloat = receiving ? 0 : (pressed ? 5 : hovering ? 11 : 0)
    let scale: CGFloat = pressed && !receiving ? 0.97 : 1
    // The backing layer is anchored at its corner; scale about the centre.
    var target = CATransform3DMakeTranslation(bounds.width / 2, bounds.height / 2 - lift, 0)
    target = CATransform3DScale(target, scale, scale, 1)
    target = CATransform3DTranslate(target, -bounds.width / 2, -bounds.height / 2, 0)
    if CATransform3DEqualToTransform(target, pose), CATransform3DEqualToTransform(layer.transform, target) {
      return
    }
    if animated, motion, !CATransform3DEqualToTransform(target, pose) {
      let spring = CASpringAnimation(keyPath: "transform")
      spring.fromValue = layer.presentation()?.transform ?? layer.transform
      spring.toValue = target
      spring.mass = 1
      spring.stiffness = 320
      spring.damping = 20
      spring.duration = spring.settlingDuration
      layer.add(spring, forKey: "pose")
    }
    pose = target
    layer.transform = target
  }
  /// A module that is being moved away hovers gently above the shelf.
  private func float() {
    guard let layer else { return }
    let wanted = (lifted || receiving) && motion && !staged
    if wanted, layer.animation(forKey: "float") == nil {
      let bob = CABasicAnimation(keyPath: "transform.translation.y")
      bob.fromValue = -2.5
      bob.toValue = 2.5
      bob.isAdditive = true
      bob.autoreverses = true
      bob.repeatCount = .infinity
      bob.duration = 0.9
      bob.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      layer.add(bob, forKey: "float")
    } else if !wanted {
      layer.removeAnimation(forKey: "float")
    }
  }
  /// Falls onto the shelf from above; used once after the app opens.
  func dropIn(delay: Double) {
    guard let layer, motion else { return }
    let fall = CASpringAnimation(keyPath: "transform.translation.y")
    fall.fromValue = -(frame.maxY + 80)
    fall.toValue = 0
    fall.isAdditive = true
    fall.mass = 1
    fall.stiffness = 210
    fall.damping = 19
    fall.duration = fall.settlingDuration
    fall.beginTime = CACurrentMediaTime() + delay
    fall.fillMode = .backwards
    layer.add(fall, forKey: "dropIn")
  }
  private func ease(_ name: CAMediaTimingFunctionName) -> CAMediaTimingFunction {
    CAMediaTimingFunction(name: name)
  }
  /// Pulled out of its slot: pressed in a little to let the latch go, then it
  /// jumps free and settles above the shelf. Its frame is already the raised one.
  func eject() {
    Clack.play(.eject, after: motion ? 0.05 : 0)
    sparks?(0.1, true)
    guard let layer, motion else { return }
    let pull = CAKeyframeAnimation(keyPath: "transform.translation.y")
    pull.values = [18, 21.5, -10, 2.5, 0]
    pull.keyTimes = [0, 0.2, 0.56, 0.8, 1]
    pull.timingFunctions = [ease(.easeOut), ease(.easeOut), ease(.easeInEaseOut), ease(.easeOut)]
    pull.duration = 0.44
    pull.isAdditive = true
    layer.add(pull, forKey: "eject")
    let tilt = CAKeyframeAnimation(keyPath: "transform.rotation.z")
    tilt.values = [0, -0.018, 0.014, 0]
    tilt.keyTimes = [0, 0.3, 0.65, 1]
    tilt.duration = 0.44
    tilt.isAdditive = true
    layer.add(tilt, forKey: "ejectTilt")
  }
  /// Pushed into its slot: held above for a moment, driven down past its
  /// resting place, and stopped dead by the slot. Returns the moment of impact.
  @discardableResult
  func insert(from height: CGFloat = 46, appearing: Bool = true) -> Double {
    let duration = appearing ? 0.5 : 0.3
    let hit = duration * (appearing ? 0.6 : 0.5)
    Clack.play(.insert, after: motion ? hit : 0)
    guard let layer, motion else { return 0 }
    let push = CAKeyframeAnimation(keyPath: "transform.translation.y")
    if appearing {
      push.values = [-height, -height + 3, 4, -1.5, 0]
      push.keyTimes = [0, 0.3, 0.6, 0.8, 1]
      push.timingFunctions = [ease(.easeOut), ease(.easeIn), ease(.easeOut), ease(.easeInEaseOut)]
    } else {
      push.values = [-height, 4, -1.5, 0]
      push.keyTimes = [0, 0.5, 0.78, 1]
      push.timingFunctions = [ease(.easeIn), ease(.easeOut), ease(.easeInEaseOut)]
    }
    push.duration = duration
    push.isAdditive = true
    layer.add(push, forKey: "insert")
    if appearing {
      // The outline that waited here fills in first.
      let fade = CABasicAnimation(keyPath: "opacity")
      fade.fromValue = 0.35
      fade.toValue = 1
      fade.duration = 0.16
      layer.add(fade, forKey: "insertFade")
    }
    // The stop is felt: a brief squash against the slot.
    let squash = CAKeyframeAnimation(keyPath: "transform.scale.y")
    squash.values = [1, 1, 0.975, 1]
    squash.keyTimes = [0, NSNumber(value: hit / duration), NSNumber(value: min(0.95, hit / duration + 0.12)), 1]
    squash.duration = duration
    layer.add(squash, forKey: "insertSquash")
    return hit
  }
  /// An empty slot opens for a module that is on its way.
  func appear() {
    guard let layer, motion else { return }
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 0
    fade.toValue = 1
    fade.duration = 0.3
    layer.add(fade, forKey: "appear")
  }
  /// Draws the eye to this module: a hop and a band of light.
  func flash() {
    guard let layer else { return }
    sweep()
    guard motion else { return }
    let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
    hop.values = [0, -16, 0, -7, 0]
    hop.keyTimes = [0, 0.3, 0.6, 0.8, 1]
    hop.duration = 0.7
    hop.isAdditive = true
    layer.add(hop, forKey: "flash")
  }
  /// A band of light crosses the module when the pointer arrives.
  func sweep() {
    guard let layer, motion, !receiving else { return }
    let w = bounds.width, h = bounds.height
    if shine.superlayer == nil {
      shine.zPosition = 100
      // A book is a plain rounded box: clipping to it is cheaper than a mask.
      if skin == .books {
        shine.masksToBounds = true
        shine.cornerRadius = 3
      } else {
        shine.mask = shineMask
      }
      shineBand.colors = [
        NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: 0.42).cgColor,
        NSColor(white: 1, alpha: 0).cgColor,
      ]
      shineBand.startPoint = CGPoint(x: 0, y: 0.5)
      shineBand.endPoint = CGPoint(x: 1, y: 0.5)
      shine.addSublayer(shineBand)
      layer.addSublayer(shine)
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    shine.frame = bounds
    shineMask.frame = bounds
    let path = CGMutablePath()
    path.addLines(between: outlinePoints)
    path.closeSubpath()
    shineMask.path = path
    let band = max(34, w * 0.5)
    shineBand.bounds = CGRect(x: 0, y: 0, width: band, height: h * 1.7)
    shineBand.position = CGPoint(x: -band, y: h / 2)
    shineBand.setAffineTransform(CGAffineTransform(rotationAngle: 0.38))
    CATransaction.commit()
    let slide = CABasicAnimation(keyPath: "position.x")
    slide.fromValue = -band
    slide.toValue = w + band
    slide.duration = 0.7
    slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    shineBand.add(slide, forKey: "sweep")
  }
  /// Corners of the module's silhouette, in view coordinates.
  private var outlinePoints: [CGPoint] {
    let w = bounds.width, h = bounds.height
    let unit: [(CGFloat, CGFloat)] =
      skin == .books
      ? [(0, 0), (1, 0), (1, 1), (0, 1)]
      : [
        (0.07, 0), (0.93, 0), (1, 0.05), (1, 0.88), (0.91, 0.88), (0.91, 1), (0.09, 1), (0.09, 0.88),
        (0, 0.88), (0, 0.05),
      ]
    return unit.map { CGPoint(x: 0.5 + $0.0 * (w - 1), y: 0.5 + $0.1 * (h - 1)) }
  }
  /// Cartridge shell colours by package kind: top, bottom, text.
  private var shell: (top: NSColor, bottom: NSColor, ink: NSColor) {
    let kind = package.kind
    if tone == .offline || !package.issues.isEmpty { return (hex(0xa3a9b3), hex(0x8b929d), hex(0xf4f5f7)) }
    if kind.contains("MLX") { return (hex(0xb7d5d8), hex(0x9cc1c6), hex(0x1c3a40)) }
    if kind.contains("分片") { return (hex(0x7d9fc6), hex(0x6588b2), hex(0xf4f8fc)) }
    if kind.contains("GGUF") { return (hex(0xc6dbf0), hex(0xa9c6e2), hex(0x22344e)) }
    return (hex(0xe6ecf3), hex(0xd0dae6), hex(0x22344e))
  }
  private var outline: NSBezierPath {
    if skin == .books {
      return NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
    }
    let path = NSBezierPath()
    for (i, point) in outlinePoints.enumerated() {
      if i == 0 { path.move(to: point) } else { path.line(to: point) }
    }
    path.close()
    return path
  }
  private func text(
    _ string: String, in rect: NSRect, font: NSFont, color: NSColor, kern: CGFloat = 0,
    alignment: NSTextAlignment = .center, wrap: Bool = false
  ) {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineBreakMode = wrap ? .byCharWrapping : .byTruncatingTail
    (string as NSString).draw(
      with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
      attributes: [.font: font, .foregroundColor: color, .kern: kern, .paragraphStyle: style])
  }
  /// The outline as a path, in the module's own coordinates.
  var outlinePath: CGPath { outline.cgPath }
  override func draw(_ dirtyRect: NSRect) {
    if staged && skin == .books && !picturing { return }
    let path = outline
    if hollow {
      NSColor.secondaryLabelColor.setStroke()
      path.lineWidth = 1.5
      path.setLineDash([5, 4], count: 2, phase: 0)
      path.stroke()
    }
    if skin == .books { drawSpine(path) } else { drawCartridge(path) }
  }
  /// The module as a picture, without hover marks or outline: what is
  /// carried in the hand, and the spine of an open book.
  func picture() -> CGImage? {
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    picturing = true
    defer { picturing = false }
    if skin == .books {
      return BookArt.image(bounds.size, scale: scale) { _ in self.draw(self.bounds) }
    }
    let buttons = [detailsButton, menuButton, moveButton]
    let hidden = buttons.map(\.isHidden), marks = (ring.isHidden, shine.isHidden, flag.isHidden)
    buttons.forEach { $0.isHidden = true }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    ring.isHidden = true
    shine.isHidden = true
    flag.isHidden = true
    defer {
      zip(buttons, hidden).forEach { $0.isHidden = $1 }
      ring.isHidden = marks.0
      shine.isHidden = marks.1
      flag.isHidden = marks.2
      CATransaction.commit()
    }
    guard let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
    cacheDisplay(in: bounds, to: rep)
    return rep.cgImage
  }
  /// How this package looks as a 3D book.
  func bookLook(spine: CGImage?) -> BookLook {
    let cloth = CardView.cloths[Int(nameHash(package.name) % UInt32(CardView.cloths.count))]
    let pieces = bytesText(Int64(package.size)).split(whereSeparator: { $0.isWhitespace })
    return BookLook(
      name: package.name, tag: shortKind, number: String(pieces.first ?? ""),
      unit: pieces.dropFirst().joined(separator: " "), gigabytes: Double(package.size) / 1e9,
      cloth: hex(cloth.color), darkCloth: cloth.dark, width: moduleSize.width, spine: spine,
      scale: window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
  }
  /// The look of an arriving book: its spine as it will stand on the shelf.
  static func arrivingLook(_ package: ModelPackage, side: Int) -> BookLook {
    let card = CardView(
      package: package, side: side, state: "", tone: .ready, enabled: false, details: {}, delete: {}, move: {})
    return card.bookLook(spine: card.picture())
  }
  private func drawSpine(_ path: NSBezierPath) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let w = bounds.width, h = bounds.height
    let hash = nameHash(package.name)
    let damaged = !package.issues.isEmpty || tone == .offline
    let cloth = CardView.cloths[Int(hash % UInt32(CardView.cloths.count))]
    let ink =
      hollow ? NSColor.labelColor : (damaged || cloth.dark ? CardView.cream : CardView.navy)
    if !hollow {
      NSGraphicsContext.saveGraphicsState()
      path.addClip()
      if damaged {
        hex(0x565d6b).setFill()
        bounds.fill()
        // A damaged or unreachable package is a grey, hatched spine.
        hex(0x474e5b).setStroke()
        let hatch = NSBezierPath()
        hatch.lineWidth = 6
        for i in stride(from: -h, to: w + h, by: 16) {
          hatch.move(to: NSPoint(x: i, y: h))
          hatch.line(to: NSPoint(x: i + h, y: 0))
        }
        hatch.stroke()
      } else {
        hex(cloth.color).setFill()
        bounds.fill()
      }
      // Rounded spine: darker towards both edges.
      NSGradient(
        colorsAndLocations: (NSColor(white: 0, alpha: 0.22), 0), (NSColor(white: 1, alpha: 0.12), 0.14),
        (NSColor(white: 0, alpha: 0), 0.3), (NSColor(white: 0, alpha: 0), 0.78),
        (NSColor(white: 0, alpha: 0.24), 1))?.draw(in: bounds, angle: 0)
      NSColor(white: 1, alpha: 0.14).setFill()
      NSRect(x: 0, y: 0, width: w, height: 2).fill()
      if let progress {
        // Progress climbs the left edge of a book that is being moved.
        NSColor(white: 0, alpha: 0.35).setFill()
        NSRect(x: 0, y: 0, width: 5, height: h).fill()
        progressColor.setFill()
        let filled = h * CGFloat(min(1, max(0, progress)))
        NSRect(x: 0, y: h - filled, width: 5, height: filled).fill()
      }
      NSGraphicsContext.restoreGraphicsState()
      if tone != .ready {
        // Bookmark ribbon in the state colour.
        let ribbon = NSBezierPath()
        let x = w - 17
        ribbon.move(to: NSPoint(x: x, y: 0))
        ribbon.line(to: NSPoint(x: x + 11, y: 0))
        ribbon.line(to: NSPoint(x: x + 11, y: 13))
        ribbon.line(to: NSPoint(x: x + 5.5, y: 9))
        ribbon.line(to: NSPoint(x: x, y: 13))
        ribbon.close()
        tone.color.setFill()
        ribbon.fill()
      }
    }
    let band = (w * 0.76).rounded(), bandX = ((w - band) / 2).rounded()
    ink.withAlphaComponent(0.5).setFill()
    for y in [16.0, 31.0, h - 41] { NSRect(x: bandX, y: y, width: band, height: 1).fill() }
    let caption: String
    if let progress, !hollow {
      caption = "\(Int((min(1, max(0, progress)) * 100).rounded(.down)))%"
    } else if tone == .ready {
      caption = w < 64 && package.kind.contains("分片") ? L("分片", "Split") : shortKind
    } else {
      let inUse = L("使用中", "in use"), loaded = L("可能 ", "Maybe ")
      caption = brief.contains(inUse) && w < 90 ? L("使用中", "In use") : brief.hasPrefix(loaded) && w < 90 ? L("可能在用", "Maybe in use") : brief
    }
    text(
      caption, in: NSRect(x: 2, y: 18.5, width: w - 4, height: 12),
      font: .systemFont(ofSize: 8.5, weight: .semibold), color: ink, kern: w < 64 ? 0 : 0.6)
    let pieces = bytesText(Int64(package.size)).split(whereSeparator: { $0.isWhitespace })
    text(
      String(pieces.first ?? ""), in: NSRect(x: 0, y: h - 37, width: w, height: 16),
      font: .monospacedDigitSystemFont(ofSize: w < 52 ? 10.5 : 12, weight: .bold), color: ink)
    text(
      pieces.dropFirst().joined(separator: " "), in: NSRect(x: 0, y: h - 22, width: w, height: 12),
      font: ShelfStyle.mono(9), color: ink)
    // The name runs down the spine.
    let base = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    let font = base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: 13.5) } ?? base
    let length = h - 41 - 31 - 16
    context.saveGState()
    context.translateBy(x: w / 2, y: 31 + 8)
    context.rotate(by: .pi / 2)
    // A thick spine has room for the name on two lines.
    let lines: CGFloat = w >= 64 ? 2 : 1
    text(
      package.name, in: NSRect(x: 0, y: -9 * lines, width: length, height: 18 * lines), font: font,
      color: ink, alignment: .left, wrap: lines > 1)
    context.restoreGState()
  }
  private func drawCartridge(_ path: NSBezierPath) {
    let w = bounds.width, h = bounds.height
    let colors = shell
    if !hollow {
      NSGradient(starting: colors.top, ending: colors.bottom)?.draw(in: path, angle: -90)
      NSGraphicsContext.saveGraphicsState()
      path.addClip()
      NSColor(white: 1, alpha: 0.2).setFill()
      NSRect(x: 0, y: 0, width: w, height: 1.5).fill()
      // Metal contacts on the tongue that goes into the slot.
      let pins = NSRect(x: w * 0.13, y: h - 15, width: w * 0.74, height: 15)
      hex(0x8a94a3).setFill()
      pins.fill()
      hex(0xe3e7ed).setFill()
      for x in stride(from: pins.minX, to: pins.maxX - 4, by: 8) {
        NSRect(x: x, y: pins.minY, width: 5, height: pins.height).fill()
      }
      // Grip ridges.
      NSColor(white: 0, alpha: 0.16).setFill()
      for y in [148.0, 153.0, 158.0] { NSRect(x: 34, y: y, width: w - 68, height: 2).fill() }
      NSGraphicsContext.restoreGraphicsState()
      hex(0xfbfcfd).setFill()
      NSBezierPath(roundedRect: NSRect(x: 11, y: 27, width: w - 22, height: 114), xRadius: 5, yRadius: 5)
        .fill()
    }
    let ink = hollow ? NSColor.secondaryLabelColor : colors.ink
    text(
      shortKind, in: NSRect(x: 12, y: 9, width: w - 40, height: 12), font: ShelfStyle.mono(9, .medium),
      color: ink.withAlphaComponent(0.85), kern: 1.2, alignment: .left)
    let led = NSRect(x: w - 20, y: 11, width: 7, height: 7)
    if tone == .busy || tone == .attention || hollow {
      tone.color.withAlphaComponent(0.35).setFill()
      NSBezierPath(ovalIn: led.insetBy(dx: -3, dy: -3)).fill()
    }
    tone.color.setFill()
    NSBezierPath(ovalIn: led).fill()
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
  override func hitTest(_ point: NSPoint) -> NSView? {
    // The whole module is the drag target, including its hover buttons: a
    // click on a button runs it (see track(from:)), a drag from it moves the module.
    super.hitTest(point) == nil ? nil : self
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = NSTrackingArea(
      rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self)
    addTrackingArea(area)
    tracking = area
  }
  override func mouseEntered(with event: NSEvent) {
    hovering = true
    restyle()
    sweep()
    hovered?()
  }
  override func mouseExited(with event: NSEvent) {
    hovering = false
    pressed = false
    restyle()
  }
  /// Scrolling moves modules under a still pointer without enter/exit events.
  func syncHover() {
    guard let window else { return }
    let inside = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    guard inside != hovering else { return }
    hovering = inside
    if !inside { pressed = false }
    restyle()
  }
  override func layout() {
    super.layout()
    applyPose(animated: false)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let path = outlinePath
    ring.frame = bounds
    ring.path = path
    // A known shape: the shadow need not be worked out from the drawing every frame.
    layer?.shadowPath = path
    // The flag stands on the top edge, over the middle of a spine.
    let fw: CGFloat = 16, fh: CGFloat = 13
    flag.frame = CGRect(x: skin == .books ? ((bounds.width - fw) / 2).rounded() : 14, y: -11, width: fw, height: fh)
    let tab = CGMutablePath()
    tab.move(to: CGPoint(x: 0, y: fh))
    tab.addArc(tangent1End: CGPoint(x: 0, y: 0), tangent2End: CGPoint(x: fw, y: 0), radius: 3)
    tab.addArc(tangent1End: CGPoint(x: fw, y: 0), tangent2End: CGPoint(x: fw, y: fh), radius: 3)
    tab.addLine(to: CGPoint(x: fw, y: fh))
    tab.closeSubpath()
    flag.path = tab
    flagArrow.frame = flag.bounds
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: 5, y: 7.5))
    arrow.addLine(to: CGPoint(x: 8, y: 4.5))
    arrow.addLine(to: CGPoint(x: 11, y: 7.5))
    flagArrow.path = arrow
    CATransaction.commit()
    let w = bounds.width
    if skin == .books {
      // Buttons stack down the middle of the spine while the pointer is on it.
      var y: CGFloat = 38
      for button in [moveButton, detailsButton, menuButton] {
        button.frame = NSRect(x: ((w - 28) / 2).rounded(), y: y, width: 28, height: 24)
        y += 28
      }
      return
    }
    cover.frame = NSRect(x: 16, y: 32, width: w - 32, height: 70)
    badge.frame = NSRect(x: cover.frame.minX + 5, y: cover.frame.midY - 10, width: cover.frame.width - 10, height: 20)
    let by = cover.frame.maxY - 26
    detailsButton.frame = NSRect(x: cover.frame.minX + 4, y: by, width: 24, height: 22)
    menuButton.frame = NSRect(x: detailsButton.frame.maxX + 3, y: by, width: 24, height: 22)
    moveButton.frame = NSRect(
      x: menuButton.frame.maxX + 3, y: by, width: cover.frame.maxX - 4 - menuButton.frame.maxX - 3,
      height: 22)
    let tagWidth = min(cover.frame.width - 6, ceil(stateField.attributedStringValue.size().width) + 8)
    stateField.frame = NSRect(x: cover.frame.minX + 3, y: cover.frame.minY + 3, width: tagWidth, height: 15)
    titleField.frame = NSRect(x: 16, y: cover.frame.maxY + 5, width: w - 32, height: 28)
    titleField.preferredMaxLayoutWidth = w - 32
    sizeField.frame = NSRect(x: 0, y: 165, width: w, height: 17)
  }
  func showMenu() {
    let menu = NSMenu()
    menu.autoenablesItems = false
    menu.addItem(ActionItem(L("文件列表", "Files"), symbol: "list.bullet", showDetails))
    let moving = ActionItem(
      side == 0 ? L("移到 NAS", "Move to NAS") : L("移到 Mac", "Move to Mac"), symbol: side == 0 ? "arrow.right" : "arrow.left", move)
    moving.isEnabled = dragEnabled
    menu.addItem(moving)
    if let reveal { menu.addItem(ActionItem(L("在访达中显示", "Show in Finder"), symbol: "folder", reveal)) }
    menu.addItem(.separator())
    let deleting = ActionItem(L("删除…", "Delete…"), symbol: "trash", delete)
    deleting.isEnabled = dragEnabled
    menu.addItem(deleting)
    menu.popUp(positioning: nil, at: NSPoint(x: menuButton.frame.minX, y: menuButton.frame.maxY + 4), in: self)
  }
  override func rightMouseDown(with event: NSEvent) { if !receiving { showMenu() } }
  private func button(at event: NSEvent) -> ActionButton? {
    var point = convert(event.locationInWindow, from: nil)
    // The module is drawn raised under the pointer (and a little smaller while
    // pressed); find the spot on it that is drawn under the pointer, or the
    // top of each button would miss and the space below it would hit.
    if let layer {
      let shown = layer.presentation()?.transform ?? layer.transform
      if CATransform3DIsAffine(shown) {
        point = point.applying(CATransform3DGetAffineTransform(shown).inverted())
      }
    }
    return [detailsButton, menuButton, moveButton].first { !$0.isHidden && $0.frame.contains(point) }
  }
  override func mouseDown(with event: NSEvent) {
    if event.clickCount == 2, button(at: event) == nil {
      showDetails()
      return
    }
    pressed = true
    restyle()
    track(from: event)
  }
  /// Follows the pointer until the button is let go: a click, or a module
  /// carried to the other shelf. It runs its own event loop, so the end of a
  /// drag is never missed, even when the shelf is redrawn meanwhile.
  private func track(from down: NSEvent) {
    guard let window else { return }
    let start = down.locationInWindow
    // A book tips forward as soon as it is pressed.
    let tips = skin == .books && dragEnabled && motion && !receiving
    var carry = tips ? ShelfCarry.begin(with: self, at: start, tip: true) : nil
    var dragging = false, last = down
    while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      last = event
      if event.type == .leftMouseUp { break }
      let point = event.locationInWindow
      if !dragging {
        guard dragEnabled, !receiving, hypot(point.x - start.x, point.y - start.y) >= 4 else { continue }
        dragging = true
        if carry == nil { carry = ShelfCarry.begin(with: self, at: start, tip: false) }
        carry?.pickUp()
      }
      carry?.follow(point)
    }
    pressed = false
    restyle()
    if dragging {
      carry?.release(at: last.locationInWindow)
    } else {
      carry?.putBack()
      button(at: last)?.run()
    }
    // The pointer crossed other modules meanwhile; those events are stale.
    window.discardEvents(matching: [.mouseEntered, .mouseExited], before: last)
    LibraryPanel.syncHover(in: window)
  }
}
/// The ledges of one shelf. Drawn above the modules so that a cartridge can
/// sit in its slot.
final class LedgeView: NSView {
  var ledges = [CGFloat]() { didSet { if ledges != oldValue { needsDisplay = true } } }
  /// Open slots waiting for a module: horizontal spans, in this view.
  var grooves = [ClosedRange<CGFloat>]() {
    didSet { if grooves != oldValue { needsDisplay = true } }
  }
  /// Little stars and a few shooting stars fly out of the slot in the span,
  /// when a module is pulled out of it or pushed home into it.
  func sparkle(_ span: ClosedRange<CGFloat>, after delay: Double = 0, lively: Bool = true) {
    guard let y = ledges.first, let layer,
      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    else { return }
    let start = CACurrentMediaTime() + delay
    let palette: [NSColor] = [
      ShelfStyle.accent, .white, NSColor(srgbRed: 1, green: 0.84, blue: 0.4, alpha: 1),
      NSColor(srgbRed: 0.55, green: 0.75, blue: 1, alpha: 1),
    ]
    var made = [CALayer]()
    func star(_ size: CGFloat) -> CGPath {
      // Four points, pinched at the waist.
      let path = CGMutablePath()
      for i in 0..<8 {
        let radius = i % 2 == 0 ? size : size * 0.34
        let angle = CGFloat(i) * .pi / 4 - .pi / 2
        let point = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
      }
      path.closeSubpath()
      return path
    }
    func fly(_ piece: CALayer, to end: CGPoint, droop: CGFloat, duration: Double, spin: CGFloat) {
      let from = piece.position
      let path = CGMutablePath()
      path.move(to: from)
      path.addQuadCurve(
        to: CGPoint(x: end.x, y: end.y + droop),
        control: CGPoint(x: (from.x + end.x) / 2, y: end.y - droop))
      let move = CAKeyframeAnimation(keyPath: "position")
      move.path = path
      move.timingFunction = CAMediaTimingFunction(name: .easeOut)
      let fade = CAKeyframeAnimation(keyPath: "opacity")
      fade.values = [0, 1, 1, 0]
      fade.keyTimes = [0, 0.08, 0.6, 1]
      let grow = CAKeyframeAnimation(keyPath: "transform.scale")
      grow.values = [0.2, 1.15, 0.5]
      grow.keyTimes = [0, 0.25, 1]
      let turn = CABasicAnimation(keyPath: "transform.rotation.z")
      turn.byValue = spin
      turn.isAdditive = true
      for animation in [move, fade, grow, turn] as [CAAnimation] {
        animation.duration = duration
        animation.beginTime = start
        piece.add(animation, forKey: nil)
      }
    }
    let width = span.upperBound - span.lowerBound
    for _ in 0..<(lively ? 14 : 7) {
      let piece = CAShapeLayer()
      let big = CGFloat.random(in: 0...1) < 0.3
      piece.path = star(big ? CGFloat.random(in: 6...8.5) : CGFloat.random(in: 2.5...5))
      let color = palette.randomElement()!
      piece.fillColor = color.cgColor
      piece.shadowColor = color.cgColor
      piece.shadowPath = piece.path
      piece.shadowOpacity = 0.9
      piece.shadowRadius = 3
      piece.shadowOffset = .zero
      piece.opacity = 0
      let x = CGFloat.random(in: span)
      piece.position = CGPoint(x: x, y: y)
      layer.addSublayer(piece)
      made.append(piece)
      // Up and outwards, further from the middle the more sideways.
      let lean = (x - (span.lowerBound + width / 2)) / max(1, width / 2)
      let angle = -CGFloat.pi / 2 + lean * 0.9 + CGFloat.random(in: -0.35...0.35)
      let reach = CGFloat.random(in: 38...(lively ? 120 : 70))
      fly(
        piece, to: CGPoint(x: x + cos(angle) * reach, y: y + sin(angle) * reach),
        droop: CGFloat.random(in: 8...26), duration: Double.random(in: 0.55...0.95),
        spin: CGFloat.random(in: -3...3))
    }
    // Shooting stars: a bright head with a tail, straight out to the sides.
    for side in lively ? [-1.0, 1.0, -1.0, 1.0] : [-1.0, 1.0] {
      let tail = CAGradientLayer()
      tail.bounds = CGRect(x: 0, y: 0, width: CGFloat.random(in: 22...34), height: 2.4)
      tail.cornerRadius = 1.2
      tail.startPoint = CGPoint(x: 0, y: 0.5)
      tail.endPoint = CGPoint(x: 1, y: 0.5)
      tail.colors = [NSColor(white: 1, alpha: 0).cgColor, NSColor.white.cgColor]
      tail.shadowColor = palette[2].cgColor
      tail.shadowPath = CGPath(roundedRect: tail.bounds, cornerWidth: 1.2, cornerHeight: 1.2, transform: nil)
      tail.shadowOpacity = 1
      tail.shadowRadius = 4
      tail.shadowOffset = .zero
      tail.opacity = 0
      let angle = (side < 0 ? -CGFloat.pi : 0) + CGFloat(side) * CGFloat.random(in: -0.75 ... -0.2)
      let from = CGPoint(x: side < 0 ? span.lowerBound + 6 : span.upperBound - 6, y: y - 2)
      let reach = CGFloat.random(in: 70...(lively ? 150 : 95))
      tail.position = from
      tail.setAffineTransform(CGAffineTransform(rotationAngle: angle))
      layer.addSublayer(tail)
      made.append(tail)
      let move = CABasicAnimation(keyPath: "position")
      move.toValue = CGPoint(x: from.x + cos(angle) * reach, y: from.y + sin(angle) * reach)
      move.timingFunction = CAMediaTimingFunction(name: .easeOut)
      let fade = CAKeyframeAnimation(keyPath: "opacity")
      fade.values = [0, 1, 0]
      fade.keyTimes = [0, 0.2, 1]
      let wait = Double.random(in: 0...0.08)
      for animation in [move, fade] as [CAAnimation] {
        animation.duration = Double.random(in: 0.4...0.55)
        animation.beginTime = start + wait
        tail.add(animation, forKey: nil)
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + delay + 1.2) {
      made.forEach { $0.removeFromSuperlayer() }
    }
  }
  /// A module has gone home in the span: the ledge takes the knock and the
  /// seam lights up for a moment.
  func thump(_ span: ClosedRange<CGFloat>, after delay: Double) {
    guard let y = ledges.first, let layer,
      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    else { return }
    let start = CACurrentMediaTime() + delay
    let knock = CAKeyframeAnimation(keyPath: "transform.translation.y")
    knock.values = [0, 2, -0.5, 0]
    knock.keyTimes = [0, 0.3, 0.7, 1]
    knock.duration = 0.2
    knock.beginTime = start
    knock.isAdditive = true
    layer.add(knock, forKey: "knock")
    let glow = CALayer()
    glow.frame = CGRect(
      x: span.lowerBound, y: y, width: span.upperBound - span.lowerBound, height: 3)
    glow.cornerRadius = 1.5
    glow.backgroundColor = ShelfStyle.accent.cgColor
    glow.shadowColor = ShelfStyle.accent.cgColor
    glow.shadowOpacity = 0.9
    glow.shadowRadius = 6
    glow.shadowOffset = .zero
    glow.opacity = 0
    layer.addSublayer(glow)
    let pulse = CAKeyframeAnimation(keyPath: "opacity")
    pulse.values = [0, 1, 0]
    pulse.keyTimes = [0, 0.15, 1]
    pulse.duration = 0.55
    pulse.beginTime = start
    glow.add(pulse, forKey: "pulse")
    DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.7) { glow.removeFromSuperlayer() }
  }
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func draw(_ dirtyRect: NSRect) {
    let skin = Skin.current
    for y in ledges {
      // One long shelf: it runs past both edges, and scrolling only moves the modules.
      let rect = NSRect(x: -8, y: y, width: bounds.width + 16, height: skin.ledge)
      guard rect.insetBy(dx: 0, dy: -16).intersects(dirtyRect) else { continue }
      let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
      NSGraphicsContext.saveGraphicsState()
      let shadow = NSShadow()
      shadow.shadowColor = NSColor(white: 0, alpha: 0.2)
      shadow.shadowBlurRadius = 9
      shadow.shadowOffset = NSSize(width: 0, height: -6)
      shadow.set()
      ShelfStyle.ledgeBottom.setFill()
      path.fill()
      NSGraphicsContext.restoreGraphicsState()
      if skin == .cartridge {
        // A slot: dark at the lip the cartridges go into.
        NSGradient(
          colorsAndLocations: (ShelfStyle.ledgeTop, 0), (ShelfStyle.ledgeBottom, 0.45),
          (ShelfStyle.ledgeBottom.blended(withFraction: 0.22, of: .black) ?? .black, 1))?
          .draw(in: path, angle: -90)
      } else {
        NSGradient(starting: ShelfStyle.ledgeTop, ending: ShelfStyle.ledgeBottom)?.draw(in: path, angle: -90)
      }
      // An open slot: a dark recess in the lip with a lit far edge.
      for span in grooves {
        let slot = NSRect(
          x: span.lowerBound, y: y, width: span.upperBound - span.lowerBound,
          height: min(6, skin.ledge * 0.5))
        let recess = NSBezierPath(roundedRect: slot, xRadius: 1.5, yRadius: 1.5)
        NSColor(white: 0, alpha: 0.5).setFill()
        recess.fill()
        NSColor(white: 1, alpha: 0.35).setFill()
        NSRect(x: slot.minX + 1, y: slot.maxY - 1, width: slot.width - 2, height: 1).fill()
        ShelfStyle.accent.withAlphaComponent(0.7).setStroke()
        recess.lineWidth = 1
        recess.stroke()
      }
    }
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}
/// Scrolling content of one shelf: the modules. The ledge stays put above them.
final class ShelfDocument: FlippedView {}
/// Over a shelf and its header: the open books of models being copied onto it.
final class StageHost: FlippedView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
/// A shelf scrolls sideways; an ordinary mouse wheel moves it as well.
final class ShelfScroll: NSScrollView {
  override func scrollWheel(with event: NSEvent) {
    guard let document = documentView, document.frame.width > contentSize.width,
      abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX), !event.hasPreciseScrollingDeltas
    else { return super.scrollWheel(with: event) }
    let step = event.scrollingDeltaY * 28
    let x = min(
      max(0, contentView.bounds.origin.x - step), document.frame.width - contentSize.width)
    contentView.scroll(to: NSPoint(x: x, y: 0))
    reflectScrolledClipView(contentView)
  }
}
/// One library (Mac or NAS) as a shelf: a header line and one row of modules.
final class LibraryPanel: SurfaceView {
  let side: Int, titleField: NSTextField, statusPill = Pill(),
    statusField = label(L("未配置", "Not set"), size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    pathField = label("", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    capacityField = label("", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    countField = label("", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    capacityBar = BarView()
  let dropBanner = SurfaceView(), dropField = label("", size: 12.5, bold: true, color: .white)
  let scroll = ShelfScroll(), document = ShelfDocument(), ledgeView = LedgeView(), chooseButton: ActionButton,
    registerButton: ActionButton
  let stageHost = StageHost()
  /// Books being copied onto this shelf, by package name.
  private(set) var stages = [String: BookStage]()
  /// Where the modules stood before the shelf changed, so they slide to their new places.
  private var slideFrom: [String: CGFloat]?
  private static let all = NSHashTable<LibraryPanel>.weakObjects()
  static func panels(in window: NSWindow?) -> [LibraryPanel] {
    guard let window else { return [] }
    return all.allObjects.filter { $0.window === window }
  }
  /// The other shelf under a point in window coordinates.
  static func panel(at point: NSPoint, in window: NSWindow?, except side: Int) -> LibraryPanel? {
    panels(in: window).first {
      $0.side != side && !$0.isHiddenOrHasHiddenAncestor && $0.bounds.contains($0.convert(point, from: nil))
    }
  }
  static func card(side: Int, id: String, in window: NSWindow?) -> CardView? {
    panels(in: window).first { $0.side == side }?.cards.first { !$0.receiving && $0.package.id == id }
  }
  static func syncHover(in window: NSWindow?) {
    for panel in panels(in: window) { panel.cards.forEach { $0.syncHover() } }
  }
  /// NAS side only: one tab per saved location (for example several NAS
  /// devices, or an SSD and an HDD share), and a "+" that adds another.
  struct LocationTab {
    let id: String, title: String, tip: String, current: Bool
  }
  private var tabButtons = [ActionButton]()
  var selectLocation: ((String) -> Void)?, removeLocation: ((String) -> Void)?
  /// NAS side: models whose kept copy is also on the Mac, and deleting them.
  lazy var duplicatesButton: ActionButton = {
    let button = ActionButton("", symbol: "square.on.square", look: .bare) { [weak self] in self?.removeDuplicates?() }
    button.isHidden = true
    return button
  }()
  var removeDuplicates: (() -> Void)?
  func setLocations(_ tabs: [LocationTab]) {
    tabButtons.forEach { $0.removeFromSuperview() }
    tabButtons = tabs.map { tab in
      let button = ActionButton(tab.title, look: tab.current ? .soft : .bare) { [weak self] in
        if !tab.current { self?.selectLocation?(tab.id) }
      }
      button.toolTip = tab.tip
      button.setAccessibilityLabel(L("NAS 位置 \(tab.title)", "NAS location \(tab.title)"))
      if !tab.current {
        let menu = NSMenu()
        menu.addItem(ActionItem(L("移除位置…", "Remove Location…")) { [weak self] in self?.removeLocation?(tab.id) })
        button.menu = menu
      }
      return button
    }
    let add = ActionButton("", symbol: "plus", look: .bare, choose)
    add.toolTip = L("添加 NAS 位置", "Add a NAS location")
    add.setAccessibilityLabel(L("添加 NAS 位置", "Add a NAS location"))
    tabButtons.append(add)
    tabButtons.forEach { addSubview($0) }
    needsLayout = true
  }
  private let choose: () -> Void
  var drop: ((String, Int) -> Void)?, preview: ((String, Int) -> String?)?, cards = [CardView]()
  let emptyIcon = NSImageView(), emptyButton: ActionButton,
    empty = multilineLabel("", size: ShelfStyle.bodySize, lines: 3, color: .secondaryLabelColor)
  var rejectionReason: ((String, Int) -> String?)?
  private var dropAccepting = false
  init(side: Int, choose: @escaping () -> Void, register: @escaping () -> Void) {
    self.side = side
    self.choose = choose
    titleField = label(side == 0 ? "MAC" : "NAS", size: 14, bold: true)
    titleField.font = ShelfStyle.mono(14, .bold)
    chooseButton = ActionButton(L("文件夹", "Folder"), symbol: "folder", choose)
    chooseButton.toolTip = side == 0 ? L("更换放模型的文件夹", "Change the model folder") : L("添加 NAS 文件夹", "Add a NAS folder")
    chooseButton.setAccessibilityLabel(L("选择文件夹", "Choose folder"))
    registerButton = ActionButton(L("添加", "Add"), symbol: "plus", register)
    registerButton.toolTip = L("把一个文件夹或几个文件当作一个模型", "Treat a folder or several files as one model")
    registerButton.setAccessibilityLabel(L("添加模型", "Add model"))
    emptyButton = ActionButton(
      side == 0 ? L("选择文件夹…", "Choose Folder…") : L("选择 NAS 文件夹…", "Choose NAS Folder…"), symbol: "folder.badge.plus", look: .accent,
      choose)
    super.init(frame: .zero)
    radius = 12
    // The NAS shelf is filled by moving models onto it; its folders are the tabs.
    chooseButton.isHidden = side == 1
    registerButton.isHidden = side == 1
    pathField.isHidden = side == 1
    for v in [
      titleField, statusPill, pathField, capacityBar, capacityField, countField, scroll,
      chooseButton, registerButton, dropBanner,
    ] { addSubview(v) }
    addSubview(ledgeView, positioned: .above, relativeTo: scroll)
    addSubview(stageHost, positioned: .above, relativeTo: ledgeView)
    stageHost.wantsLayer = true
    stageHost.layer?.masksToBounds = true
    addSubview(duplicatesButton)
    LibraryPanel.all.add(self)
    countField.alignment = .right
    capacityField.alignment = .right
    capacityField.font = .monospacedDigitSystemFont(ofSize: ShelfStyle.captionSize, weight: .regular)
    countField.font = capacityField.font
    ShelfStyle.configureScroll(scroll)
    scroll.hasVerticalScroller = false
    scroll.hasHorizontalScroller = true
    scroll.horizontalScrollElasticity = .allowed
    scroll.verticalScrollElasticity = .none
    scroll.documentView = document
    scroll.automaticallyAdjustsContentInsets = false
    scroll.contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
    ) { [weak self] _ in
      self?.cards.forEach { $0.syncHover() }
      self?.updateGrooves()
      self?.placeStages()
    }
    ledgeView.wantsLayer = true
    emptyIcon.imageScaling = .scaleProportionallyUpOrDown
    emptyIcon.contentTintColor = .tertiaryLabelColor
    empty.alignment = .center
    for v in [emptyIcon, empty, emptyButton] { document.addSubview(v) }
    dropBanner.radius = 12
    dropBanner.isHidden = true
    dropBanner.addSubview(dropField)
    dropField.lineBreakMode = .byTruncatingMiddle
    dropField.alignment = .center
    pathField.lineBreakMode = .byTruncatingMiddle
  }
  required init?(coder: NSCoder) { fatalError() }
  /// The span of the ledge under a module, where its contacts go in.
  private func span(of card: CardView) -> ClosedRange<CGFloat> {
    let frame = ledgeView.convert(card.frame, from: document)
    return (frame.minX + frame.width * 0.09)...(frame.maxX - frame.width * 0.09)
  }
  private func updateGrooves() {
    // An open book needs no slot yet.
    ledgeView.grooves = cards.filter { $0.receiving && !(stages[$0.package.name]?.wide ?? false) }.map(span)
  }
  /// The room a module takes on the shelf.
  private func slotWidth(of card: CardView) -> CGFloat {
    if card.receiving, let stage = stages[card.package.name] { return stage.width }
    return card.moduleSize.width
  }
  /// Books on their way here are shown open while they are copied, shut and
  /// pushed in when they arrive. Called whenever the shelf or a task changes.
  func syncStages() {
    guard Skin.current == .books else {
      stages.values.forEach { $0.dismiss() }
      return
    }
    var coming = [String: CardView]()
    for card in cards where card.receiving { coming[card.package.name] = coming[card.package.name] ?? card }
    for (name, card) in coming {
      card.staged = true
      let stage: BookStage
      if let known = stages[name], known.phase != .gone {
        stage = known
      } else {
        stage = BookStage(
          look: CardView.arrivingLook(card.package, side: side), opening: card.arrival.active && !card.arrival.done)
        stage.onWidth = { [weak self] in self?.relayoutAnimated() }
        stage.onImpact = { [weak self] in self?.stageImpact(name) }
        stage.onGone = { [weak self, weak stage] in self?.stageGone(name, stage) }
        stages[name] = stage
        stageHost.layer?.addSublayer(stage.root)
        relayoutAnimated()
        layoutSubtreeIfNeeded()
        // A book carried here by hand appears once it has landed.
        if !(ShelfCarry.landing.map { $0.name == name && $0.side == side } ?? false) { stage.appear(landed: false) }
      }
      stage.progress = card.progressValue ?? (card.arrival.done ? 1 : 0)
      stage.active = card.arrival.active && !card.arrival.done
      if card.arrival.done { stage.finish() }
    }
    for (name, stage) in stages where coming[name] == nil {
      if let arrived = cards.first(where: { !$0.receiving && $0.package.name == name }) {
        arrived.awaitingSeat = true
        stage.seat()
      } else {
        stage.dismiss()
      }
    }
  }
  private func stageImpact(_ name: String) {
    guard let card = cards.first(where: { !$0.receiving && $0.package.name == name }) else { return }
    Clack.play(.insert)
    ledgeView.thump(span(of: card), after: 0)
    ledgeView.sparkle(span(of: card), after: 0, lively: false)
  }
  private func stageGone(_ name: String, _ stage: BookStage?) {
    guard let stage, stages[name] === stage else { return }
    stages[name] = nil
    for card in cards where card.package.name == name { card.awaitingSeat = false }
    relayoutAnimated()
  }
  /// Each open book stands at its module's place on the shelf.
  private func placeStages() {
    guard !stages.isEmpty else { return }
    let ledge = Skin.current.topPad + Skin.current.maxHeight - Skin.current.sink
    for (name, stage) in stages {
      guard
        let card = cards.first(where: { $0.receiving && $0.package.name == name })
          ?? cards.first(where: { $0.package.name == name })
      else { continue }
      stage.place(slot: stageHost.convert(NSPoint(x: card.frame.minX, y: ledge), from: document))
    }
  }
  private func relayoutAnimated() {
    slideFrom = slideFrom ?? Dictionary(cards.map { ($0.package.name, $0.frame.minX) }, uniquingKeysWith: { a, _ in a })
    needsLayout = true
  }
  /// Modules that changed place glide there; the ones beside an opening book make room.
  private func applySlide() {
    guard let from = slideFrom else { return }
    slideFrom = nil
    guard Book.motion else { return }
    for card in cards {
      guard let old = from[card.package.name], let layer = card.layer else { continue }
      let dx = old - card.frame.minX
      guard abs(dx) > 0.5 else { continue }
      let slide = CABasicAnimation(keyPath: "transform.translation.x")
      slide.fromValue = dx
      slide.toValue = 0
      slide.isAdditive = true
      slide.duration = 0.38
      slide.timingFunction = Book.curve(0.2, 0.8, 0.2, 1)
      layer.add(slide, forKey: "slide")
    }
  }
  /// Set before `replaceCards`: names that a finished move has just brought
  /// here, and packages that one has just taken away. A small model can be
  /// moved before the shelf was ever drawn with it in transit.
  var arrivedNames = Set<String>(), departedIDs = Set<String>()
  /// The module leaves: a picture of it jumps out of the slot and is gone.
  private func sendOff(_ card: CardView) {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
      let picture = card.bitmapImageRepForCachingDisplay(in: card.bounds)
    else {
      if !card.lifted && !card.pulled { Clack.play(.eject) }
      return
    }
    card.cacheDisplay(in: card.bounds, to: picture)
    let image = NSImage(size: card.bounds.size)
    image.addRepresentation(picture)
    let ghost = NSImageView(frame: card.frame)
    ghost.image = image
    ghost.wantsLayer = true
    document.addSubview(ghost)
    // An outline (already pulled out) just fades where it floats.
    let seated = !card.lifted && !card.pulled
    if CardView.pulledID == card.package.id { CardView.pulledID = nil }
    if seated {
      Clack.play(.eject, after: 0.05)
      ledgeView.sparkle(span(of: card), after: 0.1)
    }
    let rise = CAKeyframeAnimation(keyPath: "transform.translation.y")
    rise.values = seated ? [0, 3.5, -30, -64] : [0, -6]
    rise.keyTimes = seated ? [0, 0.16, 0.5, 1] : [0, 1]
    let fade = CAKeyframeAnimation(keyPath: "opacity")
    fade.values = [1, 1, 0]
    fade.keyTimes = [0, 0.45, 1]
    for animation in [rise, fade] {
      animation.duration = seated ? 0.5 : 0.32
      animation.isRemovedOnCompletion = false
      animation.fillMode = .forwards
      ghost.layer?.add(animation, forKey: animation.keyPath)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { ghost.removeFromSuperview() }
  }
  func replaceCards(_ new: [CardView], message: String, symbol: String, offerChoose: Bool) {
    // What stood here before, to tell a module being pulled out or pushed in
    // from one that is merely drawn again.
    let seated = Set(cards.filter { !$0.receiving && !$0.lifted }.map(\.package.id))
    let raised = Set(cards.filter(\.lifted).map(\.package.id))
    let known = Set(cards.filter { !$0.receiving }.map(\.package.id))
    let awaited = Set(cards.filter(\.receiving).map(\.package.name)).union(arrivedNames)
    let staying = Set(new.filter { !$0.receiving }.map(\.package.id))
    let leaving = cards.filter {
      !$0.receiving && departedIDs.contains($0.package.id) && !staying.contains($0.package.id)
    }
    let places = Dictionary(cards.map { ($0.package.name, $0.frame.minX) }, uniquingKeysWith: { a, _ in a })
    // The shelf may have been redrawn twice in one go; the cards on it then
    // have no place yet, and a departing one would fade at the left edge.
    if !leaving.isEmpty { layoutSubtreeIfNeeded() }
    leaving.forEach(sendOff)
    arrivedNames = []
    departedIDs = []
    cards.forEach { $0.removeFromSuperview() }
    cards = new
    cards.forEach { document.addSubview($0) }
    for card in new where !card.receiving {
      card.sparks = { [weak self, weak card] delay, lively in
        // A module that was only just put on the shelf has no place yet.
        DispatchQueue.main.async {
          guard let self, let card, card.superview != nil else { return }
          self.layoutSubtreeIfNeeded()
          self.ledgeView.sparkle(self.span(of: card), after: delay, lively: lively)
        }
      }
    }
    var arrivals = [(CardView, Double)](), comers = [CardView]()
    for card in new {
      let id = card.package.id
      // A book that is copied here is shown open, and pushed in, by the shelf.
      let staged = Skin.current == .books && (card.receiving || stages[card.package.name] != nil)
      if card.receiving {
        if !awaited.contains(card.package.name) {
          if !staged { card.appear() }
          comers.append(card)
        }
      } else if card.lifted {
        if seated.contains(id), CardView.pulledID != id { card.eject() }
        if CardView.pulledID == id { CardView.pulledID = nil }
      } else if raised.contains(id) {
        // The move was called off: back into its own slot.
        arrivals.append((card, card.insert(from: 18, appearing: false)))
      } else if awaited.contains(card.package.name), !known.contains(id), !staged {
        arrivals.append((card, card.insert(from: 18)))
      }
    }
    if !arrivals.isEmpty || !comers.isEmpty {
      // Their places on the ledge are known once the row has been laid out.
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.layoutSubtreeIfNeeded()
        // Bring the place of a module on its way, or just arrived, into view.
        if let card = (comers + arrivals.map(\.0)).first(where: { $0.superview != nil }) {
          card.scrollToVisible(card.bounds.insetBy(dx: -24, dy: 0))
        }
        for (card, hit) in arrivals where card.superview != nil {
          self.ledgeView.thump(self.span(of: card), after: hit)
          self.ledgeView.sparkle(self.span(of: card), after: hit)
        }
      }
    }
    // A pattern is not repeated among the modules that stand close together.
    var recent = [Int]()
    for card in cards {
      var pattern = card.cover.pattern
      while recent.suffix(10).contains(pattern) { pattern = (pattern + 1) % CoverView.patternCount }
      card.cover.pattern = pattern
      recent.append(pattern)
    }
    if !places.isEmpty, !new.isEmpty { slideFrom = places }
    syncStages()
    if entrancePending, !new.isEmpty {
      // Positions are needed before the modules can fall into them.
      layoutSubtreeIfNeeded()
      layout()
      playEntrance(after: 0.1)
    }
    empty.stringValue = message
    emptyIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 34, weight: .light))
    for v in [empty, emptyIcon] { v.isHidden = !new.isEmpty }
    emptyButton.isHidden = !new.isEmpty || !offerChoose
    needsLayout = true
  }
  override func style() {
    stroke = dropAccepting ? ShelfStyle.accent : .clear
    strokeWidth = dropAccepting ? 2 : 0
    fill = dropAccepting ? ShelfStyle.accent.withAlphaComponent(0.12) : .clear
  }
  override func layout() {
    super.layout()
    let w = bounds.width
    let h = bounds.height
    // Count, bar and capacity sit at the far right on both shelves, so they line up.
    let right = w - 6
    func fit(_ field: NSTextField, limit: CGFloat) -> CGFloat {
      min(limit, ceil(field.attributedStringValue.size().width) + 8)
    }
    // A fixed width, so the bar starts at the same place on both shelves.
    let capacityWidth = max(Lang.english ? 190 : 196, fit(capacityField, limit: 330))
    capacityField.frame = NSRect(x: right - 6 - capacityWidth, y: 10, width: capacityWidth, height: 16)
    capacityBar.frame = NSRect(x: capacityField.frame.minX - 8 - 110, y: 16, width: 110, height: 4)
    let countWidth = fit(countField, limit: 220)
    countField.frame = NSRect(x: capacityBar.frame.minX - 10 - countWidth, y: 10, width: countWidth, height: 16)
    if !duplicatesButton.isHidden {
      let width = duplicatesButton.fittingWidth
      duplicatesButton.frame = NSRect(x: countField.frame.minX - 8 - width, y: 5, width: width, height: 26)
    }
    let headerLimit = duplicatesButton.isHidden ? countField.frame.minX : duplicatesButton.frame.minX
    let titleWidth = fit(titleField, limit: max(60, w * 0.3))
    titleField.frame = NSRect(x: 12, y: 8, width: titleWidth, height: 20)
    let pillWidth = statusPill.fittingWidth
    statusPill.frame = NSRect(x: titleField.frame.maxX + 6, y: 8, width: pillWidth, height: 20)
    let pathX = statusPill.frame.maxX + 10
    // The Mac shelf's buttons follow its path.
    let buttons = [registerButton, chooseButton].filter { !$0.isHidden }
    let buttonsWidth = buttons.reduce(CGFloat(0)) { $0 + $1.fittingWidth + 6 }
    let pathWidth = max(0, min(fit(pathField, limit: 2000), headerLimit - 16 - buttonsWidth - pathX))
    pathField.frame = NSRect(x: pathX, y: 10, width: pathWidth, height: 16)
    var buttonX = pathField.frame.maxX + 8
    for button in buttons {
      let width = button.fittingWidth
      button.frame = NSRect(x: buttonX, y: 5, width: width, height: 26)
      buttonX += width + 6
    }
    var tabX = pathX - 2
    for button in tabButtons {
      let width = button.title.isEmpty ? 26 : min(200, button.fittingWidth)
      button.isHidden = tabX + width > headerLimit - 10
      button.frame = NSRect(x: tabX, y: 5, width: width, height: 26)
      tabX += width + 4
    }
    scroll.frame = NSRect(x: 0, y: 38, width: w, height: max(60, h - 38))
    let dw = scroll.contentSize.width
    let skin = Skin.current
    // One row; more modules than fit are reached by scrolling sideways.
    let ledgeY = skin.topPad + skin.maxHeight - skin.sink
    var x: CGFloat = 18
    for card in cards {
      let size = card.moduleSize, width = slotWidth(of: card)
      let raised = (card.lifted || card.receiving) && !card.staged
      card.frame = NSRect(
        x: x, y: ledgeY + skin.sink - size.height - (raised ? 18 : 0), width: width, height: size.height)
      x += width + skin.gap
    }
    document.frame = NSRect(
      x: 0, y: 0, width: max(dw, x - skin.gap + 18), height: scroll.contentSize.height)
    ledgeView.frame = scroll.frame
    ledgeView.ledges = [ledgeY]
    updateGrooves()
    stageHost.frame = NSRect(x: 0, y: 0, width: w, height: scroll.frame.maxY)
    placeStages()
    applySlide()
    emptyIcon.frame = NSRect(x: dw / 2 - 24, y: 30, width: 48, height: 40)
    empty.frame = NSRect(x: 24, y: 78, width: dw - 48, height: 38)
    empty.preferredMaxLayoutWidth = dw - 48
    let buttonWidth = emptyButton.fittingWidth + 12
    emptyButton.frame = NSRect(x: dw / 2 - buttonWidth / 2, y: 124, width: buttonWidth, height: 30)
    let bannerWidth = min(w - 40, max(260, ceil(dropField.attributedStringValue.size().width) + 36))
    dropBanner.frame = NSRect(x: (w - bannerWidth) / 2, y: h - 50, width: bannerWidth, height: 36)
    dropField.frame = NSRect(x: 14, y: 9, width: bannerWidth - 28, height: 18)
  }
  /// Set while the opening animation waits for this shelf's first modules.
  var entrancePending = false
  /// The modules fall onto the shelf one after another.
  func playEntrance(after delay: Double) {
    guard !cards.isEmpty else {
      entrancePending = true
      return
    }
    entrancePending = false
    for (i, card) in cards.prefix(40).enumerated() { card.dropIn(delay: delay + Double(i) * 0.05) }
  }
  /// Height this shelf needs to show all its modules at the given width.
  func neededHeight(width: CGFloat) -> CGFloat {
    38 + Skin.current.row
  }
  /// A module carried over this shelf: says whether it can be put here.
  @discardableResult
  func dragHover(_ token: String) -> Bool {
    let parts = token.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
    guard parts.count == 2, let sourceSide = Int(parts[0]), [0, 1].contains(sourceSide), !parts[1].isEmpty else {
      return rejectDropFeedback(L("请重新拖动", "Please drag again"))
    }
    guard sourceSide != side else {
      showDropFeedback("", accepting: false)
      return false
    }
    guard let text = preview?(token, side) else {
      return rejectDropFeedback(rejectionReason?(token, side) ?? L("现在不能移动", "Cannot move right now"))
    }
    showDropFeedback(text, accepting: true)
    return true
  }
  func dragLeave() { showDropFeedback("", accepting: false) }
  private func rejectDropFeedback(_ text: String) -> Bool {
    showDropFeedback(text, accepting: false)
    return false
  }
  private func showDropFeedback(_ text: String, accepting: Bool) {
    // Asked on every pointer move during a drag; only a change is worth a redraw.
    guard text != dropField.stringValue || accepting != dropAccepting || dropBanner.isHidden != text.isEmpty else {
      return
    }
    dropAccepting = accepting
    dropField.stringValue = text
    dropBanner.toolTip = text.isEmpty ? nil : text
    dropBanner.isHidden = text.isEmpty
    dropBanner.fill = accepting ? ShelfStyle.accent : .systemRed
    needsLayout = true
    needsDisplay = true
  }
}
