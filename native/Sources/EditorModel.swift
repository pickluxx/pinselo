import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum ViewMode: Int { case after, split, before }

/// Zustand des Fensters. Berechnungen laufen im Hintergrund, alles andere auf dem Hauptthread.
final class EditorModel: ObservableObject {
    @Published private(set) var editor: Editor?
    @Published private(set) var busy: String?
    @Published private(set) var progress = 0.0
    @Published private(set) var quiet = false       // Live-Vorschau der Regler: sperrt die Bedienung nicht
    @Published private(set) var hasMask = false
    @Published private(set) var stepCount = 0
    @Published var skinTool = false { didSet { live = nil } }
    @Published var viewMode = ViewMode.after { didSet { onViewMode?() } }
    @Published var brush = Brush() { didSet { onBrushChange?() } }
    @Published var grow = 5.0
    @Published var skin = SkinSettings() { didSet { if live != nil { skinAdjusted() } } }
    @Published var zoomPercent = 100.0
    @Published var errorText: String?
    @Published var dropping = false
    @Published var sensitivity = 50.0
    @Published private(set) var notice: String?     // Ergebnis der Automatik in der Fußzeile

    private(set) var session: PluginSession?
    private(set) var fileURL: URL?
    private(set) var mask = Mask(width: 1, height: 1)
    private(set) var renderer: Renderer?
    private(set) var unsaved = false
    private var maskHistory: [(Region, [UInt8])] = []
    private var live: Step?                         // Porträt-Schritt, der den Reglern folgt
    private var work: Work?
    private var afterWork: (() -> Void)?
    /// Maske und Regler vor dem Zurücksetzen, damit „Rückgängig“ auch sie zurückholt.
    private var beforeReset: (mask: [UInt8], skin: SkinSettings, grow: Double, sensitivity: Double, brush: Brush)?

    var onRedraw: (() -> Void)?                     // vom Canvas gesetzt
    var onNewImage: (() -> Void)?
    var onViewMode: (() -> Void)?
    var onBrushChange: (() -> Void)?
    var onFit: (() -> Void)?
    var onActualSize: (() -> Void)?
    var onFinish: ((Int32) -> Void)?                // nur beim Start aus Photoshop

    var fromPhotoshop: Bool { session != nil }
    var ready: Bool { busy == nil || quiet }
    var canUndo: Bool { ready && (!maskHistory.isEmpty || editor?.canUndo == true) }
    var canRedo: Bool { ready && editor?.canRedo == true }
    var canReset: Bool { ready && editor != nil && (stepCount > 0 || hasMask || controlsChanged) }
    var canApply: Bool { ready && editor != nil && (stepCount > 0 || hasMask || session?.steps.isEmpty == false) }
    var isLive: Bool { live != nil }
    var maxBrush: Double { max(100, Double(max(mask.width, mask.height)) / 8) }

    var onTitle: ((URL?) -> Void)?
    var onLanguage: (() -> Void)?                   // Menüleiste neu aufbauen

    func redraw() { onRedraw?() }

    func choose(language: String?) {
        Language.shared.choose(language)
        notice = nil
        onLanguage?()
    }

    // MARK: Öffnen

    func open(_ url: URL) {
        run(L(.loading), { _ in
            let image = try PixelImage.load(url)
            return (Editor(image), Pyramid(image), Pyramid(image))
        }) { [weak self] (editor, before, after) in
            self?.fileURL = url
            self?.onTitle?(url)
            self?.install(editor, before, after, selection: nil)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        }
    }

    func open(_ session: PluginSession) {
        self.session = session
        let editor = Editor(session.image)
        install(editor, Pyramid(session.image), Pyramid(session.image), selection: session.selection)
        guard !session.steps.isEmpty else { return }
        run(L(.loadingRecipe), { work in
            for step in session.steps { try editor.apply(step, work: work) }
        }) { [weak self] in
            self?.replaceMask(nil, undoable: false)
            self?.show(session.image.bounds)
        }
    }

    private func install(_ new: Editor, _ before: Pyramid, _ after: Pyramid, selection: Mask?) {
        let image = new.original
        editor = new
        mask = selection?.copy() ?? Mask(width: image.width, height: image.height)
        renderer = Renderer(before: before, after: after, mask: mask, selection: selection, colorSpace: image.colorSpace)
        maskHistory = []; live = nil; unsaved = false; beforeReset = nil
        hasMask = selection != nil
        stepCount = 0
        restoreControls()
        viewMode = .after
        onNewImage?()
    }

    // MARK: Zurücksetzen

    private var defaults: (skin: SkinSettings, brush: Brush) {
        let longest = Double(max(mask.width, mask.height))
        var skin = SkinSettings(), brush = Brush()
        skin.radius = min(120, max(6, longest / 220)).rounded()
        brush.radius = max(8, longest / 40)
        return (skin, brush)
    }
    private var controlsChanged: Bool {
        let d = defaults
        return skin != d.skin || brush != d.brush || grow != 5 || sensitivity != 50
    }
    private func restoreControls() { (skin, brush) = defaults; grow = 5; sensitivity = 50 }

    /// Zurück zum Originalbild mit leerer Maske und Standardwerten, auch das ist rücknehmbar.
    func reset() {
        whenReady { [self] in
            guard canReset, let editor else { return }
            live = nil
            let hadSteps = !editor.steps.isEmpty
            let saved = (mask.extract(editor.original.bounds), skin, grow, sensitivity, brush)
            replaceMask(nil, undoable: !hadSteps && hasMask)
            restoreControls()
            if let region = editor.reset() { show(region) }
            beforeReset = hadSteps || hasMaskHistory ? saved : nil
            unsaved = fromPhotoshop
            notice = hadSteps || hasMaskHistory ? L(.didReset) : nil
        }
    }
    private var hasMaskHistory: Bool { !maskHistory.isEmpty }

    private func undoReset() {
        guard let old = beforeReset, let editor else { return }
        beforeReset = nil
        mask.insert(old.mask, at: editor.original.bounds)
        maskChanged()
        (skin, grow, sensitivity, brush) = (old.skin, old.grow, old.sensitivity, old.brush)
    }

    /// Sofort ausführen oder direkt nach der laufenden Live-Vorschau.
    private func whenReady(_ body: @escaping () -> Void) {
        if busy == nil { body() } else if quiet { afterWork = body }
    }

    // MARK: Maske

    func strokeEnded(_ region: Region, before: [UInt8]) {
        notice = nil
        beforeReset = nil
        maskHistory.append((region, before))
        if maskHistory.count > 50 { maskHistory.removeFirst() }
        maskChanged()
    }

    private func maskChanged() {
        hasMask = mask.bounds() != nil
        if hasMask { live = nil }
        redraw()
    }

    /// nil leert die Maske.
    func replaceMask(_ transform: ((UInt8) -> UInt8)?, undoable: Bool = true) {
        if undoable, let full = editor?.original.bounds { maskHistory.append((full, mask.extract(full))) } else { maskHistory = [] }
        for i in 0..<mask.count { mask.data[i] = transform?(mask.data[i]) ?? 0 }
        maskChanged()
    }

    // MARK: Schritte

    func runTool() {
        guard busy == nil, let editor, skinTool || hasMask else { return }
        let step = Step(tool: skinTool ? .skin(skin) : .remove(grow: grow), mask: hasMask ? mask.copy() : nil)
        run(skinTool ? L(.retouching) : L(.filling), { try editor.apply(step, work: $0) }) { [weak self] region in
            guard let self else { return }
            self.unsaved = true
            self.replaceMask(nil, undoable: false)
            if case .skin = step.tool { self.live = step }
            if let region { self.show(region) }
        }
    }

    /// Regler nach der Porträt-Retusche bewegt: denselben Schritt neu rechnen.
    func skinAdjusted() {
        guard busy == nil, let editor, let old = live, old.tool != .skin(skin) else { return }
        let step = Step(tool: .skin(skin), mask: old.mask)
        run(L(.retouching), quiet: true, { try editor.replaceLast(with: step, work: $0) }) { [weak self] region in
            guard let self else { return }
            self.live = step
            self.unsaved = true
            if let region { self.show(region) }
            if self.afterWork == nil { self.skinAdjusted() }       // Regler inzwischen weiterbewegt
        }
    }

    // MARK: Automatik

    /// Flecken suchen und sofort entfernen oder nur markieren. Eine vorhandene Maske begrenzt die Suche.
    func autoRemove(markOnly: Bool) {
        guard busy == nil, let editor else { return }
        let area = hasMask ? mask.copy() : session?.selection, level = sensitivity / 100, grow = max(3, grow)
        run(markOnly ? L(.searching) : L(.searchingAndRemoving), { work -> (Int, Mask?, Region?) in
            let search = markOnly ? work : work.part(0, 0.3)
            let analysis = try Analysis(editor.current, work: search)
            let spots = try analysis.spots(sensitivity: level, within: area, work: search)
            guard !spots.isEmpty else { return (0, nil, nil) }
            let found = analysis.mask(for: spots)
            if markOnly { return (spots.count, found, nil) }
            return (spots.count, nil, try editor.apply(Step(tool: .remove(grow: grow), mask: found), work: work.part(0.3, 1)))
        }) { [weak self] (count, found, region) in
            guard let self else { return }
            if let found {
                self.setMask(found)
                self.notice = L(count, .marked1, .markedN)
            } else if let region {
                self.unsaved = true
                self.replaceMask(nil, undoable: false)
                self.show(region)
                self.notice = L(count, .removed1, .removedN)
            } else { self.notice = L(.noSpots) }
        }
    }

    /// Haut erkennen, Regler passend einstellen und retuschieren. Die Regler folgen danach live.
    func autoSkin() {
        guard busy == nil, live == nil, let editor else { return }
        let area = hasMask ? mask.copy() : session?.selection
        run(L(.detecting), { work -> (Step, Region?, Int)? in
            let analysis = try Analysis(editor.current, work: work.part(0, 0.5))
            guard let settings = analysis.skinSettings() else { return nil }
            let step = Step(tool: .skin(settings), mask: analysis.portraitMask(within: area))
            return (step, try editor.apply(step, work: work.part(0.5, 1)), analysis.faces.count)
        }) { [weak self] result in
            guard let self else { return }
            guard let (step, region, faces) = result, let region else { self.notice = L(.noSkin); return }
            if case .skin(let settings) = step.tool { self.skin = settings }
            self.unsaved = true
            self.replaceMask(nil, undoable: false)
            self.live = step
            self.show(region)
            self.notice = faces == 0 ? L(.noFace) : L(faces, .face1, .faceN)
        }
    }

    private func setMask(_ new: Mask) {
        guard let full = editor?.original.bounds else { return }
        maskHistory.append((full, mask.extract(full)))
        memcpy(mask.data, new.data, mask.count)
        maskChanged()
    }

    func undo() { whenReady { [self] in undoNow() } }
    func redo() { whenReady { [self] in redoNow() } }

    private func undoNow() {
        guard canUndo else { return }
        notice = nil
        if let (region, before) = maskHistory.popLast() {
            mask.insert(before, at: region)
            maskChanged()
            undoReset()
        } else if let region = editor?.undo() {
            live = nil
            show(region)
            undoReset()
            unsaved = stepCount > 0 || fromPhotoshop
        }
    }

    private func redoNow() {
        guard canRedo, let region = editor?.redo() else { return }
        notice = nil; live = nil; beforeReset = nil
        show(region)
        unsaved = stepCount > 0 || fromPhotoshop
    }

    private func show(_ region: Region) {
        guard let editor, let renderer else { return }
        renderer.after.update(editor.current, region, selection: session?.selection, original: editor.original)
        stepCount = editor.steps.count
        redraw()
    }

    // MARK: Hintergrundarbeit

    private func run<T>(_ text: String, quiet: Bool = false, _ body: @escaping (Work) throws -> T, done: @escaping (T) -> Void) {
        guard busy == nil else { return }
        busy = text
        self.quiet = quiet
        if !quiet { notice = nil }
        beforeReset = nil
        progress = 0
        let work = Work { [weak self] value in DispatchQueue.main.async { self?.progress = value } }
        self.work = work
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try body(work) }
            DispatchQueue.main.async { [self] in
                busy = nil
                self.quiet = false
                self.work = nil
                let next = afterWork
                switch result {
                case .success(let value):
                    done(value)
                    afterWork = nil
                    next?()
                case .failure(let error):
                    afterWork = nil
                    stepCount = editor?.steps.count ?? 0
                    if !(error is CancellationError) { errorText = error.localizedDescription }
                }
            }
        }
    }

    func cancelWork() { work?.cancel() }

    // MARK: Fertig

    /// Eine noch nicht ausgeführte Maske gehört zum gewünschten Ergebnis.
    private func withPendingWork(_ next: @escaping () -> Void) {
        if hasMask {
            runTool()
            if busy != nil { afterWork = next }
        } else { next() }
    }

    func applyToPhotoshop() {
        guard busy == nil else { return whenReady { [self] in applyToPhotoshop() } }
        guard canApply, let session, let editor else { return }
        withPendingWork { [weak self] in
            self?.run(L(.handingOver), { _ in try session.save(editor.current, steps: editor.steps) }) {
                self?.unsaved = false
                self?.onFinish?(0)
            }
        }
    }

    func saveAs() {
        guard busy == nil else { return whenReady { [self] in saveAs() } }
        guard canApply, let editor, let source = fileURL else { return }
        withPendingWork { [weak self] in
            guard let self, let window = NSApp.mainWindow ?? NSApp.windows.first else { return }
            let types: [(String, UTType)] = [(L(.lossless, "TIFF"), .tiff), (L(.lossless, "PNG"), .png), ("JPEG", .jpeg), ("HEIC", .heic)]
            let panel = NSSavePanel()
            let picker = NSPopUpButton()
            picker.addItems(withTitles: types.map(\.0))
            let own = UTType(filenameExtension: source.pathExtension)
            picker.selectItem(at: types.firstIndex { $0.1 == own } ?? 0)
            let choose = ActionTarget { panel.allowedContentTypes = [types[picker.indexOfSelectedItem].1] }
            picker.target = choose
            picker.action = #selector(ActionTarget.fire)
            choose.fire()
            let row = NSStackView(views: [NSTextField(labelWithString: L(.format)), picker])
            row.edgeInsets = NSEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)
            panel.accessoryView = row
            panel.directoryURL = source.deletingLastPathComponent()
            panel.nameFieldStringValue = source.deletingPathExtension().lastPathComponent + "-" + L(.suffix)
            panel.beginSheetModal(for: window) { response in
                let type = types[picker.indexOfSelectedItem].1
                _ = choose                              // bis hier am Leben halten
                guard response == .OK, let url = panel.url else { return }
                self.run(L(.saving), { _ in try editor.current.save(url, type: type) }) { self.unsaved = false; self.notice = L(.saved) }
            }
        }
    }

    func openPanel() {
        guard busy == nil else { return whenReady { [self] in openPanel() } }
        guard !fromPhotoshop, confirmDiscard() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    /// true, wenn nichts verloren geht oder der Nutzer zustimmt.
    func confirmDiscard() -> Bool {
        guard unsaved else { return true }
        let alert = NSAlert()
        alert.messageText = L(.discardTitle)
        alert.informativeText = fromPhotoshop ? L(.discardPhotoshop) : L(.discardText)
        alert.addButton(withTitle: L(.keepEditing))
        alert.addButton(withTitle: L(.discard)).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
}

final class ActionTarget: NSObject {
    private let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    @objc func fire() { body() }
}
