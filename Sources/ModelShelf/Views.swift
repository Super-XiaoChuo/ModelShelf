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
  if s < 60 { return L("\(s) 秒", "\(s)s") }
  if s < 3600 { return L("\(s / 60) 分 \(String(format: "%02d", s % 60)) 秒", "\(s / 60)m \(String(format: "%02d", s % 60))s") }
  return L("\(s / 3600) 小时 \(String(format: "%02d", s % 3600 / 60)) 分", "\(s / 3600)h \(String(format: "%02d", s % 3600 / 60))m")
}
/// A rough length of time for an estimate: "约 20 分钟".
func roughDuration(_ seconds: Double) -> String {
  let minutes = Int((max(0, seconds) / 60).rounded(.up))
  if minutes <= 1 { return L("约 1 分钟", "about a minute") }
  if minutes < 60 { return L("约 \(minutes) 分钟", "about \(minutes) minutes") }
  return L("约 \(minutes / 60) 小时 \(minutes % 60) 分", "about \(minutes / 60)h \(minutes % 60)m")
}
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
  var color: NSColor = ShelfStyle.accent { didSet { needsDisplay = true } }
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
  enum Look { case soft, accent, tinted, danger, bare, overlay }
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
    case .accent, .overlay: return .white
    case .tinted: return ShelfStyle.accent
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
          ? (ShelfStyle.accent.blended(withFraction: 0.12, of: .black) ?? ShelfStyle.accent)
          : ShelfStyle.accent
      case .tinted: color = ShelfStyle.accent.withAlphaComponent(hovering ? 0.24 : 0.14)
      case .danger: color = NSColor.systemRed.withAlphaComponent(hovering ? 0.22 : 0.12)
      case .soft: color = hovering ? ShelfStyle.controlHover : ShelfStyle.control
      case .bare: color = hovering ? ShelfStyle.control : .clear
      case .overlay: color = NSColor(white: 0.08, alpha: hovering ? 0.95 : 0.78)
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
/// The short format label on a card.
func kindTag(_ kind: String) -> String {
  kind.contains("MLX")
    ? "MLX"
    : kind.contains("分片")
      ? L("GGUF 分片", "GGUF split")
      : kind.contains("GGUF") ? "GGUF" : kind == "safetensors" ? "safetensors" : L("文件", "Files")
}
/// What a model is grouped under: the folder the library sorts it into
/// (image, video, speech…), or its format when it sits at the top.
func category(_ package: ModelPackage) -> String {
  package.folder.split(separator: "/").first.map(String.init) ?? kindTag(package.kind)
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
    case .busy: return ShelfStyle.accent
    case .attention: return .systemOrange
    case .error: return .systemRed
    case .offline: return .systemGray
    }
  }
}

/// Package kinds and scanner findings are produced in Chinese; in English
/// they are translated here, piece by piece, for display only.
func coreText(_ text: String) -> String {
  guard Lang.english else { return text }
  var out = text
  for (zh, en) in coreGlossary { out = out.replacingOccurrences(of: zh, with: en) }
  return out
}
private let coreGlossary: [(String, String)] = [
  ("MLX / safetensors 目录", "MLX / safetensors folder"), ("GGUF 分片包", "GGUF split"),
  ("普通文件包", "Files"),
  ("同目录存在 projector/mmproj 附件，归属不明确；请人工确认成员或整理成独立目录", "A projector/mmproj file sits in the same folder; add the files by hand or give the model its own folder"),
  ("非标准 GGUF 分片头显示缺片或编号不一致；不能通过人工确认忽略", "GGUF split headers show missing or inconsistent parts"),
  ("非标准分片/附件需人工确认全部成员：", "Non-standard parts; add all files by hand: "),
  ("受管理的 HF/Ollama 共享缓存：请先导出独立模型包", "Managed HF/Ollama cache: export the model first"),
  ("不支持符号链接：", "Symbolic links are not supported: "), ("；请导出/物化独立包", "; export a standalone copy"),
  ("不支持特殊文件：", "Special files are not supported: "),
  ("GGUF 分片头总数不一致：", "GGUF split total mismatch: "), ("GGUF 分片头编号不一致：", "GGUF split number mismatch: "),
  ("GGUF 分片 split.tensors.count 不一致", "GGUF split.tensors.count mismatch"),
  ("分片总数不一致：", "Split totals differ: "), ("分片总数异常", "Invalid split total"),
  ("分片编号重复或越界", "Split numbers repeat or are out of range"), ("缺少分片 ", "Missing part "),
  ("索引越界引用：", "Index points outside the model: "), ("索引缺少成员：", "File named in index is missing: "),
  ("权重索引缺少有效 weight_map", "Weight index has no valid weight_map"), ("索引无效 ", "Invalid index "),
  ("GGUF 头无效 ", "Invalid GGUF header "), ("GGUF 元数据超出安全解析上限", "GGUF metadata too large"),
  ("GGUF 头截断", "GGUF header truncated"), ("GGUF 字符串过长", "GGUF string too long"),
  ("GGUF 数组过深", "GGUF array too deep"), ("GGUF 数组过长", "GGUF array too long"),
  ("GGUF 未知元数据类型", "Unknown GGUF metadata type"), ("缺少 GGUF magic", "Not a GGUF file"),
  ("仅支持 GGUF v2/v3", "Only GGUF v2/v3 is supported"), ("GGUF 元数据数量异常", "Invalid GGUF metadata count"),
  ("模型包路径无效", "Invalid model path"), ("：", ": "), ("；", "; "),
]

/// Text as shown on screen, with the home folder written as "~", so that a
/// screenshot or a shared recording does not give away the account name.
func tilde(_ text: String) -> String {
  let home = NSHomeDirectory()
  guard home.count > 1 else { return text }
  return text == home ? "~" : text.replacingOccurrences(of: home + "/", with: "~/")
}
