import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct RetouchError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Halboffener Pixelbereich.
struct Region: Equatable {
    var x0: Int, y0: Int, x1: Int, y1: Int
    var width: Int { x1 - x0 }
    var height: Int { y1 - y0 }
    var isEmpty: Bool { x1 <= x0 || y1 <= y0 }
    func grown(_ n: Int, in w: Int, _ h: Int) -> Region {
        Region(x0: max(0, x0 - n), y0: max(0, y0 - n), x1: min(w, x1 + n), y1: min(h, y1 + n))
    }
    func union(_ o: Region) -> Region {
        Region(x0: min(x0, o.x0), y0: min(y0, o.y0), x1: max(x1, o.x1), y1: max(y1, o.y1))
    }
}

/// 8-Bit-Kanal in Bildgröße: Pinselmaske, Auswahl oder Transparenz.
final class Mask {
    let width: Int, height: Int
    let data: UnsafeMutablePointer<UInt8>
    var count: Int { width * height }

    init(width: Int, height: Int, fill: UInt8 = 0) {
        self.width = width
        self.height = height
        data = .allocate(capacity: max(1, width * height))
        data.initialize(repeating: fill, count: max(1, width * height))
    }
    deinit { data.deallocate() }

    func copy() -> Mask {
        let m = Mask(width: width, height: height)
        memcpy(m.data, data, count)
        return m
    }
    func row(_ y: Int) -> UnsafeMutablePointer<UInt8> { data + y * width }

    /// Kleinster Bereich mit Werten ungleich `neutral`, nil bei leerer Maske.
    func bounds(neutral: UInt8 = 0) -> Region? {
        var r = Region(x0: width, y0: height, x1: 0, y1: 0)
        for y in 0..<height {
            let p = row(y)
            guard let first = (0..<width).first(where: { p[$0] != neutral }) else { continue }
            var last = width - 1
            while p[last] == neutral { last -= 1 }
            r.x0 = min(r.x0, first); r.x1 = max(r.x1, last + 1)
            r.y0 = min(r.y0, y); r.y1 = y + 1
        }
        return r.isEmpty ? nil : r
    }

    func extract(_ r: Region) -> [UInt8] {
        var out = [UInt8](); out.reserveCapacity(r.width * r.height)
        for y in r.y0..<r.y1 { out.append(contentsOf: UnsafeBufferPointer(start: row(y) + r.x0, count: r.width)) }
        return out
    }
    func insert(_ bytes: [UInt8], at r: Region) {
        bytes.withUnsafeBufferPointer { b in
            for y in r.y0..<r.y1 { memcpy(row(y) + r.x0, b.baseAddress! + (y - r.y0) * r.width, r.width) }
        }
    }
}

/// RGB-Bild, intern immer mit 16 Bit pro Kanal. 8-Bit-Quellen bleiben beim Sichern bitgenau.
final class PixelImage {
    let width: Int, height: Int
    let data: UnsafeMutablePointer<UInt16>      // RGBRGB…
    var alpha: Mask?
    var bits = 16
    var colorSpace: CGColorSpace
    var properties: [CFString: Any] = [:]

    init(width: Int, height: Int, colorSpace: CGColorSpace) {
        self.width = width
        self.height = height
        self.colorSpace = colorSpace
        data = .allocate(capacity: width * height * 3)
        data.initialize(repeating: 0, count: width * height * 3)
    }
    deinit { data.deallocate() }

    var bounds: Region { Region(x0: 0, y0: 0, x1: width, y1: height) }
    func at(_ x: Int, _ y: Int) -> UnsafeMutablePointer<UInt16> { data + (y * width + x) * 3 }

    func copy() -> PixelImage {
        let c = PixelImage(width: width, height: height, colorSpace: colorSpace)
        memcpy(c.data, data, width * height * 6)
        c.alpha = alpha; c.bits = bits; c.properties = properties
        return c
    }
    func extract(_ r: Region) -> [UInt16] {
        var out = [UInt16](); out.reserveCapacity(r.width * r.height * 3)
        for y in r.y0..<r.y1 { out.append(contentsOf: UnsafeBufferPointer(start: at(r.x0, y), count: r.width * 3)) }
        return out
    }
    func insert(_ values: [UInt16], at r: Region) {
        values.withUnsafeBufferPointer { v in
            for y in r.y0..<r.y1 { memcpy(at(r.x0, y), v.baseAddress! + (y - r.y0) * r.width * 3, r.width * 6) }
        }
    }

    // MARK: Lesen

    static func load(_ url: URL) throws -> PixelImage {
        let options = [kCGImageSourceShouldCache: false, kCGImageSourceShouldAllowFloat: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, options)
        else { throw RetouchError(L(.unreadable, url.lastPathComponent)) }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]

        // Im eigenen Farbraum zeichnen: keine Umrechnung. Nur Grau, CMYK u. Ä. wird zu sRGB.
        var space = CGColorSpace(name: CGColorSpace.sRGB)!
        if let own = cg.colorSpace, own.model == .rgb, own.supportsOutput { space = own }
        let hasAlpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(cg.alphaInfo)
        let w = cg.width, h = cg.height
        let info = (hasAlpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue
            | CGBitmapInfo.byteOrder16Little.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 16, bytesPerRow: w * 8,
                                  space: space, bitmapInfo: info), let base = ctx.data
        else { throw RetouchError(L(.noMemory)) }
        ctx.interpolationQuality = .none
        ctx.setBlendMode(.copy)
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let src = base.assumingMemoryBound(to: UInt16.self)

        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        let turned = orientation >= 5
        let image = PixelImage(width: turned ? h : w, height: turned ? w : h, colorSpace: space)
        image.bits = cg.bitsPerComponent > 8 ? 16 : 8
        image.properties = props
        let alpha = hasAlpha ? Mask(width: image.width, height: image.height) : nil
        let eight = image.bits == 8
        DispatchQueue.concurrentPerform(iterations: image.height) { y in
            var d = image.at(0, y)
            for x in 0..<image.width {
                let (sx, sy): (Int, Int)
                switch orientation {
                case 2: (sx, sy) = (w - 1 - x, y)
                case 3: (sx, sy) = (w - 1 - x, h - 1 - y)
                case 4: (sx, sy) = (x, h - 1 - y)
                case 5: (sx, sy) = (y, x)
                case 6: (sx, sy) = (y, h - 1 - x)
                case 7: (sx, sy) = (w - 1 - y, h - 1 - x)
                case 8: (sx, sy) = (w - 1 - y, x)
                default: (sx, sy) = (x, y)
                }
                let s = src + (sy * w + sx) * 4
                let a = hasAlpha ? UInt32(s[3]) : 65535
                for c in 0..<3 {
                    var v = UInt32(s[c])
                    if a > 0 && a < 65535 { v = min(65535, (v * 65535 + a / 2) / a) }
                    if eight { v = (v + 128) / 257 * 257 }
                    d[c] = UInt16(v)
                }
                alpha?.row(y)[x] = UInt8((a + 128) / 257)
                d += 3
            }
        }
        if let alpha, (0..<alpha.count).contains(where: { alpha.data[$0] < 255 }) { image.alpha = alpha }
        return image
    }

    /// Graustufen-TIFF des Plugins (Auswahl, Transparenz): gespeicherte Werte ohne Farbumrechnung.
    static func loadMask(_ url: URL, width: Int, height: Int) throws -> Mask {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil),
              cg.width == width, cg.height == height, cg.bitsPerPixel == 8,
              let bytes = cg.dataProvider?.data, CFDataGetLength(bytes) >= cg.bytesPerRow * (height - 1) + width
        else { throw RetouchError(L(.mismatch, url.lastPathComponent)) }
        let mask = Mask(width: width, height: height)
        for y in 0..<height { memcpy(mask.row(y), CFDataGetBytePtr(bytes)! + y * cg.bytesPerRow, width) }
        return mask
    }

    // MARK: Schreiben

    func save(_ url: URL, type: UTType, includeAlpha: Bool = true) throws {
        let lossy = type == .jpeg || type == .heic
        let eight = bits == 8 || lossy
        let a = includeAlpha && type != .jpeg ? alpha : nil
        let channels = a == nil ? 3 : 4, bytes = eight ? 1 : 2
        let rowBytes = width * channels * bytes
        var buffer = Data(count: rowBytes * height)
        buffer.withUnsafeMutableBytes { raw in
            let base = raw.baseAddress!
            DispatchQueue.concurrentPerform(iterations: height) { y in
                let s = at(0, y)
                if eight {
                    let d = (base + y * rowBytes).assumingMemoryBound(to: UInt8.self)
                    for x in 0..<width {
                        for c in 0..<3 { d[x * channels + c] = UInt8((UInt32(s[x * 3 + c]) + 128) / 257) }
                        if let a { d[x * channels + 3] = a.row(y)[x] }
                    }
                } else {
                    let d = (base + y * rowBytes).assumingMemoryBound(to: UInt16.self)
                    for x in 0..<width {
                        for c in 0..<3 { d[x * channels + c] = s[x * 3 + c] }
                        if let a { d[x * channels + 3] = UInt16(a.row(y)[x]) * 257 }
                    }
                }
            }
        }
        let info = (a == nil ? CGImageAlphaInfo.none : .last).rawValue
            | (eight ? 0 : CGBitmapInfo.byteOrder16Little.rawValue)
        guard let provider = CGDataProvider(data: buffer as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: bytes * 8,
                               bitsPerPixel: channels * bytes * 8, bytesPerRow: rowBytes, space: colorSpace,
                               bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil,
                               shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        else { throw RetouchError(L(.cannotCreate, url.path)) }
        // Aufnahmedaten übernehmen. Die Drehung ist schon in den Pixeln enthalten.
        var out: [CFString: Any] = [kCGImagePropertyOrientation: 1]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary,
                    kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] { out[key] = properties[key] }
        var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        tiff[kCGImagePropertyTIFFOrientation] = 1
        tiff[kCGImagePropertyTIFFCompression] = type == .tiff ? 1 : nil
        out[kCGImagePropertyTIFFDictionary] = tiff
        if lossy { out[kCGImageDestinationLossyCompressionQuality] = 0.95 }
        CGImageDestinationAddImage(dest, cg, out as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw RetouchError(L(.cannotSave)) }
    }
}
