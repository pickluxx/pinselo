import AppKit
import SwiftUI

struct CanvasView: NSViewRepresentable {
    let model: EditorModel
    func makeNSView(context: Context) -> CanvasNSView { CanvasNSView(model: model) }
    func updateNSView(_ view: CanvasNSView, context: Context) {}
}

/// Zeichenfläche: Zoom, Verschieben, Pinsel und Vorher/Nachher-Teiler.
final class CanvasNSView: NSView {
    private enum Drag { case none, paint(erase: Bool), light(burn: Bool), pan, split }
    private let model: EditorModel
    // Jede Bewegung läuft über Federn: jederzeit unterbrechbar, immer ab der sichtbaren Position.
    private var zoomSpring = Spring(1), xSpring = Spring(0), ySpring = Spring(0), splitSpring = Spring(0)
    private var zoom: Double { zoomSpring.value }                                       // Bildpixel -> Bildschirmpunkte
    private var origin: CGPoint { CGPoint(x: xSpring.value, y: ySpring.value) }         // linke obere Bildecke
    private lazy var clock = Clock { [weak self] in self?.advance($0) ?? false }
    private var tracker = Tracker()
    private var fitted = true
    private var split = 0.5                     // Lage des Teilers in der freien Fläche
    private var grab = 0.0                      // Abstand Zeiger zu Teiler beim Anfassen
    private var drag = Drag.none
    private var last = CGPoint(x: -1e6, y: -1e6)       // Mausposition, anfangs außerhalb
    private var spaceDown = false
    private var strokeStart: Mask?
    private var dirty: Region?
    private var settling: DispatchWorkItem?
    private let cursorRing = CAShapeLayer(), cursorShadow = CAShapeLayer(), splitLine = CAShapeLayer(), grip = CAShapeLayer(), arrows = CAShapeLayer(), core = CAShapeLayer()
    private var preview: DispatchWorkItem?      // zeigt den Pinsel in der Bildmitte, während am Regler gezogen wird

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = true
        for (shape, color, width) in [(cursorShadow, NSColor.black.withAlphaComponent(0.65), 4.5), (cursorRing, .white, 2.0), (core, NSColor.white.withAlphaComponent(0.7), 1.0), (splitLine, .white, 1.5), (grip, NSColor.black.withAlphaComponent(0.15), 0.5), (arrows, NSColor(white: 0.25, alpha: 1), 1.6)] {
            shape.fillColor = nil
            shape.strokeColor = color.cgColor
            shape.lineWidth = width
            shape.actions = ["path": NSNull(), "hidden": NSNull(), "fillColor": NSNull(), "lineDashPattern": NSNull()]
            layer?.addSublayer(shape)
        }
        for shape in [splitLine, grip] { shape.shadowOpacity = 0.35; shape.shadowRadius = 3; shape.shadowOffset = .zero }
        grip.fillColor = NSColor.white.cgColor
        arrows.lineCap = .round; arrows.lineJoin = .round
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(L(.canvas))
        model.onRedraw = { [weak self] in self?.needsDisplay = true }
        model.onViewMode = { [weak self] in self?.moveSplit(animated: true) }
        model.onNewImage = { [weak self] in self?.fit(animated: false); self?.moveSplit(animated: false); self?.window?.makeFirstResponder(self) }
        model.onBrushChange = { [weak self] in self?.previewBrush() }
        model.onFit = { [weak self] in self?.fit(animated: true) }
        model.onZoom = { [weak self] in self?.zoomStep($0) }
        model.onActualSize = { [weak self] in
            guard let self else { return }
            self.zoom(by: 1 / self.density / self.zoom, at: CGPoint(x: self.open.midX, y: self.open.midY), animated: true)
        }
    }
    required init?(coder: NSCoder) { fatalError("nicht verwendet") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    private var density: CGFloat { window?.backingScaleFactor ?? 2 }
    private var image: PixelImage? { model.editor?.original }
    /// Fläche, die weder Titelleiste noch schwebende Bedienelemente verdecken.
    private var open: CGRect {
        let top = max(0, bounds.height - (window?.contentLayoutRect.height ?? bounds.height))
        return CGRect(x: 0, y: top, width: max(1, bounds.width - Layout.right), height: max(1, bounds.height - top - Layout.bottom))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        if fitted { fit(animated: false) } else { settle(animated: false) }
        moveSplit(animated: false)
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if fitted { fit(animated: false) } else { settle(animated: false) }
        moveSplit(animated: false)
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { clock.stop() } }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    // MARK: Bewegung

    private func advance(_ dt: Double) -> Bool {
        zoomSpring.step(dt); xSpring.step(dt); ySpring.step(dt); splitSpring.step(dt)
        let camera = zoomSpring.settled(zoomSpring.target * 1e-4) && xSpring.settled(0.05) && ySpring.settled(0.05)
        if camera { zoomSpring.jump(to: zoomSpring.target); xSpring.jump(to: xSpring.target); ySpring.jump(to: ySpring.target) }
        let line = splitSpring.settled(0.1)
        if line { splitSpring.jump(to: splitSpring.target) }
        viewChanged()
        return !(camera && line)
    }

    /// Neues Ziel für die Ansicht. Ohne Animation (oder bei „Bewegung reduzieren“) sofort.
    private func aim(zoom z: Double, _ p: CGPoint, animated: Bool, velocity: CGPoint? = nil, damping: Double = 1) {
        guard animated, !Motion.reduced, window != nil else {
            zoomSpring.jump(to: z); xSpring.jump(to: p.x); ySpring.jump(to: p.y)
            return viewChanged()
        }
        zoomSpring.target = z; xSpring.target = p.x; ySpring.target = p.y
        xSpring.damping = damping; ySpring.damping = damping
        if let velocity { xSpring.velocity = velocity.x; ySpring.velocity = velocity.y }
        clock.start(in: self)
    }
    /// Anfassen hält eine laufende Bewegung an der sichtbaren Stelle an.
    private func hold() { zoomSpring.jump(to: zoom); xSpring.jump(to: origin.x); ySpring.jump(to: origin.y) }

    private func limits(_ z: Double) -> (x: ClosedRange<Double>, y: ClosedRange<Double>) {
        guard let image else { return (0...0, 0...0) }
        let w = Double(image.width) * z, h = Double(image.height) * z, r = open, keep = 80.0
        func range(_ lo: Double, _ size: Double, _ content: Double) -> ClosedRange<Double> {
            let a = lo + keep - content, b = lo + size - keep
            return min(a, b)...max(a, b)
        }
        return (range(r.minX, r.width, w), range(r.minY, r.height, h))
    }
    private func clamped(_ p: CGPoint, _ z: Double) -> CGPoint {
        let l = limits(z)
        return CGPoint(x: min(l.x.upperBound, max(l.x.lowerBound, p.x)), y: min(l.y.upperBound, max(l.y.lowerBound, p.y)))
    }
    /// Zurück in den erlaubten Bereich, falls hinter eine Grenze gezogen.
    private func settle(animated: Bool) {
        guard image != nil else { return }
        if zoom < lowest * 0.999 { fit(animated: animated) } else { aim(zoom: zoom, clamped(origin, zoom), animated: animated) }
    }

    /// „Nachher“ und „Vorher“ sind die Endlagen des Teilers: Er kommt vom Rand und geht dorthin zurück.
    private func moveSplit(animated: Bool, velocity: Double = 0) {
        let r = open
        let x = model.viewMode == .split ? r.minX + r.width * split : model.viewMode == .before ? bounds.width + 20 : -20
        if animated, !Motion.reduced, window != nil {
            splitSpring.target = x
            splitSpring.damping = abs(velocity) > 200 ? 0.8 : 1
            if velocity != 0 { splitSpring.velocity = velocity }
            clock.start(in: self)
        } else { splitSpring.jump(to: x) }
        needsDisplay = true
    }

    // MARK: Zeichnen

    override func updateLayer() {
        let s = density
        layer?.contentsScale = s
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        layer?.backgroundColor = NSColor(white: dark ? 0.11 : 0.92, alpha: 1).cgColor      // neutral, verfälscht keine Bildfarben
        guard let renderer = model.renderer else { return }
        let w = Int(bounds.width * s), h = Int(bounds.height * s)
        let sx = splitSpring.value, x = min(w, max(0, Int(sx * s)))
        layer?.contents = renderer.render(width: w, height: h, scale: zoom * s, originX: origin.x * s, originY: origin.y * s,
                                          split: x, showMask: model.tool != .light)
        for shape in [splitLine, grip, arrows] { shape.isHidden = sx < -15 || sx > bounds.width + 15 }
        let line = CGMutablePath(), tips = CGMutablePath(), y = open.midY
        line.move(to: CGPoint(x: sx, y: 0))
        line.addLine(to: CGPoint(x: sx, y: bounds.height))
        splitLine.path = line
        grip.path = CGPath(ellipseIn: CGRect(x: sx - 14, y: y - 14, width: 28, height: 28), transform: nil)
        for side in [-1.0, 1.0] {
            tips.move(to: CGPoint(x: sx + side * 3.5, y: y - 4))
            tips.addLine(to: CGPoint(x: sx + side * 7.5, y: y))
            tips.addLine(to: CGPoint(x: sx + side * 3.5, y: y + 4))
        }
        arrows.path = tips
        updateRing()
    }

    private func previewBrush() {
        preview?.cancel()
        let end = DispatchWorkItem { [weak self] in self?.preview = nil; self?.updateRing() }
        preview = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: end)
        updateRing()
    }

    /// Ring = Pinselgröße, Füllung = Markierungsfarbe, innerer Ring = voll deckender Kern.
    /// Beim Radieren gestrichelt und ohne Füllung.
    private func updateRing() {
        let over = open.contains(last) && !spaceDown && !nearSplit(last)
        let p = over ? last : CGPoint(x: open.midX, y: open.midY)
        let show = model.editor != nil && model.viewMode != .before && (over ? model.canPaint : preview != nil)
        let r = max(3, model.brush.radius * zoom), inner = r * (1 - model.brush.softness)
        var erase = model.brush.erasing
        if model.isLive { erase = !model.correctionAdds }
        if case .paint(let now) = drag { erase = model.isLive ? now == model.correctionAdds : now } else if over, NSEvent.modifierFlags.contains(.option) { erase.toggle() }
        if model.tool == .light {
            erase = model.burning
            if case .light(let now) = drag { erase = now } else if over, NSEvent.modifierFlags.contains(.option) { erase.toggle() }
        }
        for shape in [cursorRing, cursorShadow] {
            shape.isHidden = !show
            shape.path = CGPath(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r), transform: nil)
        }
        core.isHidden = !show || model.brush.softness < 0.05 || r < 14
        core.path = CGPath(ellipseIn: CGRect(x: p.x - inner, y: p.y - inner, width: 2 * inner, height: 2 * inner), transform: nil)
        core.lineDashPattern = [2, 3]
        cursorRing.lineDashPattern = erase ? [6, 4] : nil
        var painting = false
        if case .paint = drag { painting = true }
        if case .light = drag { painting = true }
        cursorRing.fillColor = erase || painting ? nil
            : CGColor(srgbRed: Double(Mask.tint.0) / 255, green: Double(Mask.tint.1) / 255, blue: Double(Mask.tint.2) / 255, alpha: 0.28)
        // Dodge & Burn: helle Füllung hellt auf, dunkle dunkelt ab.
        if model.tool == .light {
            cursorRing.lineDashPattern = nil
            cursorRing.fillColor = painting ? nil : CGColor(gray: erase ? 0 : 1, alpha: 0.3)
        }
    }
    override func flagsChanged(with e: NSEvent) { super.flagsChanged(with: e); updateRing() }

    // MARK: Ansicht

    private var lowest: Double {
        guard let image else { return 0.005 }
        let r = open
        return max(0.001, min((r.width - 32) / Double(image.width), (r.height - 32) / Double(image.height), 1 / density))
    }
    func fit(animated: Bool) {
        guard let image, open.width > 40, open.height > 40 else { return }
        let z = lowest, r = open
        fitted = true
        aim(zoom: z, CGPoint(x: r.midX - Double(image.width) * z / 2, y: r.midY - Double(image.height) * z / 2), animated: animated)
    }
    /// pinch: Unterhalb der Einpass-Größe gibt das Bild nur zäh nach und federt beim Loslassen zurück.
    func zoom(by factor: Double, at p: CGPoint, animated: Bool = false, pinch: Bool = false) {
        guard image != nil else { return }
        let low = lowest
        var new = min(32, zoom * factor)
        if new < low { new = pinch ? (zoom < low ? zoom * pow(factor, 0.35) : low * pow(new / low, 0.35)) : low }
        let k = new / zoom
        fitted = false
        aim(zoom: new, CGPoint(x: p.x - (p.x - origin.x) * k, y: p.y - (p.y - origin.y) * k), animated: animated)
    }
    /// Tastatur: zoomt um die Bildmitte. Schnelle Anschläge summieren sich, auch während der Bewegung.
    private func zoomStep(_ factor: Double) {
        guard image != nil else { return }
        let old = zoomSpring.target, new = min(32, old * factor), k = new / old, c = CGPoint(x: open.midX, y: open.midY)
        if new <= lowest { return fit(animated: true) }
        fitted = false
        aim(zoom: new, CGPoint(x: c.x - (c.x - xSpring.target) * k, y: c.y - (c.y - ySpring.target) * k), animated: true)
    }
    private func pan(_ dx: Double, _ dy: Double) {
        let l = limits(zoom), o = origin
        // Hinter der Grenze folgt das Bild dem Finger immer weniger.
        func give(_ v: Double, _ d: Double, _ r: ClosedRange<Double>) -> Double {
            let over = v + d < r.lowerBound && d < 0 ? r.lowerBound - v : v + d > r.upperBound && d > 0 ? v - r.upperBound : -1
            return over < 0 ? d : d * 0.55 / pow(1 + 0.55 * over / 300, 2)
        }
        fitted = false
        aim(zoom: zoom, CGPoint(x: o.x + give(o.x, dx, l.x), y: o.y + give(o.y, dy, l.y)), animated: false)
    }
    private func viewChanged() {
        let percent = zoom * density * 100
        DispatchQueue.main.async { [model] in if abs(model.zoomPercent - percent) > 0.01 { model.zoomPercent = percent } }
        needsDisplay = true
    }
    func toImage(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - origin.x) / zoom, y: (p.y - origin.y) / zoom) }
    private func nearSplit(_ p: CGPoint) -> Bool { model.viewMode == .split && (abs(p.x - splitSpring.value) < 10 || hypot(p.x - splitSpring.value, p.y - open.midY) < 24) }

    // MARK: Eingabe

    override func mouseDown(with e: NSEvent) { begin(e, eraseButton: false) }
    override func rightMouseDown(with e: NSEvent) { begin(e, eraseButton: true) }
    override func otherMouseDown(with e: NSEvent) { last = convert(e.locationInWindow, from: nil); startPan() }
    override func mouseDragged(with e: NSEvent) { move(e) }
    override func rightMouseDragged(with e: NSEvent) { move(e) }
    override func otherMouseDragged(with e: NSEvent) { move(e) }
    override func mouseUp(with e: NSEvent) { end() }
    override func rightMouseUp(with e: NSEvent) { end() }
    override func otherMouseUp(with e: NSEvent) { end() }
    override func mouseMoved(with e: NSEvent) {
        last = convert(e.locationInWindow, from: nil)
        updateRing()
        (nearSplit(last) ? NSCursor.resizeLeftRight : spaceDown ? .openHand : cursorRing.isHidden ? .arrow : .crosshair).set()
    }
    override func mouseExited(with e: NSEvent) {
        last = CGPoint(x: -1e6, y: -1e6)
        updateRing()
        NSCursor.arrow.set()
    }

    private func begin(_ e: NSEvent, eraseButton: Bool) {
        window?.makeFirstResponder(self)
        last = convert(e.locationInWindow, from: nil)
        if spaceDown { startPan() } else if nearSplit(last) {
            drag = .split
            splitSpring.jump(to: splitSpring.value)
            grab = last.x - splitSpring.value
            tracker.start(last)
        } else if model.tool == .light {
            guard model.canPaint, model.viewMode != .before, let cover = model.lightBegan() else { return }
            drag = .light(burn: model.burning != (eraseButton || e.modifierFlags.contains(.option)))
            coverage = cover
            shade(from: last, to: last)
        } else if model.canPaint, model.viewMode != .before {
            let other = eraseButton || e.modifierFlags.contains(.option)
            let erase = model.isLive ? other : (model.brush.erasing != other)
            drag = .paint(erase: erase)
            strokeStart = model.mask.copy()
            dirty = nil
            dab(last, erase)
            needsDisplay = true
        }
    }
    private func startPan() {
        drag = .pan
        hold()
        tracker.start(last)
        NSCursor.closedHand.set()
    }
    private var coverage: Mask?
    /// Dodge & Burn: Strichstück auftragen und gleich im Bild zeigen.
    private func shade(from a: CGPoint, to b: CGPoint) {
        guard case .light(let burn) = drag, let coverage else { return }
        let steps = max(1, Int((hypot(b.x - a.x, b.y - a.y) / zoom / max(1, model.brush.radius * 0.1)).rounded(.up)))
        var area: Region?
        for i in 1...steps {
            let t = Double(i) / Double(steps), q = toImage(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            if let r = model.brush.dab(coverage, q.x, q.y, erase: false) { area = area?.union(r) ?? r }
        }
        if let area { model.lightPainted(area, burn: burn) }
        needsDisplay = true
    }
    private func dab(_ p: CGPoint, _ erase: Bool) {
        let q = toImage(p)
        // Der Korrekturpinsel zeichnet immer auf, ob er zurücknimmt oder aufträgt, entscheidet das Modell.
        if let r = model.brush.dab(model.mask, q.x, q.y, erase: erase && !model.isLive) { dirty = dirty?.union(r) ?? r }
    }
    private func move(_ e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        switch drag {
        case .none: break
        case .pan: tracker.add(p); pan(p.x - last.x, p.y - last.y)
        case .split:
            tracker.add(p)
            let r = open, old = splitSpring.value, x = Motion.rubber(p.x - grab, r.minX + 24, r.maxX - 24, r.width)
            splitSpring.jump(to: x)
            if (old - r.midX) * (x - r.midX) < 0 { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            needsDisplay = true
        case .light: shade(from: last, to: p)
        case .paint(let erase):
            let distance = hypot(p.x - last.x, p.y - last.y) * 1 / zoom
            let steps = max(1, Int((distance / max(1, model.brush.radius * 0.15)).rounded(.up)))
            for i in 1...steps {
                let t = Double(i) / Double(steps)
                dab(CGPoint(x: last.x + (p.x - last.x) * t, y: last.y + (p.y - last.y) * t), erase)
            }
            needsDisplay = true
        }
        last = p
        updateRing()
    }
    private func end() {
        if case .paint(let erase) = drag, let start = strokeStart, let dirty { model.strokeEnded(dirty, before: start.extract(dirty), erase: erase) }
        let v = tracker.velocity
        switch drag {
        case .light: model.lightEnded(); coverage = nil
        case .pan:
            // Schwung mitnehmen: dorthin auslaufen, wohin die Bewegung zeigt.
            let goal = clamped(CGPoint(x: origin.x + Motion.project(v.x), y: origin.y + Motion.project(v.y)), zoom)
            aim(zoom: zoom, goal, animated: true, velocity: v)
            NSCursor.openHand.set()
        case .split:
            let r = open, x = min(r.maxX - 24, max(r.minX + 24, splitSpring.value + Motion.project(v.x)))
            split = (x - r.minX) / r.width
            moveSplit(animated: true, velocity: v.x)
        default: break
        }
        strokeStart = nil
        drag = .none
        updateRing()
    }

    override func scrollWheel(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if e.modifierFlags.contains(.command) || !e.hasPreciseScrollingDeltas {
            zoom(by: pow(e.hasPreciseScrollingDeltas ? 1.01 : 1.1, e.scrollingDeltaY), at: p)
        } else {
            if e.phase == .began { hold() }
            pan(e.scrollingDeltaX, e.scrollingDeltaY)
            // Nach dem Loslassen kommen noch Schwung-Ereignisse. Erst danach zurückfedern.
            settling?.cancel()
            if !e.momentumPhase.isDisjoint(with: [.ended, .cancelled]) { settle(animated: true) } else if e.phase == .ended || e.phase == .cancelled {
                let later = DispatchWorkItem { [weak self] in self?.settle(animated: true) }
                settling = later
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: later)
            }
        }
    }
    override func magnify(with e: NSEvent) {
        zoom(by: max(0.2, 1 + e.magnification), at: convert(e.locationInWindow, from: nil), pinch: true)
        if e.phase == .ended || e.phase == .cancelled { settle(animated: true) }
    }
    override func smartMagnify(with e: NSEvent) {       // Doppeltipp mit zwei Fingern
        if fitted { zoom(by: 1 / density / zoom, at: convert(e.locationInWindow, from: nil), animated: true) } else { fit(animated: true) }
    }

    override func keyDown(with e: NSEvent) {
        switch e.charactersIgnoringModifiers {
        case " ": spaceDown = true; updateRing()
        case ",", "[": model.brush.radius = max(1, model.brush.radius / 1.2)
        case ".", "]": model.brush.radius = min(model.maxBrush, model.brush.radius * 1.2)
        case ";", "<", "{": model.brush.softness = max(0, model.brush.softness - 0.1)
        case ":", ">", "}": model.brush.softness = min(1, model.brush.softness + 0.1)
        case "o": if model.ready { model.tool = .light }
        case "x" where model.tool == .light: model.burning.toggle()
        case "b" where model.tool == .light: model.burning = false
        case "e" where model.tool == .light: model.burning = true
        case "x": if model.isLive { model.correctionAdds.toggle() } else { model.brush.erasing.toggle(); model.healing = false }
        case "b": if model.isLive { model.correctionAdds = true } else { model.brush.erasing = false; model.healing = false }
        case "e": if model.isLive { model.correctionAdds = false } else { model.brush.erasing = true; model.healing = false }
        case "j": guard model.ready else { return }; model.skinTool = false; model.brush.erasing = false; model.healing = true
        case "\u{1b}": model.cancelWork()
        case "y": model.viewMode = ViewMode(rawValue: (model.viewMode.rawValue + 1) % 3)!
        case "\r": model.runTool()
        default: super.keyDown(with: e)
        }
    }
    override func keyUp(with e: NSEvent) {
        if e.charactersIgnoringModifiers == " " { spaceDown = false; updateRing() } else { super.keyUp(with: e) }
    }
    override func resignFirstResponder() -> Bool { spaceDown = false; return true }
}
