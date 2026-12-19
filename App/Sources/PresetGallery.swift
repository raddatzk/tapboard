import AppKit
import Profiles
import SwiftUI
import TapboardCore

/// The preset catalog (docs/UX.md "Preset gallery"): a card per preset in the colour of its app,
/// with a small trackpad where the preset's own zones stand out and the zones it changes in words;
/// search and filters; a click opens the preset with a large trackpad and everything it does.
struct PresetGallery: View {
    @Bindable var engine: EdgeEngine
    let profiles: ProfileManager
    /// What to show after closing: the preset switched on last, or nil.
    let done: (LayoutTarget?) -> Void
    @State private var added: LayoutTarget?
    @State private var confirming: PresetCatalog.Preset?
    @State private var buildingOn: (preset: PresetCatalog.Preset, file: URL)?
    @State private var failure: String?
    @State private var search = ""
    @State private var filter = Filter.all
    @State private var open: PresetCatalog.Preset?

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", thisMac = "On This Mac", added = "Added", extras = "For Every App"
        var id: Self { self }
        var title: String {
            switch self {
            case .all: String(localized: "All")
            case .thisMac: String(localized: "On This Mac")
            case .added: String(localized: "Added")
            case .extras: String(localized: "For Every App")
            }
        }
    }

    private var catalog: PresetCatalog { engine.presets }

    static func isOnThisMac(_ preset: PresetCatalog.Preset) -> Bool {
        preset.entry.isForApps && preset.entry.apps.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    }

    private func matches(_ preset: PresetCatalog.Preset) -> Bool {
        let words = search.lowercased().split(separator: " ")
        let text = preset.profile.searchText + " " + preset.entry.summary.lowercased()
        guard words.allSatisfy({ text.contains($0) }) else { return false }
        switch filter {
        case .all: return true
        case .thisMac: return Self.isOnThisMac(preset)
        case .added: return engine.settings.activePresets.contains(preset.id)
        case .extras: return !preset.entry.isForApps
        }
    }

    private var sections: [(title: String?, presets: [PresetCatalog.Preset])] {
        let shown = catalog.presets.filter(matches)
        guard filter == .all, search.isEmpty else { return [(nil, shown)] }
        return [
            (String(localized: "On This Mac"), shown.filter(Self.isOnThisMac)),
            (String(localized: "Other Apps"), shown.filter { $0.entry.isForApps && !Self.isOnThisMac($0) }),
            (String(localized: "For Every App"), shown.filter { !$0.entry.isForApps }),
        ].filter { !$0.presets.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(sections, id: \.title) { section in
                        VStack(alignment: .leading, spacing: 12) {
                            if let title = section.title {
                                Text(title).font(.title3.bold())
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 18, alignment: .top)], spacing: 18) {
                                ForEach(section.presets) { preset in
                                    PresetCard(engine: engine, preset: preset, state: engine.state(of: preset),
                                               subtitle: subtitle(preset), action: { act(on: preset) }) { open = preset }
                                }
                            }
                        }
                    }
                    if sections.allSatisfy({ $0.presets.isEmpty }) {
                        ContentUnavailableView.search(text: search)
                    }
                    contributeLine
                }
                .padding(24)
            }
            .background(.background.secondary)
        }
        .frame(width: 960, height: 720)
        .sheet(item: $open) { preset in
            PresetDetail(engine: engine, preset: preset, subtitle: subtitle(preset), action: { act(on: preset) },
                         switchOff: { engine.deactivate(preset.id) }, update: { engine.hold(preset.id) }) { open = nil }
        }
        .sheet(item: $confirming) { preset in
            CodeConfirmation(preset: preset) { ok in
                confirming = nil
                if ok { add(preset) }
            }
        }
        .confirmationDialog("Build “\(buildingOn.map { profiles.profile(at: $0.file)?.name ?? "" } ?? "")” on the preset?",
                            isPresented: Binding { buildingOn != nil } set: { if !$0 { buildingOn = nil } }) {
            Button("Build on It") {
                if let item = buildingOn {
                    do {
                        try engine.build(item.file, on: item.preset.id)
                        added = .profile(item.file)
                    } catch { failure = error.localizedDescription }
                }
                buildingOn = nil
            }
        } message: {
            Text("The zones your profile sets stay as they are. The zones it leaves unset come from the preset instead of Standard, and follow its updates.")
        }
        .alert("Couldn’t add the preset", isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Presets").font(.largeTitle.bold())
                    Text("Layouts for your apps, made by the tapboard community. Added presets follow updates; what you change stays yours.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { done(added) }.keyboardShortcut(.defaultAction).controlSize(.large)
            }
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search apps, presets and actions", text: $search).textFieldStyle(.plain)
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(.quaternary.opacity(0.6), in: .capsule)
                .frame(maxWidth: 300)
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                sourceLine.font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
    }

    @ViewBuilder private var sourceLine: some View {
        HStack(spacing: 6) {
            switch catalog.source {
            case .bundled: Label("Came with this version", systemImage: "shippingbox")
            case let .downloaded(date): Label("Updated \(date.formatted(.relative(presentation: .named)))", systemImage: "arrow.down.circle")
            }
            if catalog.isRefreshing {
                ProgressView().controlSize(.mini)
            } else if engine.settings.downloadPresets {
                Button("Check Now") { Task { await catalog.refresh() } }.buttonStyle(.link)
            }
        }
    }

    private var contributeLine: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.2.wave.2").font(.title2).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Made a layout others could use?").font(.headline)
                Link("Share it as a preset on GitHub", destination: URL(string: "https://github.com/raddatzk/tapboard/tree/main/presets")!)
            }
            Spacer()
        }
        .padding(16)
        .background(.background, in: .rect(cornerRadius: 16))
    }

    private func subtitle(_ preset: PresetCatalog.Preset) -> String {
        guard preset.entry.isForApps else { return String(localized: "In every app") }
        return preset.entry.apps.lazy.compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { _ in AppPicker.name(of: id) }
        }.first ?? String(localized: "App not installed")
    }

    /// The card's button: add, or build one's own profile on it.
    private func act(on preset: PresetCatalog.Preset) {
        switch engine.state(of: preset) {
        case .off: if preset.entry.runsCode { confirming = preset } else { add(preset) }
        case let .ownProfile(file): buildingOn = (preset, file)
        case .on: open = preset
        }
    }

    private func add(_ preset: PresetCatalog.Preset) {
        engine.activate(preset.id)
        added = .preset(preset.id)
    }
}

/// One preset: its app's colour behind a small trackpad, the icon, what it does, and the button.
struct PresetCard: View {
    @Bindable var engine: EdgeEngine
    let preset: PresetCatalog.Preset
    let state: EdgeEngine.PresetState
    let subtitle: String
    let action: () -> Void
    let openDetail: () -> Void
    @State private var hovering = false

    private var tint: Color { AppTint.color(for: preset.entry.apps) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                LinearGradient(colors: [tint.opacity(0.55), tint.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing)
                TrackpadView(engine: engine, layout: preset.profile.layout, base: engine.baseLayout, mode: .live, inheritedOpacity: 0.16)
                    .allowsHitTesting(false)
                    .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 30)
                PresetBadges(preset: preset, state: state).padding(10)
            }
            .frame(height: 176)
            .clipped()
            HStack(alignment: .bottom) {
                PresetIcon(preset: preset, size: 44)
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                Spacer()
                PresetActionButton(state: state, action: action)
            }
            .padding(.horizontal, 16)
            .offset(y: -22)
            .padding(.bottom, -22)
            VStack(alignment: .leading, spacing: 4) {
                Text(preset.profile.name).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                Text(preset.entry.summary).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
                    .padding(.top, 4)
                PresetZoneList(layout: preset.profile.layout, apps: preset.entry.apps, limit: 3, tint: tint).padding(.top, 6)
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
        }
        .background(.background, in: .rect(cornerRadius: 18))
        .clipShape(.rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.separator.opacity(0.6)))
        .shadow(color: .black.opacity(hovering ? 0.16 : 0.06), radius: hovering ? 14 : 6, y: hovering ? 6 : 2)
        .scaleEffect(hovering ? 1.012 : 1)
        .animation(.spring(duration: 0.25), value: hovering)
        .onHover { hovering = $0 }
        .contentShape(.rect(cornerRadius: 18))
        .onTapGesture(perform: openDetail)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Show Details", openDetail)
    }
}

/// The app's icon, or for a preset in every app a tile in the gallery's indigo with a symbol for
/// what it does.
struct PresetIcon: View {
    let preset: PresetCatalog.Preset
    let size: Double

    var body: some View {
        if preset.entry.isForApps {
            AppIcon(bundleIDs: preset.entry.apps).frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                .fill(LinearGradient(colors: [.indigo, .purple.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Image(systemName: symbol).font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.white))
                .frame(width: size * 0.86, height: size * 0.86)
                .frame(width: size, height: size)
        }
    }

    /// A pomodoro gets a timer, a control desk a grid: the symbol of the preset's first own zone.
    private var symbol: String {
        let layout = preset.profile.layout
        if !layout.pages.isEmpty { return "square.grid.3x3.fill" }
        if layout.parts.contains(where: { if case .glyph = $0 { true } else { false } }) { return "scribble.variable" }
        if preset.entry.runsCode { return "curlybraces" }
        return "square.grid.2x2.fill"
    }
}

/// "Held", "Update", "Runs code" on a card's coloured area.
struct PresetBadges: View {
    let preset: PresetCatalog.Preset
    let state: EdgeEngine.PresetState

    var body: some View {
        HStack(spacing: 6) {
            if preset.entry.runsCode {
                badge(String(localized: "Runs code"), symbol: "terminal.fill", color: .orange)
            }
            if case let .on(held, newer) = state {
                if newer { badge(String(localized: "Update"), symbol: "arrow.down.circle.fill", color: .blue) }
                if held { badge(String(localized: "Held"), symbol: "pin.fill", color: .secondary) }
            }
        }
    }

    private func badge(_ text: String, symbol: String, color: some ShapeStyle) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.regularMaterial, in: .capsule)
    }
}

/// The App Store-like capsule: Add, Added, Build Mine on It.
struct PresetActionButton: View {
    let state: EdgeEngine.PresetState
    let action: () -> Void

    var body: some View {
        switch state {
        case .off:
            Button(action: action) { Text("Add").fontWeight(.semibold).frame(minWidth: 52) }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        case .on:
            Button(action: action) { Label("Added", systemImage: "checkmark").frame(minWidth: 52) }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
        case .ownProfile:
            Button(action: action) { Text("Build Mine on It").fontWeight(.semibold) }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .help("You have your own profile for this app: keep its zones and take the rest from the preset")
        }
    }
}

/// The zones a preset changes, in words: symbol, where, what.
struct PresetZoneList: View {
    let layout: TapboardCore.Layout
    var apps: [String] = []
    var limit: Int?
    var tint: Color = .accentColor

    private var parts: [LayoutPart] {
        let order: [LayoutPart] = TapboardCore.Edge.allCases.map(LayoutPart.edge) + Corner.allCases.map(LayoutPart.corner)
        let own = layout.parts
        return order.filter(own.contains) + own.filter { if case .glyph = $0 { true } else { $0 == .pages } }.sorted()
    }

    var body: some View {
        let shown = limit.map { Array(parts.prefix($0)) } ?? parts
        VStack(alignment: .leading, spacing: 5) {
            ForEach(shown, id: \.self) { part in
                HStack(spacing: 8) {
                    Image(systemName: symbol(part))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: 22, height: 22)
                        .background(tint.opacity(0.14), in: .rect(cornerRadius: 6))
                    Text(part.title).font(.caption.weight(.semibold))
                    Text(part.describe(in: layout, apps: apps)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if let limit, parts.count > limit {
                Text("and \(parts.count - limit) more").font(.caption).foregroundStyle(.tertiary).padding(.leading, 30)
            }
        }
    }

    private func symbol(_ part: LayoutPart) -> String {
        switch part {
        case let .edge(edge): layout.edges[edge]?.symbol ?? "minus"
        case let .corner(corner):
            [layout.corners[corner]?.tap, layout.corners[corner]?.double, layout.corners[corner]?.long]
                .compactMap { $0 }.first?.symbol ?? "square.dashed"
        case .glyph: "scribble"
        case .pages: "square.grid.3x3"
        }
    }
}

/// A preset up close: a large trackpad, every zone it changes, the code it runs, and the buttons.
struct PresetDetail: View {
    @Bindable var engine: EdgeEngine
    let preset: PresetCatalog.Preset
    let subtitle: String
    let action: () -> Void
    let switchOff: () -> Void
    let update: () -> Void
    let close: () -> Void

    private var tint: Color { AppTint.color(for: preset.entry.apps) }
    private var state: EdgeEngine.PresetState { engine.state(of: preset) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ZStack {
                        LinearGradient(colors: [tint.opacity(0.6), tint.opacity(0.15)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        TrackpadView(engine: engine, layout: preset.profile.layout, base: engine.baseLayout, mode: .live, inheritedOpacity: 0.2)
                            .allowsHitTesting(false)
                            .padding(28)
                    }
                    .clipShape(.rect(cornerRadius: 18))
                    HStack(alignment: .center, spacing: 14) {
                        PresetIcon(preset: preset, size: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.profile.name).font(.title.bold())
                            Text(subtitle).foregroundStyle(.secondary)
                        }
                        Spacer()
                        PresetBadges(preset: preset, state: state)
                        if case .on = state {
                            Label("Added", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(.green)
                        } else {
                            PresetActionButton(state: state, action: action).controlSize(.large)
                        }
                    }
                    Text(preset.entry.summary).font(.title3).foregroundStyle(.secondary)
                    GroupBox {
                        PresetZoneList(layout: preset.profile.layout, apps: preset.entry.apps, tint: tint).padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Text("What it changes").font(.headline)
                    }
                    if preset.entry.runsCode {
                        GroupBox {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(PresetCatalog.code(of: preset).enumerated()), id: \.offset) { _, line in
                                    Text(line).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(6)
                        } label: {
                            Label("Runs code", systemImage: "terminal").font(.headline).foregroundStyle(.orange)
                        }
                    }
                    HStack(spacing: 4) {
                        Text("Made by the tapboard community.")
                        Link("View on GitHub", destination: URL(string: "https://github.com/raddatzk/tapboard/tree/main/presets/\(preset.id)")!)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .padding(24)
            }
            Divider()
            HStack {
                if case let .on(_, newer) = state {
                    Button("Switch Off", role: .destructive, action: switchOff)
                    if newer { Button("Update to the Newest", action: update) }
                }
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction)
            }
            .padding(16)
        }
        .frame(width: 720, height: 760)
    }
}

/// An app's colour, from its icon: the average of the icon's colourful pixels, made a little
/// brighter and more saturated. A stable colour for apps that aren't installed, indigo for every app.
@MainActor
enum AppTint {
    private static var cache: [String: Color] = [:]

    static func color(for bundleIDs: [String]) -> Color {
        if bundleIDs.isEmpty || bundleIDs.contains("*") { return .indigo }
        let key = bundleIDs.joined(separator: ",")
        if let cached = cache[key] { return cached }
        let color = bundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
            .flatMap { average(of: NSWorkspace.shared.icon(forFile: $0.path)) }
            ?? Color(hue: Double(abs(key.hashValue % 360)) / 360, saturation: 0.45, brightness: 0.75)
        cache[key] = color
        return color
    }

    private static func average(of icon: NSImage) -> Color? {
        let side = 16
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for x in 0..<side {
            for y in 0..<side {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.5 else { continue }
                let weight = c.alphaComponent * (0.1 + c.saturationComponent * 2)
                r += c.redComponent * weight; g += c.greenComponent * weight; b += c.blueComponent * weight
                total += weight
            }
        }
        guard total > 0 else { return nil }
        let mean = NSColor(deviceRed: r / total, green: g / total, blue: b / total, alpha: 1)
        return Color(hue: mean.hueComponent, saturation: min(max(mean.saturationComponent, 0.4), 0.85),
                     brightness: min(max(mean.brightnessComponent, 0.6), 0.9))
    }
}

/// Before a preset that runs code is switched on: what it would run.
struct CodeConfirmation: View {
    let preset: PresetCatalog.Preset
    let done: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("“\(preset.profile.name)” runs code", systemImage: "terminal").font(.title3.bold())
            Text("Presets come from the community. This one runs the following when you use its zones; add it only if you trust what it does.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(PresetCatalog.code(of: preset).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: 220)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            HStack {
                Spacer()
                Button("Cancel") { done(false) }.keyboardShortcut(.cancelAction)
                Button("Add Preset") { done(true) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

/// "New Profile for an App": running apps first, with icons, then any app.
struct AppChooser: View {
    let done: (AppPicker.App?) -> Void

    private var running: [AppPicker.App] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { app in app.bundleIdentifier.map { AppPicker.App(name: app.localizedName ?? $0, bundleID: $0) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("New Profile for an App").font(.title3.bold()).padding([.horizontal, .top], 20)
            Text("Running apps:").foregroundStyle(.secondary).padding(.horizontal, 20).padding(.top, 4)
            List(running, id: \.bundleID) { app in
                Button {
                    done(app)
                } label: {
                    HStack(spacing: 10) {
                        AppIcon(bundleIDs: [app.bundleID]).frame(width: 22, height: 22)
                        Text(app.name)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)
            .frame(height: 300)
            HStack {
                Button("Other App…") { done(AppPicker.choose()) }
                Spacer()
                Button("Cancel", role: .cancel) { done(nil) }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
        }
        .frame(width: 380)
    }
}

/// How a letter is drawn: its template stroke, with a dot where it starts and an arrow at its end.
struct GlyphShape: View {
    let letter: String

    var body: some View {
        Canvas { context, size in
            guard let points = Glyphs.templates[letter], let first = points.first, let last = points.last else { return }
            let inset = 4.0, w = size.width - 2 * inset, h = size.height - 2 * inset
            func p(_ point: Point) -> CGPoint { CGPoint(x: inset + point.x * w, y: inset + (1 - point.y) * h) }
            var path = Path()
            path.move(to: p(first))
            for point in points.dropFirst() { path.addLine(to: p(point)) }
            context.stroke(path, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            let start = p(first)
            context.fill(Path(ellipseIn: CGRect(x: start.x - 3.5, y: start.y - 3.5, width: 7, height: 7)), with: .color(.green))
            let end = p(last)
            context.fill(Path(ellipseIn: CGRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4)), with: .color(.accentColor))
        }
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
    }
}
