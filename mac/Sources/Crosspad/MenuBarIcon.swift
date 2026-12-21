import AppKit

/// A keyboard with a pointer leaving it: the same drawing as the tablet's quick settings tile
/// (`android/res/drawable/ic_crosspad_tile.xml`), on the same 24 x 24 grid. Change both together.
enum MenuBarIcon {
    private static let grid: CGFloat = 24
    private static let lineWidth: CGFloat = 1.9
    private static let keyRadius: CGFloat = 1.15
    private static let keys = [(6.0, 8.8), (10.0, 8.8), (14.0, 8.8), (18.0, 8.8), (6.0, 12.6), (10.0, 12.6)]

    /// A template image, so macOS tints it for light, dark and dimmed menu bars.
    static func image(pointSize: CGFloat = 19) -> NSImage {
        let image = NSImage(size: NSSize(width: pointSize, height: pointSize), flipped: true) { rect in
            let scale = NSAffineTransform()
            scale.scale(by: rect.width / grid)
            scale.concat()
            NSColor.black.set()
            keyboard.stroke()
            for (x, y) in keys {
                NSBezierPath(ovalIn: NSRect(
                    x: x - keyRadius, y: y - keyRadius, width: keyRadius * 2, height: keyRadius * 2)).fill()
            }
            pointer.fill()
            pointer.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Crosspad"
        return image
    }

    /// The outline stays open at the bottom right, where the pointer comes out.
    private static var keyboard: NSBezierPath {
        let path = NSBezierPath()
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.move(to: NSPoint(x: 11, y: 17))
        path.appendArc(from: NSPoint(x: 2, y: 17), to: NSPoint(x: 2, y: 5), radius: 2.5)
        path.appendArc(from: NSPoint(x: 2, y: 5), to: NSPoint(x: 22, y: 5), radius: 2.5)
        path.appendArc(from: NSPoint(x: 22, y: 5), to: NSPoint(x: 22, y: 17), radius: 2.5)
        path.line(to: NSPoint(x: 22, y: 10.5))
        return path
    }

    private static var pointer: NSBezierPath {
        let path = NSBezierPath()
        path.lineWidth = 1.2
        path.lineJoinStyle = .round
        path.move(to: NSPoint(x: 13.8, y: 12.4))
        path.line(to: NSPoint(x: 22, y: 15.6))
        path.line(to: NSPoint(x: 18.4, y: 17.2))
        path.line(to: NSPoint(x: 16.8, y: 20.9))
        path.close()
        return path
    }
}
