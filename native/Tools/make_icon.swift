// Zeichnet das Logo: ein mit dem Pinsel gemaltes Pi, dessen rechtes Bein der Pinsel selbst ist.
// Aufruf: make_icon ORDNER.iconset  oder  make_icon logo.png
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
func gradient(_ a: UInt32, _ b: UInt32) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [color(a), color(b)] as CFArray, locations: nil)!
}
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

func draw(_ n: Int) -> Data {
    let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(n) / 1024
    ctx.translateBy(x: 0, y: CGFloat(n)); ctx.scaleBy(x: s, y: -s)          // Ursprung oben links
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.addPath(tile); ctx.clip()
    ctx.drawLinearGradient(gradient(0x17324D, 0x0B1826), start: p(512, 100), end: p(512, 924), options: [])

    // Querbalken: ein Pinselstrich, der dünn ansetzt und breit ausläuft
    let bar = CGMutablePath()
    bar.move(to: p(222, 404))
    bar.addCurve(to: p(420, 306), control1: p(262, 334), control2: p(330, 306))
    bar.addCurve(to: p(802, 292), control1: p(560, 306), control2: p(690, 330))
    bar.addCurve(to: p(790, 396), control1: p(826, 322), control2: p(824, 372))
    bar.addCurve(to: p(420, 410), control1: p(680, 428), control2: p(550, 410))
    bar.addCurve(to: p(222, 404), control1: p(330, 410), control2: p(276, 416))
    bar.closeSubpath()
    // Linkes Bein: Strich mit leichtem Schwung nach außen
    let leg = CGMutablePath()
    leg.move(to: p(376, 350))
    leg.addCurve(to: p(292, 742), control1: p(376, 520), control2: p(344, 660))
    leg.addCurve(to: p(372, 762), control1: p(306, 782), control2: p(346, 790))
    leg.addCurve(to: p(470, 350), control1: p(438, 676), control2: p(470, 520))
    leg.closeSubpath()
    for shape in [leg, bar] {
        ctx.saveGState()
        ctx.addPath(shape); ctx.clip()
        ctx.drawLinearGradient(gradient(0x35E0F2, 0x00A7D6), start: p(300, 290), end: p(620, 790), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    // Rechtes Bein: Pinsel, von oben Stiel, Zwinge, Borsten
    ctx.saveGState()
    ctx.translateBy(x: 640, y: 512); ctx.rotate(by: -0.10)
    let handle = CGMutablePath()
    handle.move(to: p(-22, -330)); handle.addQuadCurve(to: p(22, -330), control: p(0, -362))
    handle.addCurve(to: p(44, 60), control1: p(30, -200), control2: p(50, -60)); handle.addLine(to: p(-44, 60))
    handle.addCurve(to: p(-22, -330), control1: p(-50, -60), control2: p(-30, -200)); handle.closeSubpath()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 26 * s, color: color(0x000000, 0.45))
    ctx.addPath(handle); ctx.setFillColor(color(0xF7F3EC)); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0)
    ctx.setFillColor(color(0xC9CED6)); ctx.fill(CGRect(x: -50, y: 56, width: 100, height: 62))
    ctx.setFillColor(color(0x98A1AD)); ctx.fill(CGRect(x: -50, y: 80, width: 100, height: 12))
    let hair = CGMutablePath()
    hair.move(to: p(-50, 118))
    hair.addCurve(to: p(16, 300), control1: p(-78, 200), control2: p(-36, 262))
    hair.addCurve(to: p(50, 118), control1: p(54, 246), control2: p(76, 190))
    hair.closeSubpath()
    ctx.addPath(hair); ctx.clip()
    ctx.drawLinearGradient(gradient(0xFFC46B, 0xFF7A45), start: p(0, 118), end: p(0, 300), options: [])
    ctx.restoreGState()
    ctx.restoreGState()
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

let target = URL(fileURLWithPath: CommandLine.arguments[1])
if target.pathExtension == "png" { try draw(1024).write(to: target) } else {
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
        try draw(points * scale).write(to: target.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
