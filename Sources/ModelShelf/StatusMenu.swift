import AppKit

/// The menu bar item's menu, drawn in a panel. On macOS 27 the system menu of
/// an app with a Dock icon does not appear over another app's full-screen
/// window: the click starts the menu but nothing is shown. Measured with test
/// apps: the same menu from an app without a Dock icon appears, and so does a
/// panel that can join every space, which is what this is. The items are the
/// same `NSMenuItem`s the menu was made of.
final class StatusMenuPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  private var rows = [StatusMenuRow]()
  private var monitors = [Any]()
  private var observers = [NSObjectProtocol]()
  private weak var button: NSStatusBarButton?
  /// Called once, when the panel goes away.
  var onClose: (() -> Void)?
  private var closed = false

  init(items: [NSMenuItem], below button: NSStatusBarButton) {
    self.button = button
    super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    level = .popUpMenu
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    hidesOnDeactivate = false
    isReleasedWhenClosed = false

    let effect = NSVisualEffectView()
    effect.material = .menu
    effect.blendingMode = .behindWindow
    effect.state = .active
    effect.wantsLayer = true
    effect.layer?.cornerRadius = 10
    effect.layer?.masksToBounds = true
    effect.setAccessibilityRole(.menu)
    contentView = effect

    rows = items.map { StatusMenuRow(item: $0) { [weak self] in self?.dismiss() } }
    let width = min(520, max(220, rows.map(\.fittingWidth).max() ?? 220))
    var y: CGFloat = 5
    let height = rows.reduce(CGFloat(10)) { $0 + $1.height }
    for row in rows.reversed() {
      row.frame = NSRect(x: 0, y: y, width: width, height: row.height)
      effect.addSubview(row)
      y += row.height
    }
    setContentSize(NSSize(width: width, height: height))
    place(below: button)
  }

  /// Just under the item, on the screen that was clicked.
  private func place(below button: NSStatusBarButton) {
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    var origin = NSPoint(x: mouse.x - 14, y: (screen?.visibleFrame.maxY ?? mouse.y) - 3)
    if let item = button.window, let screen, NSMouseInRect(item.frame.origin, screen.frame, false) {
      let rect = item.convertToScreen(button.convert(button.bounds, to: nil))
      origin = NSPoint(x: rect.minX, y: rect.minY - 3)
    }
    if let screen { origin.x = min(origin.x, screen.visibleFrame.maxX - frame.width - 4) }
    setFrameTopLeftPoint(origin)
  }

  func open() {
    makeKeyAndOrderFront(nil)
    button?.highlight(true)
    // A click anywhere else closes it, as a menu does; a click on the item
    // itself is left to the item, which closes it.
    monitors.append(
      NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
        self?.dismiss()
      } as Any)
    monitors.append(
      NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
        guard let self else { return event }
        if event.window !== self && event.window !== self.button?.window { self.dismiss() }
        return event
      } as Any)
    observers.append(
      NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.dismiss() })
  }

  func dismiss() {
    guard !closed else { return }
    closed = true
    monitors.forEach(NSEvent.removeMonitor)
    monitors = []
    observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    observers = []
    button?.highlight(false)
    orderOut(nil)
    onClose?()
  }

  // MARK: keyboard, as in a menu

  private var chosen: Int? { rows.firstIndex(where: \.highlighted) }
  private func choose(_ index: Int?) {
    for (i, row) in rows.enumerated() { row.highlighted = i == index }
  }
  override func keyDown(with event: NSEvent) {
    let usable = rows.indices.filter { rows[$0].enabled }
    switch event.keyCode {
    case 53: dismiss()  // Esc
    case 125:  // down
      choose(usable.first { $0 > (chosen ?? -1) } ?? usable.first)
    case 126:  // up
      choose(usable.last { $0 < (chosen ?? rows.count) } ?? usable.last)
    case 36, 76, 49:  // Return, Enter, Space
      if let chosen { rows[chosen].perform() }
    default:
      if event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers,
        let row = rows.first(where: { $0.enabled && $0.item.keyEquivalent == key })
      {
        row.perform()
      } else {
        super.keyDown(with: event)
      }
    }
  }
}

/// One line of the panel: a reading, an action or a separator.
final class StatusMenuRow: NSView {
  let item: NSMenuItem
  let height: CGFloat
  var enabled: Bool { item.isEnabled && !item.isSeparatorItem }
  var highlighted = false { didSet { if oldValue != highlighted { needsDisplay = true } } }
  private let close: () -> Void
  private var tracking: NSTrackingArea?
  private static let font = NSFont.menuFont(ofSize: 0)

  init(item: NSMenuItem, close: @escaping () -> Void) {
    self.item = item
    self.close = close
    height = item.isSeparatorItem ? 11 : 24
    super.init(frame: .zero)
    if !item.isSeparatorItem {
      setAccessibilityElement(true)
      setAccessibilityRole(.menuItem)
      setAccessibilityLabel(item.title)
      setAccessibilityEnabled(item.isEnabled)
    }
  }
  required init?(coder: NSCoder) { fatalError() }

  private var shortcut: String {
    item.keyEquivalent.isEmpty ? "" : "⌘" + item.keyEquivalent.uppercased()
  }
  var fittingWidth: CGFloat {
    let text = (item.title as NSString).size(withAttributes: [.font: Self.font]).width
    let key = (shortcut as NSString).size(withAttributes: [.font: Self.font]).width
    return ceil(12 + (item.image == nil ? 0 : 22) + text + (key > 0 ? 24 + key : 0) + 16)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
    addTrackingArea(area)
    tracking = area
  }
  override func mouseEntered(with event: NSEvent) {
    guard enabled else { return }
    for case let row as StatusMenuRow in superview?.subviews ?? [] { row.highlighted = row === self }
  }
  override func mouseExited(with event: NSEvent) { highlighted = false }
  override func mouseUp(with event: NSEvent) {
    if enabled, bounds.contains(convert(event.locationInWindow, from: nil)) { perform() }
  }
  override func accessibilityPerformPress() -> Bool {
    guard enabled else { return false }
    perform()
    return true
  }
  func perform() {
    close()
    // After the panel has gone, as a menu runs its action after closing.
    let item = self.item
    DispatchQueue.main.async {
      if let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    if item.isSeparatorItem {
      NSColor.separatorColor.setFill()
      NSRect(x: 12, y: floor(bounds.midY), width: bounds.width - 24, height: 1).fill()
      return
    }
    if highlighted {
      NSColor.selectedContentBackgroundColor.setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 5, yRadius: 5).fill()
    }
    // Readings are not actions, but they are read: grey, and legible in both appearances.
    let color: NSColor = highlighted ? .selectedMenuItemTextColor : (item.isEnabled ? .labelColor : .secondaryLabelColor)
    var x: CGFloat = 12
    if let image = item.image {
      // In its own image, so only the drawing is coloured.
      let side: CGFloat = 16
      let scale = min(side / max(image.size.width, 1), side / max(image.size.height, 1), 1)
      let fit = NSSize(width: image.size.width * scale, height: image.size.height * scale)
      let tinted = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
        image.draw(in: NSRect(x: (side - fit.width) / 2, y: (side - fit.height) / 2, width: fit.width, height: fit.height))
        color.set()
        rect.fill(using: .sourceAtop)
        return true
      }
      tinted.draw(in: NSRect(x: x, y: (bounds.height - side) / 2, width: side, height: side))
      x += 22
    }
    let attributes: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: color]
    let keyWidth = shortcut.isEmpty ? 0 : (shortcut as NSString).size(withAttributes: attributes).width + 24
    let size = (item.title as NSString).size(withAttributes: attributes)
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    (item.title as NSString).draw(
      in: NSRect(x: x, y: (bounds.height - size.height) / 2, width: bounds.width - x - 12 - keyWidth, height: size.height),
      withAttributes: attributes.merging([.paragraphStyle: style]) { $1 })
    if !shortcut.isEmpty {
      let keyColor: NSColor = highlighted ? .selectedMenuItemTextColor : .secondaryLabelColor
      let keyAttributes: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: keyColor]
      let keySize = (shortcut as NSString).size(withAttributes: keyAttributes)
      (shortcut as NSString).draw(
        at: NSPoint(x: bounds.width - 12 - keySize.width, y: (bounds.height - keySize.height) / 2), withAttributes: keyAttributes)
    }
  }
}
