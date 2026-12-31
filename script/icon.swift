import AppKit

// Render each Mac icon resolution directly from the same vector artwork.
func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
  NSColor(
    srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
    blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}
func paint(_ size: Int) -> Data {
  let image = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  let context = NSGraphicsContext(bitmapImageRep: image)!
  NSGraphicsContext.current = context
  let c = context.cgContext
  c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
  let tile = NSBezierPath(
    roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 188, yRadius: 188)
  c.saveGState()
  c.setShadow(
    offset: CGSize(width: 0, height: -12 * CGFloat(size) / 1024), blur: 22 * CGFloat(size) / 1024,
    color: color(0, 0.36).cgColor)
  color(0x171025).setFill()
  tile.fill()
  c.restoreGState()
  tile.addClip()
  NSGradient(colors: [color(0x07071c), color(0x24102e), color(0x582346)])!.draw(in: tile, angle: 65)
  color(0xffdeec, 0.26).setStroke()
  tile.lineWidth = 9
  tile.stroke()
  c.saveGState()
  c.translateBy(x: 512, y: 512)
  c.rotate(by: 0.49)
  let orbit = NSBezierPath(ovalIn: NSRect(x: -348, y: -242, width: 696, height: 484))
  orbit.lineWidth = size <= 32 ? 64 : 48
  for blur: CGFloat in [85, 27, 0] {
    c.setShadow(offset: .zero, blur: blur * CGFloat(size) / 1024, color: color(0xff1268).cgColor)
    color(blur == 0 ? 0xff4284 : 0xff0057).setStroke()
    orbit.stroke()
  }
  color(0xffc1c9).setStroke()
  orbit.lineWidth = 10
  orbit.stroke()
  let dot = NSBezierPath(ovalIn: NSRect(x: 203, y: 121, width: 94, height: 94))
  color(0xfff1da).setFill()
  dot.fill()
  c.restoreGState()
  let play = NSBezierPath()
  play.move(to: NSPoint(x: 422, y: 384))
  play.curve(
    to: NSPoint(x: 471, y: 355), controlPoint1: NSPoint(x: 422, y: 354),
    controlPoint2: NSPoint(x: 447, y: 341))
  play.line(to: NSPoint(x: 681, y: 483))
  play.curve(
    to: NSPoint(x: 681, y: 541), controlPoint1: NSPoint(x: 705, y: 497),
    controlPoint2: NSPoint(x: 705, y: 527))
  play.line(to: NSPoint(x: 471, y: 669))
  play.curve(
    to: NSPoint(x: 422, y: 640), controlPoint1: NSPoint(x: 447, y: 683),
    controlPoint2: NSPoint(x: 422, y: 670))
  play.close()
  NSGradient(starting: color(0xffcee2), ending: .white)!.draw(in: play, angle: 90)
  return image.representation(using: .png, properties: [:])!
}
for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
    try paint(points * scale).write(to: URL(fileURLWithPath: "work/Petrova.iconset/" + name))
  }
}
