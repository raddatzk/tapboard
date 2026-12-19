import SwiftUI
import TapboardCore

/// The pages of a dedicated trackpad (CONCEPT.md "Dedicated surface"): buttons, faders and XY pads
/// on a grid, several pages switched by a two-finger swipe. Click a cell or a control to change it.
struct GridPagesEditor: View {
    let pages: [TapboardCore.Grid]
    /// A profile: without pages of its own it uses the standard layout's.
    let inherits: Bool
    let engine: EdgeEngine
    let commit: ([TapboardCore.Grid]) -> Void
    @State private var selected = 0
    @State private var editing: Item?

    enum Item: Identifiable {
        case cell(row: Int, column: Int)
        case control(Int)
        var id: String {
            switch self {
            case let .cell(r, c): "cell \(r) \(c)"
            case let .control(i): "control \(i)"
            }
        }
    }

    private var page: Int { min(selected, max(0, pages.count - 1)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if pages.isEmpty {
                empty
            } else {
                pageBar
                pageSettings
                drawing
                Text("Click a button, fader or XY pad to change it. On the trackpad, swipe sideways with two fingers to switch pages.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .sheet(item: $editing) { item in sheet(for: item) }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(inherits ? "This profile uses the second trackpad's pages from the standard layout."
                          : "The second trackpad is a numpad until you add pages of your own.")
                .foregroundStyle(.secondary)
            HStack {
                Button("Start from the Numpad") { commit([.numpad]) }
                Button("Start with an Empty Page") { commit([Self.emptyPage]) }
                Button("Start with a Mixer") { commit([Self.mixer]) }
            }
        }
    }

    private var pageBar: some View {
        HStack {
            Picker("Page", selection: $selected) {
                ForEach(pages.indices, id: \.self) { i in Text(pages[i].name ?? String(localized: "Page \(i + 1)")).tag(i) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Menu {
                Button("Empty Page") { add(Self.emptyPage) }
                Button("Numpad") { add(.numpad) }
                Button("Mixer") { add(Self.mixer) }
                Button("Copy of This Page") { add(pages[page]) }
            } label: {
                Image(systemName: "plus")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Add a page")
            Spacer()
            Button { move(by: -1) } label: { Image(systemName: "chevron.left") }.disabled(page == 0).help("Move the page left")
            Button { move(by: 1) } label: { Image(systemName: "chevron.right") }.disabled(page == pages.count - 1).help("Move the page right")
            Button(role: .destructive) {
                var next = pages
                next.remove(at: page)
                selected = max(0, page - 1)
                commit(next)
            } label: {
                Image(systemName: "trash")
            }
            .help(pages.count == 1 ? (inherits ? "Remove: use the standard layout's pages" : "Remove: back to the numpad") : "Remove this page")
        }
    }

    private var pageSettings: some View {
        let grid = pages[page]
        return HStack(spacing: 16) {
            TextField("Name", text: Binding { grid.name ?? "" } set: { name in
                update { $0.name = name.isEmpty ? nil : name }
            })
            .frame(maxWidth: 180)
            Stepper("\(grid.columns) columns", value: Binding { grid.columns } set: { n in resize(columns: n, rows: grid.rows) }, in: 1...8)
                .fixedSize()
            Stepper("\(grid.rows) rows", value: Binding { grid.rows } set: { n in resize(columns: grid.columns, rows: n) }, in: 1...6)
                .fixedSize()
            Spacer()
            Menu("Add Control") {
                Button("Fader") { addControl(xy: false) }
                Button("XY Pad") { addControl(xy: true) }
            }
            .fixedSize()
        }
    }

    /// The size of a dedicated trackpad, or a Magic Trackpad's.
    private var aspect: Double {
        let pad = engine.trackpads.first { engine.isDedicated($0) } ?? engine.trackpads.first { !$0.isBuiltIn }
        guard let surface = pad?.surface else { return 160.0 / 115.0 }
        return surface.widthMM / surface.heightMM
    }

    private var drawing: some View {
        let grid = pages[page]
        return GeometryReader { geo in
            let w = geo.size.width / CGFloat(grid.columns), h = geo.size.height / CGFloat(grid.rows)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 16).fill(.secondary.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(.secondary.opacity(0.4)))
                ForEach(0..<grid.rows, id: \.self) { r in
                    ForEach(0..<grid.columns, id: \.self) { c in
                        if grid.control(row: r, column: c) == nil {
                            cell(grid.action(row: r, column: c)) { editing = .cell(row: r, column: c) }
                                .frame(width: w - 8, height: h - 8)
                                .offset(x: CGFloat(c) * w + 4, y: CGFloat(r) * h + 4)
                        }
                    }
                }
                ForEach(grid.controls.indices, id: \.self) { i in
                    let control = grid.controls[i]
                    controlView(control) { editing = .control(i) }
                        .frame(width: CGFloat(control.width) * w - 8, height: CGFloat(control.height) * h - 8)
                        .offset(x: CGFloat(control.column) * w + 4, y: CGFloat(control.row) * h + 4)
                }
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxWidth: 640)
    }

    private func cell(_ action: Action?, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            RoundedRectangle(cornerRadius: 10)
                .fill(action == nil ? AnyShapeStyle(.quaternary.opacity(0.4)) : AnyShapeStyle(.tint.opacity(0.18)))
                .overlay {
                    if let action {
                        Text(action.shortLabel).font(.title3.weight(.semibold)).lineLimit(2)
                            .multilineTextAlignment(.center).minimumScaleFactor(0.5).padding(4)
                    } else {
                        Image(systemName: "plus").foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func controlView(_ control: GridControl, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            RoundedRectangle(cornerRadius: 10)
                .fill(.orange.opacity(0.2))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.orange.opacity(0.6)))
                .overlay {
                    VStack(spacing: 4) {
                        Image(systemName: control.symbol).font(.title2)
                        Text(control.name ?? control.label).font(.caption.weight(.medium))
                            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                    }
                    .padding(4)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func sheet(for item: Item) -> some View {
        let grid = pages[page]
        switch item {
        case let .cell(row, column):
            GridCellSheet(action: grid.action(row: row, column: column), title: String(localized: "Button, row \(row + 1), column \(column + 1)"),
                          engine: engine) { action in
                update { grid in
                    while grid.cells.count <= row { grid.cells.append([]) }
                    while grid.cells[row].count <= column { grid.cells[row].append(nil) }
                    grid.cells[row][column] = action
                }
            }
        case let .control(index):
            GridControlSheet(control: grid.controls[index], columns: grid.columns, rows: grid.rows, engine: engine) { control in
                update { grid in
                    if let control { grid.controls[index] = control } else { grid.controls.remove(at: index) }
                }
            }
        }
    }

    // MARK: Changes

    private func update(_ change: (inout TapboardCore.Grid) -> Void) {
        var next = pages
        change(&next[page])
        commit(next)
    }

    private func add(_ grid: TapboardCore.Grid) {
        commit(pages + [grid])
        selected = pages.count
    }

    private func move(by offset: Int) {
        var next = pages
        next.swapAt(page, page + offset)
        selected = page + offset
        commit(next)
    }

    private func resize(columns: Int, rows: Int) {
        update { grid in
            let cells = (0..<rows).map { r in (0..<columns).map { c in grid.action(row: r, column: c) } }
            let controls = grid.controls.filter { $0.column + $0.width <= columns && $0.row + $0.height <= rows }
            grid = TapboardCore.Grid(columns: columns, rows: rows, cells: cells, controls: controls, name: grid.name)
        }
    }

    private func addControl(xy: Bool) {
        update { grid in
            // The first column with no control in it; a fader covers it top to bottom.
            let free = (0..<grid.columns).first { c in (0..<grid.rows).allSatisfy { grid.control(row: $0, column: c) == nil } }
            let column = free ?? 0
            let kind: GridControl.Kind = xy ? .xy(x: .midi(controller: 20, channel: 1), y: .midi(controller: 21, channel: 1))
                                            : .fader(.level(.volume))
            let width = xy ? min(2, grid.columns - column) : 1
            grid.controls.append(GridControl(kind, column: column, row: 0, width: width, height: grid.rows))
        }
    }

    static let emptyPage = TapboardCore.Grid(columns: 4, rows: 3, cells: Array(repeating: Array(repeating: nil, count: 4), count: 3))

    static let mixer = TapboardCore.Grid(
        columns: 4, rows: 3,
        cells: [[nil, nil, .builtin(.playPause), nil], [nil, nil, .builtin(.previousTrack), .builtin(.nextTrack)],
                [nil, nil, .builtin(.mute), nil]],
        controls: [GridControl(.fader(.level(.volume)), column: 0, row: 0, height: 3, name: String(localized: "Volume")),
                   GridControl(.fader(.level(.brightness)), column: 1, row: 0, height: 3, name: String(localized: "Brightness"))],
        name: String(localized: "Mixer"))
}

/// One grid button.
struct GridCellSheet: View {
    @State var action: Action?
    let title: String
    let engine: EdgeEngine
    let done: (Action?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                labeled(String(localized: "Action")) { ActionEditor(action: $action, tryIt: engine.tryAction) }
            }
            .formStyle(.grouped)
            SheetButtons(title: title) { done(action); dismiss() } cancel: { dismiss() }
        }
        .frame(width: 520)
        .frame(minHeight: 240)
    }
}

/// One fader or XY pad: what it drives and where it sits.
struct GridControlSheet: View {
    @State var control: GridControl
    let columns: Int
    let rows: Int
    let engine: EdgeEngine
    let done: (GridControl?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    Picker("Kind", selection: Binding { control.isXY } set: { xy in
                        if xy != control.isXY {
                            control.kind = xy ? .xy(x: .midi(controller: 20, channel: 1), y: .midi(controller: 21, channel: 1))
                                              : .fader(.level(.volume))
                        }
                    }) {
                        Text("Fader").tag(false)
                        Text("XY pad").tag(true)
                    }
                    .pickerStyle(.segmented)
                    TextField("Name", text: Binding { control.name ?? "" } set: { control.name = $0.isEmpty ? nil : $0 })
                }
                switch control.kind {
                case let .fader(output):
                    Section("Drives") { OutputEditor(output: Binding { output } set: { control.kind = .fader($0) }, engine: engine) }
                case let .xy(x, y):
                    Section("Left – right drives") { OutputEditor(output: Binding { x } set: { control.kind = .xy(x: $0, y: y) }, engine: engine) }
                    Section("Down – up drives") { OutputEditor(output: Binding { y } set: { control.kind = .xy(x: x, y: $0) }, engine: engine) }
                }
                Section {
                    Stepper("Column \(control.column + 1)", value: $control.column, in: 0...(columns - control.width))
                    Stepper("Row \(control.row + 1)", value: $control.row, in: 0...(rows - control.height))
                    Stepper("\(control.width) wide", value: $control.width, in: 1...(columns - control.column))
                    Stepper("\(control.height) tall", value: $control.height, in: 1...(rows - control.row))
                } header: {
                    Text("Place")
                } footer: {
                    Text("A fader runs along its longer side and jumps to the finger, like a real one. It covers the buttons under it.")
                }
                Section {
                    Button("Remove This Control", role: .destructive) { done(nil); dismiss() }
                }
            }
            .formStyle(.grouped)
            SheetButtons(title: control.isXY ? String(localized: "XY pad") : String(localized: "Fader")) { done(control); dismiss() } cancel: { dismiss() }
        }
        .frame(width: 520)
        .frame(minHeight: 520)
    }
}

/// A system level or a MIDI controller.
struct OutputEditor: View {
    @Binding var output: GridControl.Output
    let engine: EdgeEngine

    var body: some View {
        Picker("Output", selection: Binding { output.levelValue } set: { level in
            output = level.map(GridControl.Output.level) ?? .midi(controller: 20, channel: 1)
        }) {
            ForEach(Level.allCases, id: \.self) { Text($0.spokenName).tag(Optional($0)) }
            Text("MIDI controller").tag(Level?.none)
        }
        if case let .midi(controller, channel) = output {
            Stepper("Controller (CC): \(controller)", value: Binding { controller } set: { output = .midi(controller: $0, channel: channel) }, in: 0...127)
            Stepper("Channel: \(channel)", value: Binding { channel } set: { output = .midi(controller: controller, channel: $0) }, in: 1...16)
            Button("Send Test Sweep") { engine.sendTestMIDI(controller: controller, channel: channel) }
        }
    }
}

extension GridControl {
    var isXY: Bool { if case .xy = kind { true } else { false } }

    var symbol: String { isXY ? "dot.circle.and.cursorarrow" : isHorizontal ? "slider.horizontal.3" : "slider.vertical.3" }

    var label: String {
        switch kind {
        case let .fader(output): output.label
        case let .xy(x, y): "\(x.label) × \(y.label)"
        }
    }
}

extension GridControl.Output {
    var levelValue: Level? { if case let .level(level) = self { level } else { nil } }
}
