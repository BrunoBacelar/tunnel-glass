import AppKit

enum MenuIcon {
  static let image: NSImage = {
    let image = NSImage(size: NSSize(width: 19, height: 18), flipped: false) { _ in
      NSColor.black.setStroke()
      for offset in [0, 3, 6] {
        let x = CGFloat(offset) + 2
        let arch = NSBezierPath()
        arch.move(to: NSPoint(x: x, y: 3))
        arch.line(to: NSPoint(x: x, y: 9))
        arch.curve(to: NSPoint(x: x + 9, y: 9),
                   controlPoint1: NSPoint(x: x, y: 17),
                   controlPoint2: NSPoint(x: x + 9, y: 17))
        arch.line(to: NSPoint(x: x + 9, y: 3))
        arch.lineCapStyle = .round
        arch.lineWidth = 1.65
        arch.stroke()
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "Tunnel Glass"
    return image
  }()
}
