// Prüft Bildkern und Oberfläche ohne Photoshop. Start über native/Tests/run.sh
import AppKit
import SwiftUI
import UniformTypeIdentifiers

var failures = 0
func check(_ ok: Bool, _ name: String) { print(ok ? "  ok  " : "  FAIL", name); if !ok { failures += 1 } }
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lair-swift-\(getpid())")
let shots = ProcessInfo.processInfo.environment["LAIR_SHOTS"].map { URL(fileURLWithPath: $0) } ?? tmp

struct Random { var s: UInt64 = 42
    mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 33) / Double(1 << 31) }
    mutating func normal() -> Double { (0..<6).reduce(0) { a, _ in a + next() } / 0.707 - 4.243 } }

/// Ziegelwand mit blauem Ball, rechts eine Hautfläche mit Flecken und Poren.
func scene(_ w: Int, _ h: Int, ball: (x: Int, y: Int, r: Int)?) -> PixelImage {
    var rng = Random()
    let img = PixelImage(width: w, height: h, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    let blot = Plane(w, h); for i in 0..<w * h { blot.p[i] = Float(rng.normal()) }
    let blotch = Filters.gauss(blot, 7)
    for y in 0..<h { for x in 0..<w {
        var c: [Double]
        let joint = y % 48 < 5 || (x + (y / 48 % 2) * 48) % 96 < 5
        c = joint ? [0.75, 0.73, 0.70] : [0.45, 0.47, 0.52]
        let ex = (Double(x) - Double(w) * 0.72) / (Double(w) * 0.17), ey = (Double(y) - Double(h) * 0.5) / (Double(h) * 0.38)
        if ex * ex + ey * ey < 1 { let b = Double(blotch.p[y * w + x]) * 0.55; c = [0.80 * (1 + 0.35 * b), 0.61 * (1 + 0.7 * b), 0.51 * (1 + 0.8 * b)] }
        let n = rng.normal() * 0.012
        if let ball, (x - ball.x) * (x - ball.x) + (y - ball.y) * (y - ball.y) < ball.r * ball.r { c = [0.05, 0.2, 0.8] }
        for k in 0..<3 { img.at(x, y)[k] = UInt16(min(1, max(0, c[k] + n)) * 65535) }
    } }
    return img
}
func disc(_ w: Int, _ h: Int, _ x: Int, _ y: Int, _ r: Double) -> Mask {
    let m = Mask(width: w, height: h); Brush(radius: r, softness: 0.1).dab(m, Double(x), Double(y), erase: false); return m }
func same(_ a: PixelImage, _ b: PixelImage) -> Bool { memcmp(a.data, b.data, a.width * a.height * 6) == 0 }
func maxDiff(_ a: PixelImage, _ b: PixelImage) -> Int { (0..<a.width * a.height * 3).reduce(0) { max($0, abs(Int(a.data[$1]) - Int(b.data[$1]))) } }

func core() throws {
    print("Dateien")
    let small = scene(301, 203, ball: nil)
    for bits in [8, 16] { for type in [UTType.tiff, .png] {
        small.bits = bits
        let url = tmp.appendingPathComponent("t.\(type.preferredFilenameExtension!)")
        try small.save(url, type: type)
        let a = try PixelImage.load(url); try a.save(url, type: type); let b = try PixelImage.load(url)
        check(a.bits == bits && same(a, b) && maxDiff(a, small) <= (bits == 8 ? 129 : 0), "\(type.preferredFilenameExtension!) \(bits) Bit bitgenau")
    } }
    // Drehung aus den Kameradaten
    small.bits = 8
    let rot = tmp.appendingPathComponent("rot.png"); try small.save(rot, type: .png)
    let cg = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(rot as CFURL, nil)!, 0, nil)!
    for o in 2...8 {
        let u = tmp.appendingPathComponent("o\(o).tiff")
        let d = CGImageDestinationCreateWithURL(u as CFURL, UTType.tiff.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, cg, [kCGImagePropertyOrientation: o] as CFDictionary); CGImageDestinationFinalize(d)
        let mine = try PixelImage.load(u)
        let ref = CGImageSourceCreateThumbnailAtIndex(CGImageSourceCreateWithURL(u as CFURL, nil)!, 0,
            [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 301] as CFDictionary)!
        let r = tmp.appendingPathComponent("r.png"), rd = CGImageDestinationCreateWithURL(r as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(rd, ref, nil); CGImageDestinationFinalize(rd)
        let apple = try PixelImage.load(r)
        check(mine.width == apple.width && mine.height == apple.height && maxDiff(mine, apple) <= 257 * 3, "Ausrichtung \(o) wie bei Apple")
    }

    print("Objekt entfernen (echtes Modell)")
    let w = 1500, h = 1000, ball = (x: 330, y: 420, r: 80)
    let clean = scene(w, h, ball: nil), img = scene(w, h, ball: ball)
    let mask = disc(w, h, ball.x, ball.y, 92), editor = Editor(img)
    let t = Date()
    let region = try editor.apply(Step(tool: .remove(grow: 6), mask: mask))!
    print(String(format: "  Laden + Rechnen: %.1f s", Date().timeIntervalSince(t)))
    var err = 0.0, n = 0.0, outside = true
    for y in 0..<h { for x in 0..<w { for c in 0..<3 {
        if mask.row(y)[x] > 0 { err += abs(Double(editor.current.at(x, y)[c]) - Double(clean.at(x, y)[c])) / 65535; n += 1 }
        if x < region.x0 || x >= region.x1 || y < region.y0 || y >= region.y1 { outside = outside && editor.current.at(x, y)[c] == img.at(x, y)[c] }
    } } }
    check(err / n < 0.06, String(format: "Mauerwerk rekonstruiert (mittlere Abweichung %.3f)", err / n))
    check(outside, "Pixel ausserhalb bitgenau")

    print("Porträt")
    let before = editor.current.copy(); var s = SkinSettings(); s.opacity = 100; s.smooth = 60; s.radius = 14
    try editor.apply(Step(tool: .skin(s), mask: nil))
    func band(_ i: PixelImage, _ lo: Float?, _ hi: Float) -> Double {
        let r = Region(x0: Int(Double(w) * 0.62), y0: 350, x1: Int(Double(w) * 0.82), y1: 650), p = Plane(r.width, r.height)
        for y in 0..<r.height { for x in 0..<r.width { p.p[y * r.width + x] = Float(i.at(r.x0 + x, r.y0 + y)[1]) / 65535 } }
        let a = lo.map { Filters.gauss(p, $0) } ?? p, b = Filters.gauss(p, hi)
        return ((0..<p.count).reduce(0.0) { $0 + pow(Double(a.p[$1] - b.p[$1]), 2) } / Double(p.count)).squareRoot() }
    check(band(editor.current, 4, 20) / band(before, 4, 20) < 0.6, "Flecken geglättet")
    check(band(editor.current, nil, 1) / band(before, nil, 1) > 0.85, "Poren erhalten")
    // Die frisch aufgefüllte Stelle zählt nicht: ihr Ziegelton darf in den Hautbereich fallen.
    let filledArea = Engine.dilate(editor.steps[0].mask!, img.bounds, by: 12)
    var touched = Region(x0: w, y0: h, x1: 0, y1: 0), count = 0
    for y in 0..<h { for x in 0..<Int(Double(w) * 0.5) where (0..<3).contains(where: { editor.current.at(x, y)[$0] != before.at(x, y)[$0] }) && filledArea.row(y)[x] == 0 { count += 1; touched = Region(x0: min(touched.x0, x), y0: min(touched.y0, y), x1: max(touched.x1, x + 1), y1: max(touched.y1, y + 1)) } }
    check(count == 0, "Wand unberührt \(count) Pixel \(touched)")
    let final = editor.current.copy()
    editor.undo(); editor.undo(); check(same(editor.current, img), "Rückgängig"); editor.redo(); editor.redo(); check(same(editor.current, final), "Wiederholen")

    print("Rezept")
    let json = try Recipe(steps: editor.steps, width: w, height: h).json()
    check(json.allSatisfy { $0 < 128 }, "ASCII, \(json.count) Bytes")
    let again = Editor(img), decoded = try JSONDecoder().decode(Recipe.self, from: json)
    for step in try decoded.steps(width: w, height: h) { try again.apply(step) }
    check(maxDiff(again.current, final) < 200, "reproduziert das Ergebnis (max. \(maxDiff(again.current, final)) von 65535)")
    check(try decoded.steps(width: w / 2, height: h / 2)[0].mask!.bounds()!.width < 100, "skaliert mit")
    if ProcessInfo.processInfo.environment["LAIR_RECIPE"] != nil {
        let m = disc(400, 300, 200, 150, 40); var k = SkinSettings(); k.skinOnly = false; k.radius = 6
        try Recipe(steps: [Step(tool: .remove(grow: 4), mask: m), Step(tool: .skin(k), mask: m)], width: 400, height: 300).json()
            .write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["LAIR_RECIPE"]!))
    }

    print("Grenzfälle")
    let edge = Mask(width: w, height: h); for y in 0..<40 { for x in 0..<60 { edge.row(y)[x] = 255; edge.row(h - 1 - y)[w - 1 - x] = 255 } }
    try Editor(img).apply(Step(tool: .remove(grow: 5), mask: edge)); check(true, "Masken am Rand")
    let e2 = Editor(small); try e2.apply(Step(tool: .remove(grow: 3), mask: disc(301, 203, 100, 100, 20))); check(!same(e2.current, small), "Bild kleiner als das Modellfenster")
    let e3 = Editor(img)
    do { try e3.apply(Step(tool: .remove(grow: 3), mask: Mask(width: w, height: h, fill: 255))); check(false, "volle Maske") } catch { check(same(e3.current, img), "volle Maske: verständlicher Fehler") }
    let big = scene(6000, 4000, ball: (2500, 2000, 700)), e4 = Editor(big), t4 = Date()
    try e4.apply(Step(tool: .remove(grow: 20), mask: disc(6000, 4000, 2500, 2000, 760)))
    print(String(format: "  1500-px-Loch in 24 MP: %.1f s", Date().timeIntervalSince(t4)))
    let spots = Mask(width: 6000, height: 4000); var rng = Random()
    for _ in 0..<40 { Brush(radius: 12, softness: 0).dab(spots, 500 + rng.next() * 1500, 500 + rng.next() * 1500, erase: false) }
    let t5 = Date(); try e4.apply(Step(tool: .remove(grow: 4), mask: spots)); print(String(format: "  40 Flecken: %.1f s", Date().timeIntervalSince(t5)))
    let t6 = Date(); try e4.apply(Step(tool: .skin(s), mask: nil)); print(String(format: "  Haut, 24 MP: %.1f s", Date().timeIntervalSince(t6)))
    let work = Work(); work.cancel(); let was = e4.current.copy()
    do { try e4.apply(Step(tool: .skin(s), mask: nil), work: work); check(false, "Abbruch") } catch { check(same(was, e4.current) && e4.steps.count == 3, "Abbruch hinterlässt nichts") }
}

/// Glatter Verlauf mit dunklen Punkten. Glatte Bilder brachten das 16-Bit-Modell in Beta 1 zum Scheitern.
func smooth(_ w: Int, _ h: Int, dots: [(Int, Int)]) -> PixelImage {
    let im = PixelImage(width: w, height: h, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    for y in 0..<h { for x in 0..<w {
        var f = 1.0; for d in dots { let q = hypot(Double(x - d.0), Double(y - d.1)) / 12; if q < 3 { f -= 0.3 * exp(-q * q) } }
        for c in 0..<3 { im.at(x, y)[c] = UInt16(([0.78, 0.60, 0.50][c] + 0.1 * Double(x) / Double(w) - 0.08 * Double(y) / Double(h)) * f * 65535) }
    } }
    return im
}
func smoothImages() throws {
    print("Glatte Bilder")
    for (name, dots) in [("Mitte", [(1000, 700)]), ("Ecke oben links", [(12, 12)]), ("alle Ecken und Ränder", [(10, 10), (1990, 10), (10, 1390), (1990, 1390), (900, 8), (8, 700)])] {
        let truth = smooth(2000, 1400, dots: []), im = smooth(2000, 1400, dots: dots), m = Mask(width: 2000, height: 1400)
        for d in dots { Brush(radius: 34, softness: 0).dab(m, Double(d.0), Double(d.1), erase: false) }
        try Engine.remove(m, grow: 4, from: im, work: Work())
        if name == "Mitte" { try im.save(shots.appendingPathComponent("glatt_mitte.png"), type: .png) }
        var worst = 0.0, sum = 0.0, n = 0.0
        for y in 0..<1400 { for x in 0..<2000 where m.row(y)[x] > 0 { for c in 0..<3 { let e = abs(Double(im.at(x, y)[c]) - Double(truth.at(x, y)[c])) / 65535; worst = max(worst, e); sum += e; n += 1 } } }
        check(sum / n < 0.005 && worst < 0.025, String(format: "%@: Abweichung im Mittel %.4f, höchstens %.3f", name, sum / n, worst))
    }
}

func tiling() throws {
    print("Vier Stellen je Durchlauf")
    for (name, truth) in [("Mauer", scene(1500, 1000, ball: nil)), ("Haut", portrait(2000, spots: []))] {
        let m = Mask(width: truth.width, height: truth.height)
        let points = name == "Mauer" ? [(150, 150), (650, 200), (250, 800), (700, 820), (150, 480), (680, 520)] : [(700, 1100), (1300, 1100), (1000, 560), (1000, 1480), (740, 800), (1280, 760), (620, 1300), (930, 1750)]
        for d in points { Brush(radius: 20, softness: 0).dab(m, Double(d.0), Double(d.1), erase: false) }
        var dev: [Double] = []
        for tiled in [false, true] {
            Engine.tileSmallSpots = tiled; let im = truth.copy(), t = Date(); try Engine.remove(m, grow: 4, from: im, work: Work())
            var sum = 0.0, n = 0.0
            for i in 0..<m.count where m.data[i] > 0 { for c in 0..<3 { sum += abs(Double(im.data[i * 3 + c]) - Double(truth.data[i * 3 + c])) / 65535; n += 1 } }
            dev.append(sum / n); print(String(format: "  %@ %@: Abweichung %.4f, %.1f s", name, tiled ? "zu viert" : "einzeln", sum / n, Date().timeIntervalSince(t)))
            if tiled { try im.save(shots.appendingPathComponent("vier_\(name).png"), type: .png) }
        }
        check(dev[1] < dev[0] * 1.25 + 0.003, "\(name): Qualität bleibt")
    }
}

func glossTest() throws {
    print("Glanz")
    let places = [(x: 500.0, y: 270.0, r: 70.0, a: 0.6), (x: 500.0, y: 505.0, r: 28.0, a: 0.6), (x: 350.0, y: 545.0, r: 45.0, a: 0.5), (x: 650.0, y: 545.0, r: 45.0, a: 0.5)]
    func mean(_ i: PixelImage, _ x: Double, _ y: Double, _ r: Double) -> [Double] {
        let k = Double(i.width) / 1000; var s = [0.0, 0, 0], n = 0.0
        for yy in Int((y - r) * k)..<Int((y + r) * k) { for xx in Int((x - r) * k)..<Int((x + r) * k) { for c in 0..<3 { s[c] += Double(i.at(xx, yy)[c]) / 65535 }; n += 1 } }
        return s.map { $0 / n } }
    for size in [1000, 3000] {
        let matt = portrait(size, spots: []), shiny = portrait(size, spots: [], shine: places), k = Double(size) / 1000
        let a = try Analysis(shiny, work: Work()), m = a.portraitMask(within: nil)
        var s = SkinSettings(); s.opacity = 0; s.shine = 100; s.radius = 4.5 * k
        let im = shiny.copy(), t = Date(); try Engine.apply(Step(tool: .skin(s), mask: m), to: im, work: Work()); let time = Date().timeIntervalSince(t)
        if size == 1000 { try shiny.save(shots.appendingPathComponent("glanz_vorher.png"), type: .png); try im.save(shots.appendingPathComponent("glanz_nachher.png"), type: .png) }
        for p in places {
            let was = mean(shiny, p.x, p.y, p.r * 0.35), now = mean(im, p.x, p.y, p.r * 0.35), goal = mean(matt, p.x, p.y, p.r * 0.35)
            let l = { (v: [Double]) in 0.299 * v[0] + 0.587 * v[1] + 0.114 * v[2] }, left = (l(now) - l(goal)) / (l(was) - l(goal))
            check(left < 0.6 && left > -0.25, String(format: "%d px, Stelle %.0f/%.0f: Glanz %.2f, danach %.2f, matt %.2f, Rest %.0f %%", size, p.x, p.y, l(was), l(now), l(goal), left * 100)) }
        let rings = stride(from: 5.0, through: 75, by: 10).map { r -> Double in      // Helligkeit auf der Stirn von innen nach außen
            var v = 0.0, n = 0.0
            for w in stride(from: 0.0, to: 6.28, by: 0.02) { let p = im.at(Int((500 + cos(w) * r) * k), Int((270 + sin(w) * r) * k)); v += Double(p[1]) / 65535; n += 1 }
            return v / n }
        check(zip(rings, rings.dropFirst()).allSatisfy { $0 > $1 - 0.012 }, "Keine Ringe: " + rings.map { String(format: "%.3f", $0) }.joined(separator: " "))
        // Matte Haut darf sich kaum ändern, Augen und Hintergrund gar nicht.
        let calm = matt.copy(); try Engine.apply(Step(tool: .skin(s), mask: m), to: calm, work: Work()); var sum = 0.0, n = 0.0
        for y in stride(from: 0, to: size, by: 3) { for x in stride(from: 0, to: size, by: 3) where m.row(y)[x] > 200 { for c in 0..<3 { sum += abs(Double(calm.at(x, y)[c]) - Double(matt.at(x, y)[c])) / 65535; n += 1 } } }
        check(sum / n < 0.006, String(format: "Matte Haut bleibt (mittlere Änderung %.4f), %.1f s", sum / n, time))
        check(mean(im, 405, 430, 15) == mean(shiny, 405, 430, 15) && mean(im, 60, 60, 40) == mean(shiny, 60, 60, 40), "Augen und Hintergrund bitgenau")
        let onShiny = a.skinSettings()?.shine ?? -1, onMatt = try Analysis(matt, work: Work()).skinSettings()?.shine ?? 99
        check(onShiny >= 20 && onMatt == 0, "Automatik erkennt Glanz: glänzend \(onShiny), matt \(onMatt)")
    }
    let old = try JSONDecoder().decode(SkinSettings.self, from: Data(#"{"opacity":40,"smooth":30,"texture":80,"radius":9,"skinOnly":true}"#.utf8))
    check(old.shine == 0 && old.opacity == 40, "Alte Rezepte ohne Glanz lesbar")
}

func lightTest() throws {
    print("Dodge & Burn")
    let im = PixelImage(width: 256, height: 8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    for y in 0..<8 { for x in 0..<256 { for c in 0..<3 { im.at(x, y)[c] = UInt16(Double(x) * 257 * [1, 0.8, 0.65][c]) } } }
    func run(_ value: UInt8, _ tones: LightSettings.Tones, _ strength: Double = 100) throws -> PixelImage {
        let out = im.copy(); try Engine.apply(Step(tool: .light(LightSettings(strength: strength, tones: tones)), mask: Mask(width: 256, height: 8, fill: value)), to: out, work: Work()); return out }
    func red(_ i: PixelImage, _ x: Int) -> Int { Int(i.at(x, 3)[0]) }
    for tones in [LightSettings.Tones.shadows, .midtones, .highlights, .all] {
        let up = try run(255, tones), down = try run(0, tones)
        check((0..<256).allSatisfy { red(up, $0) >= red(im, $0) && red(down, $0) <= red(im, $0) }, "\(tones): heller und dunkler")
        check((1..<256).allSatisfy { red(up, $0) >= red(up, $0 - 1) && red(down, $0) >= red(down, $0 - 1) }, "\(tones): Verlauf bleibt monoton")
    }
    let up = try run(255, .all), mid = try run(255, .midtones), low = try run(255, .shadows), high = try run(255, .highlights)
    check(red(up, 0) == 0 && red(up, 255) == 65535, "Schwarz und Weiß bleiben")
    check(abs(Double(up.at(120, 3)[2]) / Double(up.at(120, 3)[0]) - 0.65) < 0.001, "Farbton bleibt")
    func gain(_ i: PixelImage, _ x: Int) -> Double { Double(red(i, x)) / Double(red(im, x)) }
    check(gain(low, 40) > gain(high, 40) + 0.2 && gain(high, 210) > gain(low, 210) + 0.04 && gain(mid, 130) > 1.15, "Tonbereiche trennen")
    let none = try run(128, .all), zero = try run(255, .all, 0)
    check(same(none, im) && same(zero, im), "Neutral und Stärke 0 ändern nichts")
    let layer = Mask(width: 256, height: 8, fill: 128); for x in 20..<60 { layer.row(2)[x] = 0; layer.row(3)[x] = 220 }
    let step = Step(tool: .light(LightSettings(strength: 70, tones: .shadows)), mask: layer)
    let back = try JSONDecoder().decode(Recipe.self, from: try Recipe(steps: [step], width: 256, height: 8).json()).steps(width: 256, height: 8)
    check(back[0].tool == step.tool && back[0].mask!.extract(im.bounds) == layer.extract(im.bounds), "Rezept für Photoshop")
}

func autoLightTest() throws {
    print("Dodge & Burn, Automatik")
    // Helle und dunkle Flecken auf Stirn und Wangen, dieselben Stellen im Vergleichsbild ohne Flecken.
    let patches = [(400.0, 290.0, -0.10), (470.0, 270.0, 0.08), (560.0, 280.0, -0.09), (350.0, 540.0, -0.10), (390.0, 590.0, 0.08), (640.0, 560.0, -0.10), (600.0, 600.0, 0.08), (500.0, 330.0, 0.07)]
    for size in [1000, 3000] {
        let clean = portrait(size, spots: []), k = Double(size) / 1000, im = clean.copy()
        for y in 0..<size { for x in 0..<size { var f = 1.0
            for p in patches { let q = hypot(Double(x) / k - p.0, Double(y) / k - p.1) / 14; if q < 3 { f *= 1 + p.2 * exp(-q * q) } }
            if f != 1 { for c in 0..<3 { im.at(x, y)[c] = UInt16(min(65535, Double(im.at(x, y)[c]) * f)) } } } }
        func mean(_ i: PixelImage, _ x: Double, _ y: Double, _ r: Double) -> Double { var s = 0.0, n = 0.0
            for yy in Int((y - r) * k)..<Int((y + r) * k) { for xx in Int((x - r) * k)..<Int((x + r) * k) { s += Double(i.at(xx, yy)[1]) / 65535; n += 1 } }; return s / n }
        let a = try Analysis(im, work: Work()), t = Date(), even = a.lightLayer(.even, within: nil)!, time = Date().timeIntervalSince(t)
        let out = im.copy(); try Engine.apply(Step(tool: .light(LightSettings(strength: 70, tones: .all)), mask: even), to: out, work: Work())
        let was = patches.map { abs(mean(im, $0.0, $0.1, 5) - mean(clean, $0.0, $0.1, 5)) }.reduce(0, +), now = patches.map { abs(mean(out, $0.0, $0.1, 5) - mean(clean, $0.0, $0.1, 5)) }.reduce(0, +)
        check(a.faces.count == 1 && now < was * 0.6, String(format: "%d px: Flecken auf %.0f %% gemildert, %.1f s", size, now / was * 100, time))
        check(mean(out, 405, 430, 14) == mean(im, 405, 430, 14) && mean(out, 60, 60, 30) == mean(im, 60, 60, 30), "Augen und Hintergrund bitgenau")
        // Poren: feinste Unterschiede benachbarter Pixel müssen bleiben.
        func grain(_ i: PixelImage) -> Double { var s = 0.0; for y in Int(260 * k)..<Int(320 * k) { for x in Int(430 * k)..<Int(560 * k) { s += abs(Double(i.at(x, y)[1]) - Double(i.at(x + 1, y)[1])) } }; return s }
        check(abs(grain(out) / grain(im) - 1) < 0.05, "Poren bleiben")
        let form = a.lightLayer(.sculpt, within: nil)!, shaped = im.copy(); try Engine.apply(Step(tool: .light(LightSettings(strength: 50, tones: .all)), mask: form), to: shaped, work: Work())
        let before = mean(im, 500, 300, 25) - mean(im, 335, 500, 20), after = mean(shaped, 500, 300, 25) - mean(shaped, 335, 500, 20)
        check(after > before * 1.15 && after < before * 2, String(format: "Modellieren: Stirn zu Wange %.3f → %.3f", before, after))
        if size == 1000 { for (n, i) in [("vorher", im), ("ausgeglichen", out), ("modelliert", shaped)] { try i.save(shots.appendingPathComponent("db_\(n).png"), type: .png) } }
    }
    let wall = try Analysis(scene(1200, 800, ball: nil), work: Work()); print("  Mauer:", wall.lightLayer(.even, within: nil) == nil ? "keine Haut" : "als Haut erkannt")
}

/// Entglänzte Stellen müssen zur matten Haut ringsum passen: nicht dunkler, nicht grauer.
func shineMatches(_ im: PixelImage, _ name: String) throws {
    let a = try Analysis(im, work: Work()), out = im.copy()
    check(!a.faces.isEmpty, "\(name): Gesicht erkannt")
    var s = SkinSettings(); s.opacity = 0; s.shine = 100; try Engine.apply(Step(tool: .skin(s), mask: a.portraitMask(within: nil)), to: out, work: Work())
    func luma(_ i: PixelImage, _ x: Int, _ y: Int) -> Double { let p = i.at(x, y); return (0.299 * Double(p[0]) + 0.587 * Double(p[1]) + 0.114 * Double(p[2])) / 65535 }
    func tint(_ i: PixelImage, _ x: Int, _ y: Int) -> Double { let p = i.at(x, y); return Double(Int(p[0]) - Int(p[2])) / 65535 / max(0.05, luma(i, x, y)) }
    let changed = Mask(width: im.width, height: im.height); var strong: [(Int, Int)] = []
    for y in 0..<im.height { for x in 0..<im.width { let d = luma(im, x, y) - luma(out, x, y); if d > 0.005 { changed.row(y)[x] = 255 }; if d > 0.04 { strong.append((x, y)) } } }
    guard strong.count > 200, let box = changed.bounds() else { return check(false, "\(name): kein Glanz gefunden") }
    let k = Int(a.faces[0].width * a.scale * 0.04), ring = Engine.dilate(changed, box, by: k)
    // Je Glanzstelle vergleichen: Umgebung im Kasten von 15 % Gesichtsbreite.
    var worstLight = 1.0, worstTint = 1.0, greyer = 0.0; let r = Int(a.faces[0].width * a.scale * 0.15)
    for (x, y) in strong.enumerated().filter({ $0.offset % (strong.count / 40 + 1) == 0 }).map(\.element) {
        var l = 0.0, t = 0.0, n = 0.0, ol = 0.0, ot = 0.0, on = 0.0, before = 0.0
        for yy in stride(from: max(0, y - r), to: min(im.height, y + r), by: 2) { for xx in stride(from: max(0, x - r), to: min(im.width, x + r), by: 2) {
            if changed.row(yy)[xx] == 0, ring.row(yy)[xx] > 0, tint(im, xx, yy) > 0.2, luma(im, xx, yy) > 0.5 { l += luma(im, xx, yy); t += tint(im, xx, yy); n += 1 }
            if abs(xx - x) < 6, abs(yy - y) < 6 { ol += luma(out, xx, yy); ot += tint(out, xx, yy); before += tint(im, xx, yy); on += 1 } } }
        greyer = max(greyer, (before - ot) / on)
        if n > 50 { worstLight = min(worstLight, ol / on / (l / n)); worstTint = min(worstTint, ot / on / (t / n)) } }
    // Farbloser Glanz lässt sich nicht immer ganz einfärben. Grauer als vorher darf aber nichts werden.
    check(worstLight > 0.92 && greyer < 0.02, String(format: "%@: Glanzstellen passen zur Umgebung (Helligkeit mind. %.2f, höchstens %.3f grauer als vorher, Farbe mind. %.2f der Umgebung)", name, worstLight, greyer, worstTint))
    let auto = a.skinSettings()!; check(auto.smooth <= 55 && auto.opacity <= 70, "\(name): Automatik bleibt natürlich (Glättung \(auto.smooth), Deckkraft \(auto.opacity), Glanz \(auto.shine))")
}
func photoTest() throws {
    guard let path = ProcessInfo.processInfo.environment["PINSELO_PHOTO"], FileManager.default.fileExists(atPath: path) else { return print("Echtes Foto: übersprungen (PINSELO_PHOTO)") }
    print("Echtes Foto (nur lokal)"); try shineMatches(try PixelImage.load(URL(fileURLWithPath: path)), "Foto")
}

/// Viele Punkte im Gesicht: rote sind Pickel und werden gefunden, braune sind Sommersprossen und bleiben.
func pimplesTest() throws {
    print("Pickel und Sommersprossen")
    var places: [(Int, Int)] = []
    for j in 0..<8 { for i in 0..<11 {
        let x = 300 + i * 40 + j % 2 * 18, y = 235 + j * 26
        if y < 345, hypot(Double(x - 500) / 1.25, Double(y - 430)) < 215 { places.append((x, y)) }
    } }
    for j in 0..<6 { for i in 0..<4 { places.append((300 + i * 30, 520 + j * 26)); places.append((610 + i * 30, 520 + j * 26)) } }
    func face(_ tint: [Double]) -> PixelImage {
        let im = portrait(1000, spots: [])
        for (cx, cy) in places { for y in cy - 9...cy + 9 { for x in cx - 9...cx + 9 {
            let dx = Double(x - cx), dy = Double(y - cy), k = exp(-(dx * dx + dy * dy) / 18), p = im.at(x, y)
            for c in 0..<3 { let f: Double = 1 - (1 - tint[c]) * k; p[c] = UInt16(Double(p[c]) * f) }
        } } }
        return im
    }
    for (name, tint, wanted) in [("Pickel", [0.97, 0.7, 0.72], true), ("Sommersprossen", [0.78, 0.7, 0.62], false)] {
        // Vision erkennt das gemalte Gesicht mit Punkten nicht, darum die Regel direkt. Den ganzen Ablauf prüfen die Fotos.
        let all = try Analysis(face(tint), work: Work()).candidates(sensitivity: 0.5, within: nil, work: Work()), n = Analysis.withoutFreckles(all).count
        check(all.count > 45 && (wanted ? n > places.count * 7 / 10 : n < places.count / 10), "\(name): \(places.count) gemalt, \(all.count) gefunden, \(n) zum Entfernen")
    }
    guard let dir = ProcessInfo.processInfo.environment["PINSELO_BLEMISHES"], FileManager.default.fileExists(atPath: dir) else { return print("  KI-Porträts: übersprungen (PINSELO_BLEMISHES)") }
    for name in try FileManager.default.contentsOfDirectory(atPath: dir).filter({ $0.hasSuffix(".png") }).sorted() {
        let a = try Analysis(try PixelImage.load(URL(fileURLWithPath: dir + "/" + name)), work: Work()), n = try a.spots(sensitivity: 0.5, within: nil, work: Work()).count
        check((25...60).contains(n), "\(name): \(n) Flecken")
    }
}

/// Freie Porträts (CC0) mit verschiedener Haut, Bart, Brille, weißer Kleidung und hartem Licht. Nur lokal.
func portraitsTest() throws {
    guard let dir = ProcessInfo.processInfo.environment["PINSELO_PORTRAITS"],
          let names = try? FileManager.default.contentsOfDirectory(atPath: dir).filter({ $0.hasSuffix(".jpg") }).sorted(), !names.isEmpty else { return print("Porträts: übersprungen (PINSELO_PORTRAITS)") }
    print("Porträts (nur lokal)")
    for name in names { try autoreleasepool {
        let im = try PixelImage.load(URL(fileURLWithPath: dir + "/" + name)), a = try Analysis(im, work: Work())
        guard let f = a.faces.max(by: { $0.width < $1.width }), var s = a.skinSettings() else { return check(false, "\(name): Gesicht und Haut erkannt") }
        let spots = try a.spots(sensitivity: 0.5, within: nil, work: Work())
        s.shine = 100; let out = im.copy(); try Engine.apply(Step(tool: .skin(s), mask: a.portraitMask(within: nil)), to: out, work: Work())
        func l(_ i: PixelImage, _ x: Int, _ y: Int) -> Double { let p = i.at(x, y); return (0.299 * Double(p[0]) + 0.587 * Double(p[1]) + 0.114 * Double(p[2])) / 65535 }
        var before = 0.0, after = 0.0, tinted = 0.0, white = 0.0; let step = max(1, im.width / 700)
        for y in stride(from: 0, to: im.height, by: step) { for x in stride(from: 0, to: im.width, by: step) {
            let u = (Double(x) / a.scale - f.midX) / f.width, v = (Double(y) / a.scale - f.midY) / f.height
            if abs(u) < 0.35, abs(v) < 0.4 { before += l(im, x, y); after += l(out, x, y) }
            let p = im.at(x, y), q = out.at(x, y), top = Int(max(p[0], p[1], p[2])), low = Int(min(p[0], p[1], p[2]))
            if u * u / 0.7 + v * v / 0.9 > 1, top > 39000, top - low < top / 12 { white += 1; if (0..<3).contains(where: { abs(Int(p[$0]) - Int(q[$0])) > 1600 }) { tinted += 1 } }
        } }
        let kept = after / before, share = white > 200 ? tinted / white : 0
        check(kept > 0.93 && kept < 1.05 && share < 0.02 && spots.count <= (["sommersprossen.jpg", "dunkel_bart.jpg", "rotes_haar.jpg"].contains(name) ? 6 : 45), String(format: "%@: Gesicht %.0f %% so hell, %.1f %% der hellen Umgebung verfärbt, %d Flecken", name, kept * 100, share * 100, spots.count))
    } }
}

/// Gezeichnetes Porträt mit Flecken an bekannten Stellen.
func portrait(_ size: Int, spots: [(x: Double, y: Double, r: Double)], shine: [(x: Double, y: Double, r: Double, a: Double)] = []) -> PixelImage {
    let n = Double(size), space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.translateBy(x: 0, y: n); ctx.scaleBy(x: n / 1000, y: -n / 1000)
    func rgb(_ r: Double, _ g: Double, _ b: Double) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: CGColor) { ctx.setFillColor(c); ctx.fillEllipse(in: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)) }
    func shade(_ x: Double, _ y: Double, _ r: Double, _ a: Double, _ light: Bool = false) {
        let v = light ? 1.0 : 0.25
        let g = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: v, green: v * 0.75, blue: v * 0.6, alpha: a), CGColor(srgbRed: v, green: v * 0.75, blue: v * 0.6, alpha: 0)] as CFArray, locations: nil)!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: []) }
    ctx.setFillColor(rgb(0.45, 0.52, 0.60)); ctx.fill(CGRect(x: 0, y: 0, width: 1000, height: 1000))
    oval(500, 1010, 820, 420, rgb(0.15, 0.2, 0.3))                                       // Schultern
    ctx.setFillColor(rgb(0.72, 0.54, 0.44)); ctx.fill(CGRect(x: 415, y: 650, width: 170, height: 210))
    oval(500, 395, 500, 610, rgb(0.17, 0.12, 0.09)); oval(268, 460, 50, 110, rgb(0.75, 0.55, 0.46)); oval(732, 460, 50, 110, rgb(0.75, 0.55, 0.46))
    oval(500, 465, 440, 590, rgb(0.82, 0.64, 0.54))
    shade(330, 500, 130, 0.12); shade(670, 500, 130, 0.12); shade(500, 300, 170, 0.12, true); shade(500, 720, 120, 0.10)
    for x in [405.0, 595.0] {
        shade(x, 425, 60, 0.35); oval(x, 430, 82, 36, rgb(0.93, 0.91, 0.89)); oval(x, 430, 36, 36, rgb(0.30, 0.20, 0.12)); oval(x, 430, 17, 17, rgb(0.03, 0.03, 0.03)); oval(x + 6, 424, 7, 7, rgb(1, 1, 1))
        ctx.setStrokeColor(rgb(0.2, 0.12, 0.09)); ctx.setLineWidth(5); ctx.addArc(center: CGPoint(x: x, y: 462), radius: 52, startAngle: -2.45, endAngle: -0.69, clockwise: false); ctx.strokePath()
        ctx.setLineWidth(14); ctx.addArc(center: CGPoint(x: x, y: 460), radius: 88, startAngle: -2.15, endAngle: -0.99, clockwise: false); ctx.strokePath()
    }
    shade(462, 500, 45, 0.22); shade(538, 500, 45, 0.22); shade(500, 500, 30, 0.25, true); shade(500, 575, 60, 0.28)
    oval(480, 572, 20, 11, rgb(0.30, 0.16, 0.13)); oval(520, 572, 20, 11, rgb(0.30, 0.16, 0.13))
    oval(500, 655, 150, 48, rgb(0.72, 0.36, 0.34)); ctx.setStrokeColor(rgb(0.35, 0.14, 0.13)); ctx.setLineWidth(4); ctx.move(to: CGPoint(x: 428, y: 653)); ctx.addQuadCurve(to: CGPoint(x: 572, y: 653), control: CGPoint(x: 500, y: 664)); ctx.strokePath()
    for s in shine {
        let g = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 1, green: 0.98, blue: 0.95, alpha: s.a), CGColor(srgbRed: 1, green: 0.98, blue: 0.95, alpha: s.a * 0.6), CGColor(srgbRed: 1, green: 0.98, blue: 0.95, alpha: 0)] as CFArray, locations: [0, 0.4, 1])!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: s.x, y: s.y), startRadius: 0, endCenter: CGPoint(x: s.x, y: s.y), endRadius: s.r, options: []) }
    for (i, s) in spots.enumerated() {                                                   // abwechselnd rot und braun
        let c: [Double] = i % 2 == 0 ? [0.70, 0.36, 0.31] : [0.42, 0.27, 0.20]
        let g = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 0.9), CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 0.75), CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 0)] as CFArray, locations: [0, 0.6, 1])!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: s.x, y: s.y), startRadius: 0, endCenter: CGPoint(x: s.x, y: s.y), endRadius: s.r, options: []) }
    let url = tmp.appendingPathComponent("p.tiff"), d = CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
    let img = try! PixelImage.load(url); img.bits = 16
    let noise = Plane(size, size); var rng = Random(); for i in 0..<noise.count { noise.p[i] = Float(rng.normal()) }
    let pore = Filters.gauss(noise, 0.7), blotch = Filters.gauss(noise, Float(n / 90))
    for i in 0..<noise.count { for c in 0..<3 { let v = Double(img.data[i * 3 + c]) / 65535 * (1 + Double(pore.p[i]) * 0.03 + Double(blotch.p[i]) * [0.15, 0.3, 0.35][c] * n / 1000); img.data[i * 3 + c] = UInt16(min(1, max(0, v)) * 65535) } }
    return img
}

func auto() throws {
    print("Automatik")
    let spots: [(x: Double, y: Double, r: Double)] = [(340, 540, 9), (655, 545, 8), (470, 265, 7), (560, 310, 10), (385, 640, 7), (625, 640, 9), (500, 735, 8), (350, 350, 6)]
    for size in [1000, 3200] {
        let img = portrait(size, spots: spots), k = Double(size) / 1000, t = Date()
        if size == 1000 { try img.save(shots.appendingPathComponent("auto_vorher.png"), type: .png) }
        let a = try Analysis(img, work: Work())
        for level in [0.2, 0.5, 0.9] {
            let found = try a.spots(sensitivity: level, within: nil, work: Work())
            let hits = spots.filter { s in found.contains { hypot($0.x - s.x * k, $0.y - s.y * k) < s.r * k } }.count
            let wrong = found.filter { f in !spots.contains { hypot(f.x - $0.x * k, f.y - $0.y * k) < $0.r * k * 1.5 } }
            print("  \(size) px, Gesichter \(a.faces.count), Empfindlichkeit \(Int(level * 100)): \(hits)/\(spots.count) gefunden, \(wrong.count) falsch", wrong.prefix(6).map { "(\(Int($0.x / k)),\(Int($0.y / k)) r\(Int($0.radius / k)))" }.joined(separator: " "))
            if level == 0.5 { check(hits >= 7 && wrong.count <= 1, "Flecken gefunden, Augen, Mund und Nase verschont") }
        }
        print(String(format: "  Analyse %.1f s", Date().timeIntervalSince(t)))
        let settings = a.skinSettings(); print("  Regler:", settings.map { "Deckkraft \($0.opacity), Glättung \($0.smooth), Radius \($0.radius)" } ?? "keine Haut")
        check(settings != nil, "Regler ermittelt")
        let m = a.portraitMask(within: nil)
        print("  Gesichter", a.faces, "Hautpixel", (0..<a.skin.count).filter { a.skin.p[$0] > 0.6 }.count, "von", a.skin.count, "Maskenmittel", (0..<m.count).reduce(0) { $0 + Int(m.data[$1]) } / m.count)
        if !a.faces.isEmpty { check(m.row(Int(430 * k))[Int(405 * k)] < 30 && m.row(Int(655 * k))[Int(500 * k)] < 30, "Augen und Lippen geschützt") }
        if size == 1000, let settings {
            let e = Editor(img); try e.apply(Step(tool: .remove(grow: 4), mask: a.mask(for: try a.spots(sensitivity: 0.5, within: nil, work: Work()))))
            try e.apply(Step(tool: .skin(settings), mask: m)); try e.current.save(shots.appendingPathComponent("auto_nachher.png"), type: .png)
        }
    }
    let ca = try Analysis(portrait(1000, spots: []), work: Work()); print("  ohne Flecken: Gesichter \(ca.faces.count)"); let clean = try ca.spots(sensitivity: 0.5, within: nil, work: Work())
    check(clean.count <= 1, "reines Gesicht: \(clean.count) Fehlalarme")
    // Himmel mit Sensorstaub, Mauer ohne Flecken
    let sky = PixelImage(width: 2400, height: 1600, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!); var rng = Random()
    let dust = [(300, 400), (1200, 300), (2000, 900), (900, 1300)]
    for y in 0..<1600 { for x in 0..<2400 { var f = 1.0; for d in dust { let q = hypot(Double(x - d.0), Double(y - d.1)) / 14; f -= 0.12 * exp(-q * q) }
        for c in 0..<3 { sky.at(x, y)[c] = UInt16(min(1, ([0.35, 0.55, 0.85][c] + Double(y) / 8000) * f + rng.normal() * 0.006) * 65535) } } }
    let d = try Analysis(sky, work: Work()).spots(sensitivity: 0.5, within: nil, work: Work())
    check(dust.allSatisfy { p in d.contains { hypot($0.x - Double(p.0), $0.y - Double(p.1)) < 14 } } && d.count == 4, "Sensorstaub: \(d.count) von 4")
    let area = Mask(width: 2400, height: 1600); for y in 0..<800 { memset(area.row(y), 255, 800) }
    check(try Analysis(sky, work: Work()).spots(sensitivity: 0.5, within: area, work: Work()).count == 1, "Maske begrenzt die Suche")
    let wallImage = PixelImage(width: 1500, height: 1000, colorSpace: sky.colorSpace), full = scene(3000, 1000, ball: nil)
    for y in 0..<1000 { memcpy(wallImage.at(0, y), full.at(0, y), 1500 * 6) }
    let w = try Analysis(wallImage, work: Work()), ws = try w.spots(sensitivity: 0.5, within: nil, work: Work()); check(ws.isEmpty, "Mauer ohne Fehlalarm (\(ws.count)) \(ws.prefix(4))"); check(w.skinSettings() == nil, "Mauer ist keine Haut")
}

@MainActor func updatesTest() {
    print("Updates")
    func reply(_ tag: String, _ more: String = "") -> Data { Data("{\"tag_name\":\"\(tag)\"\(more)}".utf8) }
    check(Updates.judge(reply("v1.0.1"), 200, installed: "1.0.0") == .available("1.0.1"), "Neuere Version")
    check(Updates.judge(reply("v1.10.0"), 200, installed: "1.9.3") == .available("1.10.0"), "1.10 ist neuer als 1.9")
    check(Updates.judge(reply("v1.0.0"), 200, installed: "1.0.0") == .current && Updates.judge(reply("v1.0"), 200, installed: "1.0.0") == .current, "Gleiche Version")
    check(Updates.judge(reply("v0.9.9"), 200, installed: "1.0.0") == .current, "Ältere Version")
    check(Updates.judge(reply("v2.0.0", ",\"prerelease\":true"), 200, installed: "1.0.0") == .current, "Vorabversion zählt nicht")
    check(Updates.judge(nil, 404, installed: "1.0.0") == .current, "Noch nichts veröffentlicht")
    check([Updates.judge(nil, 0, installed: "1.0.0"), Updates.judge(reply("v2.0.0"), 403, installed: "1.0.0"), Updates.judge(Data("<html>".utf8), 200, installed: "1.0.0"), Updates.judge(reply("../böse"), 200, installed: "1.0.0")].allSatisfy { $0 == .failed }, "Störung und Unsinn")
    let name = "pinselo-test-\(UUID().uuidString)", store = UserDefaults(suiteName: name)!; defer { store.removePersistentDomain(forName: name) }
    var asked: [URLRequest] = [], found = 0
    let u = Updates(store: store, installed: "1.0.0") { r, done in asked.append(r); done(reply("v1.1.0"), 200) }
    func pump() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    check(!u.automatic, "Automatik ist anfangs aus"); u.checkQuietly { found += 1 }; pump(); check(asked.isEmpty, "Ohne Zustimmung keine Verbindung")
    u.automatic = true; u.checkQuietly { found += 1 }; pump(); check(asked.count == 1 && found == 1 && u.state == .available("1.1.0"), "Eingeschaltet: meldet Update")
    u.checkQuietly { found += 1 }; pump(); check(asked.count == 1, "Höchstens einmal am Tag")
    store.set(Date(timeIntervalSinceNow: -90_000), forKey: "UpdatesChecked"); u.checkQuietly { found += 1 }; pump(); check(asked.count == 2 && found == 1, "Gleiche Version nur einmal gemeldet")
    let q = asked[0]; check(q.url?.host == "api.github.com" && q.httpBody == nil && q.url?.query == nil && Set((q.allHTTPHeaderFields ?? [:]).keys) == ["Accept", "User-Agent"], "Anfrage enthält keine Daten")
    for (code, _) in Language.all {
        Language.shared.choose(code, store: false); let v = NSHostingView(rootView: AboutView(updates: u)); v.frame.size = v.fittingSize; let w = NSWindow(contentRect: v.frame, styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.contentView = v; w.orderFront(nil); pump()
        let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: rep); try? rep.representation(using: .png, properties: [:])!.write(to: shots.appendingPathComponent("info_\(code).png")); w.close()
    }
    Language.shared.choose("de", store: false)
}

@MainActor func ui() throws {
    print("Oberfläche")
    let app = NSApplication.shared; app.setActivationPolicy(.accessory); app.appearance = NSAppearance(named: .darkAqua)
    let model = EditorModel(); Language.shared.choose("de", store: false)
    let window = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 840), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.contentViewController = NSHostingController(rootView: ContentView(model: model)); window.setContentSize(NSSize(width: 1320, height: 840)); window.orderFront(nil)
    func pump(_ s: Double = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func wait() { pump(0.05); let end = Date().addingTimeInterval(90); while model.busy != nil && Date() < end { pump(0.05) }; pump() }
    func canvas(_ v: NSView) -> CanvasNSView? { (v as? CanvasNSView) ?? v.subviews.lazy.compactMap(canvas).first }
    func shot(_ name: String) {
        pump(); let v = window.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: rep); try? rep.representation(using: .png, properties: [:])!.write(to: shots.appendingPathComponent(name)) }
    pump(); shot("app_0_leer.png")
    let url = tmp.appendingPathComponent("wand.tiff"); try scene(1500, 1000, ball: (330, 420, 80)).save(url, type: .tiff)
    model.open(url); wait()
    check(model.editor != nil && !model.canApply, "Bild geöffnet")
    let c = canvas(window.contentView!)!
    // Klick auf den Ball: Bildkoordinate in Fensterkoordinate umrechnen
    let a = c.toImage(.zero), b = c.toImage(CGPoint(x: 100, y: 100)), k = 100 / (b.x - a.x)
    let p = c.convert(CGPoint(x: (330 - a.x) * k, y: (420 - a.y) * k), to: nil)
    func mouse(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
    model.brush.radius = 92; model.brush.softness = 0.2
    c.mouseDown(with: mouse(.leftMouseDown, p)); c.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: p.x + 3, y: p.y))); c.mouseUp(with: mouse(.leftMouseUp, p))
    check(model.mask.row(420)[330] == 255 && model.hasMask, "Pinsel trifft"); shot("app_1_maske.png")
    model.undo(); check(!model.hasMask, "Strich zurückgenommen")
    c.mouseDown(with: mouse(.leftMouseDown, p)); c.mouseUp(with: mouse(.leftMouseUp, p))
    model.runTool(); wait(); check(model.stepCount == 1 && !model.hasMask, "Entfernt"); shot("app_2_entfernt.png")
    model.skinTool = true; model.runTool(); wait(); check(model.stepCount == 2 && model.isLive, "Haut retuschiert")
    model.skin.opacity = 100; model.skin.smooth = 70; model.skinAdjusted(); wait(); check(model.stepCount == 2, "Regler wirken auf denselben Schritt")
    model.viewMode = .split; shot("app_3_geteilt.png")
    model.undo(); model.undo(); check(model.stepCount == 0 && same(model.editor!.current, model.editor!.original), "Alles zurück")
    let face = tmp.appendingPathComponent("gesicht.png"); try portrait(1000, spots: [(340, 540, 9), (655, 545, 8), (560, 310, 10)]).save(face, type: .png)
    model.open(face); wait(); model.skinTool = false
    model.autoRemove(markOnly: true); wait(); check(model.hasMask && model.stepCount == 0 && model.notice != nil, "Nur markieren: \(model.notice ?? "-")")
    model.undo(); check(!model.hasMask, "Markierung rückgängig")
    model.autoRemove(markOnly: false); wait(); check(model.stepCount == 1 && !model.hasMask, "Automatisch entfernt: \(model.notice ?? "-")")
    model.skinTool = true; model.autoSkin(); wait(); check(model.stepCount == 2 && model.isLive, "Automatisch retuschiert: \(model.notice ?? "-")")
    model.skin.opacity = 20; model.skinAdjusted(); wait(); check(model.stepCount == 2, "Regler wirken nach der Automatik weiter")
    model.undo(); model.undo(); check(same(model.editor!.current, model.editor!.original), "Automatik vollständig rückgängig")
    let sky = tmp.appendingPathComponent("glatt.png"); try smooth(6000, 4000, dots: (0..<40).map { (300 + $0 % 8 * 760, 300 + $0 / 8 * 830) }).save(sky, type: .png)
    model.open(sky); wait(); var bar: [Double] = []; let watch = model.$progress.sink { bar.append($0) }
    let start = Date(); model.autoRemove(markOnly: false); wait(); watch.cancel(); let whole = Date().timeIntervalSince(start)
    check(model.errorText == nil && model.stepCount == 1, "24 MP, glatt: \(model.notice ?? model.errorText ?? "-"), " + String(format: "%.0f s", Date().timeIntervalSince(start)))
    check(zip(bar.dropFirst(), bar.dropFirst(2)).allSatisfy { $0 <= $1 + 0.001 }, "Fortschritt läuft nur vorwärts")
    model.undo(); model.autoRemove(markOnly: false); pump(4); let stop = Date(); model.cancelWork(); wait()
    check(model.stepCount == 0 && Date().timeIntervalSince(stop) < max(4, whole * 0.25) && same(model.editor!.current, model.editor!.original), String(format: "Stopp wirkt nach %.1f s", Date().timeIntervalSince(stop)))
    model.open(face); wait()
    print("Zurücksetzen und Live-Regler")
    model.skinTool = false
    c.mouseDown(with: mouse(.leftMouseDown, p)); c.mouseUp(with: mouse(.leftMouseUp, p)); check(model.hasMask && model.canReset, "Maske gemalt")
    model.reset(); check(!model.hasMask && model.notice != nil, "Nur Maske zurückgesetzt"); model.undo(); check(model.hasMask, "und zurückgeholt")
    model.replaceMask(nil, undoable: false)
    model.autoRemove(markOnly: false); wait(); model.skinTool = true; model.autoSkin(); wait()
    let done = model.editor!.current.copy(), kept = model.skin
    model.finishLive()
    c.mouseDown(with: mouse(.leftMouseDown, p)); c.mouseUp(with: mouse(.leftMouseUp, p))
    model.reset(); check(model.stepCount == 0 && !model.hasMask && same(model.editor!.current, model.editor!.original), "Zurück zum Original")
    check(!model.canApply && !model.canReset && model.confirmDiscard(), "Nichts mehr zu sichern oder zu verwerfen")
    model.undo(); check(model.stepCount == 2 && model.hasMask && model.skin == kept && same(model.editor!.current, done), "Rückgängig holt Bild, Maske und Regler zurück")
    model.replaceMask(nil, undoable: false); model.undo(); check(model.stepCount == 1, "Verlauf davor bleibt erhalten")
    model.redo(); check(model.stepCount == 2, "Wiederholen")
    model.undo(); model.undo(); model.autoSkin(); wait()
    for v in stride(from: 80.0, through: 30, by: -5) { model.skin.opacity = v; pump(0.01) }     // Regler ziehen
    check(model.ready, "Regler sperren die Bedienung nicht"); wait()
    var expect = SkinSettings(); if case .skin(let s) = model.editor!.steps[0].tool { expect = s }
    check(model.stepCount == 1 && expect.opacity == 30, "Vorschau endet beim letzten Reglerwert")
    model.skin.opacity = 60; model.undo(); wait(); check(model.stepCount == 0, "Rückgängig während der Vorschau")

    print("Korrekturpinsel")
    let q = CGPoint(x: 350, y: 560)                 // Wange im Testgesicht
    func at(_ i: CGPoint) -> CGPoint { let o = c.toImage(.zero), u = c.toImage(CGPoint(x: 100, y: 100)), f = 100 / (u.x - o.x); return c.convert(CGPoint(x: (i.x - o.x) * f, y: (i.y - o.y) * f), to: nil) }
    func tap(_ i: CGPoint) { c.mouseDown(with: mouse(.leftMouseDown, at(i))); c.mouseUp(with: mouse(.leftMouseUp, at(i))) }
    func key(_ s: String) { c.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: 0)!) }
    func differs(_ a: PixelImage, _ b: PixelImage, _ p: CGPoint, _ r: Int) -> Int { var n = 0; for y in Int(p.y) - r...Int(p.y) + r { for x in Int(p.x) - r...Int(p.x) + r where (0..<3).contains(where: { a.at(x, y)[$0] != b.at(x, y)[$0] }) { n += 1 } }; return n }
    model.open(face); wait(); model.skinTool = true; model.autoSkin(); wait()
    model.brush.radius = 40; model.brush.softness = 0
    let ed = model.editor!, full = ed.current.copy(), cheek = differs(full, ed.original, q, 20)
    tap(q); wait()
    check(cheek > 1000 && differs(ed.current, ed.original, q, 20) == 0 && model.stepCount == 1 && model.isLive, "Zurücknehmen stellt das Original her (\(cheek) Pixel)")
    check(differs(ed.current, full, CGPoint(x: 640, y: 560), 30) == 0, "Rest der Retusche unverändert"); shot("korrektur.png")
    model.undo(); wait(); check(same(ed.current, full) && model.stepCount == 1, "Strich rückgängig")
    model.redo(); wait(); check(differs(ed.current, ed.original, q, 20) == 0, "Strich wiederholt")
    model.correctionAdds = true; tap(q); wait(); check(differs(ed.current, full, q, 20) == 0, "Auftragen bringt die Retusche zurück")
    key("e"); check(!model.correctionAdds, "Taste E: Zurücknehmen"); tap(q); model.skin.opacity = 70; wait()
    check(differs(ed.current, ed.original, q, 20) == 0 && model.stepCount == 1, "Korrektur übersteht Regleränderung")
    tap(CGPoint(x: 640, y: 560)); tap(CGPoint(x: 500, y: 760)); wait()
    check(differs(ed.current, ed.original, CGPoint(x: 640, y: 560), 20) == 0 && differs(ed.current, ed.original, CGPoint(x: 500, y: 760), 15) == 0, "Schnelle Striche nacheinander")
    model.skin.opacity = 40; pump(0.01); model.skinTool = false; wait()
    check(!model.isLive, "Werkzeugwechsel während der Vorschau"); model.skinTool = true; check(model.isLive && model.skin.opacity == 40, "Zurück im Porträt geht es weiter")
    model.finishLive(); check(!model.isLive, "Neue Retusche beginnen"); tap(q); check(model.hasMask, "Pinsel markiert wieder"); model.replaceMask(nil, undoable: false)

    print("Reparaturpinsel")
    model.open(face); wait(); key("j"); check(model.healing && !model.skinTool, "Taste J")
    let e4 = model.editor!, dots = [CGPoint(x: 340, y: 540), CGPoint(x: 655, y: 545), CGPoint(x: 560, y: 310)]
    model.brush.radius = 16
    tap(dots[0]); pump(0.05); check(model.canPaint, "Weitermalen während der Reparatur"); tap(dots[1]); tap(dots[2])
    let until = Date().addingTimeInterval(60); while (model.busy != nil || model.hasMask) && Date() < until { pump(0.05) }
    check(!model.hasMask && model.errorText == nil && dots.allSatisfy { d in Double(e4.current.at(Int(d.x), Int(d.y))[1]) > Double(e4.original.at(Int(d.x), Int(d.y))[1]) * 1.15 }, "Drei Flecken repariert, \(model.stepCount) Schritte"); shot("reparatur.png")
    while model.canUndo { model.undo(); wait() }; check(same(e4.current, e4.original), "Reparatur rückgängig")
    key("b"); check(!model.healing, "Taste B: Malen")

    print("Dodge & Burn malen")
    model.open(face); wait(); let e5 = model.editor!, spot = CGPoint(x: 350, y: 560), side = CGPoint(x: 650, y: 560)
    func bright(_ p: CGPoint) -> Double { var v = 0.0; for y in -8...8 { for x in -8...8 { v += Double(e5.current.at(Int(p.x) + x, Int(p.y) + y)[1]) } }; return v / 289 / 65535 }
    model.brush.radius = 40; model.brush.softness = 0.5; tap(CGPoint(x: 500, y: 760)); check(model.hasMask, "Markierung vorhanden")
    key("o"); check(model.tool == .light, "Taste O")
    let b0 = bright(spot), b1 = bright(side); c.mouseDown(with: mouse(.leftMouseDown, at(spot)))
    let during = bright(spot); check(during > b0 * 1.02, String(format: "Wirkung schon beim Malen: %.3f → %.3f", b0, during))
    for i in 0..<10 { c.mouseDragged(with: mouse(.leftMouseDragged, at(CGPoint(x: spot.x + Double(i % 2), y: spot.y)))) }
    check(abs(bright(spot) - during) < 0.002, "Ein Strich verstärkt sich nicht selbst"); model.undo(); check(model.stepCount == 1, "Kein Rückgängig mitten im Strich"); c.mouseUp(with: mouse(.leftMouseUp, at(spot)))
    tap(spot); let twice = bright(spot); check(twice > during * 1.015 && model.stepCount == 1, "Striche bauen sich auf")
    key("x"); tap(side); check(bright(side) < b1 * 0.98 && model.burning, "Abdunkeln"); shot("dodgeburn.png")
    let three = e5.current.copy(); model.light.strength = 100; check(bright(spot) > twice && bright(side) < b1 * 0.96, "Gesamtstärke wirkt sofort"); model.light.strength = 0
    check(same(e5.current, e5.original), "Stärke 0 zeigt das Original"); model.light.strength = 50; check(same(e5.current, three), "und zurück")
    model.undo(); check(abs(bright(side) - b1) < 1e-6 && abs(bright(spot) - twice) < 1e-6, "Letzter Strich zurück"); model.undo(); check(abs(bright(spot) - during) < 1e-6, "Vorletzter Strich zurück")
    model.undo(); check(same(e5.current, e5.original) && model.stepCount == 0, "Erster Strich zurück"); check(!model.canUndo, "Markierung bleibt außen vor")
    model.redo(); model.redo(); model.redo(); check(same(e5.current, three) && !model.canRedo, "Alle drei wiederholt")
    tap(CGPoint(x: 60, y: 60)); tap(CGPoint(x: 940, y: 940)); model.undo(); model.undo(); check(same(e5.current, three), "Weit entfernte Striche")
    model.light.tones = .highlights; tap(spot); check(model.stepCount == 2, "Neuer Tonbereich, neue Ebene"); model.undo(); check(model.stepCount == 1 && same(e5.current, three) && model.light.tones == .midtones, "Alte Ebene wieder bemalbar")
    model.skinTool = true; check(model.hasMask && !model.isLive, "Markierung wieder da"); model.replaceMask(nil, undoable: false); model.autoSkin(); wait(); check(model.stepCount == 2, "Retusche danach")
    model.tool = .light; tap(spot); check(model.stepCount == 3, "Darüber neue Ebene"); c.mouseDown(with: mouse(.leftMouseDown, at(side))); model.tool = .remove; c.mouseDragged(with: mouse(.leftMouseDragged, at(spot))); c.mouseUp(with: mouse(.leftMouseUp, at(spot)))
    check(model.ready && !model.hasMask && model.stepCount == 3, "Werkzeugwechsel mitten im Strich")
    model.tool = .light; model.reset(); check(same(e5.current, e5.original) && !model.canReset, "Zurücksetzen"); model.undo(); check(model.stepCount == 3, "und zurückgeholt")
    while model.canUndo { model.undo(); wait() }; check(same(e5.current, e5.original), "Alles rückgängig"); model.burning = false
    model.runAutomatic(); wait(); check(model.stepCount == 1 && model.light.strength == 50 && model.light.tones == .all, "Automatik im Fenster: \(model.notice ?? "-")"); shot("db_auto.png")
    let evened = e5.current.copy(); model.brush.radius = 40; tap(spot); check(model.stepCount == 1 && !same(e5.current, evened), "Weitermalen in derselben Ebene"); model.undo(); check(same(e5.current, evened), "Strich zurück")
    model.light.strength = 0; check(same(e5.current, e5.original), "Regler auf 0 zeigt das Original"); model.light.strength = 50
    model.autoLight(.sculpt); wait(); check(model.stepCount == 2 && model.light.strength == 50, "Modellieren darüber: \(model.notice ?? "-")"); model.undo(); model.undo(); check(same(e5.current, e5.original), "Automatik rückgängig")
    model.open(sky); wait(); model.brush.radius = 700; var slow = 0.0
    c.mouseDown(with: mouse(.leftMouseDown, at(CGPoint(x: 1000, y: 1000))))
    for i in 1...20 { let t = Date(); c.mouseDragged(with: mouse(.leftMouseDragged, at(CGPoint(x: 1000 + i * 150, y: 1000 + i * 60)))); slow = max(slow, Date().timeIntervalSince(t)) }
    c.mouseUp(with: mouse(.leftMouseUp, at(CGPoint(x: 4000, y: 2200)))); let t0 = Date(); model.light.strength = 80; let all = Date().timeIntervalSince(t0)
    check(slow < 0.3 && all < 0.6, String(format: "24 MP, Pinsel 1400 px: höchstens %.0f ms je Bewegung, Stärke %.0f ms", slow * 1000, all * 1000))
    model.tool = .remove; model.open(face); wait()

    print("Zoom per Tastatur")
    c.fit(animated: false); pump(); let z0 = model.zoomPercent
    func reach(_ k: Double) { let end = Date().addingTimeInterval(8); while abs(model.zoomPercent / z0 - k) >= 0.01, Date() < end { pump(0.05) }; pump(0.3) }   // Dauer der Animation hängt an der Auslastung
    model.onZoom?(1.4); model.onZoom?(1.4); reach(1.96); check(abs(model.zoomPercent / z0 - 1.96) < 0.01, String(format: "Zweimal schnell vergrößert (%.3f)", model.zoomPercent / z0))
    model.onZoom?(1 / 1.4); reach(1.4); check(abs(model.zoomPercent / z0 - 1.4) < 0.01, String(format: "Verkleinert (%.3f)", model.zoomPercent / z0))
    for _ in 0..<4 { model.onZoom?(1 / 1.4) }; reach(1); check(abs(model.zoomPercent / z0 - 1) < 0.01, "Endet beim Einpassen")

    print("Bewegung")
    var spring = Spring(0); spring.target = 100; var top = 0.0, time = 0.0
    while !spring.settled(0.1), time < 3 { spring.step(1 / 60); top = max(top, spring.value); time += 1 / 60 }
    check(top <= 100.5 && time < 0.8, String(format: "Feder ohne Überschwingen (%.2f s)", time))
    let q0 = c.toImage(CGPoint(x: 300, y: 300)); c.zoom(by: 3, at: CGPoint(x: 300, y: 300)); let q1 = c.toImage(CGPoint(x: 300, y: 300))
    check(hypot(q0.x - q1.x, q0.y - q1.y) < 0.01, "Zoom hält den Punkt unter dem Zeiger")
    c.fit(animated: true); pump(0.08); c.zoom(by: 1.2, at: CGPoint(x: 300, y: 300)); pump(0.1); let z1 = model.zoomPercent; pump(0.3)
    check(abs(z1 - model.zoomPercent) < 0.01, "Laufende Bewegung lässt sich unterbrechen")
    model.viewMode = .split; pump(0.8); c.fit(animated: false)

    print("Titelleiste")
    let small = window.frame, free = window.screen!.visibleFrame
    func double(_ x: CGFloat) { let q = CGPoint(x: x, y: window.frame.height - 14)
        window.sendEvent(NSEvent.mouseEvent(with: .leftMouseDown, location: q, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1)!); pump(0.6) }
    double(300); check(window.frame.width >= free.width - 2 && window.frame.height >= free.height - 2, "Doppelklick maximiert")
    double(300); check(abs(window.frame.width - small.width) < 2 && abs(window.frame.height - small.height) < 2, "Zweiter Doppelklick stellt zurück")
    print("Erscheinungsbild und Pinsel")
    model.viewMode = .after; pump(0.6)
    func level() -> CGFloat { c.layer?.backgroundColor?.components?.first ?? -1 }
    app.appearance = NSAppearance(named: .aqua); pump(0.5); let bright = level()
    app.appearance = NSAppearance(named: .darkAqua); pump(0.5); let dark = level()
    check(bright > 0.8 && dark < 0.2, "Hell und Dunkel wechseln im laufenden Betrieb")
    model.skinTool = false; let e2 = c.convert(CGPoint(x: 330, y: 330), to: nil), e3 = c.convert(CGPoint(x: 460, y: 380), to: nil)
    c.mouseDown(with: mouse(.leftMouseDown, e2)); c.mouseDragged(with: mouse(.leftMouseDragged, e3)); c.mouseUp(with: mouse(.leftMouseUp, e3))
    c.mouseMoved(with: mouse(.mouseMoved, c.convert(CGPoint(x: 520, y: 260), to: nil)))
    shot("dunkel_maske.png"); Language.shared.choose("en", store: false); shot("dunkel_maske_en.png"); Language.shared.choose("de", store: false); app.appearance = NSAppearance(named: .aqua); shot("hell_maske.png"); app.appearance = NSAppearance(named: .darkAqua); model.replaceMask(nil)
    print("Sprachen")
    for (i, l) in Language.all.enumerated() {
        Language.shared.choose(l.code, store: false); check(Language.shared.index == i, l.name)
        model.skinTool = false; shot("lang_\(l.code)_a.png"); model.skinTool = true; shot("lang_\(l.code)_b.png"); model.tool = .light; pump(0.5); shot("lang_\(l.code)_c.png")
    }
    check(Language.match(["pt-BR", "fr-CA"]) == 2 && Language.match(["ja-JP"]) == 1, "Unbekannte Sprache: nächste Wahl, sonst Englisch")
    Language.shared.choose("de", store: false)
    app.appearance = NSAppearance(named: .aqua); model.viewMode = .after; shot("hell.png"); app.appearance = NSAppearance(named: .darkAqua)
    // 46 MP: Zeichentempo
    let huge = scene(8192, 5600, ball: nil), r = Renderer(before: Pyramid(huge), after: Pyramid(huge), mask: Mask(width: 8192, height: 5600, fill: 128), selection: nil, colorSpace: huge.colorSpace)
    let t = Date(); for _ in 0..<20 { _ = r.render(width: 2400, height: 1500, scale: 0.29, originX: 0, originY: 0, split: 900, showMask: true) }
    print(String(format: "  46 MP zeichnen (Retina-Fenster): %.1f ms", Date().timeIntervalSince(t) * 50))
}

@main enum Tests {
    @MainActor static func main() {
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        do { if ProcessInfo.processInfo.environment["LAIR_ONLY_AUTO"] == nil { try core(); try smoothImages(); try tiling(); try glossTest(); try photoTest(); try portraitsTest(); try pimplesTest(); try lightTest(); try autoLightTest(); try ui(); updatesTest() }; try auto() } catch { print("  FAIL Ausnahme:", error); failures += 1 }
        print(failures == 0 ? "\nALLE TESTS OK" : "\n\(failures) FEHLER")
        try? FileManager.default.removeItem(at: tmp); exit(failures == 0 ? 0 : 1)
    }
}
