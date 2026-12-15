import AppKit
import QuartzCore
import GlideCore

// The interactive graph in the Settings window's Curve tab: plots the curve,
// lets the user drag the Bezier handles and plays a preview of the timing.
@MainActor
final class CurveGraph: NSView {
    var controls = Bezier([])
    var apple = true
    var milliseconds = 420
    var changed: ((Bezier) -> Void)?
    private var handle: Int?
    private var timer: Timer?
    private var started = 0.0
    private var playhead = 0.0
    private var plot: CGRect { CGRect(x: 23, y: 60, width: bounds.width - 46, height: bounds.height - 88) }
    private func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: plot.minX + x * plot.width, y: plot.minY + y * plot.height)
    }
    private func anchor(_ i: Int) -> CGPoint { point(controls.values[i], controls.values[i+1]) }

    override func draw(_ dirtyRect: NSRect) {
        let sky = NSColor(srgbRed: 0.08, green: 0.10, blue: 0.22, alpha: 1)
        let grid = NSColor.white.withAlphaComponent(0.15)
        let mint = NSColor(srgbRed: 0.40, green: 0.96, blue: 0.84, alpha: 1)
        let start = NSColor.systemCyan
        let end = NSColor.systemOrange
        sky.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14).fill()
        func line(_ a: CGPoint, _ b: CGPoint, _ color: NSColor, _ width: CGFloat = 1) {
            let path = NSBezierPath()
            color.setStroke()
            path.lineWidth = width
            path.move(to: a)
            path.line(to: b)
            path.stroke()
        }
        func dot(_ p: CGPoint, _ color: NSColor, _ r: Double) {
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: p.x-r, y: p.y-r, width: 2*r, height: 2*r)).fill()
        }
        for i in 0...4 {
            let v = Double(i)/4
            line(point(0,v), point(1,v), grid)
            line(point(v,0), point(v,1), grid)
        }
        let model = DockSpring(initialSlope: 1.5 * Double(milliseconds)/1000)
        func value(_ t: Double) -> Double { apple ? model.progress(t) : controls.progress(t) }
        if !apple {
            line(point(0,0), anchor(0), start, 1.5)
            line(point(1,1), anchor(2), end, 1.5)
        }
        let path = NSBezierPath()
        path.move(to: point(0,0))
        for j in 1...250 {
            let t = Double(j)/250
            path.line(to: point(t,value(t)))
        }
        path.lineWidth = 3
        let area = NSBezierPath()
        area.append(path)
        area.line(to: point(1,0))
        area.close()
        mint.withAlphaComponent(0.08).setFill()
        area.fill()
        mint.setStroke()
        path.stroke()
        for i in [0,2] where !apple {
            dot(anchor(i), sky, 9)
            dot(anchor(i), i == 0 ? start : end, 7)
        }
        let p = point(playhead,value(playhead))
        line(CGPoint(x: plot.minX, y: 24), CGPoint(x: plot.maxX, y: 24), grid, 3)
        let x = plot.minX + value(playhead)*plot.width
        line(CGPoint(x: plot.minX, y: 24), CGPoint(x: x, y: 24), mint, 2)
        Glider.image.draw(in: CGRect(x: x-20, y: 12, width: 40, height: 24))
        if timer != nil {
            line(point(playhead,0),p,mint.withAlphaComponent(0.6))
            dot(p,.white,5)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard !apple else { return }
        let p = convert(event.locationInWindow, from: nil)
        func distance(_ i: Int) -> CGFloat { hypot(anchor(i).x-p.x,anchor(i).y-p.y) }
        let nearest = distance(0) < distance(2) ? 0 : 2
        handle = distance(nearest) < 19 ? nearest : nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let i = handle else { return }
        let p = convert(event.locationInWindow, from: nil)
        var v = controls.values
        v[i] = min(1,max(0,(p.x-plot.minX)/plot.width))
        v[i+1] = min(1,max(0,(p.y-plot.minY)/plot.height))
        changed?(Bezier(v))
    }

    override func mouseUp(with event: NSEvent) {
        if handle != nil {
            handle = nil
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { play() }
        }
    }

    func play() {
        timer?.invalidate()
        started = CACurrentMediaTime()
        playhead = 0
        let ticker = Timer(timeInterval: 1.0/120, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated {
                self.playhead = min(1, (CACurrentMediaTime()-self.started)*1000/Double(self.milliseconds))
                self.needsDisplay = true
                if self.playhead >= 1 { self.timer?.invalidate(); self.timer = nil }
            }
        }
        timer = ticker
        RunLoop.main.add(ticker, forMode: .common)
    }
}
