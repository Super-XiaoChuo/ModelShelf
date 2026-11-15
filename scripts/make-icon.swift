// Draws the ModelShelf application icon and writes an .iconset directory.
// Usage: swift scripts/make-icon.swift OUT.iconset   (then: iconutil -c icns OUT.iconset)
import AppKit

let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ pixels: Int) -> Data {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let s = CGFloat(pixels)
  // macOS icon grid: the tile occupies 824/1024 of the canvas.
  let inset = s * 100 / 1024
  let tile = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
  let path = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.225, yRadius: tile.width * 0.225)
  NSGraphicsContext.current?.saveGraphicsState()
  let shadow = NSShadow()
  shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
  shadow.shadowBlurRadius = s * 0.03
  shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
  shadow.set()
  NSColor.black.setFill()
  path.fill()
  NSGraphicsContext.current?.restoreGraphicsState()
  NSGradient(colors: [
    NSColor(srgbRed: 0.42, green: 0.36, blue: 0.96, alpha: 1),
    NSColor(srgbRed: 0.16, green: 0.52, blue: 0.98, alpha: 1),
  ])!.draw(in: path, angle: -60)
  // Soft highlight across the top half.
  NSGraphicsContext.current?.saveGraphicsState()
  path.addClip()
  NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!
    .draw(in: NSRect(x: tile.minX, y: tile.midY, width: tile.width, height: tile.height / 2), angle: -90)
  NSGraphicsContext.current?.restoreGraphicsState()
  let config = NSImage.SymbolConfiguration(pointSize: tile.width * 0.5, weight: .semibold)
    .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
  if let symbol = NSImage(systemSymbolName: "shippingbox.fill", accessibilityDescription: nil)?
    .withSymbolConfiguration(config)
  {
    let size = symbol.size
    symbol.draw(
      in: NSRect(x: tile.midX - size.width / 2, y: tile.midY - size.height / 2, width: size.width, height: size.height))
  }
  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])!
}
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
  let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
  try render(points * scale).write(to: URL(fileURLWithPath: out + "/" + name))
}
