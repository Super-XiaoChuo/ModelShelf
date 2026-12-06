import AppKit

/// Small drawings for the menu bar: one glance says which reading it is.
/// All are template images, so the system colours them for a light or dark bar.
enum MenuIcon {
  static let side: CGFloat = 16
  static func image(_ key: String) -> NSImage {
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
      draw(key)
      return true
    }
    image.isTemplate = true
    return image
  }
  /// Draws in a 16 x 16 box whose origin is the current origin.
  static func draw(_ key: String) {
    NSColor.black.set()
    func stroke(_ path: NSBezierPath, _ width: CGFloat = 1.2) {
      path.lineWidth = width
      path.lineCapStyle = .round
      path.lineJoinStyle = .round
      path.stroke()
    }
    func line(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ width: CGFloat = 1.2) {
      let path = NSBezierPath()
      path.move(to: NSPoint(x: x0, y: y0))
      path.line(to: NSPoint(x: x1, y: y1))
      stroke(path, width)
    }
    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
      NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)).fill()
    }
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
      NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    }
    func smile(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
      let path = NSBezierPath()
      path.appendArc(withCenter: NSPoint(x: x, y: y), radius: r, startAngle: 205, endAngle: 335)
      stroke(path, 1.1)
    }
    switch key {
    case "cpu":  // a chip with a face
      stroke(box(3.2, 3.2, 9.6, 9.6, 2.2))
      for p in [6.0, 10.0] as [CGFloat] {
        line(p, 13.4, p, 15)
        line(p, 1, p, 2.6)
        line(1, p, 2.6, p)
        line(13.4, p, 15, p)
      }
      dot(6.4, 9.1, 0.85)
      dot(9.6, 9.1, 0.85)
      smile(8, 7.7, 2)
    case "mem":  // a memory stick
      stroke(box(1, 5.4, 14, 7.2, 1.2))
      for x in [3.0, 6.9, 10.8] as [CGFloat] { box(x, 7.6, 2.2, 2.8, 0.5).fill() }
      for x in stride(from: 2.6, through: 13.4, by: 2.16) { line(x, 2.6, x, 4.2, 1.1) }
    case "net":  // a globe
      stroke(NSBezierPath(ovalIn: NSRect(x: 1.8, y: 1.8, width: 12.4, height: 12.4)))
      stroke(NSBezierPath(ovalIn: NSRect(x: 5.4, y: 1.8, width: 5.2, height: 12.4)), 1)
      line(2, 8, 14, 8, 1)
    case "mac":  // a display with a face
      stroke(box(1.4, 5.2, 13.2, 9.2, 1.8))
      line(8, 5.2, 8, 3)
      line(5.2, 2.4, 10.8, 2.4)
      dot(6.2, 10.9, 0.85)
      dot(9.8, 10.9, 0.85)
      smile(8, 9.6, 2)
    case "nas":  // a box of drives with status lights
      stroke(box(2.6, 1.4, 10.8, 13.2, 1.8))
      line(2.8, 10.2, 13.2, 10.2, 1)
      line(2.8, 5.8, 13.2, 5.8, 1)
      for y in [12.3, 8.0, 3.7] as [CGFloat] {
        dot(11, y, 0.8)
        line(4.8, y, 8, y, 1.1)
      }
    case "use":  // a cartridge that is playing
      let body = NSBezierPath()
      body.move(to: NSPoint(x: 3, y: 2))
      body.line(to: NSPoint(x: 3, y: 12.2))
      body.line(to: NSPoint(x: 5, y: 14.2))
      body.line(to: NSPoint(x: 11, y: 14.2))
      body.line(to: NSPoint(x: 13, y: 12.2))
      body.line(to: NSPoint(x: 13, y: 2))
      body.close()
      stroke(body)
      let play = NSBezierPath()
      play.move(to: NSPoint(x: 6.6, y: 5.2))
      play.line(to: NSPoint(x: 6.6, y: 10.8))
      play.line(to: NSPoint(x: 11, y: 8))
      play.close()
      play.fill()
    case "move":  // a little truck
      stroke(box(0.9, 5.6, 8.4, 7, 1))
      let cab = NSBezierPath()
      cab.move(to: NSPoint(x: 9.3, y: 5.6))
      cab.line(to: NSPoint(x: 9.3, y: 10.6))
      cab.line(to: NSPoint(x: 12.4, y: 10.6))
      cab.line(to: NSPoint(x: 15.1, y: 8.2))
      cab.line(to: NSPoint(x: 15.1, y: 5.6))
      cab.close()
      stroke(cab)
      NSGraphicsContext.current?.compositingOperation = .clear
      dot(4.4, 5.2, 2.6)
      dot(12, 5.2, 2.6)
      NSGraphicsContext.current?.compositingOperation = .sourceOver
      dot(4.4, 4.6, 1.75)
      dot(12, 4.6, 1.75)
    case "verify":  // a shield with a tick: the copy is being read back and checked
      let shield = NSBezierPath()
      shield.move(to: NSPoint(x: 8, y: 14.8))
      shield.line(to: NSPoint(x: 13.6, y: 12.6))
      shield.line(to: NSPoint(x: 13.6, y: 8.2))
      shield.curve(to: NSPoint(x: 8, y: 1.2), controlPoint1: NSPoint(x: 13.6, y: 4.8), controlPoint2: NSPoint(x: 11, y: 2.4))
      shield.curve(to: NSPoint(x: 2.4, y: 8.2), controlPoint1: NSPoint(x: 5, y: 2.4), controlPoint2: NSPoint(x: 2.4, y: 4.8))
      shield.line(to: NSPoint(x: 2.4, y: 12.6))
      shield.close()
      stroke(shield)
      let tick = NSBezierPath()
      tick.move(to: NSPoint(x: 5.3, y: 8.3))
      tick.line(to: NSPoint(x: 7.3, y: 6.2))
      tick.line(to: NSPoint(x: 10.8, y: 10.1))
      stroke(tick, 1.3)
    default:
      break
    }
  }
  /// The whole menu bar reading as one template image: icon, value, icon, value …
  static func strip(_ parts: [(key: String, text: String)]) -> NSImage {
    let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
    let gap: CGFloat = 3, between: CGFloat = 9, height: CGFloat = 18
    let widths = parts.map { ceil(($0.text as NSString).size(withAttributes: attributes).width) }
    let total = zip(parts, widths).reduce(CGFloat(0)) { $0 + side + ($1.1 > 0 ? gap + $1.1 : 0) }
      + between * CGFloat(max(0, parts.count - 1))
    let image = NSImage(size: NSSize(width: max(side, total), height: height), flipped: false) { _ in
      var x: CGFloat = 0
      for (part, width) in zip(parts, widths) {
        let transform = NSAffineTransform()
        transform.translateX(by: x, yBy: (height - side) / 2)
        NSGraphicsContext.saveGraphicsState()
        transform.concat()
        draw(part.key)
        NSGraphicsContext.restoreGraphicsState()
        x += side
        if width > 0 {
          let size = (part.text as NSString).size(withAttributes: attributes)
          (part.text as NSString).draw(
            at: NSPoint(x: x + gap, y: (height - size.height) / 2), withAttributes: attributes)
          x += gap + width
        }
        x += between
      }
      return true
    }
    image.isTemplate = true
    return image
  }
}
