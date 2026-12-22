import AppKit

for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let n = size * scale
    let image = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
    let box = NSBezierPath(
      roundedRect: NSRect(x: 55, y: 55, width: 914, height: 914), xRadius: 215, yRadius: 215)
    NSGradient(
      starting: NSColor(white: 0.06, alpha: 1),
      ending: NSColor(red: 0.22, green: 0.21, blue: 0.26, alpha: 1))!.draw(in: box, angle: 75)
    NSColor(white: 1, alpha: 0.24).setStroke()
    box.lineWidth = 9
    box.stroke()
    for i in 0...2 {
      let path = NSBezierPath()
      let x = CGFloat(210 + i * 118)
      path.move(to: NSPoint(x: x, y: 265))
      path.line(to: NSPoint(x: x, y: 520))
      path.curve(
        to: NSPoint(x: x + 368, y: 520), controlPoint1: NSPoint(x: x, y: 845),
        controlPoint2: NSPoint(x: x + 368, y: 845))
      path.line(to: NSPoint(x: x + 368, y: 265))
      path.lineCapStyle = .round
      path.lineWidth = 66
      NSColor(red: 1, green: 0.55 + CGFloat(i) * 0.12, blue: 0.32 + CGFloat(i) * 0.13, alpha: 0.92)
        .setStroke()
      path.stroke()
    }
    let name = "build/AppIcon.iconset/icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
    try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name))
  }
}
