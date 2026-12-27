import Accelerate
import CoreML
import Foundation

/// Fortschritt und Abbruch einer laufenden Berechnung.
final class Work {
    private let lock = NSLock()
    private var stopped = false
    private let report: (Double) -> Void
    init(_ report: @escaping (Double) -> Void = { _ in }) { self.report = report }
    func cancel() { lock.lock(); stopped = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped || parent?.isCancelled == true }
    /// Teilschritt einer größeren Arbeit: eigener Fortschritt von 0 bis 1, gemeinsamer Abbruch.
    func part(_ from: Double, _ to: Double) -> Work { Work(parent: self, from, to) }
    private var parent: Work?
    private convenience init(parent: Work, _ from: Double, _ to: Double) {
        self.init { parent.report(from + $0 * (to - from)) }
        self.parent = parent
    }
    func step(_ value: Double) throws {
        if isCancelled { throw CancellationError() }
        report(value)
    }
}

/// LaMa als Core-ML-Modell. Läuft bewusst auf der CPU: überall gleiches, geprüftes Ergebnis und kein
/// minutenlanges Übersetzen für die Neural Engine beim ersten Aufruf.
final class LamaModel {
    static let size = 768
    static let shared = LamaModel()
    private var model: MLModel?

    static var url: URL? {
        if let path = ProcessInfo.processInfo.environment["PINSELO_MODEL"] { return URL(fileURLWithPath: path) }
        return Bundle.main.url(forResource: "LaMa", withExtension: "mlmodelc")
    }

    private func load() throws -> MLModel {
        if let model { return model }
        guard let url = Self.url else { throw RetouchError(L(.noModel)) }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        let loaded = try MLModel(contentsOf: url, configuration: config)
        model = loaded
        return loaded
    }

    /// image: 3 × size × size (0…1), mask: 1 × size × size (1 = ersetzen)
    ///
    /// Das 16-Bit-Modell liefert bei glatten Bildern in der linken oberen Ecke ungültige Werte. Außerhalb der
    /// Fehlstelle stört das nicht. Trifft es die Fehlstelle, wird mit um 180° gedrehtem Ausschnitt gerechnet.
    func fill(image: MLMultiArray, mask: MLMultiArray) throws -> [Float] {
        let n = Self.size, hole = mask.dataPointer.assumingMemoryBound(to: Float.self)
        let input = image.dataPointer.assumingMemoryBound(to: Float.self)
        func valid(_ v: [Float]) -> Bool {
            for c in 0..<3 { for i in 0..<n * n where hole[i] > 0 && !v[c * n * n + i].isFinite { return false } }
            return true
        }
        var values = try run(image, mask)
        if !valid(values) {
            let turned = try MLMultiArray(shape: image.shape, dataType: .float32), turnedMask = try MLMultiArray(shape: mask.shape, dataType: .float32)
            let t = turned.dataPointer.assumingMemoryBound(to: Float.self), m = turnedMask.dataPointer.assumingMemoryBound(to: Float.self)
            for i in 0..<n * n {
                m[n * n - 1 - i] = hole[i]
                for c in 0..<3 { t[c * n * n + n * n - 1 - i] = input[c * n * n + i] }
            }
            let back = try run(turned, turnedMask)
            for c in 0..<3 { for i in 0..<n * n { values[c * n * n + i] = back[c * n * n + n * n - 1 - i] } }
            guard valid(values) else { throw RetouchError(L(.badModel)) }
        }
        // Ungültige Randpixel durch die Vorlage ersetzen, damit das Überblenden nur gültige Werte sieht.
        for i in values.indices where !values[i].isFinite { values[i] = input[i] }
        matchColor(&values, input, hole)
        return values
    }

    /// LaMa trifft auf glatten Flächen den Farbton nicht ganz. Am Rand der Fehlstelle wird die Abweichung zur
    /// Umgebung gemessen und weich nach innen verteilt. Große Unterschiede gelten als Bildinhalt und bleiben.
    private func matchColor(_ values: inout [Float], _ input: UnsafeMutablePointer<Float>, _ hole: UnsafeMutablePointer<Float>) {
        let n = Self.size, q = n / 4, inside = Plane(n, n)
        for i in 0..<n * n { inside.p[i] = hole[i] }
        let outside = inside.map { 1 - inside.p[$0] }
        let core = Filters.maximum(outside, 3), ring = inside.map { inside.p[$0] * core.p[$0] }     // innerer Saum
        let near: Float = 3, inWeight = Filters.gauss(inside, near), outWeight = Filters.gauss(outside, near)
        // Das weiche Verteilen läuft in Viertelauflösung, das spart fast die ganze Rechenzeit.
        func quarter(_ a: Plane) -> Plane {
            let o = Plane(q, q)
            for y in 0..<n { for x in 0..<n { o.p[y / 4 * q + x / 4] += a.p[y * n + x] / 16 } }
            return o
        }
        let reach: [Float] = [1.5, 4.5, 13.5], small = quarter(ring), ringWeight = reach.map { Filters.gauss(small, $0) }
        for c in 0..<3 {
            let base = c * n * n, known = Filters.gauss(outside.map { outside.p[$0] * input[base + $0] }, near)
            for _ in 0..<2 {
                let made = Filters.gauss(inside.map { inside.p[$0] * values[base + $0] }, near)
                let gap = quarter(ring.map { i -> Float in
                    guard ring.p[i] > 0, inWeight.p[i] > 1e-3, outWeight.p[i] > 1e-3 else { return 0 }
                    let d = known.p[i] / outWeight.p[i] - made.p[i] / inWeight.p[i], k = d / 0.06
                    return d / (1 + k * k)
                })
                let spread = reach.map { Filters.gauss(gap, $0) }
                let shift = small.map { i in
                    var sum: Float = 0, weight: Float = 1e-6
                    for r in reach.indices { sum += spread[r].p[i]; weight += ringWeight[r].p[i] }
                    return sum / weight
                }
                for y in 0..<n { for x in 0..<n where hole[y * n + x] > 0 {
                    let u = max(0, (Float(x) + 0.5) / 4 - 0.5), v = max(0, (Float(y) + 0.5) / 4 - 0.5)
                    let i = min(Int(u), q - 2), j = min(Int(v), q - 2), fx = u - Float(i), fy = v - Float(j), k = j * q + i
                    let top = shift.p[k] * (1 - fx) + shift.p[k + 1] * fx, low = shift.p[k + q] * (1 - fx) + shift.p[k + q + 1] * fx
                    values[base + y * n + x] += top * (1 - fy) + low * fy
                } }
            }
        }
    }

    private func run(_ image: MLMultiArray, _ mask: MLMultiArray) throws -> [Float] {
        let input = try MLDictionaryFeatureProvider(dictionary: ["image": image, "mask": mask])
        return try autoreleasepool {
            guard let out = try load().prediction(from: input).featureValue(for: "output")?.multiArrayValue
            else { throw RetouchError(L(.badModel)) }
            return MLShapedArray<Float>(converting: out).scalars
        }
    }
}

/// Findet Glanz auf der Haut: heller und farbloser als die Haut ringsum. Der Vergleichston stammt nur aus
/// matter Haut der Umgebung und wird in kleiner Auflösung berechnet, die Struktur bleibt vom Original.
final class Gloss {
    private let scale: Double, tone: [Plane], near: Plane
    private var broad: [Plane] = []                 // Änderung für breite Glanzflächen, in kleiner Auflösung

    init(_ image: PixelImage) {
        let rgb = Analysis.shrink(image, to: 1200), (R, G, B) = (rgb[0].p, rgb[1].p, rgb[2].p)
        scale = Double(image.width) / Double(rgb[0].width)
        let luma = rgb[0].map { 0.299 * R[$0] + 0.587 * G[$0] + 0.114 * B[$0] }
        let skin = luma.map { i -> Float in
            let cr = (R[i] - luma.p[i]) * 0.713 + 0.5, cb = (B[i] - luma.p[i]) * 0.564 + 0.5
            let d = (pow((cr - 0.6) / 0.095, 2) + pow((cb - 0.4) / 0.115, 2)).squareRoot()
            return min(1, max(0, (1.25 - d) / 0.5)) * min(1, luma.p[i] / 0.15)
        }
        // Der Vergleichsbereich folgt der Größe der Hautfläche, damit auch breite Glanzstellen hineinpassen.
        let size = (0..<skin.count).reduce(Float(0)) { $0 + skin.p[$1] }.squareRoot()
        let sigma = min(105, max(5, size * 0.13))
        func average(_ v: Plane, _ w: Plane) -> Plane {
            let a = Filters.gauss(v.map { v.p[$0] * w.p[$0] }, sigma), b = Filters.gauss(w, sigma)
            return a.map { a.p[$0] / max(1e-4, b.p[$0]) }
        }
        // Ausgangspunkt ist die mittlere Haut des Bildes, danach der Ton der Umgebung. Helle Stellen (Glanz) und
        // dunkle (Haare, Brauen, Schatten) zählen kaum, sonst wandert der Vergleichston weg.
        let values = (0..<skin.count).filter { skin.p[$0] > 0.6 }.map { luma.p[$0] }.sorted()
        let middle = values.isEmpty ? 0.5 : values[values.count / 2]
        var matte = skin.map { skin.p[$0] * (abs(luma.p[$0] / middle - 1) < 0.2 ? 1 : 0.02) }
        for _ in 0..<2 {
            let mean = average(luma, matte)
            matte = skin.map { i in let q = luma.p[i] / max(0.02, mean.p[i]); return skin.p[i] * (q > 0.86 && q < 1.08 ? 1 : 0.02) }
        }
        tone = rgb.map { average($0, matte) }
        // Weißer Glanz hat keine Hautfarbe mehr. Von Haut umschlossene Löcher zählen deshalb mit, Flächen daneben nicht.
        let r = max(2, Int(sigma * 0.8)), wide = Filters.maximum(skin, r), shrunk = Filters.maximum(wide.map { 1 - wide.p[$0] }, r)
        near = Filters.gauss(shrunk.map { min(1, max(0, (1 - shrunk.p[$0] - 0.3) / 0.4)) }, 1.5)
        // Auf leicht geglätteten Farben rechnen: Die Poren bleiben vollständig erhalten.
        let soft = rgb.map { Filters.gauss($0, 2) }, out = rgb.map { _ in Plane(luma.width, luma.height) }
        for i in 0..<luma.count where near.p[i] > 0 {
            let c = Gloss.dull((soft[0].p[i], soft[1].p[i], soft[2].p[i]), (tone[0].p[i], tone[1].p[i], tone[2].p[i]), near.p[i], from: 0)
            out[0].p[i] = c.0; out[1].p[i] = c.1; out[2].p[i] = c.2
        }
        broad = out
    }

    /// Mittlere Aufhellung durch Glanz, bezogen auf die Fläche, in der `counts` zutrifft (Bildkoordinaten).
    func amount(_ image: PixelImage, where counts: (Int, Int) -> Bool) -> Double {
        let step = max(1, Int(scale.rounded())), w = image.width / step, h = image.height / step
        guard w > 0, h > 0 else { return 0 }
        var sum = 0.0, n = 0.0
        for y in 0..<h { for x in 0..<w where counts(x * step, y * step) {
            let p = image.at(x * step, y * step), c = change((Float(p[0]) / 65535, Float(p[1]) / 65535, Float(p[2]) / 65535), x * step, y * step)
            sum -= Double(0.299 * c.0 + 0.587 * c.1 + 0.114 * c.2); n += 1
        } }
        return n > 0 ? sum / n : 0
    }

    private func sample(_ p: Plane, _ x: Int, _ y: Int) -> Float {
        let u = min(max((Double(x) + 0.5) / scale - 0.5, 0), Double(p.width - 1)), v = min(max((Double(y) + 0.5) / scale - 0.5, 0), Double(p.height - 1))
        let i = Int(u), j = Int(v), i1 = min(i + 1, p.width - 1), j1 = min(j + 1, p.height - 1), fx = Float(u - Double(i)), fy = Float(v - Double(j))
        let a = p.p[j * p.width + i] * (1 - fx) + p.p[j * p.width + i1] * fx, b = p.p[j1 * p.width + i] * (1 - fx) + p.p[j1 * p.width + i1] * fx
        return a * (1 - fy) + b * fy
    }

    /// Staucht, was über dem Hautton liegt, und gibt ihm dessen Farbe. Die Kurve steigt durchgehend: Hellere
    /// Stellen bleiben heller als ihr Rand, sonst entstünden Ringe.
    private static func dull(_ v: (Float, Float, Float), _ t: (Float, Float, Float), _ close: Float, from start: Float) -> (Float, Float, Float) {
        let level = 0.299 * t.0 + 0.587 * t.1 + 0.114 * t.2, l = 0.299 * v.0 + 0.587 * v.1 + 0.114 * v.2
        let base = level * 1.02 + start, over = l - base
        if over <= 0 || level < 0.08 { return (0, 0, 0) }
        let color = (v.0 - v.2) / max(l, 0.05), usual = max(0.05, (t.0 - t.2) / level)
        let pale = min(1, max(0, 0.96 - color / usual) * 4)     // Glanz ist weißlich, hell beleuchtete Haut behält ihre Farbe
        let k = close * pale * min(1, over / 0.015), f = (base + 0.035 * over / (0.035 + over)) / level
        return ((t.0 * f - v.0) * k, (t.1 * f - v.1) * k, (t.2 * f - v.2) * k)
    }

    private func change(_ v: (Float, Float, Float), _ x: Int, _ y: Int) -> (Float, Float, Float) {
        let close = sample(near, x, y)
        if close <= 0 { return (0, 0, 0) }
        let d = (sample(broad[0], x, y), sample(broad[1], x, y), sample(broad[2], x, y))
        // Feine Lichtpunkte, die nach dem Abdunkeln der Fläche noch herausstechen.
        let e = Gloss.dull((v.0 + d.0, v.1 + d.1, v.2 + d.2), (sample(tone[0], x, y), sample(tone[1], x, y), sample(tone[2], x, y)), close, from: 0.09)
        return (d.0 + e.0, d.1 + e.1, d.2 + e.2)
    }

    /// Farbänderung je Kanal bei voller Stärke für den Bildausschnitt.
    func correction(_ base: [Plane], _ area: Region) -> [Plane] {
        let out = base.map { _ in Plane(area.width, area.height) }
        for y in 0..<area.height { for x in 0..<area.width {
            let i = y * area.width + x, c = change((base[0].p[i], base[1].p[i], base[2].p[i]), area.x0 + x, area.y0 + y)
            out[0].p[i] = c.0; out[1].p[i] = c.1; out[2].p[i] = c.2
        } }
        return out
    }
}

enum Engine {
    static func apply(_ step: Step, to image: PixelImage, work: Work) throws {
        switch step.tool {
        case .remove(let grow):
            guard let mask = step.mask else { return }
            try remove(mask, grow: max(1, Int(grow.rounded())), from: image, work: work)
        case .skin(let settings):
            try retouchSkin(image, mask: step.mask, settings, work: work)
        case .light(let settings):
            guard let layer = step.mask, let area = layer.bounds(neutral: 128) else { return }
            image.extract(area).withUnsafeBufferPointer { light(settings, layer, from: $0.baseAddress!, area, to: image, in: area) }
            try work.step(1)
        }
    }

    /// Bereich, den ein Schritt höchstens verändert.
    static func affected(_ step: Step, _ image: PixelImage) -> Region? {
        guard let mask = step.mask else { return image.bounds }
        if case .light = step.tool { return mask.bounds(neutral: 128) }
        guard let r = mask.bounds() else { return nil }
        if case .remove(let grow) = step.tool { return r.grown(Int(grow.rounded()) + 2, in: image.width, image.height) }
        return r
    }

    // MARK: Objekte entfernen

    static func dilate(_ mask: Mask, _ region: Region, by r: Int) -> Mask {
        let out = Mask(width: mask.width, height: mask.height)
        let k = vImagePixelCount(2 * r + 1)
        // Nur positive Werte zählen: auch weiche Pinselränder gehören zur Fehlstelle.
        let binary = Mask(width: region.width, height: region.height)
        for y in 0..<region.height {
            let s = mask.row(region.y0 + y) + region.x0, d = binary.row(y)
            for x in 0..<region.width { d[x] = s[x] > 0 ? 255 : 0 }
        }
        var s = vImage_Buffer(data: binary.data, height: vImagePixelCount(region.height),
                              width: vImagePixelCount(region.width), rowBytes: region.width)
        var d = vImage_Buffer(data: out.row(region.y0) + region.x0, height: vImagePixelCount(region.height),
                              width: vImagePixelCount(region.width), rowBytes: mask.width)
        vImageMax_Planar8(&s, &d, nil, 0, 0, k, k, vImage_Flags(kvImageNoFlags))
        return out
    }

    /// Zusammenhängende Flächen (4er-Nachbarschaft) über Zeilenläufe und Union-Find.
    static func components(_ mask: Mask, _ region: Region) -> [(box: Region, runs: [(y: Int, x0: Int, x1: Int)])] {
        var runs: [(y: Int, x0: Int, x1: Int)] = [], parent: [Int] = []
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        var previous = 0..<0
        for y in region.y0..<region.y1 {
            let p = mask.row(y), start = runs.count
            var x = region.x0
            while x < region.x1 {
                if p[x] == 0 { x += 1; continue }
                let x0 = x
                while x < region.x1 && p[x] != 0 { x += 1 }
                let id = runs.count
                runs.append((y, x0, x)); parent.append(id)
                for j in previous where runs[j].x0 < x && runs[j].x1 > x0 { parent[root(j)] = root(id) }
            }
            previous = start..<runs.count
        }
        var index: [Int: Int] = [:]
        var out: [(box: Region, runs: [(y: Int, x0: Int, x1: Int)])] = []
        for (i, run) in runs.enumerated() {
            let r = root(i), box = Region(x0: run.x0, y0: run.y, x1: run.x1, y1: run.y + 1)
            if let k = index[r] { out[k].box = out[k].box.union(box); out[k].runs.append(run) }
            else { index[r] = out.count; out.append((box, [run])) }
        }
        return out
    }

    /// Nur für Vergleichstests abschaltbar.
    static var tileSmallSpots = true

    static func remove(_ mask: Mask, grow: Int, from image: PixelImage, work: Work) throws {
        let (w, h) = (image.width, image.height), n = LamaModel.size, context = 96
        guard let area = mask.bounds()?.grown(grow, in: w, h) else { return }
        try work.step(0)
        let open = dilate(mask, area, by: grow)         // noch zu füllende Pixel

        // Nahe kleine Stellen kommen in denselben Ausschnitt. Vier kleine Ausschnitte teilen sich einen Modelllauf.
        typealias Group = (box: Region, runs: [(y: Int, x0: Int, x1: Int)])
        let half = n / 2, near = 72
        var groups: [Group] = []
        let limit = tileSmallSpots ? half - 2 * near : n - 2 * context
        for part in components(open, area) {
            if let k = groups.firstIndex(where: {
                let u = $0.box.union(part.box)
                return max(u.width, u.height) <= limit
            }) {
                groups[k].box = groups[k].box.union(part.box)
                groups[k].runs += part.runs
            } else { groups.append(part) }
        }
        let small = groups.filter { max($0.box.width, $0.box.height) <= limit && tileSmallSpots }
        let large = groups.filter { !(max($0.box.width, $0.box.height) <= limit && tileSmallSpots) }
        var jobs: [[Group]] = large.map { [$0] }
        // Ein bis zwei kleine Stellen rechnen einzeln mit voller Umgebung, das kostet kaum Zeit.
        if small.count <= 2 { jobs += small.map { [$0] } } else {
            jobs += stride(from: 0, to: small.count, by: 4).map { Array(small[$0..<min($0 + 4, small.count)]) }
        }

        for (number, job) in jobs.enumerated() {
            try work.step(Double(number) / Double(jobs.count))
            let input = try MLMultiArray(shape: [1, 3, n as NSNumber, n as NSNumber], dataType: .float32)
            let holes = try MLMultiArray(shape: [1, 1, n as NSNumber, n as NSNumber], dataType: .float32)
            let ip = input.dataPointer.assumingMemoryBound(to: Float.self)
            let hp = holes.dataPointer.assumingMemoryBound(to: Float.self)
            let cell = job.count == 1 ? n : half
            // Ausschnitte: Lage im Bild und im Modellfeld. Leere Felder wiederholen den ersten Ausschnitt.
            let views = (0..<(job.count == 1 ? 1 : 4)).map { k -> (ox: Int, oy: Int, side: Int, cx: Int, cy: Int) in
                let box = job[k < job.count ? k : 0].box, longest = max(box.width, box.height), margin = job.count == 1 ? context : near
                let side = max(cell, longest + 2 * max(margin, longest / 2))
                // Möglichst im Bild bleiben, aber ringsum Umgebung lassen. Am Bildrand wird sie gespiegelt.
                func origin(_ a: Int, _ b: Int, _ limit: Int) -> Int {
                    let inside = side >= limit ? (limit - side) / 2 : min(max(0, (a + b - side) / 2), limit - side)
                    return max(b + margin - side, min(a - margin, inside))
                }
                return (origin(box.x0, box.x1, w), origin(box.y0, box.y1, h), side, k % 2 * cell, k / 2 * cell)
            }
            func mirror(_ v: Int, _ limit: Int) -> Int {
                if limit == 1 { return 0 }
                let period = 2 * limit, m = ((v % period) + period) % period
                return m < limit ? m : period - 1 - m
            }
            for view in views {
                let ratio = Double(view.side) / Double(cell)
                DispatchQueue.concurrentPerform(iterations: cell) { j in
                    let ya = view.oy + Int(Double(j) * ratio), yb = max(ya + 1, view.oy + Int(Double(j + 1) * ratio))
                    for i in 0..<cell {
                        let xa = view.ox + Int(Double(i) * ratio), xb = max(xa + 1, view.ox + Int(Double(i + 1) * ratio))
                        var sum = (Float(0), Float(0), Float(0)), known: Float = 0, hole = false
                        for y in ya..<yb {
                            let sy = mirror(y, h)
                            for x in xa..<xb {
                                let sx = mirror(x, w)
                                if open.row(sy)[sx] != 0 || (image.alpha.map { $0.row(sy)[sx] == 0 } ?? false) { hole = true; continue }
                                let p = image.at(sx, sy)
                                sum.0 += Float(p[0]); sum.1 += Float(p[1]); sum.2 += Float(p[2]); known += 1
                            }
                        }
                        let k = known > 0 ? 1 / (known * 65535) : 0, at = (view.cy + j) * n + view.cx + i
                        ip[at] = sum.0 * k; ip[at + n * n] = sum.1 * k; ip[at + 2 * n * n] = sum.2 * k
                        hp[at] = hole ? 1 : 0
                    }
                }
            }
            if !(0..<n * n).contains(where: { hp[$0] == 0 }) {
                throw RetouchError(L(.maskCoversAll))
            }
            let filled = try LamaModel.shared.fill(image: input, mask: holes)
            for (group, view) in zip(job, views) {
                let ratio = Double(view.side) / Double(cell), box = group.box
                // Weicher Übergang im Zugaberand, volle Deckung unter der gemalten Maske.
                let zone = box.grown(grow + 1, in: w, h)
                let hard = Plane(zone.width, zone.height)
                for y in 0..<zone.height {
                    let m = mask.row(zone.y0 + y) + zone.x0
                    for x in 0..<zone.width { hard.p[y * zone.width + x] = m[x] > 0 ? 1 : 0 }
                }
                let soft = Filters.gauss(Filters.maximum(hard, max(1, grow / 2)), max(0.5, Float(grow) / 6))
                filled.withUnsafeBufferPointer { f in
                    for run in group.runs {
                        let v = min(max((Double(run.y - view.oy) + 0.5) / ratio - 0.5, 0), Double(cell - 1))
                        let j = min(Int(v), cell - 2), fy = Float(v - Double(j))
                        for x in run.x0..<run.x1 {
                            let k = (run.y - zone.y0) * zone.width + x - zone.x0
                            let a = max(hard.p[k], min(1, soft.p[k]))
                            if a < 0.002 { continue }
                            let u = min(max((Double(x - view.ox) + 0.5) / ratio - 0.5, 0), Double(cell - 1))
                            let i = min(Int(u), cell - 2), fx = Float(u - Double(i)), d = image.at(x, run.y)
                            for c in 0..<3 {
                                let q = f.baseAddress! + c * n * n + (view.cy + j) * n + view.cx + i
                                let top = q[0] + (q[1] - q[0]) * fx, low = q[n] + (q[n + 1] - q[n]) * fx
                                let new = min(1, max(0, top + (low - top) * fy)) * 65535
                                d[c] = UInt16((Float(d[c]) + (new - Float(d[c])) * a).rounded())
                            }
                        }
                    }
                }
                for run in group.runs { memset(open.row(run.y) + run.x0, 0, run.x1 - run.x0) }
            }
        }
        try work.step(1)
    }

    // MARK: Dodge & Burn

    /// Größte Änderung einer Ebene bei voller Stärke, als natürlicher Logarithmus.
    static let lightRange: Float = 0.6

    /// Rechnet den Bereich `area` aus den unveränderten Pixeln `source` (sie decken `region` ab).
    /// Alle Kanäle bekommen denselben Faktor, der Farbton bleibt. Aufhellen läuft weich gegen Weiß aus.
    static func light(_ s: LightSettings, _ layer: Mask, from source: UnsafePointer<UInt16>, _ region: Region, to image: PixelImage, in area: Region) {
        let table = (0..<256).map { lightRange * Float(s.strength) / 100 * Float($0 - 128) / 127 }
        func ramp(_ v: Float, _ a: Float, _ b: Float) -> Float { let t = min(1, max(0, (v - a) / (b - a))); return t * t * (3 - 2 * t) }
        DispatchQueue.concurrentPerform(iterations: area.height) { row in
            let y = area.y0 + row, l = layer.row(y), out = image.at(area.x0, y)
            let src = source + ((y - region.y0) * region.width + area.x0 - region.x0) * 3
            for i in 0..<area.width {
                let p = src + i * 3, d = out + i * 3, change = table[Int(l[area.x0 + i])]
                if change == 0 { d[0] = p[0]; d[1] = p[1]; d[2] = p[2]; continue }
                let r = Float(p[0]) / 65535, g = Float(p[1]) / 65535, b = Float(p[2]) / 65535, luma = 0.299 * r + 0.587 * g + 0.114 * b
                let weight: Float
                switch s.tones {
                case .shadows: weight = 1 - ramp(luma, 0.2, 0.6)
                case .midtones: weight = ramp(luma, 0.02, 0.3) * (1 - ramp(luma, 0.7, 1))
                case .highlights: weight = ramp(luma, 0.25, 1)
                case .all: weight = 1
                }
                let gain = exp(change * weight)
                var k = gain
                if gain > 1 {                       // Schulter: erst nahe Weiß lässt die Wirkung nach
                    let m2 = max(r, g, b) * max(r, g, b), g2 = gain * gain
                    k = gain / (1 + (g2 * g2 - 1) * m2 * m2).squareRoot().squareRoot()
                }
                d[0] = UInt16((min(1, r * k) * 65535).rounded()); d[1] = UInt16((min(1, g * k) * 65535).rounded()); d[2] = UInt16((min(1, b * k) * 65535).rounded())
            }
        }
    }

    // MARK: Haut und Porträt

    /// Frequenztrennung: Farbflecken glätten, Poren behalten, Konturen schützen.
    static func retouchSkin(_ image: PixelImage, mask: Mask?, _ s: SkinSettings, work: Work) throws {
        guard s.opacity > 0 || s.shine > 0, let area = mask == nil ? image.bounds : mask!.bounds() else { return }
        let r = max(2, Int(s.radius.rounded())), fine = max(0.8, Float(r) / 6), feather = max(1, Float(r) / 3)
        // Kontraste deutlich über dieser Schwelle gelten als Kontur.
        let eps = pow(0.004 + 0.045 * Float(s.smooth) / 100, 2)
        let opacity = Float(s.opacity) / 100, texture = Float(s.texture) / 100
        let border = 3 * r + Int(4 * fine) + Int(4 * feather) + 4, tile = 768
        let sourceArea = area.grown(border, in: image.width, image.height)
        let original = image.extract(sourceArea)        // Kacheln lesen immer unveränderte Pixel
        var tiles: [Region] = []
        for y in stride(from: area.y0, to: area.y1, by: tile) {
            for x in stride(from: area.x0, to: area.x1, by: tile) {
                tiles.append(Region(x0: x, y0: y, x1: min(x + tile, area.x1), y1: min(y + tile, area.y1)))
            }
        }
        let gloss = s.shine > 0 ? Gloss(image) : nil, matte = Float(s.shine) / 100
        let lock = NSLock()
        var done = 0
        original.withUnsafeBufferPointer { src in
            DispatchQueue.concurrentPerform(iterations: tiles.count) { index in
                if work.isCancelled { return }
                autoreleasepool {
                    let t = tiles[index], o = t.grown(border, in: image.width, image.height)
                    let rgb = (0..<3).map { c -> Plane in
                        let p = Plane(o.width, o.height)
                        for y in 0..<o.height {
                            let row = src.baseAddress! + ((o.y0 + y - sourceArea.y0) * sourceArea.width + o.x0 - sourceArea.x0) * 3 + c
                            for x in 0..<o.width { p.p[y * o.width + x] = Float(row[x * 3]) / 65535 }
                        }
                        return p
                    }
                    let base = rgb.map { Filters.gauss($0, fine) }
                    let (R, G, B) = (base[0].p, base[1].p, base[2].p)
                    let luma = base[0].map { 0.299 * R[$0] + 0.587 * G[$0] + 0.114 * B[$0] }
                    let mean = Filters.box(luma, r)
                    let square = Filters.box(luma.map { luma.p[$0] * luma.p[$0] }, r)
                    let variance = mean.map { max(0, square.p[$0] - mean.p[$0] * mean.p[$0]) }
                    let peak = Filters.maximum(variance, max(1, r / 2))
                    let flat = Filters.box(peak.map { min(1, max(0, (0.07 - peak.p[$0].squareRoot()) / 0.03)) }, max(1, r / 3))
                    let weight: Plane
                    if s.skinOnly {
                        // Weiche Ellipse um den üblichen Hautbereich in Cr/Cb.
                        weight = Filters.gauss(luma.map { i in
                            let cr = (R[i] - luma.p[i]) * 0.713 + 0.5, cb = (B[i] - luma.p[i]) * 0.564 + 0.5
                            let d = (pow((cr - 0.6) / 0.095, 2) + pow((cb - 0.4) / 0.115, 2)).squareRoot()
                            return min(1, max(0, (1.25 - d) / 0.5)) * min(1, luma.p[i] / 0.12)
                        }, feather)
                    } else { weight = luma.map { _ in 1 } }

                    let shine = gloss?.correction(base, o)
                    for c in 0..<3 {
                        let b = base[c].p, meanC = Filters.box(base[c], r)
                        let cross = Filters.box(luma.map { luma.p[$0] * b[$0] }, r)
                        let slope = mean.map { (cross.p[$0] - mean.p[$0] * meanC.p[$0]) / (variance.p[$0] + eps) }
                        let shift = Filters.box(mean.map { meanC.p[$0] - slope.p[$0] * mean.p[$0] }, r)
                        let gain = Filters.box(slope, r)
                        for y in t.y0..<t.y1 {
                            let m = mask?.row(y)
                            for x in t.x0..<t.x1 {
                                let i = (y - o.y0) * o.width + x - o.x0
                                let masked = m.map { Float($0[x]) / 255 } ?? 1
                                let a = opacity * min(1, weight.p[i]) * masked, dull = (shine?[c].p[i] ?? 0) * matte * masked
                                if a < 0.002 && abs(dull) < 1e-5 { continue }
                                let smooth = b[i] + (gain.p[i] * luma.p[i] + shift.p[i] - b[i]) * flat.p[i]
                                let new = smooth + (rgb[c].p[i] - b[i]) * texture
                                let old = rgb[c].p[i]
                                image.at(x, y)[c] = UInt16((min(1, max(0, old + (new - old) * a + dull)) * 65535).rounded())
                            }
                        }
                    }
                }
                lock.lock()
                done += 1
                try? work.step(Double(done) / Double(tiles.count))
                lock.unlock()
            }
        }
        if work.isCancelled { throw CancellationError() }
    }
}

/// Arbeitsbild mit Schrittliste. Rückgängig sichert je Schritt nur den geänderten Bereich.
final class Editor {
    let original: PixelImage
    let current: PixelImage
    private(set) var steps: [Step] = []
    /// Zustand vor (bzw. beim Wiederholen: nach) einer Änderung: Schrittliste und die Pixel im Bereich.
    private typealias Entry = (steps: [Step], region: Region, pixels: [UInt16])
    private var undoStack: [Entry] = []
    private var redoStack: [Entry] = []

    init(_ image: PixelImage) {
        original = image
        current = image.copy()
    }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Führt den Schritt aus. Bei Fehler oder Abbruch bleibt der alte Zustand erhalten.
    @discardableResult
    func apply(_ step: Step, work: Work = Work(), evenIfEmpty: Bool = false) throws -> Region? {
        guard let region = Engine.affected(step, current) ?? (evenIfEmpty ? Region(x0: 0, y0: 0, x1: 1, y1: 1) : nil) else { return nil }
        let before = current.extract(region)
        do { try Engine.apply(step, to: current, work: work) } catch {
            current.insert(before, at: region)
            throw error
        }
        undoStack.append((steps, region, before))
        steps.append(step)
        redoStack.removeAll()
        return region
    }

    /// Rechnet den letzten Schritt mit neuen Werten.
    func replaceLast(with step: Step, work: Work) throws -> Region? {
        // Der alte Bereich gehört zur Neuzeichnung, auch wenn die Maske kleiner geworden ist.
        guard let old = undo() else { return nil }
        do { return try apply(step, work: work, evenIfEmpty: true).map { $0.union(old) } ?? old } catch { redo(); throw error }
    }

    /// Dodge & Burn während des Malens: legt den Schritt an oder rechnet den letzten nur im Bereich `area` neu.
    /// Die unveränderten Pixel liegen im Verlaufseintrag, er wächst mit der bemalten Fläche.
    func light(_ settings: LightSettings, _ layer: Mask, in area: Region, new: Bool, keepRedo: Bool = false) {
        if new {
            let region = area.grown(256, in: current.width, current.height)
            undoStack.append((steps, region, current.extract(region)))
            steps.append(Step(tool: .light(settings), mask: layer))
        } else {
            steps[steps.count - 1] = Step(tool: .light(settings), mask: layer)
            let last = undoStack.count - 1, old = undoStack[last].region, both = old.union(area)
            if both != old {
                let region = both.grown(max(256, max(both.width, both.height) / 4), in: current.width, current.height)
                var pixels = current.extract(region)
                undoStack[last].pixels.withUnsafeBufferPointer { from in
                    pixels.withUnsafeMutableBufferPointer { to in
                        for y in old.y0..<old.y1 {
                            memcpy(to.baseAddress! + ((y - region.y0) * region.width + old.x0 - region.x0) * 3,
                                   from.baseAddress! + (y - old.y0) * old.width * 3, old.width * 6)
                        }
                    }
                }
                undoStack[last].region = region
                undoStack[last].pixels = pixels
            }
        }
        if !keepRedo { redoStack.removeAll() }
        let region = undoStack[undoStack.count - 1].region
        undoStack[undoStack.count - 1].pixels.withUnsafeBufferPointer {
            Engine.light(settings, layer, from: $0.baseAddress!, region, to: current, in: area)
        }
    }

    /// Zurück zum Original. Zählt als ein Schritt im Verlauf und lässt sich zurücknehmen.
    func reset() -> Region? {
        guard !steps.isEmpty, let first = undoStack.first else { return nil }
        let region = undoStack.dropFirst().reduce(first.region) { $0.union($1.region) }
        undoStack.append((steps, region, current.extract(region)))
        redoStack.removeAll()
        current.insert(original.extract(region), at: region)
        steps = []
        return region
    }

    private func swap(_ from: inout [Entry], _ to: inout [Entry]) -> Region? {
        guard let entry = from.popLast() else { return nil }
        to.append((steps, entry.region, current.extract(entry.region)))
        current.insert(entry.pixels, at: entry.region)
        steps = entry.steps
        return entry.region
    }
    @discardableResult func undo() -> Region? { swap(&undoStack, &redoStack) }
    @discardableResult func redo() -> Region? { swap(&redoStack, &undoStack) }
}
