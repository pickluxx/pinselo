import Accelerate
import Foundation

/// Gleitkomma-Kanal für die Filter.
final class Plane {
    let width: Int, height: Int
    let p: UnsafeMutablePointer<Float>
    init(_ w: Int, _ h: Int) {
        width = w; height = h
        p = .allocate(capacity: w * h)
        p.initialize(repeating: 0, count: w * h)
    }
    deinit { p.deallocate() }
    var count: Int { width * height }
    var buffer: vImage_Buffer {
        vImage_Buffer(data: p, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
    }
    func map(_ f: (Int) -> Float) -> Plane {
        let out = Plane(width, height)
        for i in 0..<count { out.p[i] = f(i) }
        return out
    }
}

enum Filters {
    static func gauss(_ src: Plane, _ sigma: Float) -> Plane {
        let r = max(1, Int((3 * sigma).rounded(.up)))
        var kernel = (-r...r).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }
        let sum = kernel.reduce(0, +)
        kernel = kernel.map { $0 / sum }
        let out = Plane(src.width, src.height)
        var s = src.buffer, d = out.buffer
        vImageSepConvolve_PlanarF(&s, &d, nil, 0, 0, kernel, UInt32(kernel.count), kernel, UInt32(kernel.count),
                                  0, 0, vImage_Flags(kvImageEdgeExtend | kvImageDoNotTile))
        return out
    }

    /// Mittelwert im Quadrat mit Kantenlänge 2r+1. Laufende Summen: Aufwand unabhängig vom Radius.
    static func box(_ src: Plane, _ r: Int) -> Plane {
        let w = src.width, h = src.height, norm = 1 / Float(2 * r + 1)
        let tmp = Plane(w, h), out = Plane(w, h)
        for y in 0..<h {
            let s = src.p + y * w, d = tmp.p + y * w
            var sum = Double(s[0]) * Double(r + 1)
            for i in 1...max(1, r) where r > 0 { sum += Double(s[min(i, w - 1)]) }
            for x in 0..<w {
                d[x] = Float(sum) * norm
                sum += Double(s[min(x + r + 1, w - 1)]) - Double(s[max(x - r, 0)])
            }
        }
        var sums = [Double](repeating: 0, count: w)
        for i in -r...r {
            let s = tmp.p + min(max(i, 0), h - 1) * w
            for x in 0..<w { sums[x] += Double(s[x]) }
        }
        sums.withUnsafeMutableBufferPointer { sum in
            for y in 0..<h {
                let d = out.p + y * w
                let add = tmp.p + min(y + r + 1, h - 1) * w, sub = tmp.p + max(y - r, 0) * w
                for x in 0..<w {
                    d[x] = Float(sum[x]) * norm
                    sum[x] += Double(add[x]) - Double(sub[x])
                }
            }
        }
        return out
    }

    static func maximum(_ src: Plane, _ r: Int) -> Plane {
        let out = Plane(src.width, src.height), k = vImagePixelCount(2 * r + 1)
        var s = src.buffer, d = out.buffer
        vImageMax_PlanarF(&s, &d, nil, 0, 0, k, k, vImage_Flags(kvImageDoNotTile))
        return out
    }
}
