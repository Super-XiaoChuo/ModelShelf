import AppKit
import ModelShelfCore

enum ShelfStyle {
  static let pageInset: CGFloat = 28
  static let columnGap: CGFloat = 24
  static let cardHeight: CGFloat = 160
  static let cardGap: CGFloat = 12
  static let buttonHeight: CGFloat = 32
  static let titleSize: CGFloat = 22
  static let sectionSize: CGFloat = 20
  static let cardTitleSize: CGFloat = 18
  static let bodySize: CGFloat = 13
  static let captionSize: CGFloat = 12
  static let taskRowHeight: CGFloat = 124
  static let taskRowGap: CGFloat = 8

  static func configureScroll(_ scroll: NSScrollView) {
    // Overlay scrollers never subtract width from only the longer column.
    scroll.scrollerStyle = .overlay
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
  }
}
let dragType = NSPasteboard.PasteboardType("local.modelshelf.package")
class FlippedView: NSView {
  override var isFlipped: Bool { true }
  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    needsLayout = true
  }
}
final class ActionButton: NSButton {
  var actionBlock: (() -> Void)?
  init(_ title: String, _ block: @escaping () -> Void) {
    super.init(frame: .zero)
    self.title = title
    self.bezelStyle = .rounded
    self.controlSize = .regular
    self.font = .systemFont(ofSize: ShelfStyle.bodySize)
    self.target = self
    self.action = #selector(run)
    self.actionBlock = block
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc func run() { actionBlock?() }
}
final class ActionItem: NSMenuItem {
  var block: () -> Void
  init(_ title: String, _ block: @escaping () -> Void) {
    self.block = block
    super.init(title: title, action: #selector(run), keyEquivalent: "")
    target = self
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
final class CardView: FlippedView, NSDraggingSource {
  let package: ModelPackage, side: Int
  let titleField: NSTextField, metadata: NSTextField, dateField: NSTextField,
    stateField: NSTextField, icon: NSImageView
  let detailsButton: ActionButton, menuButton: ActionButton
  var dragEnabled = true, showDetails: () -> Void, delete: () -> Void, move: () -> Void
  var stateText: String
  private var highlighted = false
  init(
    package: ModelPackage, side: Int, state: String, enabled: Bool, details: @escaping () -> Void,
    delete: @escaping () -> Void, move: @escaping () -> Void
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
    metadata = label(
      "\(package.kind)  ·  \(bytesText(Int64(package.size)))  ·  \(package.members.count) 个文件",
      color: .secondaryLabelColor)
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    dateField = label(
      "成员最近修改  " + formatter.string(from: package.modified), size: ShelfStyle.captionSize,
      color: .secondaryLabelColor)
    stateField = label(
      state, size: ShelfStyle.captionSize,
      color: package.issues.isEmpty ? .systemBlue : .systemRed)
    stateField.lineBreakMode = .byTruncatingTail
    stateField.toolTip = state
    icon = NSImageView(
      image: NSImage(
        systemSymbolName: "square.stack.3d.up.fill", accessibilityDescription: "完整模型包")!)
    icon.contentTintColor =
      package.kind.contains("MLX")
      ? .systemPurple : package.kind.contains("GGUF") ? .systemBlue : .systemTeal
    icon.imageScaling = .scaleProportionallyUpOrDown
    detailsButton = ActionButton("成员详情", details)
    menuButton = ActionButton("", {})
    menuButton.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "模型包操作")
    menuButton.imagePosition = .imageOnly
    menuButton.toolTip = "模型包操作"
    menuButton.setAccessibilityLabel("模型包操作")
    super.init(frame: NSRect(x: 0, y: 0, width: 580, height: ShelfStyle.cardHeight))
    wantsLayer = true
    layer?.cornerRadius = 12
    layer?.borderWidth = 1
    for field in [titleField, metadata, dateField, stateField] {
      field.isSelectable = false
      field.isEditable = false
    }
    for v in [titleField, metadata, dateField, stateField, icon, detailsButton, menuButton] {
      addSubview(v)
    }
    menuButton.actionBlock = { [weak self] in self?.showMenu() }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(
      "\(side==0 ? "Mac":"NAS") 模型包 \(package.name)，\(package.members.count) 个文件，\(state)")
  }
  required init?(coder: NSCoder) { fatalError() }
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let hit = super.hitTest(point) else { return nil }
    // The package is the drag target, including its labels and icon. Preserve
    // the two explicit actions so a click on a button never starts a card drag.
    if hit === detailsButton || hit.isDescendant(of: detailsButton)
      || hit === menuButton || hit.isDescendant(of: menuButton) {
      return hit
    }
    return self
  }
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() {
    // CGColor captures one appearance; resolve after joining the window so the
    // card surface follows the same appearance as its dynamic text colors.
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
      layer?.borderColor = (highlighted ? NSColor.systemBlue : NSColor.separatorColor).cgColor
    }
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    needsDisplay = true
  }
  override func layout() {
    super.layout()
    let w = bounds.width
    let textX: CGFloat = 88
    icon.frame = NSRect(x: 20, y: 42, width: 48, height: 52)
    titleField.frame = NSRect(x: textX, y: 16, width: w - textX - 64, height: 44)
    titleField.preferredMaxLayoutWidth = titleField.frame.width
    metadata.frame = NSRect(x: textX, y: 70, width: w - textX - 20, height: 20)
    metadata.toolTip = metadata.stringValue
    dateField.frame = NSRect(x: textX, y: 96, width: w - textX - 20, height: 18)
    stateField.frame = NSRect(x: textX, y: 128, width: w - textX - 128, height: 18)
    detailsButton.frame = NSRect(x: w - 116, y: 116, width: 100, height: ShelfStyle.buttonHeight)
    menuButton.frame = NSRect(x: w - 48, y: 16, width: 32, height: ShelfStyle.buttonHeight)
  }
  func showMenu() {
    let menu = NSMenu()
    menu.addItem(ActionItem("查看完整成员", showDetails))
    let moving = ActionItem(side == 0 ? "移到 NAS" : "移到 Mac", move)
    moving.isEnabled = dragEnabled
    menu.addItem(moving)
    let deleting = ActionItem("删除当前侧模型包…", delete)
    deleting.isEnabled = dragEnabled
    menu.addItem(deleting)
    menu.popUp(positioning: nil, at: NSPoint(x: bounds.width - 80, y: 50), in: self)
  }
  override func mouseDown(with event: NSEvent) {
    UIInputEvidence.active?.write("card_mouse_down", ["side": side, "package": package.name])
    highlighted = true
    needsDisplay = true
    if event.clickCount == 2 { showDetails() }
  }
  override func mouseDragged(with event: NSEvent) {
    UIInputEvidence.active?.write("card_mouse_dragged", ["side": side, "package": package.name, "enabled": dragEnabled, "point": [event.locationInWindow.x, event.locationInWindow.y]])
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
  func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
    UIInputEvidence.active?.write("drag_session_end", ["side": side, "package": package.name,
      "operation": operation.rawValue, "screen_point": [screenPoint.x, screenPoint.y]])
  }
  func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
}
final class LibraryPanel: FlippedView {
  let side: Int, titleField: NSTextField,
    statusField = label("未配置", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    pathField = label("选择一个模型库", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    capacityField = label("容量：未读取", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    dropField = label("", size: ShelfStyle.captionSize, color: .systemBlue)
  let scroll = NSScrollView(), document = FlippedView(), chooseButton: ActionButton,
    registerButton: ActionButton
  /// NAS side only: switch between saved storage locations (e.g. SSD / HDD).
  var locationButton: ActionButton?
  var locationMenu: (() -> NSMenu)?
  var drop: ((String, Int) -> Void)?, preview: ((String, Int) -> String?)?, cards = [CardView](),
    empty = multilineLabel("", size: ShelfStyle.bodySize, lines: 4, color: .secondaryLabelColor)
  var rejectionReason: ((String, Int) -> String?)?
  init(side: Int, choose: @escaping () -> Void, register: @escaping () -> Void) {
    self.side = side
    titleField = label(side == 0 ? "Mac 模型库" : "NAS 模型库", size: ShelfStyle.sectionSize, bold: true)
    chooseButton = ActionButton("选择目录", choose)
    registerButton = ActionButton("登记模型包…", register)
    super.init(frame: .zero)
    wantsLayer = true
    if side == 1 {
      let button = ActionButton("切换位置 ▾") { [weak self] in
        guard let self, let button = self.locationButton, let menu = self.locationMenu?() else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
      }
      button.setAccessibilityLabel("切换 NAS 存储位置")
      locationButton = button
      addSubview(button)
    }
    for v in [
      titleField, statusField, pathField, capacityField, dropField, scroll, chooseButton,
      registerButton,
    ] { addSubview(v) }
    ShelfStyle.configureScroll(scroll)
    scroll.documentView = document
    document.addSubview(empty)
    registerForDraggedTypes([dragType])
    statusField.lineBreakMode = .byTruncatingTail
    pathField.lineBreakMode = .byTruncatingMiddle
    dropField.lineBreakMode = .byTruncatingMiddle
  }
  required init?(coder: NSCoder) { fatalError() }
  func replaceCards(_ new: [CardView], message: String) {
    cards.forEach { $0.removeFromSuperview() }
    cards = new
    cards.forEach { document.addSubview($0) }
    empty.stringValue = message
    empty.isHidden = !new.isEmpty
    needsLayout = true
  }
  override func layout() {
    super.layout()
    let w = bounds.width
    let h = bounds.height
    titleField.frame = NSRect(x: 4, y: 0, width: w - 8, height: 28)
    statusField.frame = NSRect(x: 4, y: 32, width: w - 8, height: 18)
    pathField.frame = NSRect(x: 4, y: 54, width: w - 8, height: 18)
    capacityField.frame = NSRect(x: 4, y: 76, width: w - 8, height: 18)
    // Feedback temporarily uses the capacity line without shifting either list.
    dropField.frame = capacityField.frame
    dropField.isHidden = dropField.stringValue.isEmpty
    capacityField.isHidden = !dropField.isHidden
    scroll.frame = NSRect(x: 0, y: 108, width: w, height: max(80, h - 156))
    let dw = scroll.contentSize.width
    document.frame = NSRect(
      x: 0, y: 0, width: dw,
      height: max(
        scroll.contentSize.height,
        CGFloat(cards.count) * (ShelfStyle.cardHeight + ShelfStyle.cardGap) - ShelfStyle.cardGap))
    for (i, c) in cards.enumerated() {
      c.frame = NSRect(
        x: 4, y: CGFloat(i) * (ShelfStyle.cardHeight + ShelfStyle.cardGap), width: dw - 8,
        height: ShelfStyle.cardHeight)
    }
    empty.frame = NSRect(x: 16, y: 24, width: dw - 32, height: 90)
    empty.maximumNumberOfLines = 4
    chooseButton.frame = NSRect(x: 4, y: h - 32, width: 100, height: ShelfStyle.buttonHeight)
    registerButton.frame = NSRect(x: 116, y: h - 32, width: 126, height: ShelfStyle.buttonHeight)
    locationButton?.frame = NSRect(x: 254, y: h - 32, width: 126, height: ShelfStyle.buttonHeight)
  }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { feedback(sender) }
  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { feedback(sender) }
  func feedback(_ sender: NSDraggingInfo) -> NSDragOperation {
    UIInputEvidence.active?.write("drop_feedback", ["destination": side, "point": [sender.draggingLocation.x, sender.draggingLocation.y]])
    guard let token = sender.draggingPasteboard.string(forType: dragType) else {
      return rejectDropFeedback("未识别到 ModelShelf 模型包；请从另一侧拖动完整模型卡片")
    }
    let parts = token.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
    guard parts.count == 2, let sourceSide = Int(parts[0]), [0, 1].contains(sourceSide),
      !parts[1].isEmpty else {
      return rejectDropFeedback("模型包拖拽标识无效；请从源模型库重新拖动卡片")
    }
    guard sourceSide != side else {
      return rejectDropFeedback("同侧拖拽不搬运；仅接收另一侧的完整模型包")
    }
    guard let text = preview?(token, side) else {
      return rejectDropFeedback(rejectionReason?(token, side)
        ?? "该模型包当前不可移动；请查看源卡片状态，并确认两侧模型库已连接")
    }
    showDropFeedback(text)
    layer?.borderWidth = 2
    layer?.borderColor = NSColor.systemBlue.cgColor
    return .move
  }
  override func draggingExited(_ sender: NSDraggingInfo?) {
    showDropFeedback("")
    layer?.borderWidth = 0
  }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    defer {
      showDropFeedback("")
      layer?.borderWidth = 0
    }
    guard let token = sender.draggingPasteboard.string(forType: dragType),
      preview?(token, side) != nil
    else { return false }
    UIInputEvidence.active?.write("drop_accepted", ["destination": side])
    drop?(token, side)
    return true
  }
  private func rejectDropFeedback(_ text: String) -> NSDragOperation {
    UIInputEvidence.active?.write("drop_rejected", ["destination": side, "reason": text])
    showDropFeedback(text)
    layer?.borderWidth = 0
    return []
  }
  private func showDropFeedback(_ text: String) {
    dropField.stringValue = text
    dropField.toolTip = text.isEmpty ? nil : text
    dropField.isHidden = text.isEmpty
    capacityField.isHidden = !text.isEmpty
  }
}
