import Accelerate
import CoreGraphics
import Foundation
import Vision

/// Bildanalyse für die Automatik. Gesichter und Personen erkennt Apples Vision-Framework auf dem Gerät.
final class Analysis {
    private let image: PixelImage
    /// Verkleinerte Arbeitskopie: Bildpixel je Analysepixel und Kanäle 0…1.
    let scale: Double
    let width: Int, height: Int
    let rgb: [Plane]
    let luma: Plane, redness: Plane
    let skin: Plane                         // Hautwahrscheinlichkeit 0…1, ohne Augen, Brauen, Lippen
    private(set) var faces: [CGRect] = []   // in Analysepixeln
    private let protected: Mask             // Augen, Brauen, Lippen, Nasenlöcher
    private let person: Mask?
    private let tone: SkinTone?

    init(_ image: PixelImage, work: Work) throws {
        self.image = image
        try work.step(0.02)
        // Erst grob nach Gesichtern suchen. Die Gesichtsbreite bestimmt dann die Arbeitsauflösung.
        // Mehrere Größen: Vision übersieht sonst sehr große oder sehr kleine Gesichter.
        var found: [VNFaceObservation] = []
        var personMask: Mask?
        for side in [1600, 800, 2800, 480] where found.isEmpty {
            guard side < max(image.width, image.height) || side == 1600,
                  let cg = Analysis.picture(Analysis.shrink(image, to: side)) else { continue }
            let handler = VNImageRequestHandler(cgImage: cg), landmarks = VNDetectFaceLandmarksRequest()
            // Fällt eine Erkennung aus, bleibt die andere nutzbar.
            do { try handler.perform([landmarks]); found = landmarks.results ?? [] } catch { NSLog("Gesichtserkennung: \(error)") }
            try work.step(0.1)
            if !found.isEmpty {
                let segments = VNGeneratePersonSegmentationRequest()
                segments.qualityLevel = .balanced
                segments.outputPixelFormat = kCVPixelFormatType_OneComponent8
                do { try handler.perform([segments]); personMask = segments.results?.first.flatMap { Analysis.mask($0.pixelBuffer) } }
                catch { NSLog("Personenerkennung: \(error)") }
            }
        }
        try work.step(0.15)
        let longest = Double(max(image.width, image.height))
        let largest = found.map { $0.boundingBox.width * Double(image.width) }.max() ?? 0
        // Größtes Gesicht rund 700 Pixel breit, insgesamt höchstens 3000 Pixel.
        let target = largest > 0 ? min(3000, longest * min(1, 700 / largest)) : 2000
        rgb = Analysis.shrink(image, to: Int(max(400, target)))
        let (w, h) = (rgb[0].width, rgb[0].height)
        width = w; height = h
        scale = Double(image.width) / Double(w)
        let (R, G, B) = (rgb[0].p, rgb[1].p, rgb[2].p)
        let y = rgb[0].map { 0.299 * R[$0] + 0.587 * G[$0] + 0.114 * B[$0] }
        luma = y
        // Rötung relativ zur Helligkeit: Schatten allein zählt nicht.
        redness = rgb[0].map { (R[$0] - G[$0]) / max(0.08, y.p[$0]) }
        faces = found.map { let b = $0.boundingBox
            return CGRect(x: b.minX * Double(w), y: (1 - b.maxY) * Double(h), width: b.width * Double(w), height: b.height * Double(h)) }

        // Personenmaske nur verwenden, wenn sie die Gesichter wirklich abdeckt.
        if let p = personMask {
            let covered = faces.allSatisfy { f in
                var sum = 0, n = 0
                for y in stride(from: 0.25, through: 0.75, by: 0.1) { for x in stride(from: 0.25, through: 0.75, by: 0.1) {
                    let px = Int((f.minX + f.width * x) / Double(w) * Double(p.width)), py = Int((f.minY + f.height * y) / Double(h) * Double(p.height))
                    guard px >= 0, py >= 0, px < p.width, py < p.height else { continue }
                    sum += Int(p.row(py)[px]); n += 1
                } }
                return n > 0 && sum > n * 180
            }
            if !covered { personMask = nil }
        }
        person = personMask

        let zones = Mask(width: w, height: h)
        if let ctx = CGContext(data: zones.data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                               space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) {
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.setStrokeColor(gray: 1, alpha: 1)
            ctx.setLineJoin(.round); ctx.setLineCap(.round)
            for face in found {
                let faceWidth = face.boundingBox.width * Double(w)
                func protect(_ region: VNFaceLandmarkRegion2D?, _ margin: Double, closed: Bool = true) {
                    guard let points = region?.pointsInImage(imageSize: CGSize(width: w, height: h)), points.count > 1 else { return }
                    ctx.setLineWidth(faceWidth * margin * 2)
                    ctx.beginPath()
                    ctx.addLines(between: points)
                    if closed { ctx.closePath() }
                    ctx.drawPath(using: closed ? .fillStroke : .stroke)
                }
                let marks = face.landmarks
                protect(marks?.leftEye, 0.055); protect(marks?.rightEye, 0.055)
                protect(marks?.leftEyebrow, 0.04); protect(marks?.rightEyebrow, 0.04)
                protect(marks?.outerLips, 0.03)
                protect(marks?.nose, 0.025, closed: false)
            }
        }
        protected = zones

        let b = found.map { CGRect(x: $0.boundingBox.minX, y: 1 - $0.boundingBox.maxY, width: $0.boundingBox.width, height: $0.boundingBox.height) }
        let measured = SkinTone(rgb, faces: b)
        tone = measured
        let raw = Plane(w, h)
        for j in 0..<h { for i in 0..<w {
            let k = j * w + i
            if zones.data[k] > 0 { continue }
            var v = measured?.probability(R[k], G[k], B[k], (Float(i) + 0.5) / Float(w), (Float(j) + 0.5) / Float(h)) ?? SkinTone.usual(R[k], B[k], y.p[k])
            if let p = personMask { v *= Float(p.row(min(p.height - 1, j * p.height / h))[min(p.width - 1, i * p.width / w)]) / 255 }
            raw.p[k] = v
        } }
        skin = raw
        try work.step(0.25)
    }

    // MARK: Verkleinern

    static func shrink(_ image: PixelImage, to longest: Int) -> [Plane] {
        let f = max(1, Double(max(image.width, image.height)) / Double(longest))
        let w = max(1, Int(Double(image.width) / f)), h = max(1, Int(Double(image.height) / f))
        let out = (0..<3).map { _ in Plane(w, h) }
        DispatchQueue.concurrentPerform(iterations: h) { j in
            let y0 = Int(Double(j) * f), y1 = min(image.height, max(y0 + 1, Int(Double(j + 1) * f)))
            for i in 0..<w {
                let x0 = Int(Double(i) * f), x1 = min(image.width, max(x0 + 1, Int(Double(i + 1) * f)))
                var s = (Float(0), Float(0), Float(0))
                for y in y0..<y1 { for x in x0..<x1 { let p = image.at(x, y); s.0 += Float(p[0]); s.1 += Float(p[1]); s.2 += Float(p[2]) } }
                let k = 1 / (Float((y1 - y0) * (x1 - x0)) * 65535), at = j * w + i
                out[0].p[at] = s.0 * k; out[1].p[at] = s.1 * k; out[2].p[at] = s.2 * k
            }
        }
        return out
    }

    static func picture(_ planes: [Plane]) -> CGImage? {
        let (w, h) = (planes[0].width, planes[0].height)
        var bytes = Data(count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            let d = raw.bindMemory(to: UInt8.self)
            for i in 0..<w * h { for c in 0..<3 { d[i * 4 + c] = UInt8(planes[c].p[i] * 255 + 0.5) }; d[i * 4 + 3] = 255 }
        }
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func mask(_ buffer: CVPixelBuffer) -> Mask? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let m = Mask(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        for y in 0..<m.height { memcpy(m.row(y), base + y * CVPixelBufferGetBytesPerRow(buffer), m.width) }
        return m.bounds() == nil ? nil : m
    }

    // MARK: Flecken

    struct Spot: Equatable { var x: Double, y: Double, radius: Double }     // in Bildpixeln

    /// Sucht rundliche Stellen, die dunkler oder röter sind als ihre ruhige Umgebung.
    /// Ohne Gesicht im Bild zählen auch dunkle Punkte auf sehr glatten Flächen (Sensorstaub).
    func spots(sensitivity: Double, within area: Mask?, work: Work) throws -> [Spot] {
        let all = try candidates(sensitivity: sensitivity, within: area, work: work)
        return faces.isEmpty ? all.map(\.spot) : Self.withoutFreckles(all)
    }

    /// Auswahl der Funde in einem Gesicht, die entfernt werden.
    static func withoutFreckles(_ all: [Candidate]) -> [Spot] {
        // Viele Punkte im Gesicht sind meist Sommersprossen oder Bartstoppeln und gehören zur Person. Sie sind in allen Farben
        // dunkler. Bei Pickeln lässt Rot dagegen kaum nach. Ist Rot überstrahlt, sagt die Farbe nichts aus.
        guard all.count > 45 else { return all.map(\.spot) }
        func middle(_ v: [Float]) -> Float { v.sorted()[v.count / 2] }
        let usual = middle(all.map(\.score)), size = Double(middle(all.map { Float($0.spot.radius) })), clipped = middle(all.map(\.bright)) > 0.86
        let distinct = all.filter { $0.score > usual * 2 || ($0.score > usual * 1.3 && $0.spot.radius > size * 1.8) }.prefix(25).map(\.spot)
        let pimples = clipped ? [] : all.filter { $0.red > 0.6 && $0.bright < 0.86 }.map(\.spot)
        return distinct + pimples.filter { !distinct.contains($0) }
    }

    /// Fundstelle mit Farbe gegenüber der Umgebung, siehe `tint`.
    struct Candidate { var spot: Spot, score: Float, red: Float, bright: Float }

    func candidates(sensitivity: Double, within area: Mask?, work: Work) throws -> [Candidate] {
        let unit = Float(faces.map(\.width).max() ?? Double(max(width, height)) / 3)     // Bezugsgröße
        let dust = faces.isEmpty
        // Streng (0) bis empfindlich (1): nötiger Abstand zur Umgebung.
        let s = Float(min(1, max(0, sensitivity)))
        let needDark = 0.085 - 0.06 * s, needRed = 0.13 - 0.09 * s
        var found: [(spot: Spot, score: Float)] = []
        let detail = Filters.gauss(luma, 1)
        let sigmas = [0.004, 0.0075, 0.013].map { max(1, unit * $0) }
        let soft = Filters.gauss(skin, max(1, unit * 0.012))
        for (n, sigma) in sigmas.enumerated() {
            try work.step(0.3 + 0.2 * Double(n) / Double(sigmas.count))
            let r = max(2, Int(sigma * 5))
            let near = (Filters.gauss(luma, sigma * 0.6), Filters.gauss(redness, sigma * 0.8))
            let far = (Filters.box(luma, r), Filters.box(redness, r))
            let square = Filters.box(near.0.map { near.0.p[$0] * near.0.p[$0] }, r)
            let mean = Filters.box(near.0, r)
            let hit = Mask(width: width, height: height), score = Plane(width, height)
            for i in 0..<width * height {
                let light = max(0.1, far.0.p[i])
                let dark = (far.0.p[i] - near.0.p[i]) / light, red = near.1.p[i] - far.1.p[i]
                let noise = max(0, square.p[i] - mean.p[i] * mean.p[i]).squareRoot() / light
                var v: Float = 0
                if soft.p[i] > 0.55 {
                    // In unruhiger Umgebung (Falten, Bart, Haaransatz) muss der Fleck deutlicher sein.
                    v = max(dark / (needDark + 1.1 * noise), red / (needRed + 0.8 * noise))
                } else if dust && skin.p[i] < 0.3 && dark < 0.4 {
                    v = dark / max(0.035 - 0.02 * s, 4.2 * noise)     // deutlich über dem Bildrauschen
                }
                if v > 0.6 { hit.data[i] = 255; score.p[i] = v }
            }
            for part in Engine.components(hit, Region(x0: 0, y0: 0, x1: width, y1: height)) {
                let b = part.box, size = Float(max(b.width, b.height)), count = part.runs.reduce(0) { $0 + $1.x1 - $1.x0 }
                var best: Float = 0, depth: Float = 1, onSkin = false
                for run in part.runs { for x in run.x0..<run.x1 {
                    let i = run.y * width + x
                    best = max(best, score.p[i])
                    depth = min(depth, detail.p[i] / max(0.1, far.0.p[i]))
                    if soft.p[i] > 0.55 { onSkin = true }
                } }
                // Ohne erkanntes Gesicht bleiben sehr dunkle Stellen: Auge oder Nasenloch statt Fleck.
                if dust && onSkin && depth < 0.42 { continue }
                // Rund und kompakt: Falten, Haare und Schattenkanten fallen heraus.
                let slim = Float(min(b.width, b.height)) / size, fill = Float(count) / Float(b.width * b.height)
                guard best >= 1, count >= 4, slim > 0.5, fill > 0.5, size >= sigma, size <= sigma * 9, size <= unit * 0.09 else { continue }
                guard b.x0 > 1, b.y0 > 1, b.x1 < width - 1, b.y1 < height - 1 else { continue }
                let cx = Double(b.x0 + b.x1) / 2, cy = Double(b.y0 + b.y1) / 2, radius = Double(size) / 2
                guard surroundingsFit(cx, cy, radius, needSkin: soft.p[Int(cy) * width + Int(cx)] > 0.55) else { continue }
                let spot = Spot(x: cx * scale, y: cy * scale, radius: (radius * 1.25 + Double(sigma) * 0.5) * scale)
                if let area, area.row(min(area.height - 1, Int(spot.y)))[min(area.width - 1, Int(spot.x))] < 128 { continue }
                found.append((spot, best))
            }
        }
        // Mehrfachtreffer aus den Größenstufen zusammenfassen, der deutlichste gewinnt.
        var kept: [Spot] = [], scores: [Float] = []
        for candidate in found.sorted(by: { $0.score > $1.score }) {
            let c = candidate.spot
            if let k = kept.firstIndex(where: { hypot($0.x - c.x, $0.y - c.y) < max($0.radius, c.radius) }) {
                kept[k].radius = max(kept[k].radius, min(c.radius, kept[k].radius * 1.4))
            } else if kept.count < 150 { kept.append(c); scores.append(candidate.score) }
        }
        return zip(kept, scores).map { spot, score in
            let (red, bright) = tint(spot)
            return Candidate(spot: spot, score: score, red: red, bright: bright)
        }
    }

    /// Farbe eines Flecks gegenüber dem Ring darum: Anteil, um den Rot weniger nachlässt als Grün (1 = rein rot, 0 = nur dunkler),
    /// und wie hell Rot ringsum ist.
    private func tint(_ s: Spot) -> (red: Float, bright: Float) {
        let cx = s.x / scale, cy = s.y / scale, r = max(1.5, s.radius / scale)
        var inner = [Float](repeating: 0, count: 3), outer = inner, n: Float = 0, m: Float = 0
        let reach = Int(r * 2.2) + 2
        for y in max(0, Int(cy) - reach)...min(height - 1, Int(cy) + reach) { for x in max(0, Int(cx) - reach)...min(width - 1, Int(cx) + reach) {
            let d = hypot(Double(x) + 0.5 - cx, Double(y) + 0.5 - cy), i = y * width + x
            if d < r * 0.5 { for c in 0..<3 { inner[c] += rgb[c].p[i] }; n += 1 }
            else if d > r * 1.4, d < r * 2.2, skin.p[i] > 0.35 { for c in 0..<3 { outer[c] += rgb[c].p[i] }; m += 1 }
        } }
        guard n > 0, m > 0 else { return (0, 0) }
        let drop = (0..<3).map { log(max(0.01, outer[$0] / m) / max(0.01, inner[$0] / n)) }
        return (drop[1] > 0.005 ? 1 - drop[0] / drop[1] : 0, outer[0] / m)
    }

    /// Ein Fleck auf Haut liegt ringsum in Haut. Augen, Lippen und Nasenlöcher bleiben tabu.
    private func surroundingsFit(_ cx: Double, _ cy: Double, _ r: Double, needSkin: Bool) -> Bool {
        var skinned = 0, total = 0
        for k in 0..<24 {
            let a = Double(k) / 24 * 2 * .pi
            for d in [r * 1.6 + 2, r * 2.2 + 3] {
                let x = Int(cx + cos(a) * d), y = Int(cy + sin(a) * d)
                guard x >= 0, y >= 0, x < width, y < height else { continue }
                if protected.row(y)[x] > 0 && d < r * 2 + 2 { return false }
                total += 1
                if skin.row(y)[x] > 0.35 { skinned += 1 }
            }
        }
        return !needSkin || Double(skinned) >= Double(total) * 0.88
    }

    func mask(for spots: [Spot]) -> Mask {
        let m = Mask(width: image.width, height: image.height)
        for s in spots { Brush(radius: max(2, s.radius), softness: 0).dab(m, s.x, s.y, erase: false) }
        return m
    }

    // MARK: Porträt

    /// Reglerwerte nach Gesichtsgröße und gemessener Unruhe der Haut. nil, wenn keine Haut zu sehen ist.
    func skinSettings() -> SkinSettings? {
        var area = 0
        for i in 0..<width * height where skin.p[i] > 0.6 { area += 1 }
        guard area > max(200, width * height / 400) else { return nil }
        let unit = faces.map(\.width).max() ?? Double(max(width, height)) / 3
        let sigma = max(1, Float(unit) * 0.007)
        let a = Filters.gauss(luma, sigma), b = Filters.gauss(luma, sigma * 3)
        // Median statt Mittelwert: Konturen verfälschen die Messung nicht.
        var values: [Float] = []
        for i in stride(from: 0, to: width * height, by: 3) where skin.p[i] > 0.6 { values.append(abs(a.p[i] - b.p[i]) / max(0.1, b.p[i])) }
        guard !values.isEmpty else { return nil }
        values.sort()
        let unrest = Double(values[values.count / 2])
        var s = SkinSettings()
        s.radius = min(120, max(3, unit * 0.022 * scale)).rounded()
        s.smooth = min(55, max(30, 30 + (unrest - 0.004) / 0.016 * 25)).rounded()
        s.opacity = min(70, max(60, 60 + (unrest - 0.004) / 0.016 * 10)).rounded()
        s.texture = 100
        s.skinOnly = true
        let shine = Gloss(image, tone).amount { [self] x, y in
            let i = min(height - 1, Int(Double(y) / scale)) * width + min(width - 1, Int(Double(x) / scale))
            return protected.data[i] == 0
        }
        // Bezug auf die Hautfläche statt auf das ganze Bild.
        s.shine = min(70, shine * Double(width * height) / Double(area) * 12000).rounded()
        if s.shine < 10 { s.shine = 0 }
        return s
    }

    /// Bereich der Porträt-Automatik: Person ohne Augen, Brauen und Lippen, mit weichen Rändern.
    enum Light { case even, sculpt }

    /// Ebene für Dodge & Burn, nil ohne Haut. `even` gleicht helle und dunkle Stellen an ihre Umgebung an,
    /// `sculpt` verstärkt die vorhandene Verteilung von Licht und Schatten im Gesicht.
    func lightLayer(_ kind: Light, within area: Mask?) -> Mask? {
        guard (0..<width * height).reduce(0, { $0 + (skin.p[$1] > 0.6 ? 1 : 0) }) > max(200, width * height / 400) else { return nil }
        let unit = Float(faces.map(\.width).max() ?? Double(max(width, height)) / 3)
        func blur(_ v: Plane, _ w: Plane, _ size: Float) -> Plane {
            let s = max(0.8, unit * size), a = Filters.gauss(v.map { v.p[$0] * w.p[$0] }, s), b = Filters.gauss(w, s)
            return a.map { b.p[$0] > 1e-3 ? a.p[$0] / b.p[$0] : v.p[$0] }
        }
        // Haare, Brauen und tiefe Schatten haben oft Hautfarbe. Was stark vom Ton der Umgebung abweicht, zählt nicht mit,
        // sonst entstehen am Haaransatz und neben den Brauen Säume.
        let values = (0..<skin.count).filter { skin.p[$0] > 0.6 }.map { luma.p[$0] }.sorted(), middle = values[values.count / 2]
        func window(_ i: Int, _ ref: Float, _ from: Float, _ to: Float) -> Float { skin.p[i] * min(1, max(0, (to - abs(log(max(0.02, luma.p[i]) / max(0.02, ref)))) / (to - from))) }
        var clean = luma.map { window($0, middle, 0.35, 0.6) }
        for _ in 0..<2 {
            let around = blur(luma, clean, 0.12)
            clean = luma.map { window($0, around.p[$0], 0.22, 0.4) }
        }
        let near = blur(luma, clean, kind == .even ? 0.009 : 0.05), wide = blur(luma, clean, kind == .even ? 0.06 : 0.35)
        // Zu geschützten Stellen und zum Rand der Haut hin läuft die Wirkung weich aus.
        let r = max(1, Int(unit * 0.012)), hole = Filters.maximum(clean.map { clean.p[$0] < 0.4 ? 1 : 0 }, r), soft = Filters.gauss(hole, max(1, unit * 0.02))
        let change = near.map { i -> Float in
            let edge = pow(max(0, 1 - soft.p[i]), 2) * (hole.p[i] > 0 && soft.p[i] > 0.97 ? 0 : 1), d = log(max(0.02, wide.p[i]) / max(0.02, near.p[i]))
            switch kind {
            case .even: return d / (1 + pow(d / 0.2, 2)) * edge        // starke Unterschiede sind Form, keine Flecken
            case .sculpt: // Was schon hell ist, nicht weiter aufhellen: Das würde Glanz verstärken.
                let up = -0.9 * d / (1 + abs(d) / 0.25) * edge
                return up > 0 ? up * min(1, max(0, (0.82 - near.p[i]) / 0.15)) : up
            }
        }
        let out = Mask(width: image.width, height: image.height)
        DispatchQueue.concurrentPerform(iterations: image.height) { y in
            let v = min(max((Double(y) + 0.5) / scale - 0.5, 0), Double(height - 1)), j = Int(v), j1 = min(j + 1, height - 1), fy = Float(v - Double(j))
            let o = out.row(y), a = change.p + j * width, b = change.p + j1 * width
            for x in 0..<image.width {
                let u = min(max((Double(x) + 0.5) / scale - 0.5, 0), Double(width - 1)), i = Int(u), i1 = min(i + 1, width - 1), fx = Float(u - Double(i))
                var c = (a[i] * (1 - fx) + a[i1] * fx) * (1 - fy) + (b[i] * (1 - fx) + b[i1] * fx) * fy
                if let area { c *= Float(area.row(y)[x]) / 255 }
                o[x] = UInt8(min(255, max(0, 128 + (c / Engine.lightRange * 127).rounded())))
            }
        }
        return out
    }

    func portraitMask(within area: Mask?) -> Mask {
        let plane = Plane(width, height)
        for y in 0..<height { for x in 0..<width {
            let i = y * width + x
            var v: Float = protected.data[i] > 0 ? 0 : 1
            if let p = person { v *= Float(p.row(min(p.height - 1, y * p.height / height))[min(p.width - 1, x * p.width / width)]) / 255 }
            plane.p[i] = v
        } }
        let soft = Filters.gauss(plane, max(1, Float(faces.map(\.width).max() ?? 200) * 0.012))
        let out = Mask(width: image.width, height: image.height)
        DispatchQueue.concurrentPerform(iterations: image.height) { y in
            let v = min(max((Double(y) + 0.5) / scale - 0.5, 0), Double(height - 1)), j = Int(v), j1 = min(j + 1, height - 1), fy = Float(v - Double(j))
            let o = out.row(y)
            for x in 0..<image.width {
                let u = min(max((Double(x) + 0.5) / scale - 0.5, 0), Double(width - 1)), i = Int(u), i1 = min(i + 1, width - 1), fx = Float(u - Double(i))
                let t = soft.row(j)[i] * (1 - fx) + soft.row(j)[i1] * fx, l = soft.row(j1)[i] * (1 - fx) + soft.row(j1)[i1] * fx
                var m = min(1, max(0, t * (1 - fy) + l * fy))
                if let area { m *= Float(area.row(y)[x]) / 255 }
                o[x] = UInt8(m * 255 + 0.5)
            }
        }
        return out
    }
}

extension Plane {
    func row(_ y: Int) -> UnsafeMutablePointer<Float> { p + y * width }
}
