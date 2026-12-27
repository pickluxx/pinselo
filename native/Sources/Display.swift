import CoreGraphics
import Foundation

/// 8-Bit-Kopie mit halbierten Stufen. Beim Herauszoomen wird nur die passende Stufe gelesen.
final class Pyramid {
    struct Level { let width: Int, height: Int, data: UnsafeMutablePointer<UInt8> }   // RGBX
    private(set) var levels: [Level] = []
    private let alpha: Mask?

    init(_ image: PixelImage) {
        alpha = image.alpha
        var (w, h) = (image.width, image.height)
        while true {
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: w * h * 4)
            p.initialize(repeating: 255, count: w * h * 4)
            levels.append(Level(width: w, height: h, data: p))
            if max(w, h) <= 1024 || min(w, h) < 4 { break }
            w /= 2; h /= 2
        }
        update(image, image.bounds, selection: nil, original: nil)
    }
    deinit { levels.forEach { $0.data.deallocate() } }

    /// Mit Auswahl zeigt die Anzeige dieselbe Mischung, die Photoshop später berechnet.
    func update(_ image: PixelImage, _ r: Region, selection: Mask?, original: PixelImage?) {
        let top = levels[0], cell = max(8, max(top.width, top.height) / 150)
        DispatchQueue.concurrentPerform(iterations: r.height) { row in
            let y = r.y0 + row
            for x in r.x0..<r.x1 {
                let s = image.at(x, y), d = top.data + (y * top.width + x) * 4
                for c in 0..<3 {
                    var v = Float(s[c])
                    if let selection, let original {
                        let o = Float(original.at(x, y)[c])
                        v = o + (v - o) * Float(selection.row(y)[x]) / 255
                    }
                    v /= 257
                    if let alpha {
                        let a = Float(alpha.row(y)[x]) / 255
                        v = v * a + ((x / cell + y / cell) % 2 == 0 ? 62 : 90) * (1 - a)
                    }
                    d[c] = UInt8(v + 0.5)
                }
            }
        }
        var q = r
        for i in 1..<max(1, levels.count) where i < levels.count {
            let a = levels[i - 1], b = levels[i]
            q = Region(x0: q.x0 / 2, y0: q.y0 / 2, x1: min(b.width, (q.x1 + 1) / 2), y1: min(b.height, (q.y1 + 1) / 2))
            if q.isEmpty { return }
            DispatchQueue.concurrentPerform(iterations: q.height) { row in
                let y = q.y0 + row
                for x in q.x0..<q.x1 {
                    let s = a.data + (y * 2 * a.width + x * 2) * 4, t = s + a.width * 4, d = b.data + (y * b.width + x) * 4
                    for c in 0..<3 { d[c] = UInt8((Int(s[c]) + Int(s[c + 4]) + Int(t[c]) + Int(t[c + 4]) + 2) / 4) }
                }
            }
        }
    }
}

/// Setzt den sichtbaren Ausschnitt zusammen: Bild, Teiler, Maske und Auswahl.
struct Renderer {
    var before: Pyramid, after: Pyramid
    var mask: Mask, selection: Mask?
    var colorSpace: CGColorSpace

    /// scale: Bildschirmpixel je Bildpixel, origin: Lage der linken oberen Bildecke in Bildschirmpixeln.
    /// split: links davon erscheint „Vorher“.
    func render(width: Int, height: Int, scale: Double, originX: Double, originY: Double, split: Int, showMask: Bool) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        var bytes = Data(count: width * height * 4)
        let level = scale >= 1 ? 0 : min(before.levels.count - 1, Int(log2(1 / scale)))
        let full = before.levels[0], lb = before.levels[level], la = after.levels[level]
        let factor = Double(1 << level), smooth = scale < 2
        let near = max(1, Int((1.6 / scale).rounded()))         // Strichstärke der Kontur in Bildpixeln
        bytes.withUnsafeMutableBytes { raw in
            let out = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            DispatchQueue.concurrentPerform(iterations: height) { py in
                let d0 = out + py * width * 4
                let iy = (Double(py) + 0.5 - originY) / scale
                let inside = iy >= 0 && iy < Double(full.height)
                for px in 0..<width {
                    let d = d0 + px * 4
                    let ix = (Double(px) + 0.5 - originX) / scale
                    d[3] = 255
                    guard inside, ix >= 0, ix < Double(full.width) else { d[3] = 0; continue }     // durchsichtig: Hintergrund des Canvas
                    let l = px < split ? lb : la
                    let u = max(0, ix / factor - 0.5), v = max(0, iy / factor - 0.5)
                    if smooth {
                        let x0 = min(Int(u), l.width - 1), y0 = min(Int(v), l.height - 1)
                        let x1 = min(x0 + 1, l.width - 1), y1 = min(y0 + 1, l.height - 1)
                        let fx = Int((u - Double(x0)) * 256), fy = Int((v - Double(y0)) * 256)
                        let gx = min(fx, 256), gy = min(fy, 256)
                        let a = l.data + (y0 * l.width + x0) * 4, b = l.data + (y0 * l.width + x1) * 4
                        let c = l.data + (y1 * l.width + x0) * 4, e = l.data + (y1 * l.width + x1) * 4
                        for k in 0..<3 {
                            let t = Int(a[k]) * (256 - gx) + Int(b[k]) * gx, w = Int(c[k]) * (256 - gx) + Int(e[k]) * gx
                            d[k] = UInt8((t * (256 - gy) + w * gy) >> 16)
                        }
                    } else {
                        let s = l.data + (min(Int(iy), l.height - 1) * l.width + min(Int(ix), l.width - 1)) * 4
                        d[0] = s[0]; d[1] = s[1]; d[2] = s[2]
                    }
                    if px >= split, showMask || selection != nil {
                        let at = Int(iy) * full.width + Int(ix)
                        if let selection, selection.data[at] == 0 {         // hier wirkt nichts
                            for k in 0..<3 { d[k] = UInt8(Int(d[k]) * 145 / 255) }
                        } else if showMask {
                            let x = Int(ix), y = Int(iy), w = full.width, own = mask.data[at], inside = own > 110
                            let l = mask.data[at - min(near, x)] > 110, r = mask.data[at + min(near, w - 1 - x)] > 110
                            let t = mask.data[at - min(near, y) * w] > 110, b = mask.data[at + min(near, full.height - 1 - y) * w] > 110
                            if inside, !(l && r && t && b) {            // heller Rand, außen dunkel: auf jedem Motiv sichtbar
                                d[0] = 255; d[1] = 255; d[2] = 255
                            } else if !inside, l || r || t || b {
                                for k in 0..<3 { d[k] = UInt8(Int(d[k]) * 70 / 255) }
                            } else if own > 0 {
                                let m = Int(own) * 140 / 255
                                d[0] = UInt8((Int(d[0]) * (255 - m) + Mask.tint.0 * m) / 255)
                                d[1] = UInt8((Int(d[1]) * (255 - m) + Mask.tint.1 * m) / 255)
                                d[2] = UInt8((Int(d[2]) * (255 - m) + Mask.tint.2 * m) / 255)
                            }
                        }
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        // Mit dem Farbraum des Bildes markiert: macOS rechnet auf den Monitor um.
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

extension Mask {
    /// Markierungsfarbe. Türkis kommt in Haut, Haar und den meisten Motiven nicht vor.
    static let tint = (0, 200, 235)
}

/// Runder Pinsel mit weichem Rand.
struct Brush: Equatable {
    var radius = 30.0
    var softness = 0.4          // 0…1
    var erasing = false

    /// Setzt einen Tupfer und liefert den berührten Bereich.
    @discardableResult
    func dab(_ mask: Mask, _ cx: Double, _ cy: Double, erase: Bool) -> Region? {
        let r = radius + 1
        let area = Region(x0: max(0, Int(cx - r)), y0: max(0, Int(cy - r)),
                          x1: min(mask.width, Int(cx + r) + 1), y1: min(mask.height, Int(cy + r) + 1))
        if cx + r < 0 || cy + r < 0 || area.isEmpty { return nil }
        let edge = max(softness * radius, 1)
        // Kleine Tupfer ohne den Aufwand für mehrere Kerne.
        let bands = area.height > 128 ? 16 : 1
        DispatchQueue.concurrentPerform(iterations: bands) { band in
          for y in area.y0 + area.height * band / bands..<area.y0 + area.height * (band + 1) / bands {
            let row = mask.row(y), dy = Double(y) + 0.5 - cy
            for x in area.x0..<area.x1 {
                let dx = Double(x) + 0.5 - cx
                let t = min(1, max(0, (radius - (dx * dx + dy * dy).squareRoot()) / edge + (softness == 0 ? 0.5 : 0)))
                if t == 0 { continue }
                let v = UInt8(t * t * (3 - 2 * t) * 255 + 0.5)
                row[x] = erase ? min(row[x], 255 - v) : max(row[x], v)
            }
          }
        }
        return area
    }
}
