import AppKit
import SwiftUI

/// Feder nach Apples Parametern: response = Zeit bis zum Ziel in Sekunden, damping 1 = kein Überschwingen.
/// Ein neues Ziel lässt sich jederzeit setzen, Position und Tempo laufen dabei weiter.
struct Spring {
    var value: Double, velocity = 0.0, target: Double
    var response = 0.35, damping = 1.0
    init(_ value: Double) { self.value = value; target = value }

    mutating func jump(to x: Double) { value = x; target = x; velocity = 0 }
    mutating func step(_ dt: Double) {
        let w = 2 * Double.pi / response, n = max(1, Int((dt * 480).rounded(.up))), h = dt / Double(n)
        for _ in 0..<n {
            velocity += (-w * w * (value - target) - 2 * damping * w * velocity) * h
            value += velocity * h
        }
    }
    func settled(_ eps: Double) -> Bool { abs(value - target) < eps && abs(velocity) < eps * 20 }
}

enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Wo eine Bewegung auslaufen würde (exponentielles Abbremsen wie beim Scrollen).
    static func project(_ velocity: Double, rate: Double = 0.99) -> Double { velocity / 1000 * rate / (1 - rate) }
    /// Zunehmender Widerstand hinter einer Grenze.
    static func rubber(_ x: Double, _ lo: Double, _ hi: Double, _ size: Double) -> Double {
        func soft(_ over: Double) -> Double { over * size * 0.55 / (size + 0.55 * abs(over)) }
        return x < lo ? lo + soft(x - lo) : x > hi ? hi + soft(x - hi) : x
    }
    static var spring: Animation { reduced ? .easeOut(duration: 0.18) : .spring(response: 0.35, dampingFraction: 1) }
}

/// Tempo eines Zeigers aus den letzten Bewegungen.
struct Tracker {
    private var samples: [(t: Double, p: CGPoint)] = []
    mutating func start(_ p: CGPoint) { samples = [(CACurrentMediaTime(), p)] }
    mutating func add(_ p: CGPoint) {
        let now = CACurrentMediaTime()
        samples.append((now, p))
        samples.removeAll { now - $0.t > 0.1 }
    }
    var velocity: CGPoint {
        guard let a = samples.first, let b = samples.last, b.t - a.t > 0.005, CACurrentMediaTime() - b.t < 0.06 else { return .zero }
        return CGPoint(x: (b.p.x - a.p.x) / (b.t - a.t), y: (b.p.y - a.p.y) / (b.t - a.t))
    }
}

/// Bildtakt des Monitors, läuft nur während einer Bewegung.
final class Clock: NSObject {
    private var link: AnyObject?, timer: Timer?, last = 0.0
    private let tick: (Double) -> Bool          // false = fertig
    init(_ tick: @escaping (Double) -> Bool) { self.tick = tick }
    func start(in view: NSView) {
        guard link == nil, timer == nil else { return }
        last = CACurrentMediaTime()
        if #available(macOS 14, *) {
            let l = view.displayLink(target: self, selector: #selector(fire))
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            let t = Timer(timeInterval: 1 / 60, target: self, selector: #selector(fire), userInfo: nil, repeats: true)
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }
    func stop() {
        if #available(macOS 14, *) { (link as? CADisplayLink)?.invalidate() }
        timer?.invalidate()
        link = nil; timer = nil
    }
    @objc private func fire() {
        let now = CACurrentMediaTime(), dt = min(1 / 30, max(0, now - last))
        last = now
        if !tick(dt) { stop() }
    }
}

// MARK: Flächen und Knöpfe

/// Schwebende Fläche aus Systemmaterial. „Transparenz reduzieren“ macht macOS selbst deckend.
struct Floating: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    var radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(.regularMaterial, in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.5 : 0.1), lineWidth: contrast == .increased ? 1 : 0.5))
            .clipShape(shape)
            .shadow(color: .black.opacity(0.22), radius: radius, y: radius / 3)
    }
}

/// Hauptaktion: reagiert schon beim Drücken. Nur die gerade naheliegende Aktion ist farbig.
struct ActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var prominent: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(prominent ? .semibold : .medium))
            .lineLimit(1).minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, minHeight: 34)
            .padding(.horizontal, 10)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background(prominent ? Color.accentColor : Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(configuration.isPressed ? 0.15 : 0)))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed && !Motion.reduced ? 0.97 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
