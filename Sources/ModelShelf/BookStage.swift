import AppKit
import QuartzCore

/// Sizes and moves shared by the books on a shelf and the 3D book that is
/// carried, opened and put back. Angles are in radians; a negative rotation
/// about x tips the top of a book towards the viewer.
enum Book {
  static let height: CGFloat = 228
  /// Front to back: the width of a cover, and the length of the page edges on top.
  static let depth: CGFloat = 118
  /// Room an open book takes on the shelf.
  static let openWidth: CGFloat = depth * 2 + 24
  /// Picked up: the top tips towards you.
  static let tilt: CGFloat = 30 * .pi / 180
  /// Open on the shelf while it is copied: it leans back.
  static let lean: CGFloat = 22 * .pi / 180
  /// An open book stands this much higher than the others: not pushed in yet.
  static let raise: CGFloat = 22
  /// Held this high over its slot before it goes in.
  static let seatRaise: CGFloat = 24
  static let distance: CGFloat = 900
  static var motion: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
  static let cream = rgb(0xf6f3ea), navy = rgb(0x22344e)
  fileprivate static let paper = rgb(0xfbf8f0), paperBack = rgb(0xf6f2e7), endpaper = rgb(0xe9e2d0)
  fileprivate static let edgeLight = rgb(0xe8e1cf), edgeDark = rgb(0xd6cdb8)
  fileprivate static let rule = NSColor(srgbRed: 34 / 255, green: 52 / 255, blue: 78 / 255, alpha: 0.14)
  static func rgb(_ value: Int) -> NSColor {
    NSColor(
      srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
      blue: CGFloat(value & 255) / 255, alpha: 1)
  }
  static func curve(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> CAMediaTimingFunction {
    CAMediaTimingFunction(controlPoints: a, b, c, d)
  }
  /// A perspective about `point` (in the layer's own coordinates, measured
  /// from its anchor point), for `sublayerTransform`.
  static func perspective(about point: CGPoint) -> CATransform3D {
    var p = CATransform3DIdentity
    p.m34 = -1 / distance
    let to = CATransform3DMakeTranslation(-point.x, -point.y, 0)
    let back = CATransform3DMakeTranslation(point.x, point.y, 0)
    return CATransform3DConcat(CATransform3DConcat(to, p), back)
  }
  /// Gives a layer the coordinates of its parent, turning about `point`.
  static func pivot(_ layer: CALayer, at point: CGPoint) {
    let r: CGFloat = 4000
    layer.bounds = CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r)
    layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    layer.position = point
  }
  /// A face of the book: a picture that is hidden when seen from behind.
  static func face(_ image: CGImage?, frame: CGRect, scale: CGFloat) -> CALayer {
    let layer = CALayer()
    layer.frame = frame
    layer.contents = image
    layer.contentsScale = scale
    layer.isDoubleSided = false
    return layer
  }
  /// Turns a layer about an axis from one angle to another; the model value
  /// is left at the end angle.
  static func turn(
    _ layer: CALayer, axis: (CGFloat, CGFloat, CGFloat), from: CGFloat, to: CGFloat, duration: Double,
    timing: CAMediaTimingFunction, delay: Double = 0
  ) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.transform = CATransform3DMakeRotation(to, axis.0, axis.1, axis.2)
    CATransaction.commit()
    guard duration > 0, from != to else {
      layer.removeAnimation(forKey: "turn")
      return
    }
    let key = axis.0 != 0 ? "transform.rotation.x" : "transform.rotation.y"
    let turn = CABasicAnimation(keyPath: key)
    turn.fromValue = from
    turn.toValue = to
    turn.duration = duration
    turn.timingFunction = timing
    if delay > 0 {
      turn.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
      turn.fillMode = .backwards
    }
    layer.add(turn, forKey: "turn")
  }
  /// Moves a layer's model position at once and lets it glide there.
  static func glide(_ layer: CALayer, to point: CGPoint, duration: Double, timing: CAMediaTimingFunction) {
    let shown = layer.presentation()?.position ?? layer.position
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.position = point
    CATransaction.commit()
    guard duration > 0 else { return }
    // Additive, so that a shelf scrolled meanwhile moves it along.
    let move = CABasicAnimation(keyPath: "position")
    move.fromValue = NSValue(point: NSPoint(x: shown.x - point.x, y: shown.y - point.y))
    move.toValue = NSValue(point: .zero)
    move.isAdditive = true
    move.duration = duration
    move.timingFunction = timing
    layer.add(move, forKey: "glide")
  }
  static func fade(_ layer: CALayer, to opacity: Float, duration: Double = 0) {
    let shown = layer.presentation()?.opacity ?? layer.opacity
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.opacity = opacity
    CATransaction.commit()
    guard duration > 0, shown != opacity else { return }
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = shown
    fade.toValue = opacity
    fade.duration = duration
    layer.add(fade, forKey: "fade")
  }
}

/// What a 3D book is painted with.
struct BookLook {
  var name: String
  /// Format tag, as on the spine.
  var tag: String
  var number: String, unit: String
  var gigabytes: Double
  var cloth: NSColor
  var darkCloth: Bool
  /// Spine width on the shelf.
  var width: CGFloat
  /// The spine exactly as the shelf draws it.
  var spine: CGImage?
  var scale: CGFloat
  var ink: NSColor { darkCloth ? Book.cream : Book.navy }
}

/// Pictures for the faces of a book, drawn once per book.
enum BookArt {
  static func image(_ size: CGSize, scale: CGFloat, _ draw: (CGRect) -> Void) -> CGImage? {
    let w = Int((size.width * scale).rounded(.up)), h = Int((size.height * scale).rounded(.up))
    guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    // Drawn top-down, like the shelf's own views.
    context.translateBy(x: 0, y: CGFloat(h))
    context.scaleBy(x: scale, y: -scale)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    draw(CGRect(origin: .zero, size: size))
    NSGraphicsContext.restoreGraphicsState()
    return context.makeImage()
  }
  private static func text(
    _ string: String, in rect: NSRect, font: NSFont, color: NSColor, kern: CGFloat = 0,
    alignment: NSTextAlignment = .left, wrap: Bool = false
  ) {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineBreakMode = wrap ? .byCharWrapping : .byTruncatingTail
    (string as NSString).draw(
      with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
      attributes: [.font: font, .foregroundColor: color, .kern: kern, .paragraphStyle: style])
  }
  static func serif(_ size: CGFloat) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: .semibold)
    return base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? base
  }
  /// Page edges seen from above, between the two covers; the spine is at the bottom.
  static func top(_ look: BookLook) -> CGImage? {
    image(CGSize(width: look.width, height: Book.depth), scale: look.scale) { r in
      let w = r.width, h = r.height
      NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).addClip()
      for x in stride(from: 0, to: w, by: 2) {
        Book.rgb(0xf6f1e4).setFill()
        NSRect(x: x, y: 0, width: 1, height: h).fill()
        Book.rgb(0xdcd3bd).setFill()
        NSRect(x: x + 1, y: 0, width: 1, height: h).fill()
      }
      NSGradient(starting: NSColor(white: 0, alpha: 0.12), ending: NSColor(white: 0, alpha: 0))?
        .draw(in: NSRect(x: 0, y: 0, width: w, height: h * 0.35), angle: 90)
      look.cloth.setFill()
      NSRect(x: 0, y: 0, width: 3, height: h).fill()
      NSRect(x: w - 3, y: 0, width: 3, height: h).fill()
      NSRect(x: 0, y: h - 4, width: w, height: 4).fill()
    }
  }
  /// The front cover: title, format and size.
  static func cover(_ look: BookLook) -> CGImage? {
    image(CGSize(width: Book.depth, height: Book.height), scale: look.scale) { r in
      let path = roundedRight(r, radius: 4)
      path.addClip()
      look.cloth.setFill()
      r.fill()
      NSGradient(
        colorsAndLocations: (NSColor(white: 0, alpha: 0.26), 0), (NSColor(white: 1, alpha: 0.10), 7 / r.width),
        (NSColor(white: 0, alpha: 0), 16 / r.width), (NSColor(white: 0, alpha: 0), 0.92),
        (NSColor(white: 0, alpha: 0.10), 1))?.draw(in: r, angle: 0)
      let ink = look.ink
      ink.withAlphaComponent(0.5).setFill()
      NSRect(x: 18, y: 24, width: r.width - 30, height: 1).fill()
      NSRect(x: 18, y: r.height - 21, width: r.width - 30, height: 1).fill()
      text(look.name, in: NSRect(x: 18, y: 32, width: r.width - 30, height: 95), font: serif(15), color: ink, wrap: true)
      text(look.tag, in: NSRect(x: 18, y: 160, width: r.width - 30, height: 12), font: .monospacedSystemFont(ofSize: 9, weight: .semibold), color: ink, kern: 1)
      text(
        look.number + " " + look.unit, in: NSRect(x: 18, y: 178, width: r.width - 30, height: 16),
        font: .monospacedDigitSystemFont(ofSize: 13, weight: .bold), color: ink)
    }
  }
  /// The inside of a cover: cloth round a pasted-down endpaper. The hinge is
  /// on the right of the front cover's inside and on the left of the back's.
  static func inside(_ look: BookLook, hingeOnLeft: Bool) -> CGImage? {
    image(CGSize(width: Book.depth, height: Book.height), scale: look.scale) { r in
      (hingeOnLeft ? roundedRight(r, radius: 4) : roundedLeft(r, radius: 4)).addClip()
      look.cloth.setFill()
      r.fill()
      Book.endpaper.setFill()
      let inset = hingeOnLeft
        ? NSRect(x: 3, y: 5, width: r.width - 8, height: r.height - 10)
        : NSRect(x: 5, y: 5, width: r.width - 8, height: r.height - 10)
      NSBezierPath(roundedRect: inset, xRadius: 2, yRadius: 2).fill()
    }
  }
  /// The outside of the back cover.
  static func back(_ look: BookLook) -> CGImage? {
    image(CGSize(width: Book.depth, height: Book.height), scale: look.scale) { r in
      roundedLeft(r, radius: 4).addClip()
      look.cloth.setFill()
      r.fill()
      NSGradient(
        colorsAndLocations: (NSColor(white: 0, alpha: 0.26), 0), (NSColor(white: 1, alpha: 0.10), 7 / r.width),
        (NSColor(white: 0, alpha: 0), 16 / r.width))?.draw(in: r, angle: 180)
      look.ink.withAlphaComponent(0.5).setFill()
      NSRect(x: 14, y: 24, width: r.width - 32, height: 1).fill()
      NSRect(x: 14, y: r.height - 23, width: r.width - 32, height: 1).fill()
      text(
        "MODELSHELF", in: NSRect(x: 14, y: r.height - 40, width: r.width - 32, height: 10),
        font: .monospacedSystemFont(ofSize: 8, weight: .semibold), color: look.ink.withAlphaComponent(0.8), kern: 2)
    }
  }
  enum PageSide { case left, right, turningFront, turningBack }
  static let pageSize = CGSize(width: 112, height: 212)
  /// A page with ruled lines; the gutter is shaded. Headers only on the two
  /// pages that stay put.
  static func page(_ look: BookLook, _ side: PageSide) -> CGImage? {
    image(pageSize, scale: look.scale) { r in
      let gutterLeft = side == .right || side == .turningFront
      (gutterLeft ? roundedRight(r, radius: 2) : roundedLeft(r, radius: 2)).addClip()
      (side == .turningBack ? Book.paperBack : Book.paper).setFill()
      r.fill()
      let shade = NSColor(white: 0, alpha: 0.12), clear = NSColor(white: 0, alpha: 0)
      if gutterLeft {
        NSGradient(starting: shade, ending: clear)?.draw(in: NSRect(x: 0, y: 0, width: r.width * 0.22, height: r.height), angle: 0)
      } else {
        NSGradient(starting: clear, ending: shade)?.draw(
          in: NSRect(x: r.width * 0.78, y: 0, width: r.width * 0.22, height: r.height), angle: 0)
      }
      Book.rule.setFill()
      for y in stride(from: 24.0, to: Double(r.height - 26), by: 9) {
        NSRect(x: 12, y: y, width: r.width - 24, height: 2).fill()
      }
      let small = NSFont.monospacedSystemFont(ofSize: 6.5, weight: .regular)
      if side == .left {
        text(look.name, in: NSRect(x: 12, y: 8, width: r.width - 24, height: 9), font: small, color: Book.rgb(0x6b7585))
      } else if side == .right {
        text("MODELSHELF", in: NSRect(x: 12, y: 8, width: r.width - 24, height: 9), font: small, color: Book.rgb(0x6b7585), alignment: .right)
      }
    }
  }
  /// The shadow a page casts on itself as it turns: dark at the spine.
  static func pageShade(scale: CGFloat) -> CGImage? {
    image(pageSize, scale: scale) { r in
      NSGradient(starting: NSColor(white: 0, alpha: 0.35), ending: NSColor(white: 0, alpha: 0))?.draw(in: r, angle: 0)
    }
  }
  private static func roundedRight(_ r: CGRect, radius: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: r.minX, y: r.minY))
    path.line(to: NSPoint(x: r.maxX - radius, y: r.minY))
    path.appendArc(from: NSPoint(x: r.maxX, y: r.minY), to: NSPoint(x: r.maxX, y: r.minY + radius), radius: radius)
    path.line(to: NSPoint(x: r.maxX, y: r.maxY - radius))
    path.appendArc(from: NSPoint(x: r.maxX, y: r.maxY), to: NSPoint(x: r.maxX - radius, y: r.maxY), radius: radius)
    path.line(to: NSPoint(x: r.minX, y: r.maxY))
    path.close()
    return path
  }
  private static func roundedLeft(_ r: CGRect, radius: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: r.maxX, y: r.minY))
    path.line(to: NSPoint(x: r.minX + radius, y: r.minY))
    path.appendArc(from: NSPoint(x: r.minX, y: r.minY), to: NSPoint(x: r.minX, y: r.minY + radius), radius: radius)
    path.line(to: NSPoint(x: r.minX, y: r.maxY - radius))
    path.appendArc(from: NSPoint(x: r.minX, y: r.maxY), to: NSPoint(x: r.minX + radius, y: r.maxY), radius: radius)
    path.line(to: NSPoint(x: r.maxX, y: r.maxY))
    path.close()
    return path
  }
}

/// A module lifted off the shelf by hand. For a book: its spine, tipped so
/// that the top edge of its pages shows. It turns about the middle of its
/// bottom edge, which is where it is placed.
final class BookProxy {
  let root = CALayer()
  private let body = CATransformLayer()
  private let face = CALayer(), top = CALayer()
  /// Flat on the screen under the book, so it falls the same way however the book is tipped.
  private let shade = CALayer()
  let size: CGSize
  /// Current turn about the bottom edge; negative tips the top towards you.
  private(set) var angle: CGFloat = 0
  init(picture: CGImage?, top topImage: CGImage?, size: CGSize, outline: CGPath, scale: CGFloat) {
    self.size = size
    Book.pivot(root, at: .zero)
    root.sublayerTransform = Book.perspective(about: .zero)
    root.zPosition = 50
    Book.pivot(body, at: .zero)
    face.frame = CGRect(x: -size.width / 2, y: -size.height, width: size.width, height: size.height)
    face.contents = picture
    face.contentsScale = scale
    body.addSublayer(face)
    shade.frame = face.frame
    shade.shadowPath = outline
    shade.shadowColor = NSColor(srgbRed: 20 / 255, green: 30 / 255, blue: 50 / 255, alpha: 1).cgColor
    root.addSublayer(shade)
    if let topImage {
      top.bounds = CGRect(x: 0, y: 0, width: size.width, height: Book.depth)
      top.anchorPoint = CGPoint(x: 0.5, y: 1)
      top.position = CGPoint(x: 0, y: -size.height)
      top.transform = CATransform3DMakeRotation(.pi / 2, 1, 0, 0)
      top.contents = topImage
      top.contentsScale = scale
      top.isDoubleSided = false
      body.addSublayer(top)
    }
    root.addSublayer(body)
    lifted(false)
  }
  /// A soft shadow while it is up; a closer one while it sits.
  func lifted(_ up: Bool) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    shade.shadowOpacity = up ? 0.3 : 0.22
    shade.shadowRadius = up ? 14 : 5
    // Down the screen; the book is in front of it, so only the part below shows.
    shade.shadowOffset = CGSize(width: up ? 6 : 0, height: up ? 22 : 5)
    CATransaction.commit()
  }
  /// Where the middle of its bottom edge is, in the overlay.
  var bottom: CGPoint { root.position }
  func move(to point: CGPoint, angle: CGFloat? = nil, duration: Double = 0, timing: CAMediaTimingFunction = Book.curve(0.2, 0.8, 0.3, 1)) {
    let motion = Book.motion
    Book.glide(root, to: point, duration: motion ? duration : 0, timing: timing)
    if let angle, angle != self.angle {
      Book.turn(body, axis: (1, 0, 0), from: self.angle, to: angle, duration: motion ? duration : 0, timing: timing)
      self.angle = angle
    }
  }
  /// Pushed into its slot from `raise` above it: dropped while still tipped,
  /// rocked upright past the vertical, and stopped. `impact` is the moment it
  /// is home; `done` comes once it has settled.
  func seat(from raise: CGFloat, impact: @escaping () -> Void, done: @escaping () -> Void) {
    let root = self.root, base = root.position
    BookSeat.run(
      tilt: body, angle: angle,
      drop: { duration, timing in
        Book.glide(root, to: CGPoint(x: base.x, y: base.y + raise), duration: duration, timing: timing)
      }, impact: impact
    ) { [weak self] in
      self?.angle = 0
      done()
    }
  }
  func remove() { root.removeFromSuperlayer() }
}

/// The last moves of a book going home, shared by the carried book and the
/// open book: it drops while still tipped, rocks a little past upright and
/// stands still.
enum BookSeat {
  /// `drop` lowers the book into the slot over the given time.
  static func run(
    tilt: CALayer, angle: CGFloat, drop: @escaping (Double, CAMediaTimingFunction) -> Void,
    impact: @escaping () -> Void, done: @escaping () -> Void
  ) {
    guard Book.motion else {
      drop(0, .init(name: .linear))
      Book.turn(tilt, axis: (1, 0, 0), from: angle, to: 0, duration: 0, timing: .init(name: .linear))
      impact()
      done()
      return
    }
    let back: CGFloat = 3 * .pi / 180
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
      drop(0.24, Book.curve(0.5, 0, 0.9, 0.5))
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.27) {
      Book.turn(tilt, axis: (1, 0, 0), from: angle, to: back, duration: 0.15, timing: Book.curve(0.3, 0.7, 0.4, 1))
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) {
      Book.turn(tilt, axis: (1, 0, 0), from: back, to: 0, duration: 0.14, timing: .init(name: .easeOut))
      impact()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.58, execute: done)
  }
}

/// A book that is being copied onto this shelf: it stands open, a little
/// higher than the others and leaning back, and its pages keep turning.
/// When the copy is done the last pages flip over at once, the book shuts,
/// turns its spine back to you, tips forward over its slot and is pushed in.
///
/// It is laid out from the left edge of its slot on the shelf and the line
/// the books stand on; the panel tells it both.
final class BookStage {
  enum Phase: Int { case waiting, opening, copying, finishing, standing, tipped, seating, gone }
  let look: BookLook
  let root = CALayer()
  private(set) var phase = Phase.waiting
  /// Takes the room of an open book on the shelf.
  private(set) var wide = false {
    didSet { if wide != oldValue { onWidth?() } }
  }
  /// The width the shelf keeps for it.
  var width: CGFloat { wide ? Book.openWidth : look.width }
  var onWidth: (() -> Void)?, onImpact: (() -> Void)?, onGone: (() -> Void)?
  /// Copy progress, 0...1.
  var progress: Double = 0 { didSet { showProgress() } }
  /// The copy is running now (not queued or paused).
  var active = false { didSet { if active != oldValue { advance() } } }

  private let leaner = CATransformLayer(), clapper = CATransformLayer()
  private let shadow = CAGradientLayer()
  private let spineA = CALayer(), spineB = CATransformLayer()
  private let frontHinge = CATransformLayer(), backHinge = CATransformLayer()
  private let leftStack = CALayer(), rightStack = CALayer()
  private var leftEdges = [CALayer](), rightEdges = [CALayer]()
  private let percent = CATextLayer(), copied = CATextLayer()
  private var turning = [CALayer]()
  private let pictures: (front: CGImage?, back: CGImage?, shade: CGImage?)
  private var slot = CGPoint.zero
  private enum Hinge { case spineA, middle, slot }
  private var hinge = Hinge.spineA, raise = Book.raise
  private var angles = (lean: CGFloat(0), front: CGFloat.pi / 2, back: CGFloat(0), spineA: CGFloat(0), spineB: CGFloat.pi / 2)
  private var busy = false, wantsFinish = false, wantsSeat = false, wantsDismiss = false
  /// Visible on the shelf; nothing moves before.
  private(set) var shown = false
  private var pageLabels = [CATextLayer]()
  private var epoch = 0

  /// `opening`: the copy runs already, so the book is put down where it will open.
  init(look: BookLook, opening: Bool) {
    self.look = look
    if opening {
      wide = true
      hinge = .middle
    }
    let s = look.scale, h = Book.height, d = Book.depth, w = look.width
    pictures = (BookArt.page(look, .turningFront), BookArt.page(look, .turningBack), BookArt.pageShade(scale: s))
    Book.pivot(root, at: .zero)
    root.zPosition = 20
    root.opacity = 0
    // A soft shadow on the shelf under the raised book.
    shadow.type = .radial
    shadow.colors = [NSColor(srgbRed: 20 / 255, green: 30 / 255, blue: 50 / 255, alpha: 0.3).cgColor, NSColor(white: 0, alpha: 0).cgColor]
    shadow.startPoint = CGPoint(x: 0.5, y: 0.5)
    shadow.endPoint = CGPoint(x: 1, y: 1)
    shadow.opacity = 0
    root.addSublayer(shadow)
    for layer in [leaner, clapper, frontHinge, backHinge, spineB] { Book.pivot(layer, at: CGPoint(x: 0, y: -h / 2)) }
    Book.pivot(leaner, at: .zero)
    Book.pivot(clapper, at: .zero)
    root.addSublayer(leaner)
    leaner.addSublayer(clapper)
    // Back cover: inside up while open, outside up once shut.
    backHinge.addSublayer(Book.face(BookArt.inside(look, hingeOnLeft: true), frame: CGRect(x: 0, y: -h, width: d, height: h), scale: s))
    let backOut = Book.face(BookArt.back(look), frame: CGRect(x: 0, y: -h, width: d, height: h), scale: s)
    backOut.transform = CATransform3DMakeRotation(.pi, 0, 1, 0)
    backHinge.addSublayer(backOut)
    backHinge.zPosition = -1
    backHinge.opacity = 0
    // The two stacks of pages; their edges show how far the copy is.
    let page = BookArt.pageSize
    for (stack, left) in [(leftStack, true), (rightStack, false)] {
      stack.frame = CGRect(x: left ? -114 - 8 : 2, y: -h + 8, width: page.width + 8, height: page.height + 4)
      var edges = [CALayer]()
      for i in stride(from: 8, through: 1, by: -1) {
        let edge = CALayer()
        edge.backgroundColor = (i % 2 == 1 ? Book.edgeLight : Book.edgeDark).cgColor
        edge.frame = CGRect(
          x: (left ? 8 : 0) + (left ? -CGFloat(i) : CGFloat(i)), y: CGFloat(i) * 0.5, width: page.width, height: page.height)
        stack.addSublayer(edge)
        edges.append(edge)
      }
      let sheet = CALayer()
      sheet.frame = CGRect(x: left ? 8 : 0, y: 0, width: page.width, height: page.height)
      sheet.contents = BookArt.page(look, left ? .left : .right)
      sheet.contentsScale = s
      stack.addSublayer(sheet)
      let label = left ? copied : percent
      label.contentsScale = s
      label.font = NSFont.monospacedDigitSystemFont(ofSize: 7, weight: left ? .regular : .bold)
      label.fontSize = left ? 7 : 9
      label.foregroundColor = (left ? Book.rgb(0x5b6575) : Book.rgb(0xc2410c)).cgColor
      label.alignmentMode = left ? .left : .right
      label.frame = left
        ? CGRect(x: 12, y: page.height - 18, width: page.width - 24, height: 10)
        : CGRect(x: 12, y: page.height - 20, width: page.width - 24, height: 12)
      sheet.addSublayer(label)
      stack.zPosition = 1
      stack.opacity = 0
      if left { leftEdges = edges } else { rightEdges = edges }
    }
    // Front cover: outside up while shut, inside up once open.
    frontHinge.addSublayer(Book.face(BookArt.cover(look), frame: CGRect(x: 0, y: -h, width: d, height: h), scale: s))
    let frontIn = Book.face(BookArt.inside(look, hingeOnLeft: false), frame: CGRect(x: 0, y: -h, width: d, height: h), scale: s)
    frontIn.transform = CATransform3DMakeRotation(.pi, 0, 1, 0)
    frontHinge.addSublayer(frontIn)
    frontHinge.zPosition = 3
    frontHinge.transform = CATransform3DMakeRotation(.pi / 2, 0, 1, 0)
    // The spine the book arrives with: left of the hinge, facing you.
    spineA.bounds = CGRect(x: 0, y: 0, width: w, height: h)
    spineA.anchorPoint = CGPoint(x: 1, y: 0.5)
    spineA.position = CGPoint(x: 0, y: -h / 2)
    spineA.contents = look.spine
    spineA.contentsScale = s
    spineA.isDoubleSided = false
    // The spine it leaves with, right of the hinge, with the page edges on top.
    spineB.addSublayer(Book.face(look.spine, frame: CGRect(x: 0, y: -h, width: w, height: h), scale: s))
    let top = CALayer()
    top.bounds = CGRect(x: 0, y: 0, width: w, height: d)
    top.anchorPoint = CGPoint(x: 0.5, y: 1)
    top.position = CGPoint(x: w / 2, y: -h)
    top.transform = CATransform3DMakeRotation(.pi / 2, 1, 0, 0)
    top.contents = BookArt.top(look)
    top.contentsScale = s
    top.isDoubleSided = false
    spineB.addSublayer(top)
    spineB.zPosition = 5
    spineB.transform = CATransform3DMakeRotation(.pi / 2, 0, 1, 0)
    spineB.opacity = 0
    for layer in [backHinge, leftStack, rightStack, frontHinge, spineA, spineB] { clapper.addSublayer(layer) }
    root.sublayerTransform = Book.perspective(about: CGPoint(x: 0, y: -h - 60))
    showProgress()
    layoutShadow()
  }

  // MARK: Placement

  /// The left edge of its slot and the line the books stand on, in the host.
  func place(slot point: CGPoint) {
    slot = point
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    root.position = rootPosition
    CATransaction.commit()
  }
  private var rootPosition: CGPoint {
    let x: CGFloat
    switch hinge {
    case .spineA: x = slot.x + look.width
    case .middle: x = slot.x + Book.openWidth / 2
    case .slot: x = slot.x
    }
    return CGPoint(x: x, y: slot.y - raise)
  }
  private func move(hinge: Hinge, raise: CGFloat, duration: Double, timing: CAMediaTimingFunction) {
    self.hinge = hinge
    self.raise = raise
    Book.glide(root, to: rootPosition, duration: Book.motion ? duration : 0, timing: timing)
    layoutShadow()
  }
  /// On the shelf under the raised book.
  private func layoutShadow() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    switch hinge {
    case .spineA: shadow.frame = CGRect(x: -look.width - 6, y: raise - 5, width: look.width + 12, height: 10)
    case .middle: shadow.frame = CGRect(x: -118, y: raise - 5, width: 236, height: 10)
    case .slot: shadow.frame = CGRect(x: -6, y: raise - 5, width: look.width + 12, height: 10)
    }
    CATransaction.commit()
  }
  /// Where the arriving spine stands, in the host, for a carried book to land on.
  var landing: CGRect {
    let p = rootPosition
    return CGRect(x: p.x - look.width, y: p.y - Book.height, width: look.width, height: Book.height)
  }

  // MARK: Requests

  /// Shows the closed book standing on its place. `landed` when a carried
  /// book has just been put down there; otherwise it fades in.
  func appear(landed: Bool) {
    guard !shown else { return }
    shown = true
    Book.fade(shadow, to: 1)
    Book.fade(root, to: 1, duration: landed ? 0 : 0.3)
    advance()
  }
  /// The copy is in place: shut the book and get it ready to go in.
  func finish() {
    wantsFinish = true
    advance()
  }
  /// Its module has arrived on the shelf: push it in.
  func seat() {
    wantsFinish = true
    wantsSeat = true
    advance()
  }
  /// The copy was called off: the book goes away.
  func dismiss() {
    wantsDismiss = true
    advance()
  }

  private func advance() {
    guard !busy, phase != .gone, shown || wantsDismiss else { return }
    if wantsDismiss {
      epoch += 1
      phase = .gone
      turning.forEach { $0.removeFromSuperlayer() }
      Book.fade(root, to: 0, duration: Book.motion ? 0.25 : 0)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
        self?.root.removeFromSuperlayer()
        self?.onGone?()
      }
      wide = false
      return
    }
    switch phase {
    case .waiting:
      if wantsFinish { tipFromWaiting() } else if active { open() }
    case .copying:
      if wantsFinish { shut() } else { flip(active) }
    case .tipped:
      if wantsSeat { pushIn() }
    default: break
    }
  }
  /// Runs timed steps; requests that come in meanwhile wait for the end.
  private func sequence(_ steps: [(Double, () -> Void)], then next: Phase) {
    busy = true
    epoch += 1
    let mine = epoch, fast = !Book.motion
    for (at, step) in steps {
      DispatchQueue.main.asyncAfter(deadline: .now() + (fast ? 0 : at)) { [weak self] in
        guard let self, self.epoch == mine else { return }
        step()
      }
    }
    let end = fast ? 0 : (steps.map(\.0).max() ?? 0)
    DispatchQueue.main.asyncAfter(deadline: .now() + end + 0.001) { [weak self] in
      guard let self, self.epoch == mine else { return }
      self.busy = false
      self.phase = next
      self.advance()
    }
  }

  // MARK: Moves

  /// Turn the cover to you, lean back, open.
  private func open() {
    phase = .opening
    // Put down where it opens already, or first moved there while the shelf makes room.
    let t = hinge == .middle ? 0.04 : 0.36
    sequence(
      [
        (0, { [self] in
          wide = true
          move(hinge: .middle, raise: Book.raise, duration: 0.32, timing: Book.curve(0.3, 0.7, 0.3, 1))
        }),
        (t, { [self] in
          let timing = Book.curve(0.3, 0.6, 0.4, 1)
          Book.turn(spineA, axis: (0, 1, 0), from: angles.spineA, to: -.pi / 2, duration: 0.3, timing: timing)
          Book.turn(frontHinge, axis: (0, 1, 0), from: angles.front, to: 0, duration: 0.3, timing: timing)
          angles.spineA = -.pi / 2
          angles.front = 0
        }),
        (t + 0.32, { [self] in
          Book.turn(leaner, axis: (1, 0, 0), from: angles.lean, to: Book.lean, duration: 0.34, timing: Book.curve(0.4, 0, 0.3, 1))
          angles.lean = Book.lean
        }),
        (t + 0.68, { [self] in
          for layer in [backHinge, leftStack, rightStack] { Book.fade(layer, to: 1) }
          Book.fade(spineA, to: 0)
          Book.turn(frontHinge, axis: (0, 1, 0), from: 0, to: -.pi, duration: 0.48, timing: Book.curve(0.35, 0, 0.25, 1))
          angles.front = -.pi
        }),
        (t + 1.17, { [self] in
          // Above the pages while it swings over, under them once it lies open.
          CATransaction.begin()
          CATransaction.setDisableActions(true)
          frontHinge.zPosition = -1
          CATransaction.commit()
        }),
        (t + 1.2, {}),
      ], then: .copying)
  }
  /// Two pages always on their way over while the copy runs.
  private func flip(_ running: Bool) {
    if !running || !Book.motion {
      turning.forEach { $0.removeFromSuperlayer() }
      turning = []
      pageLabels = []
      return
    }
    guard turning.isEmpty else { return }
    let now = CACurrentMediaTime()
    for offset in [0.0, 0.45] {
      let page = makePage()
      let turn = CABasicAnimation(keyPath: "transform.rotation.y")
      turn.fromValue = 0
      turn.toValue = -CGFloat.pi
      turn.duration = 0.9
      turn.repeatCount = .infinity
      turn.timingFunction = Book.curve(0.45, 0.05, 0.35, 1)
      turn.beginTime = page.convertTime(now, from: nil) - offset
      page.add(turn, forKey: "turn")
      if let shade = page.sublayers?.first?.sublayers?.first {
        let dim = CAKeyframeAnimation(keyPath: "opacity")
        dim.values = [0, 0.4, 0]
        dim.keyTimes = [0, 0.5, 1]
        dim.duration = 0.9
        dim.repeatCount = .infinity
        dim.beginTime = shade.convertTime(now, from: nil) - offset
        shade.add(dim, forKey: "dim")
      }
      turning.append(page)
    }
  }
  /// A leaf that turns about the spine: its front is a right page, its back a left one.
  private func makePage() -> CATransformLayer {
    let s = look.scale, size = BookArt.pageSize
    let page = CATransformLayer()
    Book.pivot(page, at: CGPoint(x: 2, y: -Book.height / 2))
    let frame = CGRect(x: 2, y: -Book.height + 8, width: size.width, height: size.height)
    let front = Book.face(pictures.front, frame: frame, scale: s)
    let shade = CALayer()
    shade.frame = CGRect(origin: .zero, size: size)
    shade.contents = pictures.shade
    shade.contentsScale = s
    shade.opacity = 0
    front.addSublayer(shade)
    // The next page carries the count too, so it is never hidden for long.
    let label = CATextLayer()
    label.contentsScale = s
    label.font = percent.font
    label.fontSize = percent.fontSize
    label.foregroundColor = percent.foregroundColor
    label.alignmentMode = .right
    label.frame = percent.frame
    label.string = percent.string
    front.insertSublayer(label, below: shade)
    pageLabels.append(label)
    let back = Book.face(pictures.back, frame: frame, scale: s)
    back.transform = CATransform3DMakeRotation(.pi, 0, 1, 0)
    page.addSublayer(front)
    page.addSublayer(back)
    page.zPosition = 2
    clapper.addSublayer(page)
    return page
  }
  /// Snap to the last page, shut, turn the spine back to you and tip it over its slot.
  private func shut() {
    phase = .finishing
    flip(false)
    let fast = !Book.motion
    sequence(
      [
        (0, { [self] in
          Book.fade(rightStack, to: 0)
          guard !fast else { return }
          let now = CACurrentMediaTime()
          for i in 0..<5 {
            let page = makePage()
            page.transform = CATransform3DMakeRotation(-.pi, 0, 1, 0)
            let turn = CABasicAnimation(keyPath: "transform.rotation.y")
            turn.fromValue = 0
            turn.toValue = -CGFloat.pi
            turn.duration = 0.23
            turn.timingFunction = Book.curve(0.4, 0, 0.2, 1)
            turn.beginTime = page.convertTime(now, from: nil) + Double(i) * 0.06
            turn.fillMode = .backwards
            page.add(turn, forKey: "turn")
            turning.append(page)
          }
        }),
        (0.48, { [self] in
          backHinge.zPosition = 4
          Book.turn(backHinge, axis: (0, 1, 0), from: angles.back, to: -.pi, duration: 0.36, timing: Book.curve(0.6, 0, 0.9, 0.45))
          angles.back = -.pi
        }),
        (0.84, { [self] in
          turning.forEach { $0.removeFromSuperlayer() }
          turning = []
          pageLabels = []
          Book.fade(spineB, to: 1)
          let clap = CAKeyframeAnimation(keyPath: "transform.scale")
          clap.values = [1, 0.965, 1]
          clap.keyTimes = [0, 0.35, 1]
          clap.duration = 0.24
          clap.timingFunction = CAMediaTimingFunction(name: .easeOut)
          clapper.add(clap, forKey: "clap")
        }),
        (1.06, { [self] in
          let timing = Book.curve(0.3, 0.6, 0.4, 1)
          Book.turn(leaner, axis: (1, 0, 0), from: angles.lean, to: 0, duration: 0.34, timing: Book.curve(0.4, 0, 0.3, 1))
          Book.turn(backHinge, axis: (0, 1, 0), from: angles.back, to: -1.5 * .pi, duration: 0.34, timing: Book.curve(0.4, 0, 0.6, 1))
          Book.turn(spineB, axis: (0, 1, 0), from: angles.spineB, to: 0, duration: 0.34, timing: timing)
          angles.lean = 0
          angles.back = -1.5 * .pi
          angles.spineB = 0
          for layer in [frontHinge, leftStack] { Book.fade(layer, to: 0) }
          // The shelf closes up behind it.
          wide = false
          Book.fade(shadow, to: 0, duration: 0.2)
        }),
        (1.42, { [self] in tipOverSlot() }),
        (1.76, {}),
      ], then: .tipped)
  }
  /// A book that never opened (the copy was over before its turn came).
  private func tipFromWaiting() {
    phase = .standing
    // The same spine, now on the other side of the hinge.
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    spineA.opacity = 0
    spineB.opacity = 1
    spineB.transform = CATransform3DIdentity
    angles.spineB = 0
    hinge = .slot
    root.position = rootPosition
    CATransaction.commit()
    layoutShadow()
    sequence([(0, { [self] in tipOverSlot() }), (0.34, {})], then: .tipped)
  }
  private func tipOverSlot() {
    Book.fade(shadow, to: 0, duration: 0.2)
    Book.fade(backHinge, to: 0)
    move(hinge: .slot, raise: Book.seatRaise, duration: 0.32, timing: Book.curve(0.3, 0.7, 0.3, 1))
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    root.sublayerTransform = Book.perspective(about: CGPoint(x: look.width / 2, y: 0))
    CATransaction.commit()
    Book.turn(leaner, axis: (1, 0, 0), from: angles.lean, to: -Book.tilt, duration: 0.3, timing: Book.curve(0.3, 0.6, 0.4, 1))
    angles.lean = -Book.tilt
  }
  private func pushIn() {
    phase = .seating
    busy = true
    BookSeat.run(
      tilt: leaner, angle: angles.lean,
      drop: { [weak self] duration, timing in self?.move(hinge: .slot, raise: 0, duration: duration, timing: timing) },
      impact: { [weak self] in self?.onImpact?() }
    ) { [weak self] in
      guard let self else { return }
      self.angles.lean = 0
      self.busy = false
      self.phase = .gone
      self.root.removeFromSuperlayer()
      self.onGone?()
    }
  }

  private func showProgress() {
    let p = min(1, max(0, progress))
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    percent.string = "\(Int((p * 100).rounded(.down)))%"
    pageLabels.forEach { $0.string = percent.string }
    copied.string = String(format: "%.1f / %.1f GB", look.gigabytes * p, look.gigabytes)
    let left = Int((1 + p * 7).rounded()), right = Int((1 + (1 - p) * 7).rounded())
    // Edges are stored thickest first.
    for (i, edge) in leftEdges.enumerated() { edge.isHidden = 8 - i > left }
    for (i, edge) in rightEdges.enumerated() { edge.isHidden = 8 - i > right }
    CATransaction.commit()
  }
}
