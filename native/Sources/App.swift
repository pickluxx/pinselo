import AppKit
import SwiftUI

/// Aufrufe:
///   Doppelklick oder Bild auf das App-Symbol ziehen
///   --session ORDNER              Start durch das Photoshop-Plugin
///   --session ORDNER --headless   Smartfilter neu berechnen, ohne Fenster
/// Exit-Codes im Plugin-Betrieb: 0 = übernehmen, 2 = abgebrochen, 3 = Fehler (Text in error.txt)
@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--session"), i + 1 < args.count else { runApp(nil); return }
        let folder = URL(fileURLWithPath: args[i + 1])
        do {
            let session = try PluginSession(folder: folder)
            guard args.contains("--headless") else { runApp(session); return }
            let editor = Editor(session.image)
            for step in session.steps { try editor.apply(step) }
            try session.save(editor.current, steps: editor.steps)
        } catch {
            try? error.localizedDescription.write(to: folder.appendingPathComponent("error.txt"), atomically: true, encoding: .utf8)
            exit(3)
        }
        exit(0)
    }

    static func runApp(_ session: PluginSession?) {
        let app = NSApplication.shared
        let delegate = AppDelegate(session)
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let model = EditorModel()
    let updates = Updates()
    private(set) var about: NSWindow?
    private let session: PluginSession?
    private(set) var window: NSWindow!

    init(_ session: PluginSession?) { self.session = session }

    func applicationWillFinishLaunching(_ note: Notification) {
        NSApp.mainMenu = makeMenu()
        window = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 840),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Pinselo"
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentViewController = NSHostingController(rootView: ContentView(model: model))
        window.setContentSize(NSSize(width: 1320, height: 840))
        window.center()
        window.delegate = self
        model.onFinish = { exit($0) }
        model.onTitle = { [weak self] url in
            self?.window.title = url?.deletingPathExtension().lastPathComponent ?? "Pinselo"
            self?.window.subtitle = url == nil ? "" : "Pinselo"
            self?.window.representedURL = url
        }
        model.onLanguage = { [weak self] in NSApp.mainMenu = self?.makeMenu(); self?.about?.title = L(.about) }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let session { model.open(session) } else { updates.checkQuietly { [weak self] in self?.showAbout() } }
    }

    func application(_ app: NSApplication, open urls: [URL]) {
        guard session == nil, let url = urls.first, model.busy == nil, model.confirmDiscard() else { return }
        window.makeKeyAndOrderFront(nil)
        model.open(url)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    /// Doppelklick auf die Titelleiste und grüner Knopf mit Alt: ganzer freier Bildschirm.
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame: NSRect) -> NSRect { window.screen?.visibleFrame ?? defaultFrame }
    func windowShouldClose(_ sender: NSWindow) -> Bool { NSApp.terminate(nil); return false }

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard model.confirmDiscard() else { return .terminateCancel }
        if session != nil { exit(2) }           // Photoshop liest den Exit-Code
        return .terminateNow
    }

    // MARK: Menü

    @objc func showAbout() {
        if about == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: AboutView(updates: updates)))
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.title = L(.about)
            w.center()
            about = w
        }
        about?.makeKeyAndOrderFront(nil)
    }
    @objc func checkUpdates() { showAbout(); updates.check() }
    @objc func openProject() { NSWorkspace.shared.open(Updates.project) }
    @objc func openIssues() { NSWorkspace.shared.open(Updates.issues) }
    @objc func openImage() { model.openPanel() }
    @objc func saveAs() { model.saveAs() }
    @objc func undoStep() { model.undo() }
    @objc func redoStep() { model.redo() }
    @objc func reset() { model.reset() }
    @objc func setLanguage(_ item: NSMenuItem) { model.choose(language: item.representedObject as? String) }
    @objc func zoomIn() { model.onZoom?(1.4) }
    @objc func zoomOut() { model.onZoom?(1 / 1.4) }
    @objc func chooseRemove() { model.skinTool = false }
    @objc func chooseSkin() { model.skinTool = true }
    @objc func chooseLight() { model.tool = .light }
    @objc func automatic() { model.runAutomatic() }
    @objc func runTool() { model.runTool() }
    @objc func clearMask() { model.replaceMask(nil) }
    @objc func invertMask() { model.replaceMask { 255 - $0 } }
    @objc func shortcuts() { model.showShortcuts = true }
    @objc func fit() { model.onFit?() }
    @objc func actualSize() { model.onActualSize?() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(openImage): return model.ready && session == nil
        case #selector(saveAs): return model.canApply && session == nil
        case #selector(undoStep): return model.canUndo
        case #selector(redoStep): return model.canRedo
        case #selector(reset): return model.canReset
        case #selector(fit), #selector(actualSize), #selector(zoomIn), #selector(zoomOut): return model.editor != nil
        case #selector(chooseRemove): item.state = model.tool == .remove ? .on : .off; return model.editor != nil && model.ready
        case #selector(chooseSkin): item.state = model.skinTool ? .on : .off; return model.editor != nil && model.ready
        case #selector(chooseLight): item.state = model.tool == .light ? .on : .off; return model.editor != nil && model.ready
        case #selector(automatic): return model.editor != nil && model.busy == nil && !(model.skinTool && model.isLive)
        case #selector(runTool): return model.tool != .light && model.busy == nil && (model.hasMask || model.skinTool && !model.isLive && model.editor != nil)
        case #selector(clearMask): return model.tool != .light && model.busy == nil && model.hasMask
        case #selector(invertMask): return model.tool != .light && model.busy == nil && model.editor != nil && !model.isLive
        default: return true
        }
    }

    private func makeMenu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title), item = NSMenuItem()
            items.forEach(menu.addItem)
            item.submenu = menu
            bar.addItem(item)
        }
        func item(_ title: String, _ action: Selector, _ key: String, own: Bool = true) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            if own { i.target = self }
            return i
        }
        let languages = NSMenuItem(title: L(.language), action: nil, keyEquivalent: ""), list = NSMenu(title: L(.language))
        for (code, name) in [(nil, L(.likeSystem))] + Language.all.map({ (Optional($0.code), $0.name) }) {
            let i = item(name, #selector(setLanguage), "")
            i.representedObject = code
            i.state = Language.shared.chosen == code ? .on : .off
            list.addItem(i)
        }
        languages.submenu = list
        add("Pinselo", [
            item(L(.about), #selector(showAbout), ""), item(L(.checkUpdates) + " …", #selector(checkUpdates), ""), .separator(), languages, .separator(),
            item(L(.hide), #selector(NSApplication.hide(_:)), "h", own: false), .separator(),
            item(L(.quit), #selector(NSApplication.terminate(_:)), "q", own: false)])
        add(L(.file), [item(L(.open), #selector(openImage), "o"), item(L(.saveAs), #selector(saveAs), "s"), .separator(),
                       item(L(.close), #selector(NSWindow.performClose(_:)), "w", own: false)])
        add(L(.edit), [item(L(.undo), #selector(undoStep), "z"), item(L(.redo), #selector(redoStep), "Z"), .separator(), item(L(.reset), #selector(reset), "r")])
        func item(_ title: String, _ action: Selector, _ key: String, _ flags: NSEvent.ModifierFlags) -> NSMenuItem {
            let i = item(title, action, key)
            i.keyEquivalentModifierMask = flags
            return i
        }
        add(L(.toolMenu), [item(L(.removeTool), #selector(chooseRemove), "e", [.command, .shift]), item(L(.skinTool), #selector(chooseSkin), "h", [.command, .shift]), item(L(.lightTool), #selector(chooseLight), "d", [.command, .shift]), .separator(),
                           item(L(.runAutomatic), #selector(automatic), "a", [.command, .shift]), item(L(.runTool), #selector(runTool), "\r"), .separator(),
                           item(L(.clearMask), #selector(clearMask), "d"), item(L(.invert), #selector(invertMask), "i", [.command, .shift])])
        // Auf US-Tastaturen liegt das Plus auf der Taste „=“: unsichtbarer zweiter Eintrag.
        let plain = item(L(.zoomIn), #selector(zoomIn), "=")
        plain.isHidden = true
        plain.allowsKeyEquivalentWhenHidden = true
        add(L(.viewMenu), [item(L(.zoomIn), #selector(zoomIn), "+"), plain, item(L(.zoomOut), #selector(zoomOut), "-"), .separator(), item(L(.fit), #selector(fit), "0"), item(L(.actualSize), #selector(actualSize), "1")])
        add(L(.help), [item(L(.shortcuts), #selector(shortcuts), "/"), .separator(), item(L(.onGitHub), #selector(openProject), ""), item(L(.reportIssue), #selector(openIssues), "")])
        return bar
    }
}
