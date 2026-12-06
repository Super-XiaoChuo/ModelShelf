import AppKit
import ModelShelfCore
import ModelShelfDesktop

/// The opening animation: a book cover that swings open (bookshelf skin) or
/// a carton whose tape is pulled and flaps fold back (cartridge skin). It
/// covers the window, then removes itself. A click or a key skips it.
final class LaunchOverlay: NSView {
  /// Called if the user skips, so whatever waits for the cover can go at once.
  var onSkip: (() -> Void)?
  private var finished = false
  /// Seconds from the start until the cover is far enough open to see the shelves.
  static func clearAfter(_ skin: Skin) -> Double { skin == .books ? 1.28 : 1.36 }
  private let stage = CALayer(), shade = CALayer()
  private static let cream = hex(0xf6f1e4), navy = hex(0x22344e)
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var acceptsFirstResponder: Bool { true }
  override func mouseDown(with event: NSEvent) { skip() }
  override func keyDown(with event: NSEvent) { skip() }
  private func skip() {
    guard !finished else { return }
    finish()
    onSkip?()
  }
  func play(skin: Skin) {
    wantsLayer = true
    guard let layer else { return }
    layer.masksToBounds = true
    stage.frame = bounds
    var perspective = CATransform3DIdentity
    perspective.m34 = -1 / 2400
    stage.sublayerTransform = perspective
    shade.frame = bounds
    shade.backgroundColor = NSColor.black.cgColor
    shade.opacity = 0.5
    layer.addSublayer(shade)
    layer.addSublayer(stage)
    let openAt = skin == .books ? 0.62 : 0.86
    let openFor = skin == .books ? 1.15 : 0.95
    if skin == .books { buildBook(openAt, openFor) } else { buildCarton(openAt, openFor) }
    fade(shade, from: 0.5, to: 0, at: openAt, for: openFor)
    DispatchQueue.main.asyncAfter(deadline: .now() + openAt + openFor + 0.05) { [weak self] in self?.finish() }
  }
  private func finish() {
    guard !finished else { return }
    finished = true
    removeFromSuperview()
  }
  // MARK: shared pieces
  private func image(_ size: NSSize, _ draw: @escaping (NSRect) -> Void) -> NSImage {
    NSImage(size: size, flipped: false) { rect in
      draw(rect)
      return true
    }
  }
  private func sheet(_ frame: NSRect, anchor: CGPoint, _ picture: NSImage) -> CALayer {
    let sheet = CALayer()
    sheet.anchorPoint = anchor
    sheet.bounds = CGRect(origin: .zero, size: frame.size)
    sheet.position = CGPoint(x: frame.minX + frame.width * anchor.x, y: frame.minY + frame.height * anchor.y)
    sheet.contents = picture
    sheet.contentsScale = window?.backingScaleFactor ?? 2
    sheet.isDoubleSided = false
    sheet.shadowColor = NSColor.black.cgColor
    sheet.shadowOpacity = 0.35
    sheet.shadowRadius = 18
    return sheet
  }
  private func animate(_ layer: CALayer, _ keyPath: String, from: Any, to: Any, at: Double, for duration: Double, timing: CAMediaTimingFunctionName = .easeInEaseOut) {
    let animation = CABasicAnimation(keyPath: keyPath)
    animation.fromValue = from
    animation.toValue = to
    animation.beginTime = CACurrentMediaTime() + at
    animation.duration = duration
    animation.timingFunction = CAMediaTimingFunction(name: timing)
    animation.fillMode = .both
    animation.isRemovedOnCompletion = false
    layer.add(animation, forKey: keyPath)
  }
  private func fade(_ layer: CALayer, from: Float, to: Float, at: Double, for duration: Double) {
    animate(layer, "opacity", from: from, to: to, at: at, for: duration)
  }
  /// A soft band of light that crosses a sheet before it opens.
  private func sheen(on sheet: CALayer, at: Double, for duration: Double) {
    let clip = CALayer()
    clip.frame = sheet.bounds
    clip.masksToBounds = true
    let band = CAGradientLayer()
    band.colors = [
      NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: 0.28).cgColor,
      NSColor(white: 1, alpha: 0).cgColor,
    ]
    band.startPoint = CGPoint(x: 0, y: 0.5)
    band.endPoint = CGPoint(x: 1, y: 0.5)
    let width = sheet.bounds.width * 0.28
    band.bounds = CGRect(x: 0, y: 0, width: width, height: sheet.bounds.height * 1.8)
    band.position = CGPoint(x: -width, y: sheet.bounds.midY)
    band.setAffineTransform(CGAffineTransform(rotationAngle: -0.36))
    clip.addSublayer(band)
    sheet.addSublayer(clip)
    animate(band, "position.x", from: -width, to: sheet.bounds.width + width, at: at, for: duration)
  }
  /// Darkens a sheet as it turns away from the light.
  private func dim(_ sheet: CALayer, to: Float, at: Double, for duration: Double) {
    let dark = CALayer()
    dark.frame = sheet.bounds
    dark.backgroundColor = NSColor.black.cgColor
    dark.opacity = 0
    sheet.addSublayer(dark)
    fade(dark, from: 0, to: to, at: at, for: duration)
  }
  private func centered(_ string: String, _ font: NSFont, _ color: NSColor, kern: CGFloat, midX: CGFloat, y: CGFloat) {
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: kern]
    let size = (string as NSString).size(withAttributes: attributes)
    // Kerning also follows the last glyph; shift so the letters are centred.
    (string as NSString).draw(at: NSPoint(x: midX - (size.width - kern) / 2, y: y), withAttributes: attributes)
  }
  private func serif(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    return base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? base
  }
  // MARK: book
  private func buildBook(_ openAt: Double, _ openFor: Double) {
    let size = bounds.size, cream = LaunchOverlay.cream
    // The flyleaf under the cover turns a moment later.
    let leaf = sheet(bounds, anchor: CGPoint(x: 0, y: 0.5), image(size) { rect in
      NSGradient(colors: [hex(0xd9d0bb), cream, hex(0xfbf8ef)], atLocations: [0, 0.07, 1], colorSpace: .sRGB)?
        .draw(in: rect, angle: 0)
      // An ex-libris plate.
      let plate = NSRect(x: rect.midX - 150, y: rect.midY - 70, width: 300, height: 140)
      hex(0x8a8168).withAlphaComponent(0.55).setStroke()
      let frame = NSBezierPath(rect: plate)
      frame.lineWidth = 1
      frame.stroke()
      NSBezierPath(rect: plate.insetBy(dx: 5, dy: 5)).stroke()
      self.centered("EX LIBRIS", .monospacedSystemFont(ofSize: 11, weight: .regular), hex(0x8a8168), kern: 5, midX: rect.midX, y: plate.maxY - 38)
      self.centered("ModelShelf", self.serif(30, .semibold), hex(0x4a4636), kern: 1, midX: rect.midX, y: plate.midY - 16)
      self.centered("Mac ⇄ NAS", .monospacedSystemFont(ofSize: 11, weight: .regular), hex(0x8a8168), kern: 3, midX: rect.midX, y: plate.minY + 20)
    })
    let cover = sheet(bounds, anchor: CGPoint(x: 0, y: 0.5), image(size) { rect in
      // Cloth.
      NSGradient(colors: [hex(0x3a5379), hex(0x4f6b92), hex(0x46618a)], atLocations: [0, 0.55, 1], colorSpace: .sRGB)?
        .draw(in: rect, angle: -60)
      NSColor(white: 1, alpha: 0.028).setFill()
      for y in stride(from: rect.minY, to: rect.maxY, by: 3) { NSRect(x: 0, y: y, width: rect.width, height: 1).fill() }
      NSColor(white: 0, alpha: 0.03).setFill()
      for x in stride(from: rect.minX, to: rect.maxX, by: 3) { NSRect(x: x, y: 0, width: 1, height: rect.height).fill() }
      // Spine and its hinge groove.
      let spine: CGFloat = 54
      NSGradient(colors: [hex(0x263a58), hex(0x34496c), hex(0x2c4162)], atLocations: [0, 0.5, 1], colorSpace: .sRGB)?
        .draw(in: NSRect(x: 0, y: 0, width: spine, height: rect.height), angle: 0)
      NSGradient(starting: NSColor(white: 0, alpha: 0.35), ending: NSColor(white: 0, alpha: 0))?
        .draw(in: NSRect(x: spine, y: 0, width: 16, height: rect.height), angle: 0)
      cream.withAlphaComponent(0.5).setFill()
      for y in [rect.height * 0.12, rect.height * 0.12 + 6, rect.height * 0.88, rect.height * 0.88 - 6] {
        NSRect(x: 8, y: y, width: spine - 16, height: 1.2).fill()
      }
      // Tooled frame with corner dots.
      let field = NSRect(x: spine + 56, y: 56, width: rect.width - spine - 112, height: rect.height - 112)
      cream.withAlphaComponent(0.62).setStroke()
      let outer = NSBezierPath(roundedRect: field, xRadius: 6, yRadius: 6)
      outer.lineWidth = 1.6
      outer.stroke()
      let inner = NSBezierPath(roundedRect: field.insetBy(dx: 9, dy: 9), xRadius: 3, yRadius: 3)
      inner.lineWidth = 0.7
      inner.stroke()
      cream.withAlphaComponent(0.7).setFill()
      for corner in [NSPoint(x: field.minX + 22, y: field.minY + 22), NSPoint(x: field.maxX - 22, y: field.minY + 22), NSPoint(x: field.minX + 22, y: field.maxY - 22), NSPoint(x: field.maxX - 22, y: field.maxY - 22)] {
        NSBezierPath(ovalIn: NSRect(x: corner.x - 2.5, y: corner.y - 2.5, width: 5, height: 5)).fill()
      }
      // Emblem: a few books on a shelf, with the app's orange light.
      let midX = field.midX, emblemY = rect.midY + 74
      let books: [(CGFloat, CGFloat, NSColor)] = [
        (16, 46, hex(0xa9c6e2)), (24, 54, cream), (12, 42, hex(0x9bb8ad)), (22, 50, hex(0xc9d8e8)), (14, 46, hex(0x7d9fc6)),
      ]
      var x = midX - (books.reduce(0) { $0 + $1.0 } + CGFloat(books.count - 1) * 4) / 2
      for (width, height, color) in books {
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: emblemY, width: width, height: height), xRadius: 2, yRadius: 2).fill()
        x += width + 4
      }
      cream.withAlphaComponent(0.85).setFill()
      NSBezierPath(roundedRect: NSRect(x: midX - 66, y: emblemY - 7, width: 132, height: 4), xRadius: 2, yRadius: 2).fill()
      self.centered("MODELSHELF", self.serif(58, .semibold), cream, kern: 11, midX: midX, y: rect.midY - 34)
      cream.withAlphaComponent(0.5).setFill()
      NSRect(x: midX - 120, y: rect.midY - 52, width: 240, height: 1).fill()
      self.centered(L("模 型 书 架", "M O D E L   S H E L F"), .systemFont(ofSize: 17, weight: .regular), cream.withAlphaComponent(0.85), kern: 6, midX: midX, y: rect.midY - 92)
      ShelfStyle.accent.setFill()
      NSBezierPath(ovalIn: NSRect(x: midX - 4, y: field.minY + 44, width: 8, height: 8)).fill()
      self.centered("MAC ⇄ NAS · SHA-256", .monospacedSystemFont(ofSize: 10.5, weight: .regular), cream.withAlphaComponent(0.55), kern: 3, midX: midX, y: field.minY + 22)
    })
    stage.addSublayer(leaf)
    stage.addSublayer(cover)
    sheen(on: cover, at: 0.08, for: 0.5)
    dim(cover, to: 0.45, at: openAt, for: openFor)
    dim(leaf, to: 0.3, at: openAt + 0.14, for: openFor - 0.1)
    let open = CATransform3DMakeRotation(-.pi * 0.56, 0, 1, 0)
    animate(cover, "transform", from: CATransform3DIdentity, to: open, at: openAt, for: openFor)
    animate(leaf, "transform", from: CATransform3DIdentity, to: open, at: openAt + 0.14, for: openFor - 0.1)
  }
  // MARK: carton
  private func buildCarton(_ openAt: Double, _ openFor: Double) {
    let w = bounds.width, h = bounds.height, navy = LaunchOverlay.navy
    func board(_ rect: NSRect) {
      NSGradient(colors: [hex(0xbdd2e8), hex(0xa9c3df)], atLocations: [0, 1], colorSpace: .sRGB)?.draw(in: rect, angle: -90)
      // Corrugation and fibre.
      NSColor(white: 1, alpha: 0.06).setFill()
      for x in stride(from: rect.minX, to: rect.maxX, by: 7) { NSRect(x: x, y: rect.minY, width: 2, height: rect.height).fill() }
      NSColor(white: 0, alpha: 0.025).setFill()
      for y in stride(from: rect.minY, to: rect.maxY, by: 4) { NSRect(x: rect.minX, y: y, width: rect.width, height: 1).fill() }
      navy.withAlphaComponent(0.14).setStroke()
      let edge = NSBezierPath(rect: rect.insetBy(dx: 14, dy: 14))
      edge.lineWidth = 1
      edge.setLineDash([7, 5], count: 2, phase: 0)
      edge.stroke()
    }
    let upper = sheet(NSRect(x: 0, y: h / 2, width: w, height: h / 2), anchor: CGPoint(x: 0.5, y: 1), image(NSSize(width: w, height: h / 2)) { rect in
      board(rect)
      // Shipping label.
      let label = NSRect(x: rect.midX - 190, y: rect.minY + 66, width: 380, height: 150)
      NSGraphicsContext.saveGraphicsState()
      let shadow = NSShadow()
      shadow.shadowColor = NSColor(white: 0, alpha: 0.22)
      shadow.shadowBlurRadius = 8
      shadow.shadowOffset = NSSize(width: 0, height: -3)
      shadow.set()
      hex(0xfbfcfd).setFill()
      NSBezierPath(roundedRect: label, xRadius: 6, yRadius: 6).fill()
      NSGraphicsContext.restoreGraphicsState()
      hex(0x7d9fc6).setFill()
      NSBezierPath(roundedRect: NSRect(x: label.minX, y: label.maxY - 30, width: label.width, height: 30), xRadius: 6, yRadius: 6).fill()
      NSRect(x: label.minX, y: label.maxY - 30, width: label.width, height: 12).fill()
      ("MODEL CARTRIDGES" as NSString).draw(
        at: NSPoint(x: label.minX + 16, y: label.maxY - 23),
        withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white, .kern: 3])
      ("MODELSHELF" as NSString).draw(
        at: NSPoint(x: label.minX + 16, y: label.minY + 62),
        withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 31, weight: .bold), .foregroundColor: navy, .kern: 5])
      (L("Mac ⇄ NAS · 逐文件 SHA-256 校验", "Mac ⇄ NAS · SHA-256 verified") as NSString).draw(
        at: NSPoint(x: label.minX + 17, y: label.minY + 38),
        withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: navy.withAlphaComponent(0.7)])
      // Barcode.
      navy.setFill()
      var x = label.minX + 17
      var seed: UInt32 = 7
      while x < label.maxX - 110 {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        let width = CGFloat(1 + (seed >> 28) % 3)
        NSRect(x: x, y: label.minY + 12, width: width, height: 18).fill()
        x += width + CGFloat(1 + (seed >> 24) % 3)
      }
      ShelfStyle.accent.setFill()
      NSBezierPath(ovalIn: NSRect(x: label.maxX - 34, y: label.minY + 14, width: 14, height: 14)).fill()
    })
    let lower = sheet(NSRect(x: 0, y: 0, width: w, height: h / 2), anchor: CGPoint(x: 0.5, y: 0), image(NSSize(width: w, height: h / 2)) { rect in
      board(rect)
      // "This side up" marks.
      let marks = NSRect(x: rect.midX - 60, y: rect.maxY - 150, width: 120, height: 84)
      navy.withAlphaComponent(0.55).setStroke()
      for offset in [-28.0, 28.0] {
        let arrow = NSBezierPath()
        arrow.lineWidth = 5
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        arrow.move(to: NSPoint(x: marks.midX + offset, y: marks.minY + 14))
        arrow.line(to: NSPoint(x: marks.midX + offset, y: marks.maxY))
        arrow.move(to: NSPoint(x: marks.midX + offset - 14, y: marks.maxY - 16))
        arrow.line(to: NSPoint(x: marks.midX + offset, y: marks.maxY))
        arrow.line(to: NSPoint(x: marks.midX + offset + 14, y: marks.maxY - 16))
        arrow.stroke()
      }
      navy.withAlphaComponent(0.55).setFill()
      NSRect(x: marks.minX + 8, y: marks.minY, width: marks.width - 16, height: 5).fill()
      self.centered("THIS SIDE UP", .monospacedSystemFont(ofSize: 11, weight: .semibold), navy.withAlphaComponent(0.6), kern: 4, midX: rect.midX, y: marks.minY - 26)
    })
    // Light from inside the opened box.
    let glow = CALayer()
    glow.frame = bounds
    glow.backgroundColor = NSColor.white.cgColor
    glow.opacity = 0
    layer?.insertSublayer(glow, below: stage)
    animate(glow, "opacity", from: Float(0.55), to: Float(0), at: openAt, for: openFor * 0.8, timing: .easeOut)
    stage.addSublayer(lower)
    stage.addSublayer(upper)
    // Packing tape over the seam, pulled off to the right.
    let tape = CALayer()
    tape.anchorPoint = CGPoint(x: 1, y: 0.5)
    tape.bounds = CGRect(x: 0, y: 0, width: w, height: 46)
    tape.position = CGPoint(x: w, y: h / 2)
    tape.masksToBounds = true
    tape.contents = image(NSSize(width: w, height: 46)) { rect in
      hex(0xe6dcc8).withAlphaComponent(0.93).setFill()
      rect.fill()
      NSGradient(colors: [NSColor(white: 1, alpha: 0.35), NSColor(white: 1, alpha: 0), NSColor(white: 0, alpha: 0.08)], atLocations: [0, 0.4, 1], colorSpace: .sRGB)?
        .draw(in: rect, angle: -90)
      NSColor(white: 0, alpha: 0.06).setFill()
      NSRect(x: 0, y: rect.midY - 0.5, width: rect.width, height: 1).fill()
    }
    tape.contentsGravity = .right
    tape.contentsScale = window?.backingScaleFactor ?? 2
    stage.addSublayer(tape)
    sheen(on: upper, at: 0.05, for: 0.45)
    animate(tape, "bounds.size.width", from: w, to: CGFloat(0), at: 0.42, for: 0.42, timing: .easeIn)
    dim(upper, to: 0.4, at: openAt, for: openFor)
    dim(lower, to: 0.4, at: openAt, for: openFor)
    animate(upper, "transform", from: CATransform3DIdentity, to: CATransform3DMakeRotation(.pi * 0.56, 1, 0, 0), at: openAt, for: openFor)
    animate(lower, "transform", from: CATransform3DIdentity, to: CATransform3DMakeRotation(-.pi * 0.56, 1, 0, 0), at: openAt, for: openFor)
  }
}
/// The item in the system menu bar: chosen readings as text, and a menu.
final class MenuBarItem: NSObject, NSMenuDelegate {
  private var item: NSStatusItem?
  private let model: Coordinator
  var openShelves: (() -> Void)?, openDashboard: (() -> Void)?, openSettings: (() -> Void)?, openUpdates: (() -> Void)?
  /// Models with a newer version, for the menu.
  var updateCount: (() -> Int)?
  private var panel: StatusMenuPanel?
  init(model: Coordinator) {
    self.model = model
    super.init()
    StatsHub.shared.listeners.append { [weak self] in self?.update() }
    // After the screen was locked or the Mac slept, the menu bar has been
    // seen to keep showing an old picture of the item (the readings of the
    // moment the screen locked, wider than the item, over its neighbour)
    // while the item itself was current. A new item is drawn afresh.
    let workspace = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
      workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.renew() }
    }
    DistributedNotificationCenter.default().addObserver(
      forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
    ) { [weak self] _ in self?.renew() }
    update()
  }
  /// Replaces the item with a new one.
  private func renew() {
    panel?.dismiss()
    if let item { NSStatusBar.system.removeStatusItem(item) }
    item = nil
    update()
  }
  /// Opens or closes the menu.
  @objc private func toggle(_ sender: Any?) {
    if let open = panel {
      open.dismiss()
      return
    }
    guard let button = item?.button else { return }
    let menu = NSMenu()
    menuNeedsUpdate(menu)
    let shown = StatusMenuPanel(items: menu.items, below: button)
    shown.onClose = { [weak self, weak shown] in
      if self?.panel === shown { self?.panel = nil }
    }
    panel = shown
    shown.open()
  }
  /// Applies the settings and the newest readings.
  func update() {
    guard Prefs.menuBar else {
      panel?.dismiss()
      if let item { NSStatusBar.system.removeStatusItem(item) }
      item = nil
      return
    }
    if item == nil {
      let created = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      created.button?.image = NSImage(systemSymbolName: "books.vertical", accessibilityDescription: "ModelShelf")
      created.button?.imagePosition = .imageLeading
      // The menu is a panel (see StatusMenuPanel), opened on press as a menu is.
      created.button?.target = self
      created.button?.action = #selector(toggle(_:))
      created.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
      item = created
    }
    let s = StatsHub.shared.latest, space = StatsHub.shared.space
    var parts = [(key: String, text: String)]()
    if let job = model.jobs.first(where: { $0.id == model.activeID }) {
      // While the copy is read back and checked, a shield and how far that is.
      if job.state == .verifying, let checked = job.verifiedBytes {
        parts.append(("verify", percentText(Double(checked) / Double(max(1, job.package.size)))))
      } else {
        parts.append(("move", percentText(Double(job.completedBytes) / Double(max(1, job.package.size)))))
      }
    }
    for key in Prefs.menuChoices.map(\.key) where Prefs.menuItems.contains(key) {
      switch key {
      case "cpu": parts.append((key, percentText(s.cpu)))
      case "mem": parts.append((key, percentText(s.memoryTotal > 0 ? Double(s.memoryUsed) / Double(s.memoryTotal) : 0)))
      case "net": parts.append((key, "↑\(rateText(s.netOut)) ↓\(rateText(s.netIn))"))
      case "mac": if let free = space[0]?.free { parts.append((key, bytesText(Int64(free)))) }
      case "nas": if let free = space[1]?.free, model.online[1] { parts.append((key, bytesText(Int64(free)))) }
      case "use": parts.append((key, "\(model.localPackages.filter { !model.users(of: $0).isEmpty }.count)"))
      default: break
      }
    }
    // One template image: the system colours it for a light or dark menu bar.
    item?.button?.image =
      parts.isEmpty
      ? NSImage(systemSymbolName: "books.vertical", accessibilityDescription: "ModelShelf")
      : MenuIcon.strip(parts)
    item?.button?.title = ""
    item?.button?.setAccessibilityLabel(
      "ModelShelf " + parts.map { "\(Prefs.menuHelp[$0.key] ?? ($0.key == "verify" ? L("校验", "Verifying") : L("搬运", "Moving"))) \($0.text)" }.joined(separator: ", "))
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    model.refreshUsage(cooldown: 8)
    menu.removeAllItems()
    let s = StatsHub.shared.latest, space = StatsHub.shared.space
    func info(_ name: String, _ value: String, _ icon: String? = nil) {
      let row = NSMenuItem(title: "\(name)    \(value)", action: nil, keyEquivalent: "")
      row.isEnabled = false
      row.image = icon.map(MenuIcon.image)
      menu.addItem(row)
    }
    info("CPU", percentText(s.cpu), "cpu")
    info(L("内存", "Memory"), "\(bytesText(Int64(s.memoryUsed))) / \(bytesText(Int64(s.memoryTotal)))", "mem")
    info(L("网络", "Network"), "↑ \(rateText(s.netOut))B/s   ↓ \(rateText(s.netIn))B/s", "net")
    if let mac = space[0] { info(L("Mac 可用", "Mac free"), bytesText(Int64(mac.free)), "mac") }
    if model.online[1], let nas = space[1] { info(L("NAS 可用", "NAS free"), bytesText(Int64(nas.free)), "nas") }
    let held = model.localPackages.filter { !model.users(of: $0).isEmpty }
    info(L("使用中的模型", "Models in use"), held.isEmpty ? L("没有", "None") : held.map(\.name).joined(separator: "、"), "use")
    if let job = model.jobs.first(where: { $0.id == model.activeID }) {
      if job.state == .verifying, let checked = job.verifiedBytes {
        info(L("正在校验", "Verifying"), "\(job.package.name) · \(percentText(Double(checked) / Double(max(1, job.package.size))))", "verify")
      } else {
        info(L("正在搬运", "Moving"), "\(job.package.name) · \(percentText(Double(job.completedBytes) / Double(max(1, job.package.size))))", "move")
      }
    }
    menu.addItem(.separator())
    menu.addItem(ActionItem(L("书架", "Shelves"), symbol: "books.vertical") { [weak self] in self?.openShelves?() })
    menu.addItem(ActionItem(L("状态页", "Status"), symbol: "gauge.with.dots.needle.33percent") { [weak self] in self?.openDashboard?() })
    if let count = updateCount?(), count > 0 {
      menu.addItem(ActionItem(L("\(count) 个模型有更新…", "\(count) model updates…"), symbol: "arrow.up.circle") { [weak self] in self?.openUpdates?() })
    }
    menu.addItem(ActionItem(L("设置…", "Settings…"), symbol: "gearshape") { [weak self] in self?.openSettings?() })
    menu.addItem(.separator())
    menu.addItem(NSMenuItem(title: L("退出 ModelShelf", "Quit ModelShelf"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
  }
}
