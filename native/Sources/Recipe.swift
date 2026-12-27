import Foundation

/// Regler der beiden Werkzeuge. Angaben in Pixeln beziehen sich auf die volle Bildgröße.
struct SkinSettings: Codable, Equatable {
    var opacity = 70.0          // 0…100
    var smooth = 45.0           // 0…100
    var texture = 100.0         // 0…150, 100 = Struktur unverändert
    var radius = 12.0
    var skinOnly = true
    var shine = 0.0             // 0…100, Glanz reduzieren
}
extension SkinSettings {
    /// Fehlende Werte aus älteren Rezepten bekommen die Vorgabe.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? opacity
        smooth = try c.decodeIfPresent(Double.self, forKey: .smooth) ?? smooth
        texture = try c.decodeIfPresent(Double.self, forKey: .texture) ?? texture
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? radius
        skinOnly = try c.decodeIfPresent(Bool.self, forKey: .skinOnly) ?? skinOnly
        shine = try c.decodeIfPresent(Double.self, forKey: .shine) ?? shine
    }
}

/// Dodge & Burn. Die Maske des Schritts ist die Ebene: 128 = neutral, darüber heller, darunter dunkler.
struct LightSettings: Codable, Equatable {
    enum Tones: Int, Codable { case shadows, midtones, highlights, all }
    var strength = 50.0         // 0…100, Wirkung der ganzen Ebene
    var tones = Tones.midtones
}

enum Tool: Codable, Equatable {
    case remove(grow: Double)
    case skin(SkinSettings)
    case light(LightSettings)
}

/// Ein Retusche-Schritt. Ohne Maske wirkt er auf das ganze Bild (nur Porträt).
struct Step {
    var tool: Tool
    var mask: Mask?
}

/// Schrittliste zum Speichern. Photoshop legt sie als Text im Smartfilter ab.
struct Recipe: Codable {
    struct Entry: Codable {
        var tool: Tool
        var box: [Int]?
        var mask: Data?         // zlib-komprimierte Maskenbytes im Bereich box
    }
    var version = 2
    var width: Int
    var height: Int
    var entries: [Entry]

    init(steps: [Step], width: Int, height: Int) throws {
        self.width = width
        self.height = height
        entries = try steps.map { step in
            guard let mask = step.mask, let r = mask.bounds() else { return Entry(tool: step.tool) }
            let packed = try (Data(mask.extract(r)) as NSData).compressed(using: .zlib) as Data
            return Entry(tool: step.tool, box: [r.x0, r.y0, r.x1, r.y1], mask: packed)
        }
    }

    /// Stellt die Schritte wieder her. Wurde das Smartobjekt skaliert, wächst die Maske mit.
    func steps(width w: Int, height h: Int) throws -> [Step] {
        guard version == 2 else { throw RetouchError(L(.otherVersion)) }
        let same = w == width && h == height
        let factor = Double(w) / Double(max(1, width))
        return try entries.map { entry in
            var tool = entry.tool
            if !same {
                switch tool {
                case .remove(let grow): tool = .remove(grow: max(1, grow * factor))
                case .skin(var s): s.radius = max(2, s.radius * factor); tool = .skin(s)
                case .light: break
                }
            }
            guard let packed = entry.mask, let b = entry.box else { return Step(tool: tool, mask: nil) }
            let bytes = [UInt8](try (packed as NSData).decompressed(using: .zlib) as Data)
            guard b.count == 4, b[0] >= 0, b[1] >= 0, b[2] <= width, b[3] <= height, b[2] > b[0], b[3] > b[1],
                  bytes.count == (b[2] - b[0]) * (b[3] - b[1])
            else { throw RetouchError(L(.badRecipe)) }
            let full = Mask(width: width, height: height)
            full.insert(bytes, at: Region(x0: b[0], y0: b[1], x1: b[2], y1: b[3]))
            if same { return Step(tool: tool, mask: full) }
            let scaled = Mask(width: w, height: h)
            for y in 0..<h {
                let src = full.row(min(height - 1, y * height / h)), dst = scaled.row(y)
                for x in 0..<w { dst[x] = src[min(width - 1, x * width / w)] }
            }
            return Step(tool: tool, mask: scaled)
        }
    }

    func json() throws -> Data { try JSONEncoder().encode(self) }     // Base64: reines ASCII
}

/// Übergabeordner des Photoshop-Plugins.
struct PluginSession {
    let folder: URL
    let image: PixelImage
    let selection: Mask?
    let steps: [Step]

    init(folder: URL) throws {
        self.folder = folder
        let fm = FileManager.default
        func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
        image = try PixelImage.load(file("input.tif"))
        let (w, h) = (image.width, image.height)
        if fm.fileExists(atPath: file("alpha.tif").path) {
            image.alpha = try PixelImage.loadMask(file("alpha.tif"), width: w, height: h)
        }
        selection = fm.fileExists(atPath: file("selection.tif").path)
            ? try PixelImage.loadMask(file("selection.tif"), width: w, height: h) : nil
        steps = fm.fileExists(atPath: file("recipe.json").path)
            ? try JSONDecoder().decode(Recipe.self, from: Data(contentsOf: file("recipe.json"))).steps(width: w, height: h) : []
    }

    func save(_ result: PixelImage, steps: [Step]) throws {
        result.properties = [:]
        try result.save(folder.appendingPathComponent("output.tif"), type: .tiff, includeAlpha: false)
        try Recipe(steps: steps, width: image.width, height: image.height).json()
            .write(to: folder.appendingPathComponent("recipe_out.json"))
    }
}
