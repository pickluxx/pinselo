import AppKit

/// Fenster, dessen Titelleiste auf Doppelklick zuverlässig den ganzen freien Bildschirm füllt und beim
/// nächsten Doppelklick zur alten Größe zurückkehrt. „Im Dock ablegen“ oder „Nichts“ aus den Systemeinstellungen gilt weiter.
final class MainWindow: NSWindow {
    override func sendEvent(_ e: NSEvent) {
        if e.type == .leftMouseDown, e.clickCount == 2, onTitleBar(e.locationInWindow) {
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": performMiniaturize(nil)
            case "None": break
            default: performZoom(nil)
            }
            return
        }
        super.sendEvent(e)
    }

    /// Freie Fläche der Leiste, also nicht die Knöpfe darin.
    private func onTitleBar(_ p: NSPoint) -> Bool {
        guard p.y >= contentLayoutRect.maxY, let frameView = contentView?.superview else { return false }
        var view = frameView.hitTest(frameView.convert(p, from: nil))
        while let v = view {
            if v is NSButton || v is NSSegmentedControl || String(describing: type(of: v)).contains("ToolbarItem") { return false }
            view = v.superview
        }
        return true
    }
}
