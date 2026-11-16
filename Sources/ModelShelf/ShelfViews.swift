import AppKit
import ModelShelfCore

/// Window background presets; "auto" follows the system appearance.
enum Backdrop: String, CaseIterable {
  case auto, fog, mist, graphite, forest, ocean
  var title: String {
    switch self {
    case .auto: return "跟随系统"
    case .fog: return "雾灰"
    case .mist: return "雾蓝"
    case .graphite: return "石墨"
    case .forest: return "墨绿"
    case .ocean: return "深海"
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
        light: Backdrop.rgb(Backdrop.fog.hexes[index]),
        dark: Backdrop.rgb(Backdrop.graphite.hexes[index]))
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
  static let moduleWidth: CGFloat = 148
  static let moduleHeight: CGFloat = 196
  static let moduleGap: CGFloat = 12
  static let ledgeHeight: CGFloat = 12
  /// Top of one shelf row to the top of the next.
  static let shelfRow: CGFloat = 8 + moduleHeight + ledgeHeight + 18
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
/// Cover art computed from the package name. The kind picks the pattern:
/// single GGUF = rings, split GGUF = bars, MLX = dot matrix, folder = stripes.
final class CoverView: NSView {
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
    let hue = Double(hash % 360)
    let c1 = hsl(hue, 0.62, 0.50), c2 = hsl(hue + 38, 0.70, 0.66), c3 = hsl(hue + 200, 0.38, 0.26)
    NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).addClip()
    hsl(hue, 0.34, 0.87).setFill()
    bounds.fill()
    // Patterns are laid out in a 120 x 84 design space.
    context.scaleBy(x: bounds.width / 120, y: bounds.height / 84)
    if kind.contains("MLX") {
      for y in 0..<5 {
        for x in 0..<8 {
          let radius = 1.5 + random() * 5
          (random() > 0.5 ? c1 : c3).setFill()
          NSBezierPath(
            ovalIn: NSRect(
              x: 11 + Double(x) * 14 - radius, y: 10 + Double(y) * 16 - radius, width: radius * 2,
              height: radius * 2)
          ).fill()
        }
      }
    } else if kind.contains("分片") {
      for i in 0..<8 {
        let height = 18 + random() * 60
        [c1, c3, c2][i % 3].setFill()
        NSBezierPath(
          roundedRect: NSRect(x: 6 + Double(i) * 14, y: 84 - height, width: 10, height: height),
          xRadius: 2, yRadius: 2
        ).fill()
      }
    } else if kind.contains("GGUF") {
      let cx = 30 + random() * 60, cy = 28 + random() * 28
      for i in stride(from: 6, to: 0, by: -1) {
        let radius = Double(i) * 11
        [c1, c2, c3][i % 3].setFill()
        NSBezierPath(
          ovalIn: NSRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
        ).fill()
      }
    } else {
      context.translateBy(x: 60, y: 42)
      context.rotate(by: 32 * .pi / 180)
      context.translateBy(x: -60, y: -42)
      for i in -4..<12 {
        (i % 2 != 0 ? c1 : c3).setFill()
        NSRect(x: Double(i) * 16, y: -30, width: 8, height: 160).fill()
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
/// One model package as a module that sits on a shelf and can be dragged
/// to the other shelf.
final class CardView: NSView, NSDraggingSource {
  let package: ModelPackage, side: Int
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
  private let tone: CardTone
  private var pressed = false, hovering = false, tracking: NSTrackingArea?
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
    titleField = multilineLabel(package.name, size: 11, lines: 2, bold: true)
    titleField.font = ShelfStyle.mono(11, .semibold)
    titleField.lineBreakMode = .byCharWrapping
    titleField.cell?.truncatesLastVisibleLine = true
    // The footer has room for a few characters; the full text is in the tooltip.
    let brief = state.components(separatedBy: CharacterSet(charactersIn: "：:·")).first?
      .trimmingCharacters(in: .whitespaces) ?? state
    stateField = label(
      tone == .ready ? package.kind.replacingOccurrences(of: " / safetensors", with: "") : brief, size: 10.5,
      color: tone == .ready ? .secondaryLabelColor : tone.color)
    if tone != .ready { stateField.font = .systemFont(ofSize: 10.5, weight: .medium) }
    sizeField = label(bytesText(Int64(package.size)), size: 12, bold: true)
    sizeField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    sizeField.alignment = .right
    cover.name = package.name
    cover.kind = package.kind
    cover.gray = !package.issues.isEmpty || tone == .offline
    detailsButton = ActionButton("", symbol: "list.bullet", look: .overlay, details)
    detailsButton.toolTip = "成员详情"
    detailsButton.setAccessibilityLabel("成员详情")
    menuButton = ActionButton("", symbol: "ellipsis", look: .overlay, {})
    menuButton.toolTip = "模型包操作"
    menuButton.setAccessibilityLabel("模型包操作")
    moveButton = ActionButton(
      side == 0 ? "NAS" : "Mac", symbol: side == 0 ? "arrow.right" : "arrow.left",
      look: .accent, move)
    if side == 0 { moveButton.imagePosition = .imageTrailing }
    moveButton.toolTip = side == 0 ? "把整个模型包移到 NAS 当前位置" : "把整个模型包移到 Mac"
    moveButton.setAccessibilityLabel(side == 0 ? "移到 NAS" : "移到 Mac")
    super.init(
      frame: NSRect(x: 0, y: 0, width: ShelfStyle.moduleWidth, height: ShelfStyle.moduleHeight))
    wantsLayer = true
    for field in [titleField, stateField, sizeField] {
      field.isSelectable = false
      field.isEditable = false
    }
    badge.isHidden = true
    for button in [detailsButton, menuButton, moveButton] {
      button.isHidden = true
      button.layer?.cornerRadius = 5
    }
    for v in [cover, badge, titleField, stateField, sizeField, detailsButton, menuButton, moveButton]
      as [NSView]
    { addSubview(v) }
    menuButton.actionBlock = { [weak self] in self?.showMenu() }
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    toolTip =
      "\(package.name)\n\(package.kind) · \(bytesText(Int64(package.size))) · \(package.members.count) 个文件 · \(formatter.string(from: package.modified))\n\(state)"
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(
      "\(side==0 ? "Mac":"NAS") 模型包 \(package.name)，\(package.members.count) 个文件，\(state)")
    restyle()
  }
  required init?(coder: NSCoder) { fatalError() }
  /// Copy progress of the task that currently moves this package, or nil.
  func setProgress(_ fraction: Double?, color: NSColor = ShelfStyle.accent) {
    badge.isHidden = fraction == nil
    badge.fraction = fraction ?? 0
    badge.color = color
    restyle()
  }
  private func restyle() {
    alphaValue = tone == .offline ? 0.55 : 1
    cover.alphaValue = receiving || !badge.isHidden ? 0.4 : 1
    let showActions = hovering && !receiving
    detailsButton.isHidden = !showActions
    menuButton.isHidden = !showActions
    moveButton.isHidden = !showActions || !dragEnabled
    layer?.shadowColor = NSColor.black.cgColor
    layer?.shadowOpacity = receiving ? 0 : (hovering || pressed ? 0.38 : 0.2)
    layer?.shadowRadius = hovering || pressed ? 10 : 5
    layer?.shadowOffset = CGSize(width: 0, height: 4)
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    let body = bounds.insetBy(dx: 0.75, dy: 0.75)
    let path = NSBezierPath(roundedRect: body, xRadius: 9, yRadius: 9)
    if receiving {
      NSColor.secondaryLabelColor.setStroke()
      path.lineWidth = 1.5
      path.setLineDash([5, 4], count: 2, phase: 0)
      path.stroke()
    } else {
      NSGradient(starting: ShelfStyle.moduleTop, ending: ShelfStyle.moduleBottom)?
        .draw(in: path, angle: 90)
      if hovering || pressed {
        ShelfStyle.accent.withAlphaComponent(pressed ? 1 : 0.7).setStroke()
        path.lineWidth = 1.5
      } else {
        ShelfStyle.hairline.setStroke()
        path.lineWidth = 1
      }
      path.stroke()
    }
    // Grip ridges and the status light along the top edge.
    ShelfStyle.ledgeTop.setFill()
    for i in 0..<10 {
      NSRect(x: bounds.midX - 30 + CGFloat(i) * 6, y: 8, width: 3, height: 5).fill()
    }
    let led = NSRect(x: bounds.width - 16, y: 7, width: 7, height: 7)
    if tone == .busy || receiving {
      tone.color.withAlphaComponent(0.3).setFill()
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
    guard let hit = super.hitTest(point) else { return nil }
    // The whole module is the drag target, including its labels and cover.
    // Preserve the explicit actions so a click on a button never starts a drag.
    for button in [detailsButton, menuButton, moveButton]
    where !button.isHidden && (hit === button || hit.isDescendant(of: button)) { return hit }
    return self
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
    hovered?()
  }
  override func mouseExited(with event: NSEvent) {
    hovering = false
    pressed = false
    restyle()
  }
  override func layout() {
    super.layout()
    let w = bounds.width
    cover.frame = NSRect(x: 8, y: 20, width: w - 16, height: ((w - 16) * 0.7).rounded())
    badge.frame = NSRect(x: cover.frame.minX + 5, y: cover.frame.midY - 10, width: cover.frame.width - 10, height: 20)
    let by = cover.frame.maxY - 27
    detailsButton.frame = NSRect(x: cover.frame.minX + 4, y: by, width: 26, height: 22)
    menuButton.frame = NSRect(x: detailsButton.frame.maxX + 4, y: by, width: 26, height: 22)
    moveButton.frame = NSRect(
      x: menuButton.frame.maxX + 4, y: by, width: cover.frame.maxX - 4 - menuButton.frame.maxX - 4,
      height: 22)
    titleField.frame = NSRect(x: 9, y: cover.frame.maxY + 7, width: w - 18, height: 30)
    titleField.preferredMaxLayoutWidth = w - 18
    let footerY = bounds.height - 25
    let sizeWidth = ceil(sizeField.attributedStringValue.size().width) + 6
    sizeField.frame = NSRect(x: w - 9 - sizeWidth, y: footerY - 1, width: sizeWidth, height: 17)
    stateField.frame = NSRect(x: 9, y: footerY + 1, width: max(20, sizeField.frame.minX - 13), height: 15)
  }
  func showMenu() {
    let menu = NSMenu()
    menu.autoenablesItems = false
    menu.addItem(ActionItem("查看完整成员", symbol: "list.bullet", showDetails))
    let moving = ActionItem(
      side == 0 ? "移到 NAS" : "移到 Mac", symbol: side == 0 ? "arrow.right" : "arrow.left", move)
    moving.isEnabled = dragEnabled
    menu.addItem(moving)
    if let reveal { menu.addItem(ActionItem("在访达中显示", symbol: "folder", reveal)) }
    menu.addItem(.separator())
    let deleting = ActionItem("删除当前侧模型包…", symbol: "trash", delete)
    deleting.isEnabled = dragEnabled
    menu.addItem(deleting)
    menu.popUp(positioning: nil, at: NSPoint(x: menuButton.frame.minX, y: menuButton.frame.maxY + 4), in: self)
  }
  override func rightMouseDown(with event: NSEvent) { if !receiving { showMenu() } }
  override func mouseDown(with event: NSEvent) {
    pressed = true
    restyle()
    if event.clickCount == 2 { showDetails() }
  }
  override func mouseUp(with event: NSEvent) {
    pressed = false
    restyle()
  }
  override func mouseDragged(with event: NSEvent) {
    guard dragEnabled else { return }
    let item = NSPasteboardItem()
    item.setString("\(side)|\(package.id)", forType: dragType)
    let dragging = NSDraggingItem(pasteboardWriter: item)
    // The drag preview is the module itself, without its hover buttons.
    let wasHovering = hovering
    hovering = false
    restyle()
    guard let representation = bitmapImageRepForCachingDisplay(in: bounds) else { return }
    cacheDisplay(in: bounds, to: representation)
    hovering = wasHovering
    restyle()
    let image = NSImage(size: bounds.size)
    image.addRepresentation(representation)
    dragging.setDraggingFrame(bounds, contents: image)
    beginDraggingSession(with: [dragging], event: event, source: self)
  }
  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation { .move }
  func draggingSession(
    _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
  ) {
    pressed = false
    hovering = false
    restyle()
  }
  func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
}
/// Scrolling content of one shelf: the modules plus the ledges they stand on.
final class ShelfDocument: FlippedView {
  var ledges = [CGFloat]() { didSet { needsDisplay = true } }
  override func draw(_ dirtyRect: NSRect) {
    for y in ledges {
      let rect = NSRect(x: 4, y: y, width: bounds.width - 8, height: ShelfStyle.ledgeHeight)
      guard rect.insetBy(dx: 0, dy: -16).intersects(dirtyRect) else { continue }
      let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
      NSGraphicsContext.saveGraphicsState()
      let shadow = NSShadow()
      shadow.shadowColor = NSColor(white: 0, alpha: 0.28)
      shadow.shadowBlurRadius = 9
      shadow.shadowOffset = NSSize(width: 0, height: -6)
      shadow.set()
      ShelfStyle.ledgeBottom.setFill()
      path.fill()
      NSGraphicsContext.restoreGraphicsState()
      NSGradient(starting: ShelfStyle.ledgeTop, ending: ShelfStyle.ledgeBottom)?.draw(in: path, angle: 90)
    }
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}
/// One library (Mac or NAS) as a shelf: a header line and rows of modules.
final class LibraryPanel: SurfaceView {
  let side: Int, titleField: NSTextField, statusPill = Pill(),
    statusField = label("未配置", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    pathField = label("选择一个模型库", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    capacityField = label("容量：未读取", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    countField = label("", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    capacityBar = BarView()
  let dropBanner = SurfaceView(), dropField = label("", size: 12.5, bold: true, color: .white)
  let scroll = NSScrollView(), document = ShelfDocument(), chooseButton: ActionButton,
    registerButton: ActionButton
  /// NAS side only: switch between saved storage locations (e.g. SSD / HDD).
  var locationButton: ActionButton?
  var locationMenu: (() -> NSMenu)?
  var drop: ((String, Int) -> Void)?, preview: ((String, Int) -> String?)?, cards = [CardView]()
  let emptyIcon = NSImageView(), emptyButton: ActionButton,
    empty = multilineLabel("", size: ShelfStyle.bodySize, lines: 3, color: .secondaryLabelColor)
  var rejectionReason: ((String, Int) -> String?)?
  private var dropAccepting = false
  init(side: Int, choose: @escaping () -> Void, register: @escaping () -> Void) {
    self.side = side
    titleField = label(side == 0 ? "MAC" : "NAS", size: 14, bold: true)
    titleField.font = ShelfStyle.mono(14, .bold)
    chooseButton = ActionButton("目录", symbol: "folder", choose)
    chooseButton.toolTip = side == 0 ? "选择 Mac 模型库目录" : "添加或更换 NAS 位置"
    chooseButton.setAccessibilityLabel("选择目录")
    registerButton = ActionButton("登记", symbol: "plus", register)
    registerButton.toolTip = "把独立目录或一组文件登记为一个模型包"
    registerButton.setAccessibilityLabel("登记模型包")
    emptyButton = ActionButton(
      side == 0 ? "选择 Mac 模型库…" : "选择 NAS 上的目录…", symbol: "folder.badge.plus", look: .accent,
      choose)
    super.init(frame: .zero)
    radius = 12
    if side == 1 {
      let button = ActionButton("位置", symbol: "chevron.up.chevron.down") { [weak self] in
        guard let self, let button = self.locationButton, let menu = self.locationMenu?() else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
      }
      button.imagePosition = .imageTrailing
      button.toolTip = "切换、添加或移除 NAS 存储位置"
      button.setAccessibilityLabel("切换 NAS 存储位置")
      locationButton = button
      addSubview(button)
    }
    for v in [
      titleField, statusPill, pathField, capacityBar, capacityField, countField, scroll,
      chooseButton, registerButton, dropBanner,
    ] { addSubview(v) }
    countField.alignment = .right
    capacityField.alignment = .right
    capacityField.font = .monospacedDigitSystemFont(ofSize: ShelfStyle.captionSize, weight: .regular)
    countField.font = capacityField.font
    ShelfStyle.configureScroll(scroll)
    scroll.documentView = document
    scroll.automaticallyAdjustsContentInsets = false
    emptyIcon.imageScaling = .scaleProportionallyUpOrDown
    emptyIcon.contentTintColor = .tertiaryLabelColor
    empty.alignment = .center
    for v in [emptyIcon, empty, emptyButton] { document.addSubview(v) }
    dropBanner.radius = 12
    dropBanner.isHidden = true
    dropBanner.addSubview(dropField)
    dropField.lineBreakMode = .byTruncatingMiddle
    dropField.alignment = .center
    registerForDraggedTypes([dragType])
    pathField.lineBreakMode = .byTruncatingMiddle
  }
  required init?(coder: NSCoder) { fatalError() }
  func replaceCards(_ new: [CardView], message: String, symbol: String, offerChoose: Bool) {
    cards.forEach { $0.removeFromSuperview() }
    cards = new
    cards.forEach { document.addSubview($0) }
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
    // Header line: name, status, path ...... count, capacity, buttons.
    var right = w - 8
    for button in [chooseButton, registerButton, locationButton].compactMap({ $0 }) {
      let width = button.fittingWidth
      button.frame = NSRect(x: right - width, y: 5, width: width, height: 26)
      right -= width + 6
    }
    func fit(_ field: NSTextField, limit: CGFloat) -> CGFloat {
      min(limit, ceil(field.attributedStringValue.size().width) + 8)
    }
    let capacityWidth = fit(capacityField, limit: 330)
    capacityField.frame = NSRect(x: right - 6 - capacityWidth, y: 10, width: capacityWidth, height: 16)
    capacityBar.frame = NSRect(x: capacityField.frame.minX - 8 - 110, y: 16, width: 110, height: 4)
    let countWidth = fit(countField, limit: 220)
    countField.frame = NSRect(x: capacityBar.frame.minX - 10 - countWidth, y: 10, width: countWidth, height: 16)
    let titleWidth = fit(titleField, limit: max(60, w * 0.3))
    titleField.frame = NSRect(x: 12, y: 8, width: titleWidth, height: 20)
    let pillWidth = statusPill.fittingWidth
    statusPill.frame = NSRect(x: titleField.frame.maxX + 6, y: 8, width: pillWidth, height: 20)
    let pathX = statusPill.frame.maxX + 10
    pathField.frame = NSRect(x: pathX, y: 10, width: max(0, countField.frame.minX - 10 - pathX), height: 16)
    scroll.frame = NSRect(x: 0, y: 38, width: w, height: max(60, h - 38))
    let dw = scroll.contentSize.width
    let step = ShelfStyle.moduleWidth + ShelfStyle.moduleGap
    let columns = max(1, Int((dw - 28 + ShelfStyle.moduleGap) / step))
    let rows = max(1, (cards.count + columns - 1) / columns)
    let height = max(scroll.contentSize.height, CGFloat(rows) * ShelfStyle.shelfRow)
    document.frame = NSRect(x: 0, y: 0, width: dw, height: height)
    for (i, card) in cards.enumerated() {
      card.frame = NSRect(
        x: 14 + CGFloat(i % columns) * step, y: CGFloat(i / columns) * ShelfStyle.shelfRow + 8,
        width: ShelfStyle.moduleWidth, height: ShelfStyle.moduleHeight)
    }
    // Empty shelves continue to the bottom of the visible area.
    let shelfCount = max(rows, Int((height + 18) / ShelfStyle.shelfRow))
    document.ledges = (0..<shelfCount).map {
      CGFloat($0) * ShelfStyle.shelfRow + 8 + ShelfStyle.moduleHeight
    }
    emptyIcon.frame = NSRect(x: dw / 2 - 24, y: 30, width: 48, height: 40)
    empty.frame = NSRect(x: 24, y: 78, width: dw - 48, height: 38)
    empty.preferredMaxLayoutWidth = dw - 48
    let buttonWidth = emptyButton.fittingWidth + 12
    emptyButton.frame = NSRect(x: dw / 2 - buttonWidth / 2, y: 124, width: buttonWidth, height: 30)
    let bannerWidth = min(w - 40, max(260, ceil(dropField.attributedStringValue.size().width) + 36))
    dropBanner.frame = NSRect(x: (w - bannerWidth) / 2, y: h - 50, width: bannerWidth, height: 36)
    dropField.frame = NSRect(x: 14, y: 9, width: bannerWidth - 28, height: 18)
  }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { feedback(sender) }
  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { feedback(sender) }
  func feedback(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard let token = sender.draggingPasteboard.string(forType: dragType) else {
      return rejectDropFeedback("未识别到 ModelShelf 模型包；请从另一层拖动完整模块")
    }
    let parts = token.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
    guard parts.count == 2, let sourceSide = Int(parts[0]), [0, 1].contains(sourceSide),
      !parts[1].isEmpty
    else {
      return rejectDropFeedback("模型包拖拽标识无效；请从源模型库重新拖动")
    }
    guard sourceSide != side else {
      // Dragging over its own shelf is not an error worth a red banner.
      showDropFeedback("", accepting: false)
      return []
    }
    guard let text = preview?(token, side) else {
      return rejectDropFeedback(
        rejectionReason?(token, side)
          ?? "该模型包当前不可移动；请查看源模块状态，并确认两侧模型库已连接")
    }
    showDropFeedback("松开以" + text, accepting: true)
    return .move
  }
  override func draggingExited(_ sender: NSDraggingInfo?) { showDropFeedback("", accepting: false) }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    defer { showDropFeedback("", accepting: false) }
    guard let token = sender.draggingPasteboard.string(forType: dragType),
      preview?(token, side) != nil
    else { return false }
    drop?(token, side)
    return true
  }
  private func rejectDropFeedback(_ text: String) -> NSDragOperation {
    showDropFeedback(text, accepting: false)
    return []
  }
  private func showDropFeedback(_ text: String, accepting: Bool) {
    dropAccepting = accepting
    dropField.stringValue = text
    dropBanner.toolTip = text.isEmpty ? nil : text
    dropBanner.isHidden = text.isEmpty
    dropBanner.fill = accepting ? ShelfStyle.accent : .systemRed
    needsLayout = true
    needsDisplay = true
  }
}
