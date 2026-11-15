import AppKit
import ModelShelfCore

extension NSAppearance {
  var isDark: Bool { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}
func dynamicColor(light: NSColor, dark: NSColor) -> NSColor {
  NSColor(name: nil) { $0.isDark ? dark : light }
}
enum ShelfStyle {
  static let pageInset: CGFloat = 18
  static let columnGap: CGFloat = 14
  static let headerHeight: CGFloat = 56
  static let cardHeight: CGFloat = 112
  static let cardGap: CGFloat = 10
  static let buttonHeight: CGFloat = 28
  static let titleSize: CGFloat = 15
  static let sectionSize: CGFloat = 16
  static let cardTitleSize: CGFloat = 15
  static let bodySize: CGFloat = 13
  static let captionSize: CGFloat = 11.5
  static let taskRowHeight: CGFloat = 112
  static let taskRowGap: CGFloat = 8

  /// Raised surfaces: cards and task rows.
  static let surface = dynamicColor(
    light: NSColor(white: 1, alpha: 0.96), dark: NSColor(white: 1, alpha: 0.075))
  static let surfaceHover = dynamicColor(
    light: NSColor(white: 1, alpha: 1), dark: NSColor(white: 1, alpha: 0.12))
  /// The two library columns.
  static let column = dynamicColor(
    light: NSColor(white: 0, alpha: 0.035), dark: NSColor(white: 0, alpha: 0.22))
  static let hairline = dynamicColor(
    light: NSColor(white: 0, alpha: 0.09), dark: NSColor(white: 1, alpha: 0.11))
  static let track = dynamicColor(
    light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 1, alpha: 0.12))
  static let control = dynamicColor(
    light: NSColor(white: 0, alpha: 0.06), dark: NSColor(white: 1, alpha: 0.10))
  static let controlHover = dynamicColor(
    light: NSColor(white: 0, alpha: 0.11), dark: NSColor(white: 1, alpha: 0.17))

  static func configureScroll(_ scroll: NSScrollView) {
    // Overlay scrollers never subtract width from only the longer column.
    scroll.scrollerStyle = .overlay
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
  }
  /// Colors and symbol that identify a package kind at a glance.
  static func kindLook(_ kind: String, healthy: Bool) -> (NSColor, NSColor, String) {
    if !healthy { return (.systemOrange, .systemRed, "exclamationmark.triangle.fill") }
    if kind.contains("MLX") { return (.systemPurple, .systemPink, "cpu.fill") }
    if kind.contains("分片") { return (.systemIndigo, .systemBlue, "square.stack.3d.up.fill") }
    if kind.contains("GGUF") { return (.systemBlue, .systemTeal, "cube.fill") }
    return (.systemTeal, .systemGreen, "folder.fill")
  }
}
func durationText(_ seconds: Double) -> String {
  let s = max(0, Int(seconds.rounded(.up)))
  if s < 60 { return "\(s) 秒" }
  if s < 3600 { return "\(s / 60) 分 \(String(format: "%02d", s % 60)) 秒" }
  return "\(s / 3600) 小时 \(String(format: "%02d", s % 3600 / 60)) 分"
}
let dragType = NSPasteboard.PasteboardType("local.modelshelf.package")
class FlippedView: NSView {
  override var isFlipped: Bool { true }
  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    needsLayout = true
  }
}
/// A rounded, layer-backed surface whose colors follow light and dark mode.
class SurfaceView: FlippedView {
  var fill: NSColor = .clear { didSet { invalidate() } }
  var stroke: NSColor = .clear { didSet { invalidate() } }
  var strokeWidth: CGFloat = 1 { didSet { invalidate() } }
  var radius: CGFloat = 0 { didSet { invalidate() } }
  var lifted = false { didSet { invalidate() } }
  private var styling = false
  private func invalidate() { if !styling { needsDisplay = true } }
  /// Subclasses derive fill/stroke from their state here; it runs right
  /// before the layer is updated and must not schedule another display.
  func style() {}
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
  }
  required init?(coder: NSCoder) { fatalError() }
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() {
    guard let layer else { return }
    styling = true
    style()
    styling = false
    // CGColor captures one appearance; resolve inside the view's own.
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer.backgroundColor = fill.cgColor
      layer.borderColor = stroke.cgColor
      layer.shadowColor = NSColor.black.cgColor
    }
    layer.borderWidth = strokeWidth
    layer.cornerRadius = radius
    layer.cornerCurve = .continuous
    layer.shadowOpacity = lifted ? (effectiveAppearance.isDark ? 0.35 : 0.10) : 0
    layer.shadowRadius = lifted ? 8 : 0
    layer.shadowOffset = CGSize(width: 0, height: 2)
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    needsDisplay = true
  }
}
/// Rounded gradient square with a white symbol.
final class IconTile: NSView {
  var top: NSColor = .systemBlue, bottom: NSColor = .systemTeal, symbol = "cube.fill"
  func set(_ top: NSColor, _ bottom: NSColor, _ symbol: String) {
    self.top = top
    self.bottom = bottom
    self.symbol = symbol
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    let path = NSBezierPath(
      roundedRect: bounds, xRadius: bounds.width * 0.26, yRadius: bounds.width * 0.26)
    NSGradient(starting: top, ending: bottom.blended(withFraction: 0.35, of: top) ?? bottom)?
      .draw(in: path, angle: -60)
    let config = NSImage.SymbolConfiguration(pointSize: bounds.width * 0.46, weight: .semibold)
      .applying(.init(paletteColors: [.white]))
    guard
      let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
        .withSymbolConfiguration(config)
    else { return }
    let size = image.size
    image.draw(
      in: NSRect(
        x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width,
        height: size.height))
  }
}
/// Small colored capsule: a dot and a short status text.
final class Pill: NSView {
  private(set) var text = "", color = NSColor.systemGray
  var showsDot = true
  func set(_ text: String, _ color: NSColor) {
    self.text = text
    self.color = color
    toolTip = text
    needsDisplay = true
  }
  private var attributes: [NSAttributedString.Key: Any] {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    return [
      .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: color,
      .paragraphStyle: style,
    ]
  }
  var fittingWidth: CGFloat {
    ceil((text as NSString).size(withAttributes: attributes).width) + (showsDot ? 27 : 16)
  }
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    guard !text.isEmpty else { return }
    let box = NSRect(x: 0, y: 0, width: min(bounds.width, fittingWidth), height: bounds.height)
    color.withAlphaComponent(effectiveAppearance.isDark ? 0.22 : 0.13).setFill()
    NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
    var x: CGFloat = 8
    if showsDot {
      color.setFill()
      NSBezierPath(ovalIn: NSRect(x: 8, y: box.midY - 3, width: 6, height: 6)).fill()
      x = 19
    }
    let height = (text as NSString).size(withAttributes: attributes).height
    (text as NSString).draw(
      in: NSRect(x: x, y: box.midY - height / 2 - 0.5, width: box.width - x - 8, height: height),
      withAttributes: attributes)
  }
}
/// Thin rounded progress / capacity bar.
final class BarView: NSView {
  var fraction: Double = 0 { didSet { needsDisplay = true } }
  var color: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
  override func draw(_ dirtyRect: NSRect) {
    let r = bounds.height / 2
    ShelfStyle.track.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
    let f = CGFloat(min(1, max(0, fraction)))
    guard f > 0 else { return }
    let width = max(bounds.height, bounds.width * f)
    color.setFill()
    NSBezierPath(
      roundedRect: NSRect(x: 0, y: 0, width: width, height: bounds.height), xRadius: r, yRadius: r
    ).fill()
  }
}
final class ActionButton: NSButton {
  enum Look { case soft, accent, tinted, danger, bare }
  var actionBlock: (() -> Void)?
  var look: Look { didSet { restyle() } }
  private var hovering = false, tracking: NSTrackingArea?
  private let symbolName: String?
  init(_ title: String, symbol: String? = nil, look: Look = .soft, _ block: @escaping () -> Void) {
    self.look = look
    symbolName = symbol
    super.init(frame: .zero)
    self.title = title
    isBordered = false
    wantsLayer = true
    layer?.cornerRadius = 7
    layer?.cornerCurve = .continuous
    font = .systemFont(ofSize: 12.5, weight: .medium)
    if let symbol {
      image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
        .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
      imagePosition = title.isEmpty ? .imageOnly : .imageLeading
      imageHugsTitle = true
    }
    target = self
    action = #selector(run)
    actionBlock = block
    restyle()
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc func run() { actionBlock?() }
  var fittingWidth: CGFloat { ceil(intrinsicContentSize.width) + (title.isEmpty ? 14 : 22) }
  override var title: String { didSet { restyle() } }
  override var isEnabled: Bool { didSet { alphaValue = isEnabled ? 1 : 0.4 } }
  private var foreground: NSColor {
    switch look {
    case .accent: return .white
    case .tinted: return .controlAccentColor
    case .danger: return .systemRed
    case .soft, .bare: return .labelColor
    }
  }
  private func restyle() {
    attributedTitle = NSAttributedString(
      string: title,
      attributes: [
        .foregroundColor: foreground,
        .font: font ?? NSFont.systemFont(ofSize: 12.5, weight: .medium),
      ])
    contentTintColor = foreground
    needsDisplay = true
  }
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      let color: NSColor
      switch look {
      case .accent:
        color = hovering
          ? (NSColor.controlAccentColor.blended(withFraction: 0.12, of: .black) ?? .controlAccentColor)
          : .controlAccentColor
      case .tinted: color = NSColor.controlAccentColor.withAlphaComponent(hovering ? 0.24 : 0.14)
      case .danger: color = NSColor.systemRed.withAlphaComponent(hovering ? 0.22 : 0.12)
      case .soft: color = hovering ? ShelfStyle.controlHover : ShelfStyle.control
      case .bare: color = hovering ? ShelfStyle.control : .clear
      }
      layer?.backgroundColor = color.cgColor
    }
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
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
    hovering = isEnabled
    needsDisplay = true
  }
  override func mouseExited(with event: NSEvent) {
    hovering = false
    needsDisplay = true
  }
}
final class ActionItem: NSMenuItem {
  var block: () -> Void
  init(_ title: String, symbol: String? = nil, _ block: @escaping () -> Void) {
    self.block = block
    super.init(title: title, action: #selector(run), keyEquivalent: "")
    target = self
    if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
  }
  required init(coder: NSCoder) { fatalError() }
  @objc func run() { block() }
}
func label(
  _ text: String, size: CGFloat = ShelfStyle.bodySize, bold: Bool = false,
  color: NSColor = .labelColor
)
  -> NSTextField
{
  let v = NSTextField(labelWithString: text)
  v.font = bold ? .systemFont(ofSize: size, weight: .semibold) : .systemFont(ofSize: size)
  v.textColor = color
  v.lineBreakMode = .byTruncatingTail
  return v
}
func multilineLabel(
  _ text: String, size: CGFloat, lines: Int, bold: Bool = false,
  color: NSColor = .labelColor
) -> NSTextField {
  let field = NSTextField(wrappingLabelWithString: text)
  field.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
  field.textColor = color
  field.maximumNumberOfLines = lines
  field.cell?.usesSingleLineMode = false
  field.cell?.wraps = true
  field.lineBreakMode = .byWordWrapping
  field.cell?.truncatesLastVisibleLine = true
  return field
}
enum CardTone {
  case ready, busy, attention, error, offline
  var color: NSColor {
    switch self {
    case .ready: return .systemGreen
    case .busy: return .controlAccentColor
    case .attention: return .systemOrange
    case .error: return .systemRed
    case .offline: return .systemGray
    }
  }
}
final class CardView: SurfaceView, NSDraggingSource {
  let package: ModelPackage, side: Int
  let titleField: NSTextField, metadata: NSTextField, statePill = Pill(), icon = IconTile()
  let detailsButton: ActionButton, menuButton: ActionButton, moveButton: ActionButton
  let progressBar = BarView()
  var dragEnabled = true, showDetails: () -> Void, delete: () -> Void, move: () -> Void
  var reveal: (() -> Void)?
  var stateText: String
  private var pressed = false, hovering = false, tracking: NSTrackingArea?
  init(
    package: ModelPackage, side: Int, state: String, tone: CardTone, enabled: Bool,
    details: @escaping () -> Void, delete: @escaping () -> Void, move: @escaping () -> Void
  ) {
    self.package = package
    self.side = side
    showDetails = details
    self.delete = delete
    self.move = move
    stateText = state
    dragEnabled = enabled
    titleField = multilineLabel(package.name, size: ShelfStyle.cardTitleSize, lines: 2, bold: true)
    titleField.toolTip = package.name
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    metadata = label(
      "\(package.kind)  ·  \(bytesText(Int64(package.size)))  ·  \(package.members.count) 个文件  ·  \(formatter.string(from: package.modified))",
      size: ShelfStyle.captionSize, color: .secondaryLabelColor)
    metadata.font = .monospacedDigitSystemFont(ofSize: ShelfStyle.captionSize, weight: .regular)
    statePill.set(state, tone.color)
    let look = ShelfStyle.kindLook(package.kind, healthy: package.issues.isEmpty)
    icon.set(look.0, look.1, look.2)
    icon.setAccessibilityLabel("完整模型包")
    detailsButton = ActionButton("", symbol: "list.bullet", look: .bare, details)
    detailsButton.toolTip = "成员详情"
    detailsButton.setAccessibilityLabel("成员详情")
    menuButton = ActionButton("", symbol: "ellipsis", look: .bare, {})
    menuButton.toolTip = "模型包操作"
    menuButton.setAccessibilityLabel("模型包操作")
    moveButton = ActionButton(
      side == 0 ? "移到 NAS" : "移到 Mac", symbol: side == 0 ? "arrow.right" : "arrow.left",
      look: .tinted, move)
    if side == 0 { moveButton.imagePosition = .imageTrailing }
    moveButton.toolTip = side == 0 ? "把整个模型包移到 NAS 当前位置" : "把整个模型包移到 Mac"
    super.init(frame: NSRect(x: 0, y: 0, width: 580, height: ShelfStyle.cardHeight))
    radius = 14
    fill = ShelfStyle.surface
    stroke = ShelfStyle.hairline
    for field in [titleField, metadata] {
      field.isSelectable = false
      field.isEditable = false
    }
    progressBar.isHidden = true
    moveButton.isHidden = !enabled
    for v in [titleField, metadata, statePill, icon, detailsButton, menuButton, moveButton, progressBar]
    { addSubview(v) }
    menuButton.actionBlock = { [weak self] in self?.showMenu() }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(
      "\(side==0 ? "Mac":"NAS") 模型包 \(package.name)，\(package.members.count) 个文件，\(state)")
  }
  required init?(coder: NSCoder) { fatalError() }
  /// Copy progress of the task that currently moves this package, or nil.
  func setProgress(_ fraction: Double?, color: NSColor = .controlAccentColor) {
    progressBar.isHidden = fraction == nil
    progressBar.fraction = fraction ?? 0
    progressBar.color = color
  }
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let hit = super.hitTest(point) else { return nil }
    // The package is the drag target, including its labels and icon. Preserve
    // the explicit actions so a click on a button never starts a card drag.
    for button in [detailsButton, menuButton, moveButton]
    where !button.isHidden && (hit === button || hit.isDescendant(of: button)) { return hit }
    return self
  }
  override func style() {
    fill = hovering || pressed ? ShelfStyle.surfaceHover : ShelfStyle.surface
    stroke =
      pressed
      ? .controlAccentColor
      : (hovering ? NSColor.controlAccentColor.withAlphaComponent(0.45) : ShelfStyle.hairline)
    strokeWidth = pressed ? 1.5 : 1
    lifted = hovering || pressed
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
    needsDisplay = true
  }
  override func mouseExited(with event: NSEvent) {
    hovering = false
    pressed = false
    needsDisplay = true
  }
  override func layout() {
    super.layout()
    let w = bounds.width
    let textX: CGFloat = 72
    icon.frame = NSRect(x: 16, y: 16, width: 44, height: 44)
    menuButton.frame = NSRect(x: w - 40, y: 10, width: 28, height: 26)
    detailsButton.frame = NSRect(x: w - 72, y: 10, width: 28, height: 26)
    titleField.frame = NSRect(x: textX, y: 12, width: w - textX - 84, height: 38)
    titleField.preferredMaxLayoutWidth = titleField.frame.width
    metadata.frame = NSRect(x: textX, y: 56, width: w - textX - 16, height: 16)
    metadata.toolTip = metadata.stringValue
    let moveWidth = moveButton.fittingWidth
    moveButton.frame = NSRect(x: w - 14 - moveWidth, y: 78, width: moveWidth, height: 24)
    let pillLimit = (moveButton.isHidden ? w - 16 : moveButton.frame.minX - 10) - textX
    statePill.frame = NSRect(
      x: textX, y: 80, width: max(40, min(statePill.fittingWidth, pillLimit)), height: 20)
    progressBar.frame = NSRect(x: 16, y: bounds.height - 6, width: w - 32, height: 3)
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
    menu.popUp(positioning: nil, at: NSPoint(x: bounds.width - 180, y: 40), in: self)
  }
  override func mouseDown(with event: NSEvent) {
    pressed = true
    needsDisplay = true
    if event.clickCount == 2 { showDetails() }
  }
  override func mouseUp(with event: NSEvent) {
    pressed = false
    needsDisplay = true
  }
  override func mouseDragged(with event: NSEvent) {
    guard dragEnabled else { return }
    let item = NSPasteboardItem()
    item.setString("\(side)|\(package.id)", forType: dragType)
    let dragging = NSDraggingItem(pasteboardWriter: item)
    guard let representation = bitmapImageRepForCachingDisplay(in: bounds) else { return }
    cacheDisplay(in: bounds, to: representation)
    let image = NSImage(size: bounds.size)
    image.addRepresentation(representation)
    // The drag preview is the same card, including its typography and spacing.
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
    needsDisplay = true
  }
  func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
}
final class LibraryPanel: SurfaceView {
  let side: Int, titleField: NSTextField, icon = IconTile(), statusPill = Pill(),
    statusField = label("未配置", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    pathField = label("选择一个模型库", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    capacityField = label("容量：未读取", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    countField = label("", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    capacityBar = BarView()
  let dropBanner = SurfaceView(), dropField = label("", size: 12.5, bold: true, color: .white)
  let scroll = NSScrollView(), document = FlippedView(), chooseButton: ActionButton,
    registerButton: ActionButton
  /// NAS side only: switch between saved storage locations (e.g. SSD / HDD).
  var locationButton: ActionButton?
  var locationMenu: (() -> NSMenu)?
  var drop: ((String, Int) -> Void)?, preview: ((String, Int) -> String?)?, cards = [CardView]()
  let emptyIcon = NSImageView(), emptyButton: ActionButton,
    empty = multilineLabel("", size: ShelfStyle.bodySize, lines: 4, color: .secondaryLabelColor)
  var rejectionReason: ((String, Int) -> String?)?
  private var dropAccepting = false
  init(side: Int, choose: @escaping () -> Void, register: @escaping () -> Void) {
    self.side = side
    titleField = label(side == 0 ? "Mac 模型库" : "NAS 模型库", size: ShelfStyle.sectionSize, bold: true)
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
    radius = 18
    fill = ShelfStyle.column
    stroke = ShelfStyle.hairline
    if side == 0 {
      icon.set(.systemBlue, .systemIndigo, "laptopcomputer")
    } else {
      icon.set(.systemTeal, .systemBlue, "externaldrive.connected.to.line.below.fill")
    }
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
      icon, titleField, statusPill, pathField, capacityBar, capacityField, countField, scroll,
      chooseButton, registerButton, dropBanner,
    ] { addSubview(v) }
    countField.alignment = .right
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
      .withSymbolConfiguration(.init(pointSize: 40, weight: .light))
    for v in [empty, emptyIcon] { v.isHidden = !new.isEmpty }
    emptyButton.isHidden = !new.isEmpty || !offerChoose
    needsLayout = true
  }
  override func style() {
    stroke = dropAccepting ? .controlAccentColor : ShelfStyle.hairline
    strokeWidth = dropAccepting ? 2 : 1
    fill = dropAccepting ? NSColor.controlAccentColor.withAlphaComponent(0.10) : ShelfStyle.column
  }
  override func layout() {
    super.layout()
    let w = bounds.width
    let h = bounds.height
    icon.frame = NSRect(x: 16, y: 16, width: 38, height: 38)
    var right = w - 14
    for button in [chooseButton, registerButton, locationButton].compactMap({ $0 }) {
      let width = button.fittingWidth
      button.frame = NSRect(x: right - width, y: 21, width: width, height: ShelfStyle.buttonHeight)
      right -= width + 6
    }
    let textX: CGFloat = 66
    let pillWidth = statusPill.fittingWidth
    let titleRoom = right - 8 - textX - pillWidth - 8
    let titleWidth = min(
      max(60, titleRoom),
      ceil(titleField.attributedStringValue.size().width) + 6)
    titleField.frame = NSRect(x: textX, y: 14, width: titleWidth, height: 22)
    statusPill.frame = NSRect(x: titleField.frame.maxX + 8, y: 16, width: pillWidth, height: 20)
    pathField.frame = NSRect(x: textX, y: 39, width: right - 8 - textX, height: 16)
    capacityBar.frame = NSRect(x: 16, y: 68, width: w - 32, height: 5)
    capacityField.frame = NSRect(x: 16, y: 79, width: (w - 32) * 0.6, height: 16)
    countField.frame = NSRect(x: 16 + (w - 32) * 0.6, y: 79, width: (w - 32) * 0.4, height: 16)
    scroll.frame = NSRect(x: 8, y: 104, width: w - 16, height: max(80, h - 112))
    let dw = scroll.contentSize.width
    document.frame = NSRect(
      x: 0, y: 0, width: dw,
      height: max(
        scroll.contentSize.height,
        CGFloat(cards.count) * (ShelfStyle.cardHeight + ShelfStyle.cardGap) - ShelfStyle.cardGap + 8))
    for (i, c) in cards.enumerated() {
      c.frame = NSRect(
        x: 6, y: 2 + CGFloat(i) * (ShelfStyle.cardHeight + ShelfStyle.cardGap), width: dw - 12,
        height: ShelfStyle.cardHeight)
    }
    let mid = max(60, scroll.contentSize.height / 2 - 70)
    emptyIcon.frame = NSRect(x: dw / 2 - 28, y: mid, width: 56, height: 48)
    empty.frame = NSRect(x: 24, y: mid + 58, width: dw - 48, height: 54)
    empty.preferredMaxLayoutWidth = dw - 48
    let buttonWidth = emptyButton.fittingWidth + 12
    emptyButton.frame = NSRect(x: dw / 2 - buttonWidth / 2, y: mid + 120, width: buttonWidth, height: 32)
    let bannerWidth = min(w - 40, max(260, ceil(dropField.attributedStringValue.size().width) + 36))
    dropBanner.frame = NSRect(x: (w - bannerWidth) / 2, y: h - 56, width: bannerWidth, height: 36)
    dropField.frame = NSRect(x: 14, y: 9, width: bannerWidth - 28, height: 18)
  }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { feedback(sender) }
  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { feedback(sender) }
  func feedback(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard let token = sender.draggingPasteboard.string(forType: dragType) else {
      return rejectDropFeedback("未识别到 ModelShelf 模型包；请从另一侧拖动完整模型卡片")
    }
    let parts = token.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
    guard parts.count == 2, let sourceSide = Int(parts[0]), [0, 1].contains(sourceSide),
      !parts[1].isEmpty
    else {
      return rejectDropFeedback("模型包拖拽标识无效；请从源模型库重新拖动卡片")
    }
    guard sourceSide != side else {
      // Dragging over its own column is not an error worth a red banner.
      showDropFeedback("", accepting: false)
      return []
    }
    guard let text = preview?(token, side) else {
      return rejectDropFeedback(
        rejectionReason?(token, side)
          ?? "该模型包当前不可移动；请查看源卡片状态，并确认两侧模型库已连接")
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
    dropBanner.fill = accepting ? .controlAccentColor : .systemRed
    needsLayout = true
    needsDisplay = true
  }
}
