import SwiftUI
import UniformTypeIdentifiers

/// Maße der schwebenden Flächen. Der Canvas hält sie beim Einpassen frei.
enum Layout {
    static let margin = 12.0, panel = 296.0, bar = 52.0
    static let right = panel + margin, bottom = bar + margin
}

struct ContentView: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var language = Language.shared
    private var loaded: Bool { model.editor != nil }

    var body: some View {
        ZStack {
            CanvasView(model: model)
            if loaded {
                if model.viewMode == .split { labels.transition(.opacity) }
                HStack(alignment: .bottom, spacing: Layout.margin) {
                    bar
                    panel
                }
                .padding(Layout.margin)
                .transition(Motion.reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: .trailing)))
            } else { empty.transition(.opacity) }
        }
        .animation(Motion.spring, value: loaded)
        .animation(Motion.spring, value: model.viewMode)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker(L(.view), selection: $model.viewMode) {
                    Text(L(.after)).tag(ViewMode.after)
                    Text(L(.split)).tag(ViewMode.split)
                    Text(L(.before)).tag(ViewMode.before)
                }.pickerStyle(.segmented).disabled(!loaded)
            }
            ToolbarItemGroup {
                Button(L(.fit)) { model.onFit?() }.disabled(!loaded)
                Button(language.percent(100)) { model.onActualSize?() }.disabled(!loaded).help(L(.actualSize))
                Menu {
                    Picker(L(.language), selection: Binding(get: { language.chosen ?? "" }, set: { model.choose(language: $0.isEmpty ? nil : $0) })) {
                        Text(L(.likeSystem)).tag("")
                        ForEach(Language.all, id: \.code) { Text($0.name).tag($0.code) }
                    }.pickerStyle(.inline)
                } label: { Label(L(.language), systemImage: "globe") }.help(L(.language))
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $model.dropping) { providers in
            guard !model.fromPhotoshop, model.busy == nil, let first = providers.first else { return false }
            _ = first.loadObject(ofClass: URL.self) { url, _ in
                DispatchQueue.main.async { if let url, model.confirmDiscard() { model.open(url) } }
            }
            return true
        }
        .alert(L(.failed), isPresented: Binding(get: { model.errorText != nil }, set: { if !$0 { model.errorText = nil } })) {
            Button("OK") {}
        } message: { Text(model.errorText ?? "") }
        .sheet(isPresented: $model.showShortcuts) { Shortcuts { model.showShortcuts = false } }
        .frame(minWidth: 960, minHeight: 640)
    }

    // MARK: Start

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 46, weight: .light)).foregroundStyle(.secondary)
                .scaleEffect(model.dropping && !Motion.reduced ? 1.12 : 1).padding(.bottom, 6)
            Text(L(.dropHere)).font(.largeTitle.weight(.semibold)).tracking(-0.5)
            Text(L(.offline)).foregroundStyle(.secondary)
            Group {
                if let busy = model.busy { ProgressView().controlSize(.small); Text(busy).foregroundStyle(.secondary) } else {
                    Button(L(.openImage)) { model.openPanel() }.buttonStyle(ActionStyle(prominent: true)).fixedSize()
                }
            }.padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.accentColor.opacity(model.dropping ? 0.12 : 0))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.accentColor.opacity(model.dropping ? 1 : 0), lineWidth: 2)).padding(16))
        .animation(Motion.spring, value: model.dropping)
    }

    private var labels: some View {
        VStack {
            HStack {
                tag(L(.before)); Spacer(); tag(L(.after))
            }.padding(Layout.margin).padding(.trailing, Layout.right)
            Spacer()
        }.allowsHitTesting(false)
    }
    private func tag(_ text: String) -> some View {
        Text(text).font(.callout.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 4).background(.regularMaterial, in: Capsule())
    }

    // MARK: Seitenfläche

    private var panel: some View {
        VStack(spacing: 0) {
            Tiles(selection: $model.tool, large: true, items: [(.remove, L(.remove), "bandage"), (.skin, L(.skinShort), "face.smiling"), (.light, L(.lightTool), "circle.lefthalf.filled")])
                .accessibilityLabel(L(.tool)).padding([.horizontal, .top], 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch model.tool {
                    case .remove: removeControls
                    case .skin: skinControls
                    case .light: lightControls
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 14)
            }
            // Weicher Rand statt Trennlinie: zeigt, dass es weitergeht.
            .mask(VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
            })
            HStack(spacing: 8) {
                if model.fromPhotoshop {
                    Button(L(.cancel)) { if model.confirmDiscard() { model.cancelWork(); model.onFinish?(2) } }.buttonStyle(ActionStyle(prominent: false))
                    Button(L(.apply)) { model.applyToPhotoshop() }.buttonStyle(ActionStyle(prominent: model.stepCount > 0 && (!model.hasMask || model.tool == .light))).disabled(!model.canApply)
                } else {
                    Button(L(.open)) { model.openPanel() }.buttonStyle(ActionStyle(prominent: false)).disabled(!model.ready)
                    Button(L(.saveAs)) { model.saveAs() }.buttonStyle(ActionStyle(prominent: false)).disabled(!model.canApply)
                }
            }.padding([.horizontal, .bottom], 12).padding(.top, 4)
        }
        .disabled(!model.ready && !model.fromPhotoshop)
        .frame(width: Layout.panel)
        .frame(maxHeight: .infinity)
        .modifier(Floating(radius: 18))
    }

    @ViewBuilder private var removeControls: some View {
        card(.automatic, "wand.and.stars") {
            Button(L(.autoSpots)) { model.autoRemove(markOnly: false) }.buttonStyle(ActionStyle(prominent: !model.hasMask))
            Button(L(.markSpots)) { model.autoRemove(markOnly: true) }.buttonStyle(ActionStyle(prominent: false))
            Setting(L(.sensitivity), value: $model.sensitivity, in: 0...100, unit: .percent)
            hint(model.hasMask ? .spotsInMask : .spotsHint)
        }
        card(.byHand, "paintbrush.pointed") {
            Tiles(selection: Binding(get: { model.brush.erasing ? 1 : model.healing ? 2 : 0 }, set: { model.brush.erasing = $0 == 1; model.healing = $0 == 2 }),
                  large: false, items: [(0, L(.paint), "paintbrush"), (1, L(.erase), "eraser"), (2, L(.heal), "cross.case")])
                .accessibilityLabel(L(.brushKind))
            if model.healing && !model.brush.erasing { hint(.healHint) }
            brushSettings
            maskButtons
            DisclosureGroup(L(.more)) {
                Setting(L(.margin), value: $model.grow, in: 1...40, unit: .pixels).padding(.top, 8)
            }
            Button(L(.remove)) { model.runTool() }.buttonStyle(ActionStyle(prominent: false)).disabled(!model.hasMask)
        }
    }

    @ViewBuilder private var skinControls: some View {
        card(.automatic, "wand.and.stars") {
            Button(L(.autoSkin)) { model.autoSkin() }.buttonStyle(ActionStyle(prominent: !model.isLive && !model.hasMask)).disabled(model.isLive)
            hint(.skinHint)
        }
        card(.look, "slider.horizontal.3") {
            Setting(L(.opacity), value: $model.skin.opacity, in: 0...100, unit: .percent)
            Setting(L(.smoothing), value: $model.skin.smooth, in: 0...100, unit: .none)
            Setting(L(.shine), value: $model.skin.shine, in: 0...100, unit: .percent)
            DisclosureGroup(L(.more)) {
                VStack(alignment: .leading, spacing: 12) {
                    Setting(L(.texture), value: $model.skin.texture, in: 0...150, unit: .percent)
                    Setting(L(.radius), value: $model.skin.radius, in: 2...120, unit: .pixels)
                    Toggle(L(.skinOnly), isOn: $model.skin.skinOnly)
                }.padding(.top, 8)
            }
        }
        if model.isLive {
            card(.correction, "paintbrush.pointed") {
                Tiles(selection: $model.correctionAdds, large: false, items: [(false, L(.takeAway), "minus.circle"), (true, L(.addEffect), "plus.circle")])
                    .accessibilityLabel(L(.brushKind))
                hint(.correctionHint)
                brushSettings
                Button(L(.newRetouch)) { model.finishLive() }.buttonStyle(ActionStyle(prominent: false))
            }
        } else {
            card(.onlyHere, "paintbrush.pointed") {
                Tiles(selection: $model.brush.erasing, large: false, items: [(false, L(.paint), "paintbrush"), (true, L(.erase), "eraser")])
                    .accessibilityLabel(L(.brushKind))
                brushSettings
                maskButtons
                hint(.skinAreaHint)
                Button(L(.retouch)) { model.runTool() }.buttonStyle(ActionStyle(prominent: false))
            }
        }
    }

    @ViewBuilder private var lightControls: some View {
        card(.automatic, "wand.and.stars") {
            Button(L(.evenSkin)) { model.autoLight(.even) }.buttonStyle(ActionStyle(prominent: model.stepCount == 0))
            Button(L(.sculpt)) { model.autoLight(.sculpt) }.buttonStyle(ActionStyle(prominent: false))
            hint(.lightAutoHint)
        }
        card(.brush, "paintbrush.pointed") {
            Tiles(selection: $model.burning, large: false, items: [(false, L(.dodge), "sun.max"), (true, L(.burn), "moon")])
                .accessibilityLabel(L(.brushKind))
            hint(.lightHint)
            Setting(L(.flow), value: $model.flow, in: 1...100, unit: .percent)
            brushSettings
        }
        card(.look, "slider.horizontal.3") {
            Setting(L(.strength), value: $model.light.strength, in: 0...100, unit: .percent)
            hint(.strengthHint)
            Picker(L(.tones), selection: $model.light.tones) {
                Text(L(.shadows)).tag(LightSettings.Tones.shadows)
                Text(L(.midtones)).tag(LightSettings.Tones.midtones)
                Text(L(.highlights)).tag(LightSettings.Tones.highlights)
                Text(L(.allTones)).tag(LightSettings.Tones.all)
            }
            hint(.tonesHint)
        }
    }

    @ViewBuilder private var brushSettings: some View {
        Setting(L(.size), value: $model.brush.radius, in: 1...model.maxBrush, unit: .pixels)
        Setting(L(.softness), value: Binding(get: { model.brush.softness * 100 }, set: { model.brush.softness = $0 / 100 }), in: 0...100, unit: .percent)
    }
    private var maskButtons: some View {
        HStack {
            Button(L(.clearMask)) { model.replaceMask(nil) }.disabled(!model.hasMask)
            Button(L(.invert)) { model.replaceMask { 255 - $0 } }
        }
    }

    private func card<C: View>(_ title: T, _ symbol: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(L(title), systemImage: symbol).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    private func hint(_ text: T) -> some View {
        Text(L(text)).font(.callout).lineSpacing(1.5).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Leiste

    private var bar: some View {
        HStack(spacing: 8) {
            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!model.canUndo).help(L(.undo)).accessibilityLabel(L(.undo))
            Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!model.canRedo).help(L(.redo)).accessibilityLabel(L(.redo))
            Button { model.reset() } label: { Label(L(.reset), systemImage: "arrow.counterclockwise").labelStyle(.titleAndIcon) }
                .disabled(!model.canReset).help(L(.resetHelp)).fixedSize()
            if let busy = model.busy, !model.quiet {
                ProgressView(value: min(1, model.progress)).frame(minWidth: 50, maxWidth: 130)
                status(busy)
                Spacer(minLength: 0)
                Button(L(.stop)) { model.cancelWork() }.fixedSize()
            } else if model.hasMask && !model.quiet && model.tool != .light {
                Circle().fill(Color(red: Double(Mask.tint.0) / 255, green: Double(Mask.tint.1) / 255, blue: Double(Mask.tint.2) / 255)).frame(width: 9, height: 9)
                status(model.notice ?? L(.areaMarked))
                Spacer(minLength: 0)
                Button(L(model.skinTool ? .retouch : .remove)) { model.runTool() }.buttonStyle(ActionStyle(prominent: true)).fixedSize()
            } else {
                status(model.notice ?? (model.stepCount == 0 ? L(model.tool == .light ? .lightHint : .tips) : L(model.stepCount, .step1, .stepN)))
                Spacer(minLength: 0)
                Text(language.percent(model.zoomPercent)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
            }
        }
        .controlSize(.large)
        .padding(.leading, 8).padding(.trailing, 14)
        .frame(height: Layout.bar)
        .modifier(Floating(radius: 16))
    }
    private func status(_ text: String) -> some View {
        Text(text).font(.callout).lineLimit(2).foregroundStyle(.secondary).help(text)
    }
}

/// Beschrifteter Regler mit Zahlenwert.
struct Setting: View {
    enum Unit { case none, percent, pixels }
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: Unit
    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, unit: Unit) {
        self.title = title; _value = value; self.range = range; self.unit = unit
    }
    private var number: String {
        switch unit {
        case .none: return "\(Int(value.rounded()))"
        case .percent: return Language.shared.percent(value)
        case .pixels: return "\(Int(value.rounded())) px"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(number).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range).accessibilityLabel(title).accessibilityValue(number)
        }
    }
}

/// Auswahl aus wenigen Möglichkeiten mit Symbol und Text.
struct Tiles<Value: Hashable>: View {
    @Binding var selection: Value
    let large: Bool
    let items: [(Value, String, String)]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.0) { value, title, symbol in
                let on = value == selection
                Button { selection = value } label: {
                    Group {
                        if large {
                            VStack(spacing: 5) { Image(systemName: symbol).font(.title2).foregroundStyle(on ? Color.accentColor : Color.primary); Text(title).font(.callout.weight(on ? .semibold : .regular)) }
                                .padding(.vertical, 9)
                        } else {
                            HStack(spacing: 5) { if items.count < 3 { Image(systemName: symbol).foregroundStyle(on ? Color.accentColor : Color.primary) }; Text(title).fontWeight(on ? .semibold : .regular) }.padding(.vertical, 6)
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .background(on ? Color.accentColor.opacity(0.2) : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(Motion.spring, value: selection)
        .accessibilityElement(children: .contain)
    }
}

/// Übersicht aller Tastaturkurzbefehle.
struct Shortcuts: View {
    let close: () -> Void
    private var groups: [(T, [(String, T)])] {
        [(.viewMenu, [("⌘ +", .zoomIn), ("⌘ −", .zoomOut), ("⌘ 0", .fit), ("⌘ 1", .actualSize), ("Y", .cycleView), (L(.spaceKey), .dragToMove)]),
         (.brush, [("B", .paint), ("E", .erase), ("J", .heal), ("X", .toggleErase), ("O", .lightTool), (",   .", .brushSize), ("⇧ ,   ⇧ .", .brushSoft)]),
         (.toolMenu, [("⇧ ⌘ E", .removeTool), ("⇧ ⌘ H", .skinTool), ("⇧ ⌘ D", .lightTool), ("⇧ ⌘ A", .runAutomatic), ("⌘ ↩", .runTool), ("⌘ D", .clearMask), ("⇧ ⌘ I", .invert), ("esc", .stopWork)]),
         (.edit, [("⌘ Z", .undo), ("⇧ ⌘ Z", .redo), ("⌘ R", .reset), ("⌘ O", .openImage), ("⌘ S", .saveAs)])]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L(.shortcuts)).font(.title2.weight(.semibold)).tracking(-0.3)
            HStack(alignment: .top, spacing: 32) {
                ForEach(0..<2, id: \.self) { column in
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach([column, column + 2], id: \.self) { g in
                            VStack(alignment: .leading, spacing: 7) {
                                Text(L(groups[g].0)).font(.headline)
                                ForEach(groups[g].1, id: \.0) { keys, name in
                                    HStack(spacing: 12) {
                                        Text(keys).font(.callout.weight(.medium).monospacedDigit()).padding(.horizontal, 8).padding(.vertical, 3)
                                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                            .frame(width: 92, alignment: .leading)
                                        Text(L(name)).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }.frame(width: 330, alignment: .topLeading)
                }
            }
            HStack { Spacer(); Button("OK", action: close).keyboardShortcut(.defaultAction) }
        }.padding(24)
    }
}
