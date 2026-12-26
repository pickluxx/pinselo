// Ersatz-App für mock_host: prüft den Vertrag zwischen Plugin und App. Nutzt die echte Bild-Ein-/Ausgabe.
import Foundation

@main enum FakeApp {
    static func main() throws {
        let args = CommandLine.arguments, folder = URL(fileURLWithPath: args[args.firstIndex(of: "--session")! + 1])
        let mode = ProcessInfo.processInfo.environment["FAKE_APP_MODE"] ?? "identity"
        switch mode {
        case "cancel": exit(2)
        case "hang": sleep(60)
        case "error": try "Testfehler".write(to: folder.appendingPathComponent("error.txt"), atomically: true, encoding: .utf8); exit(3)
        case "crash": abort()
        default: break
        }
        var image = try PixelImage.load(folder.appendingPathComponent("input.tif"))
        for name in ["alpha.tif", "selection.tif"] where FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) {
            let mask = try PixelImage.loadMask(folder.appendingPathComponent(name), width: image.width, height: image.height)
            if name == "selection.tif" { precondition((0..<mask.count).allSatisfy { mask.data[$0] == 0 || mask.data[$0] == 255 }) }
        }
        if mode == "invert" { for i in 0..<image.width * image.height * 3 { image.data[i] = 65535 - image.data[i] } }
        if mode == "wrongsize" { let bits = image.bits; image = PixelImage(width: image.width, height: image.height - 1, colorSpace: image.colorSpace); image.bits = bits }
        try image.save(folder.appendingPathComponent("output.tif"), type: .tiff, includeAlpha: false)
        let old = (try? String(contentsOf: folder.appendingPathComponent("recipe.json"), encoding: .utf8)) ?? "none"
        let kind = args.contains("--headless") ? "headless" : "window"
        try (mode == "report" ? "\(kind):\(old)" : "{}").write(to: folder.appendingPathComponent("recipe_out.json"), atomically: true, encoding: .utf8)
    }
}
