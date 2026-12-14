import AppKit
import QuartzCore
import GlideCore

// The interactive graph in the Swipe Curve window: plots the curve, lets the
// user drag the Bezier handles and plays a preview of the timing.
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
        NSColor.controlBackgroundColor.setFill()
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
            line(point(0,v), point(1,v), .separatorColor)
            line(point(v,0), point(v,1), .separatorColor)
        }
        let model = DockSpring(initialSlope: 1.5 * Double(milliseconds)/1000)
        func value(_ t: Double) -> Double { apple ? model.progress(t) : controls.progress(t) }
        if !apple {
            line(point(0,0), anchor(0), .systemBlue, 1.5)
            line(point(1,1), anchor(2), .systemOrange, 1.5)
        }
        let path = NSBezierPath()
        path.move(to: point(0,0))
        for j in 1...250 {
            let t = Double(j)/250
            path.line(to: point(t,value(t)))
        }
        path.lineWidth = 3
        NSColor.labelColor.setStroke()
        path.stroke()
        for i in [0,2] where !apple {
            dot(anchor(i), .controlBackgroundColor, 9)
            dot(anchor(i), i == 0 ? .systemBlue : .systemOrange, 7)
        }
        let p = point(playhead,value(playhead))
        line(CGPoint(x: plot.minX, y: 24), CGPoint(x: plot.maxX, y: 24), .separatorColor, 3)
        let x = plot.minX + value(playhead)*plot.width
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: NSRect(x:x-14,y:16,width:28,height:16),xRadius:5,yRadius:5).fill()
        if timer != nil {
            line(point(playhead,0),p,.controlAccentColor.withAlphaComponent(0.45))
            dot(p,.controlAccentColor,5)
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
        if handle != nil { handle = nil; play() }
    }

    func play() {
        timer?.invalidate()
        started = CACurrentMediaTime()
        playhead = 0
        let ticker = Timer(timeInterval: 1.0/120, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.playhead = min(1, (CACurrentMediaTime()-self.started)*1000/Double(self.milliseconds))
                self.needsDisplay = true
                if self.playhead >= 1 { self.timer?.invalidate(); self.timer = nil }
            }
        }
        timer = ticker
        RunLoop.main.add(ticker, forMode: .common)
    }
}

// The "Edit Swipe Curve…" window.
@MainActor
final class CurvePanel: NSWindow {
    private let graph = CurveGraph(frame: NSRect(x: 22,y: 204,width: 448,height: 270))
    private let modes = NSSegmentedControl(labels: Shape.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    private let message = NSTextField(labelWithString: "")
    private let duration = NSSlider(value: 420,minValue: 180,maxValue: 900,target:nil,action:nil)
    private let readout = NSTextField(labelWithString: "")
    private var axes: [NSSlider] = []
    private var labels: [NSTextField] = []
    private var shape = Shape.apple
    private var saved = Bezier([])
    var apply: ((Shape, Bezier, Int) -> Void)?

    init() {
        super.init(contentRect: NSRect(x:0,y:0,width:492,height:542), styleMask:[.titled,.closable,.miniaturizable], backing:.buffered, defer:false)
        title = "Space Glide — Swipe Curve"
        isReleasedWhenClosed = false
        center()
        let root = contentView!
        func put(_ view: NSView, _ x: Double, _ y: Double, _ w: Double, _ h: Double) {
            view.frame = NSRect(x:x,y:y,width:w,height:h)
            root.addSubview(view)
        }
        modes.target = self
        modes.action = #selector(selectMode)
        modes.segmentDistribution = .fillEqually
        put(modes,18,490,456,30)
        root.addSubview(graph)
        graph.changed = { [weak self] curve in
            self?.saved = curve
            self?.shape = .custom
            self?.commit()
        }
        message.font = .systemFont(ofSize:12)
        message.textColor = .secondaryLabelColor
        put(message,23,176,448,19)
        for i in 0..<4 {
            let x = i < 2 ? 22.0 : 254.0
            let y = i % 2 == 0 ? 139.0 : 108.0
            let label = NSTextField(labelWithString:"")
            label.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
            label.textColor = i < 2 ? .systemBlue : .systemOrange
            put(label,x,y+2,64,19)
            labels.append(label)
            let slider = NSSlider(value:0,minValue:0,maxValue:1,target:self,action:#selector(adjustAxis(_:)))
            slider.tag = i
            slider.isContinuous = true
            slider.setAccessibilityLabel(["Start time","Start progress","End time","End progress"][i])
            put(slider,x+62,y,151,23)
            axes.append(slider)
        }
        let caption = NSTextField(labelWithString:"Duration")
        put(caption,22,65,64,20)
        duration.target = self
        duration.action = #selector(adjustDuration)
        duration.isContinuous = true
        duration.setAccessibilityLabel("Duration in milliseconds")
        put(duration,88,65,310,23)
        readout.alignment = .right
        readout.font = .monospacedDigitSystemFont(ofSize:13,weight:.medium)
        put(readout,403,65,67,20)
        put(NSButton(title:"Restore Apple-style",target:self,action:#selector(restore)),15,14,170,34)
        put(NSButton(title:"Preview",target:self,action:#selector(preview)),278,14,100,34)
        let done = NSButton(title:"Done",target:self,action:#selector(done))
        done.keyEquivalent = "\r"
        put(done,380,14,97,34)
    }

    func sync(_ selected: Shape, _ bezier: Bezier, _ ms: Int) {
        shape = selected
        saved = bezier
        duration.integerValue = ms
        modes.selectedSegment = selected.rawValue
        graph.milliseconds = ms
        graph.apple = selected == .apple
        graph.controls = selected.bezier(saved) ?? saved
        graph.needsDisplay = true
        readout.stringValue = "\(ms) ms"
        message.stringValue = graph.apple ? "The spring adapts to your swipe. Choose Custom to edit the curve." : "Drag blue for takeoff and orange for landing. X is time, Y is progress."
        for i in 0..<4 {
            axes[i].doubleValue = graph.controls.values[i]
            axes[i].isEnabled = !graph.apple
            labels[i].stringValue = ["X₁","Y₁","X₂","Y₂"][i] + (graph.apple ? "  —" : String(format:"  %.2f", axes[i].doubleValue))
        }
    }
    private func commit() {
        let ms = Int((duration.doubleValue/10).rounded())*10
        sync(shape,saved,ms)
        apply?(shape,saved,ms)
    }
    @objc private func selectMode() {
        shape = Shape(rawValue:modes.selectedSegment) ?? .apple
        commit()
        graph.play()
    }
    @objc private func adjustAxis(_ slider: NSSlider) {
        var points = graph.controls.values
        points[slider.tag] = slider.doubleValue
        saved = Bezier(points)
        shape = .custom
        commit()
        if NSApp.currentEvent?.type != .leftMouseDragged { graph.play() }
    }
    @objc private func adjustDuration() { commit() }
    @objc private func restore() { shape = .apple; commit(); graph.play() }
    @objc private func preview() { graph.play() }
    @objc private func done() { close() }
}
