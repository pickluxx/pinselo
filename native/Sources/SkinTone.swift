import CoreGraphics
import Foundation
import Vision

/// Hautton der abgebildeten Personen, gemessen an ihren Gesichtern. Ein fester Farbbereich für „Haut“ passt weder zu
/// jeder Hautfarbe noch zu jedem Licht und hält auch braune Wände oder helle Kleidung für Haut.
struct SkinTone {
    private struct Face { var x, y, rx, ry, red, blue, light, spreadRed, spreadBlue: Float; var gray: Bool }
    private var faces: [Face] = []

    /// Gesichter in Bruchteilen der Bildgröße, Ursprung oben links. nil, wenn kein Gesicht messbar ist.
    init?(_ rgb: [Plane], faces found: [CGRect]) {
        let (w, h) = (rgb[0].width, rgb[0].height)
        for f in found {
            var face = Face(x: Float(f.midX), y: Float(f.midY - f.height * 0.04), rx: Float(f.width * 0.6), ry: Float(f.height * 0.72),
                            red: 0, blue: 0, light: 0, spreadRed: 0, spreadBlue: 0, gray: false)
            var all: [(l: Float, r: Float, b: Float)] = []
            let step = max(1, Int(f.width * Double(w) / 150))
            for y in stride(from: max(0, Int(f.minY * Double(h))), to: min(h, Int(f.maxY * Double(h))), by: step) {
                for x in stride(from: max(0, Int(f.minX * Double(w))), to: min(w, Int(f.maxX * Double(w))), by: step) {
                    let dx = (Float(x) / Float(w) - face.x) / face.rx, dy = (Float(y) / Float(h) - face.y) / face.ry
                    guard dx * dx + dy * dy < 0.5 else { continue }
                    let i = y * w + x, (r, g, b) = (rgb[0].p[i], rgb[1].p[i], rgb[2].p[i]), l = 0.299 * r + 0.587 * g + 0.114 * b
                    all.append((l, (r - l) / max(0.06, l), (b - l) / max(0.06, l)))
                }
            }
            guard all.count > 60 else { continue }
            // Augen, Bart und Schatten sind dunkler, Glanz ist heller als die eigentliche Haut.
            all.sort { $0.l < $1.l }
            let core = all[(all.count * 35 / 100)..<(all.count * 90 / 100)]
            func middle(_ v: [Float]) -> Float { let s = v.sorted(); return s[s.count / 2] }
            face.light = middle(core.map(\.l)); face.red = middle(core.map(\.r)); face.blue = middle(core.map(\.b))
            guard face.light > 0.03 else { continue }
            face.spreadRed = min(0.22, max(0.09, 3 * middle(core.map { abs($0.r - face.red) })))
            face.spreadBlue = min(0.28, max(0.12, 3 * middle(core.map { abs($0.b - face.blue) })))
            face.gray = abs(face.red) < 0.035 && abs(face.blue) < 0.05
            faces.append(face)
        }
        if faces.isEmpty { return nil }
    }

    /// Sucht die Gesichter selbst (für Bilder ohne vorherige Analyse).
    init?(_ image: PixelImage, _ rgb: [Plane]) {
        for side in [1600, 800, 480] where side < max(image.width, image.height) || side == 1600 {
            guard let cg = Analysis.picture(Analysis.shrink(image, to: side)) else { continue }
            let request = VNDetectFaceRectanglesRequest()
            do { try VNImageRequestHandler(cgImage: cg).perform([request]) } catch { NSLog("Gesichtserkennung: \(error)"); return nil }
            let found = (request.results ?? []).map { CGRect(x: $0.boundingBox.minX, y: 1 - $0.boundingBox.maxY, width: $0.boundingBox.width, height: $0.boundingBox.height) }
            if !found.isEmpty { self.init(rgb, faces: found); return }
        }
        return nil
    }

    /// Abstand zur Gesichtsmitte: 1 = Rand des Gesichts.
    func distance(_ u: Float, _ v: Float) -> Float {
        faces.map { let x = (u - $0.x) / $0.rx, y = (v - $0.y) / $0.ry; return (x * x + y * y).squareRoot() }.min() ?? 99
    }

    /// Hautwahrscheinlichkeit 0…1 an der Stelle u, v (Bruchteile der Bildgröße).
    func probability(_ r: Float, _ g: Float, _ b: Float, _ u: Float, _ v: Float) -> Float {
        let l = 0.299 * r + 0.587 * g + 0.114 * b, red = (r - l) / max(0.06, l), blue = (b - l) / max(0.06, l)
        var best: Float = 0
        for f in faces {
            let x = (u - f.x) / f.rx, y = (v - f.y) / f.ry, inside = min(1, max(0, (1.35 - (x * x + y * y)) / 0.35)), q = l / f.light
            let dark = min(1, max(0, (q - 0.22) / 0.16))            // Bart, Haare, tiefe Schatten
            if f.gray { best = max(best, inside * dark); continue } // Schwarzweiß: nur Lage und Helligkeit helfen
            let wide = 0.7 + 0.3 * inside, dr = (red - f.red) / (f.spreadRed * wide), db = (blue - f.blue) / (f.spreadBlue * wide)
            var p = min(1, max(0, (1.7 - (dr * dr + db * db).squareRoot()) / 0.7)) * dark
            if inside > 0, q > 0.95 {
                // Glanz im Gesicht: hell und auf dem Weg vom Hautton zu Weiß.
                let n = f.red * f.red + f.blue * f.blue, k = min(1, max(0, (red * f.red + blue * f.blue) / n))
                let er = (red - k * f.red) / f.spreadRed, eb = (blue - k * f.blue) / f.spreadBlue
                // Reines Weiß unterhalb des Kinns ist Kleidung.
                let collar = min(1, max(0, (y - 0.45) / 0.2)) * (1 - min(1, max(0, (k - 0.1) / 0.15)))
                p = max(p, (1 - collar) * inside * min(1, (q - 0.95) / 0.1) * min(1, max(0, (1.5 - (er * er + eb * eb).squareRoot()) / 0.7)))
            }
            best = max(best, p)
        }
        return best
    }

    /// Ohne Gesicht: weiche Ellipse um den üblichen Hautbereich in Cr/Cb.
    static func usual(_ r: Float, _ b: Float, _ l: Float) -> Float {
        let cr = (r - l) * 0.713 + 0.5, cb = (b - l) * 0.564 + 0.5
        let d = (pow((cr - 0.6) / 0.095, 2) + pow((cb - 0.4) / 0.115, 2)).squareRoot()
        return min(1, max(0, (1.25 - d) / 0.5)) * min(1, l / 0.15)
    }
}
