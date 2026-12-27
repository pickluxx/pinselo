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

/// Glanz auf der Haut: heller und blasser als die Umgebung. Der Ton für die Glanzstelle wird vom matten Rand nach
/// innen aufgefüllt. So schließt er ohne Kante an, und weder Haare noch Schatten verfälschen ihn.
final class Gloss {
    private let scale: Double
    private var delta: [Plane] = []                 // Farbänderung bei voller Stärke, in kleiner Auflösung

    init(_ image: PixelImage, _ tone: SkinTone?) {
        let rgb = Analysis.shrink(image, to: 1200), n = rgb[0].count, (w, h) = (rgb[0].width, rgb[0].height)
        scale = Double(image.width) / Double(w)
        func light(_ v: [Plane]) -> Plane { v[0].map { 0.299 * v[0].p[$0] + 0.587 * v[1].p[$0] + 0.114 * v[2].p[$0] } }
        let sharp = light(rgb), soft = rgb.map { Filters.gauss($0, 1.5) }, luma = light(soft)
        func place(_ i: Int) -> (Float, Float) { ((Float(i % w) + 0.5) / Float(w), (Float(i / w) + 0.5) / Float(h)) }
        // Mit Gesicht zählt nur dessen Umgebung: Glanz auf Wänden oder Kleidung geht die Haut nichts an.
        let near = tone.map { t in luma.map { let (u, v) = place($0); return min(1, max(0, 2.2 - t.distance(u, v))) } }
        let skin = luma.map { i -> Float in
            guard let tone else { return SkinTone.usual(soft[0].p[i], soft[2].p[i], luma.p[i]) }
            let (u, v) = place(i)
            return tone.probability(soft[0].p[i], soft[1].p[i], soft[2].p[i], u, v) * near!.p[i]
        }
        delta = rgb.map { _ in Plane(w, h) }
        let sure = (0..<n).filter { skin.p[$0] > 0.6 && luma.p[$0] > 0.2 }
        guard sure.count > 100 else { return }
        let values = sure.map { luma.p[$0] }.sorted(), middle = values[values.count / 2]
        let sigma = min(105, max(5, Float(sure.count).squareRoot() * 0.13))
        func average(_ v: Plane, _ weight: Plane, _ s: Float) -> Plane {
            let a = Filters.gauss(v.map { v.p[$0] * weight.p[$0] }, s), b = Filters.gauss(weight, s)
            return a.map { a.p[$0] / max(1e-4, b.p[$0]) }
        }
        // Haare: feine, starke Helligkeitssprünge.
        let mean = Filters.box(sharp, 2), square = Filters.box(sharp.map { sharp.p[$0] * sharp.p[$0] }, 2)
        let hair = Filters.gauss(mean.map { min(1, max(0, (max(0, square.p[$0] - mean.p[$0] * mean.p[$0]).squareRoot() - 0.035) / 0.03)) }, 2)
        let plain = skin.map { skin.p[$0] * (1 - hair.p[$0]) * (abs(luma.p[$0] / middle - 1) < 0.25 ? 1 : 0.02) }
        let level = average(luma, plain, sigma)
        let color = luma.map { (soft[0].p[$0] - soft[2].p[$0]) / max(0.05, luma.p[$0]) }, usual = average(color, plain, sigma)
        // Weißer Glanz hat keine Hautfarbe mehr. Von Haut umschlossene Löcher zählen mit, Flächen daneben nicht.
        let r = max(2, Int(sigma * 0.8)), wide = Filters.maximum(skin, r), shrunk = Filters.maximum(wide.map { 1 - wide.p[$0] }, r)
        let found = luma.map { i -> Float in
            let pale = min(1, max(0, 0.95 - color.p[i] / max(0.05, usual.p[i])) * 4), bright = min(1, max(0, (luma.p[i] / max(0.05, level.p[i]) - 1.02) / 0.08))
            // Am Gesicht gemessene Haut schließt weißen Glanz schon ein. Dann bleibt weiße Kleidung am Hals außen vor.
            let enclosed = tone != nil ? skin.p[i] : min(1, max(0, (0.7 - shrunk.p[i]) / 0.4))
            return pale * bright * enclosed * (1 - hair.p[i])
        }
        // Etwas größer als die Fundstelle, damit der Rand wirklich matt ist.
        let area = Filters.gauss(Filters.maximum(found, max(2, Int(sigma * 0.12))), max(1.5, sigma * 0.08))
        let weight = luma.map { i -> Float in
            let q = luma.p[i] / max(0.05, level.p[i])
            // Blasse Haut ist selbst noch Glanz und taugt nicht als Vorbild.
            let warm = min(1, max(0.02, (color.p[i] / max(0.05, usual.p[i]) - 0.65) / 0.2))
            return warm * skin.p[i] * (1 - hair.p[i]) * pow(1 - min(1, area.p[i]), 4) * (q > 0.82 && q < 1.35 ? 1 : 0)
        }
        let fill = soft.map { Filters.gauss(Gloss.fill($0, weight), max(1, sigma * 0.06)) }, target = light(fill)
        // Glanz sind einzelne Stellen. Ist das halbe Gesicht hell und blass, ist es Sonnenlicht und bleibt.
        let covered = (0..<n).reduce(Float(0)) { $0 + min(1, area.p[$1]) * skin.p[$1] } / max(1, (0..<n).reduce(Float(0)) { $0 + skin.p[$1] })
        let local = min(1, max(0, (0.5 - covered) / 0.2))
        let own = tone == nil ? nil : Filters.gauss(skin, max(1, sigma * 0.06))
        for i in 0..<n where area.p[i] > 0.004 {
            let drop = max(0, luma.p[i] - target.p[i]) / max(0.05, luma.p[i])
            // Nur abdunkeln, höchstens um gut ein Fünftel, und einen Rest an Licht lassen.
            let k = local * min(1, (own?.p[i] ?? 1) * 1.4) * min(1, area.p[i]) * 0.85 * min(1, max(0, (luma.p[i] - target.p[i]) / 0.03)) / max(1, drop / 0.22)
            for c in 0..<3 { delta[c].p[i] = (fill[c].p[i] - soft[c].p[i]) * k }
        }
    }

    /// Füllt Stellen ohne Gewicht weich aus ihrer Umgebung (Mitteln in halbierten Stufen und zurück).
    private static func fill(_ v: Plane, _ weight: Plane) -> Plane {
        guard min(v.width, v.height) > 2 else {
            var a: Float = 0, b: Float = 1e-6
            for i in 0..<v.count { a += v.p[i] * weight.p[i]; b += weight.p[i] }
            let m = a / b
            return v.map { _ in m }
        }
        let w = (v.width + 1) / 2, h = (v.height + 1) / 2, half = Plane(w, h), sum = Plane(w, h)
        for y in 0..<v.height { for x in 0..<v.width {
            let i = y * v.width + x, o = y / 2 * w + x / 2
            half.p[o] += v.p[i] * weight.p[i]; sum.p[o] += weight.p[i]
        } }
        for i in 0..<half.count { half.p[i] /= max(1e-6, sum.p[i]); sum.p[i] = min(1, sum.p[i]) }
        let coarse = fill(half, sum)
        return v.map { i in
            let own = min(1, weight.p[i])
            return own >= 1 ? v.p[i] : v.p[i] * own + sample(coarse, (Double(i % v.width) + 0.5) / 2 - 0.5, (Double(i / v.width) + 0.5) / 2 - 0.5) * (1 - own)
        }
    }

    private static func sample(_ p: Plane, _ x: Double, _ y: Double) -> Float {
        let u = min(max(x, 0), Double(p.width - 1)), v = min(max(y, 0), Double(p.height - 1))
        let i = Int(u), j = Int(v), i1 = min(i + 1, p.width - 1), j1 = min(j + 1, p.height - 1), fx = Float(u - Double(i)), fy = Float(v - Double(j))
        let a = p.p[j * p.width + i] * (1 - fx) + p.p[j * p.width + i1] * fx, b = p.p[j1 * p.width + i] * (1 - fx) + p.p[j1 * p.width + i1] * fx
        return a * (1 - fy) + b * fy
    }

    /// Mittlere Aufhellung durch Glanz in der Fläche, für die `counts` zutrifft (Bildkoordinaten).
    func amount(where counts: (Int, Int) -> Bool) -> Double {
        var sum = 0.0, n = 0.0
        for y in 0..<delta[0].height { for x in 0..<delta[0].width where counts(Int(Double(x) * scale), Int(Double(y) * scale)) {
            let i = y * delta[0].width + x
            sum -= Double(0.299 * delta[0].p[i] + 0.587 * delta[1].p[i] + 0.114 * delta[2].p[i]); n += 1
        } }
        return n > 0 ? sum / n : 0
    }

    /// Farbänderung je Kanal bei voller Stärke für den Bildausschnitt. Poren und Fältchen bleiben unverändert.
    func correction(_ area: Region) -> [Plane] {
        delta.map { d in
            let out = Plane(area.width, area.height)
            for y in 0..<area.height { for x in 0..<area.width {
                out.p[y * area.width + x] = Gloss.sample(d, (Double(area.x0 + x) + 0.5) / scale - 0.5, (Double(area.y0 + y) + 0.5) / scale - 0.5)
            } }
            return out
        }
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
        let tone = s.skinOnly || s.shine > 0 ? SkinTone(image, Analysis.shrink(image, to: 1200)) : nil
        let gloss = s.shine > 0 ? Gloss(image, tone) : nil, matte = Float(s.shine) / 100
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
                        weight = Filters.gauss(luma.map { i in
                            guard let tone else { return SkinTone.usual(R[i], B[i], luma.p[i]) }
                            return tone.probability(R[i], G[i], B[i], (Float(o.x0 + i % o.width) + 0.5) / Float(image.width), (Float(o.y0 + i / o.width) + 0.5) / Float(image.height))
                        }, feather)
                    } else { weight = luma.map { _ in 1 } }

                    let shine = gloss?.correction(o)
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
