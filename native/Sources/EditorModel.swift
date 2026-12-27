import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum ViewMode: Int { case after, split, before }
enum Workspace: Int { case remove, skin, light }

/// Zustand des Fensters. Berechnungen laufen im Hintergrund, alles andere auf dem Hauptthread.
final class EditorModel: ObservableObject {
    @Published private(set) var editor: Editor?
    @Published private(set) var busy: String?
    @Published private(set) var progress = 0.0
    @Published private(set) var quiet = false       // Live-Vorschau der Regler: sperrt die Bedienung nicht
    @Published private(set) var hasMask = false
    @Published private(set) var stepCount = 0
    @Published var tool = Workspace.remove {
        willSet { lightEnded() }
        didSet { live = nil; layer = nil; adoptLive(); redraw() }
    }
    var skinTool: Bool {
        get { tool == .skin }
        set { tool = newValue ? .skin : .remove }
    }
    // Dodge & Burn
    @Published var light = LightSettings() { didSet { lightChanged(from: oldValue) } }
    @Published var flow = 25.0                      // Auftrag je Strich in Prozent
    @Published var burning = false { didSet { onBrushChange?() } }
    private var layer: Mask?                        // Ebene des letzten Schritts, solange sie bemalt werden kann
    private var stroke: (before: Mask, coverage: Mask, area: Region?, new: Bool)?
    private var strokes: [(Region, [UInt8])] = [], undoneStrokes: [(Region, [UInt8])] = []     // ab dem zweiten Strich
    private weak var strokesOwner: Mask?            // zu dieser Ebene gehören die beiden Listen
    @Published var healing = false                  // Reparaturpinsel: beim Loslassen sofort ausbessern
    @Published var correctionAdds = false           // Korrekturpinsel: hinzufügen statt zurücknehmen
    @Published var showShortcuts = false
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
    /// Porträt-Schritt, der den Reglern und dem Korrekturpinsel folgt.
    @Published private var live: Step? { didSet { if live == nil { liveMask = nil; corrections = []; undoneCorrections = [] } } }
    private var liveMask: Mask?                     // korrigierte Maske, noch nicht unbedingt eingerechnet
    private var maskRevision = 0, appliedRevision = 0
    private var corrections: [(Region, [UInt8])] = [], undoneCorrections: [(Region, [UInt8])] = []
    private var finished = -1                       // Schrittzahl, bei der „Neue Retusche“ gewählt wurde
    private var work: Work?
    private var afterWork: (() -> Void)?
    /// Maske und Regler vor dem Zurücksetzen, damit „Rückgängig“ auch sie zurückholt.
    private var beforeReset: (mask: [UInt8], skin: SkinSettings, grow: Double, sensitivity: Double, brush: Brush, light: LightSettings, flow: Double)?

    var onRedraw: (() -> Void)?                     // vom Canvas gesetzt
    var onNewImage: (() -> Void)?
    var onViewMode: (() -> Void)?
    var onBrushChange: (() -> Void)?
    var onFit: (() -> Void)?
    var onActualSize: (() -> Void)?
    var onZoom: ((Double) -> Void)?
    var onFinish: ((Int32) -> Void)?                // nur beim Start aus Photoshop

    var fromPhotoshop: Bool { session != nil }
    var ready: Bool { (busy == nil || quiet) && stroke == nil }
    var canUndo: Bool { ready && (tool != .light && !maskHistory.isEmpty || editor?.canUndo == true) }
    var canRedo: Bool { ready && (!undoneCorrections.isEmpty || layer != nil && layer === strokesOwner && !undoneStrokes.isEmpty || editor?.canRedo == true) }
    /// Der Pinsel ist nur gesperrt, solange eine Berechnung das ganze Bild betrifft.
    var canPaint: Bool { editor != nil && (busy == nil || quiet && (isLive || healing && tool == .remove)) }
    var canReset: Bool { ready && editor != nil && (stepCount > 0 || hasMask || controlsChanged) }
    var canApply: Bool { ready && editor != nil && (stepCount > 0 || hasMask && tool != .light || session?.steps.isEmpty == false) }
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
        maskHistory = []; live = nil; unsaved = false; beforeReset = nil; finished = -1; layer = nil; strokes = []; undoneStrokes = []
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
        return skin != d.skin || brush != d.brush || grow != 5 || sensitivity != 50 || light != LightSettings() || flow != 25
    }
    private func restoreControls() { (skin, brush) = defaults; grow = 5; sensitivity = 50; layer = nil; light = LightSettings(); flow = 25 }

    /// Zurück zum Originalbild mit leerer Maske und Standardwerten, auch das ist rücknehmbar.
    func reset() {
        whenReady { [self] in
            guard canReset, let editor else { return }
            live = nil; layer = nil
            let hadSteps = !editor.steps.isEmpty
            let saved = (mask.extract(editor.original.bounds), skin, grow, sensitivity, brush, light, flow)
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
        (skin, grow, sensitivity, brush, light, flow) = (old.skin, old.grow, old.sensitivity, old.brush, old.light, old.flow)
    }

    /// Sofort ausführen oder direkt nach der laufenden Live-Vorschau.
    private func whenReady(_ body: @escaping () -> Void) {
        if busy == nil { body() } else if quiet { afterWork = body }
    }

    // MARK: Maske

    func strokeEnded(_ region: Region, before: [UInt8], erase: Bool) {
        if isLive { return correct(region, add: erase != correctionAdds) }
        if healing, tool == .remove, !erase {
            hasMask = true
            redraw()
            return heal()
        }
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

    // MARK: Korrekturpinsel

    /// Wirkung der letzten Porträt-Retusche unter dem Pinselstrich zurücknehmen oder wieder auftragen.
    private func correct(_ region: Region, add: Bool) {
        guard let step = live else { return }
        let old = liveMask ?? step.mask ?? Mask(width: mask.width, height: mask.height, fill: 255), new = old.copy()
        corrections.append((region, old.extract(region)))
        if corrections.count > 50 { corrections.removeFirst() }
        undoneCorrections = []
        for y in region.y0..<region.y1 {
            let stroke = mask.row(y), m = new.row(y)
            for x in region.x0..<region.x1 {
                m[x] = add ? max(m[x], stroke[x]) : UInt8(Int(m[x]) * (255 - Int(stroke[x])) / 255)
                stroke[x] = 0
            }
        }
        notice = nil
        useLiveMask(new)
    }
    private func useLiveMask(_ new: Mask) {
        liveMask = new
        maskRevision += 1
        redraw()
        skinAdjusted()
    }
    private func swapCorrection(back: Bool) -> Bool {
        guard live != nil, let current = liveMask, let (region, pixels) = back ? corrections.popLast() : undoneCorrections.popLast() else { return false }
        let new = current.copy(), entry = (region, current.extract(region))
        if back { undoneCorrections.append(entry) } else { corrections.append(entry) }
        new.insert(pixels, at: region)
        useLiveMask(new)
        return true
    }

    /// Letzte Retusche abschließen, der Pinsel markiert wieder neue Stellen.
    func finishLive() { finished = stepCount; live = nil }

    /// Ist der letzte Schritt eine Porträt-Retusche, lassen sich Regler und Korrekturpinsel wieder darauf anwenden.
    private func adoptLive() {
        if tool == .light, busy == nil {
            guard let step = editor?.steps.last, case .light(let settings) = step.tool, let map = step.mask else { layer = nil; return }
            layer = nil                             // Regler setzen, ohne neu zu rechnen
            light = settings
            layer = map
            return
        }
        guard busy == nil, skinTool, live == nil, !hasMask, finished != stepCount, let step = editor?.steps.last, case .skin(let settings) = step.tool else { return }
        skin = settings
        live = step
        appliedRevision = maskRevision
    }

    // MARK: Dodge & Burn

    /// Beginnt einen Strich. Gemalt wird in eine eigene Deckungsmaske, eine vorhandene Markierung bleibt unberührt.
    func lightBegan() -> Mask? {
        guard tool == .light, busy == nil, stroke == nil, let editor else { return nil }
        let new = layer == nil, map = layer ?? Mask(width: editor.original.width, height: editor.original.height, fill: 128)
        layer = map
        notice = nil
        beforeReset = nil
        stroke = (map.copy(), Mask(width: map.width, height: map.height), nil, new)
        return stroke?.coverage
    }

    /// Bereich, in dem die Deckung gewachsen ist, sofort ins Bild rechnen.
    func lightPainted(_ area: Region, burn: Bool) {
        guard let stroke, let layer, let editor else { return }
        let amount = (burn ? -1 : 1) * flow / 100 * 127 / 255
        DispatchQueue.concurrentPerform(iterations: area.height) { row in
            let y = area.y0 + row, from = stroke.before.row(y), cover = stroke.coverage.row(y), to = layer.row(y)
            for x in area.x0..<area.x1 where cover[x] > 0 { to[x] = UInt8(min(255, max(0, (Double(from[x]) + Double(cover[x]) * amount).rounded()))) }
        }
        editor.light(light, layer, in: area, new: stroke.new && stroke.area == nil)
        self.stroke?.area = stroke.area?.union(area) ?? area
        unsaved = true
        show(area)
    }

    func lightEnded() {
        guard let done = stroke else { return }
        stroke = nil
        objectWillChange.send()
        guard let area = done.area, let layer else { if done.new { self.layer = nil }; return }
        if strokesOwner !== layer || done.new { strokes = []; strokesOwner = layer }
        undoneStrokes = []
        if !done.new { strokes.append((area, done.before.extract(area))) }
        if strokes.count > 200 { strokes.removeFirst() }
    }

    private func swapStroke(back: Bool) -> Bool {
        guard tool == .light, let layer, layer === strokesOwner, let editor,
              let (area, old) = back ? strokes.popLast() : undoneStrokes.popLast() else { return false }
        let entry = (area, layer.extract(area))
        if back { undoneStrokes.append(entry) } else { strokes.append(entry) }
        layer.insert(old, at: area)
        editor.light(light, layer, in: area, new: false, keepRedo: true)
        show(area)
        return true
    }

    /// Stärke wirkt sofort auf die ganze Ebene. Ein anderer Tonbereich beginnt eine neue Ebene.
    private func lightChanged(from old: LightSettings) {
        guard let layer, let editor, light != old else { return }
        if light.tones != old.tones { lightEnded(); self.layer = nil; return }
        guard let area = layer.bounds(neutral: 128) else { return }
        editor.light(light, layer, in: area, new: false)
        unsaved = true
        show(area)
    }

    // MARK: Reparaturpinsel

    /// Markiertes sofort ausbessern. Während der Rechnung darf weitergemalt werden, das kommt danach dran.
    private func heal() {
        guard busy == nil, let editor, mask.bounds() != nil else { return }
        let part = mask.copy()
        maskHistory = []
        run(L(.filling), quiet: true, { [grow] in try editor.apply(Step(tool: .remove(grow: grow), mask: part), work: $0) }) { [weak self] region in
            guard let self else { return }
            self.unsaved = true
            for i in 0..<part.count where part.data[i] > 0 { self.mask.data[i] = 0 }
            if let region { self.show(region) }
            self.maskChanged()
            if self.afterWork == nil, self.healing, self.tool == .remove { self.heal() }
        }
    }

    // MARK: Schritte

    func runTool() {
        guard busy == nil, tool != .light, let editor, skinTool || hasMask else { return }
        let tool: Tool = skinTool ? .skin(skin) : .remove(grow: grow), painted = hasMask ? mask.copy() : nil, onSkin = skinTool
        run(skinTool ? L(.retouching) : L(.filling), { work -> (Step, Region?) in
            var step = Step(tool: tool, mask: painted), rest = work
            if onSkin, painted == nil {             // Augen, Brauen, Lippen und Zähne schützen
                let analysis = try Analysis(editor.current, work: work.part(0, 0.5))
                if !analysis.faces.isEmpty { step = Step(tool: tool, mask: analysis.portraitMask(within: nil)) }
                rest = work.part(0.5, 1)
            }
            return (step, try editor.apply(step, work: rest))
        }) { [weak self] step, region in
            guard let self else { return }
            self.unsaved = true
            self.replaceMask(nil, undoable: false)
            if case .skin = step.tool, region != nil { self.startLive(step) }
            if let region { self.show(region) }
        }
    }

    private func startLive(_ step: Step) {
        live = nil                                  // Korrekturen der vorigen Retusche vergessen
        live = step
        finished = -1
        correctionAdds = false
        appliedRevision = maskRevision
    }

    /// Regler oder Korrekturpinsel nach der Porträt-Retusche: denselben Schritt neu rechnen.
    func skinAdjusted() {
        guard busy == nil, let editor, let old = live, old.tool != .skin(skin) || appliedRevision != maskRevision else { return }
        let step = Step(tool: .skin(skin), mask: liveMask ?? old.mask), revision = maskRevision
        run(L(.retouching), quiet: true, { try editor.replaceLast(with: step, work: $0) }) { [weak self] region in
            guard let self else { return }
            // Während der Rechnung kann das Werkzeug gewechselt oder die Retusche abgeschlossen worden sein.
            if self.live != nil { self.live = step } else { self.adoptLive() }
            self.appliedRevision = revision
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
            self.startLive(step)
            self.show(region)
            self.notice = faces == 0 ? L(.noFace) : L(faces, .face1, .faceN)
        }
    }

    /// Dodge & Burn automatisch: legt eine eigene Ebene an, die sich danach regeln und weiter bemalen lässt.
    func autoLight(_ kind: Analysis.Light) {
        guard tool == .light, busy == nil, stroke == nil, let editor else { return }
        let area = session?.selection
        run(L(.detecting), { work -> (Region, Int)? in
            let analysis = try Analysis(editor.current, work: work.part(0, 0.7))
            guard let map = analysis.lightLayer(kind, within: area) else { return nil }
            try work.step(0.8)
            let settings = LightSettings(strength: kind == .even ? 70 : 50, tones: .all)
            guard let region = try editor.apply(Step(tool: .light(settings), mask: map), work: work.part(0.8, 1)) else { return nil }
            return (region, analysis.faces.count)
        }) { [weak self] result in
            guard let self else { return }
            guard let (region, faces) = result else { self.notice = L(.noSkin); return }
            self.unsaved = true
            self.show(region)
            self.adoptLive()
            self.notice = L(faces == 0 ? .lightNoFace : kind == .even ? .didEven : .didSculpt)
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
        if swapStroke(back: true) { return }
        if tool != .light, let (region, before) = maskHistory.popLast() {
            mask.insert(before, at: region)
            maskChanged()
            undoReset()
        } else if swapCorrection(back: true) {
            return
        } else if let region = editor?.undo() {
            live = nil
            show(region)
            undoReset()
            unsaved = stepCount > 0 || fromPhotoshop
            finished = -1
            adoptLive()
        }
    }

    private func redoNow() {
        if swapCorrection(back: false) || swapStroke(back: false) { return }
        guard canRedo, let region = editor?.redo() else { return }
        notice = nil; live = nil; beforeReset = nil
        show(region)
        unsaved = stepCount > 0 || fromPhotoshop
        finished = -1
        adoptLive()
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

    /// Automatik des gewählten Werkzeugs.
    func runAutomatic() {
        switch tool {
        case .remove: autoRemove(markOnly: false)
        case .skin: autoSkin()
        case .light: autoLight(.even)
        }
    }

    // MARK: Fertig

    /// Eine noch nicht ausgeführte Maske gehört zum gewünschten Ergebnis.
    private func withPendingWork(_ next: @escaping () -> Void) {
        if hasMask, tool != .light {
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
