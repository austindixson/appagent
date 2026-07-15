import AppKit

enum CursorOverlay {
    private static var window: NSWindow?
    private static let dotSize: CGFloat = 28
    private static var appInit: Bool = {
        NSApplication.shared.setActivationPolicy(.accessory)
        return true
    }()

    /// A short, click-through indicator. CLI actions must keep their process
    /// alive long enough to render it, so this default is deliberately bounded.
    static func show(at point: CGPoint, duration: TimeInterval = 0.20) {
        DispatchQueue.main.async {
            if window == nil {
                window = makeWindow()
            }
            let w = window!

            w.setFrameOrigin(NSPoint(
                x: point.x - dotSize / 2,
                y: point.y - dotSize / 2
            ))
            w.alphaValue = 0
            w.orderFront(nil)

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.04
                w.animator().alphaValue = 1.0
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.08
                    w.animator().alphaValue = 0
                }, completionHandler: {
                    w.orderOut(nil)
                })
            }
        }

        // Keep a short-lived CLI process alive through the visible flash and
        // fade-out, without paying the old 1.25s latency on every action.
        let deadline = Date(timeIntervalSinceNow: duration + 0.12)
        while Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
    }

    private static func makeWindow() -> NSWindow {
        let rect = NSRect(x: 0, y: 0, width: dotSize, height: dotSize)
        let w = NSWindow(
            contentRect: rect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        w.isOpaque = false
        w.backgroundColor = .clear
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow) + 1))
        w.ignoresMouseEvents = true
        w.hasShadow = false
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .transient, .ignoresCycle]
        w.contentView = DotView(frame: rect)
        return w
    }
}

private final class DotView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let cx = bounds.midX
        let cy = bounds.midY
        let radius: CGFloat = bounds.width / 2 - 3

        let ring = NSBezierPath()
        ring.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: radius,
                       startAngle: 0, endAngle: 360)
        ring.lineWidth = 3
        NSColor(red: 1.0, green: 0.25, blue: 0.25, alpha: 0.85).setStroke()
        ring.stroke()

        let dot = NSBezierPath()
        dot.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: 4,
                      startAngle: 0, endAngle: 360)
        NSColor(red: 1.0, green: 0.25, blue: 0.25, alpha: 0.95).setFill()
        dot.fill()

        let c: CGFloat = 6
        NSColor.white.withAlphaComponent(0.7).setStroke()
        let line = NSBezierPath()
        line.lineWidth = 1.5
        line.move(to: NSPoint(x: cx - c, y: cy))
        line.line(to: NSPoint(x: cx + c, y: cy))
        line.move(to: NSPoint(x: cx, y: cy - c))
        line.line(to: NSPoint(x: cx, y: cy + c))
        line.stroke()
    }
}
