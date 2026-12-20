import AppKit
import Observation
import SwiftUI
import TapboardCore

/// What the layout overlay shows (CONCEPT.md "Dedicated surface": a Liquid Glass overlay with the
/// current layout and labels while a finger rests on the pad).
enum OverlayContent: Equatable {
    /// A page of a dedicated trackpad, with the controls' current values (0…1, y up).
    case grid(TapboardCore.Grid, page: Int, pageCount: Int, values: [Int: Point], pressed: GridCell?)
    /// The edges and corners of the shared trackpad.
    case shared(TapboardCore.Layout)
}

struct GridCell: Hashable {
    var row: Int
    var column: Int
}

/// A glass panel in the middle of the screen with the pointer; never takes focus or clicks.
@MainActor
final class LayoutOverlayController {
    private let model = OverlayModel()
    private let panel: NSPanel
    private var hideTask: Task<Void, Never>?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: OverlayView(model: model))
    }

    var isVisible: Bool { panel.isVisible && panel.alphaValue > 0 }

    /// Set by the engine, for the live drawing of the shared layout.
    var engine: EdgeEngine? {
        get { model.engine }
        set { model.engine = newValue }
    }

    /// Shows or updates the overlay; it stays until `hide(after:)`.
    func show(_ content: OverlayContent) {
        hideTask?.cancel()
        let resized = model.content.map { Self.kind($0) != Self.kind(content) } ?? true
        model.content = content
        if resized || !panel.isVisible { position(for: content) }
        if !panel.isVisible || panel.alphaValue < 1 {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    func hide(after delay: Duration = .milliseconds(900)) {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                self.panel.animator().alphaValue = 0
            }, completionHandler: {
                Task { @MainActor [weak self] in
                    guard let self, self.panel.alphaValue == 0 else { return }
                    self.panel.orderOut(nil)
                }
            })
        }
    }

    private static func kind(_ content: OverlayContent) -> String {
        switch content {
        case let .grid(_, _, pageCount, _, _): "grid \(pageCount > 1)"
        case .shared: "shared"
        }
    }

    private func position(for content: OverlayContent) {
        let size = switch content {
        case let .grid(_, _, pageCount, _, _):
            // The Magic Trackpad's proportions (160 × 115 mm), plus the page dots.
            CGSize(width: 560, height: 560 * 115 / 160 + (pageCount > 1 ? 28 : 0))
        case .shared: CGSize(width: 620, height: 620 * 96 / 156 + 36)
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        panel.setFrame(NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                              width: size.width, height: size.height), display: true)
    }
}

@MainActor
@Observable
final class OverlayModel {
    var content: OverlayContent?
    /// For the shared layout: the live trackpad drawing needs the engine.
    weak var engine: EdgeEngine?
}

struct OverlayView: View {
    let model: OverlayModel

    var body: some View {
        Group {
            switch model.content {
            case let .grid(grid, page, pageCount, values, pressed):
                GridOverlay(grid: grid, page: page, pageCount: pageCount, values: values, pressed: pressed)
            case let .shared(layout):
                if let engine = model.engine {
                    TrackpadView(engine: engine, layout: layout, mode: .live)
                        .environment(\.colorScheme, .dark)
                } else {
                    SharedOverlay(layout: layout)
                }
            case nil:
                EmptyView()
            }
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The same glass as the HUD (HUD.swift): regular glass, darkened a little.
        .background(RoundedRectangle(cornerRadius: 28).fill(.black.opacity(0.12)))
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }
}

/// One page: buttons with their labels, faders and XY pads with their values.
struct GridOverlay: View {
    let grid: TapboardCore.Grid
    let page: Int
    let pageCount: Int
    let values: [Int: Point]
    let pressed: GridCell?

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { geo in
                let w = geo.size.width / CGFloat(grid.columns), h = geo.size.height / CGFloat(grid.rows)
                ZStack(alignment: .topLeading) {
                    ForEach(cells, id: \.self) { cell in
                        button(grid.action(row: cell.row, column: cell.column), pressed: cell == pressed)
                            .frame(width: w - 6, height: h - 6)
                            .offset(x: CGFloat(cell.column) * w + 3, y: CGFloat(cell.row) * h + 3)
                    }
                    ForEach(grid.controls.indices, id: \.self) { i in
                        let c = grid.controls[i]
                        control(c, value: values[i])
                            .frame(width: CGFloat(c.width) * w - 6, height: CGFloat(c.height) * h - 6)
                            .offset(x: CGFloat(c.column) * w + 3, y: CGFloat(c.row) * h + 3)
                    }
                }
            }
            if pageCount > 1 {
                HStack(spacing: 8) {
                    if let name = grid.name { Text(name).font(.system(size: 13, weight: .semibold)) }
                    ForEach(0..<pageCount, id: \.self) { i in
                        Circle().fill(.white.opacity(i == page ? 1 : 0.35)).frame(width: 6, height: 6)
                    }
                }
            }
        }
    }

    /// The cells that aren't under a control.
    private var cells: [GridCell] {
        (0..<grid.rows).flatMap { r in (0..<grid.columns).map { GridCell(row: r, column: $0) } }
            .filter { grid.control(row: $0.row, column: $0.column) == nil }
    }

    private func button(_ action: Action?, pressed: Bool) -> some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(.white.opacity(pressed ? 0.45 : action == nil ? 0.04 : 0.14))
            .overlay {
                if let action {
                    Text(action.shortLabel).font(.system(size: 17, weight: .semibold)).lineLimit(2)
                        .multilineTextAlignment(.center).minimumScaleFactor(0.5).padding(4)
                }
            }
    }

    private func control(_ control: GridControl, value: Point?) -> some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(.white.opacity(0.1))
            .overlay {
                GeometryReader { geo in
                    switch control.kind {
                    case let .fader(output):
                        let v = value.map { control.faderValue(at: $0) } ?? 0
                        let size = geo.size
                        ZStack(alignment: control.isHorizontal ? .leading : .bottom) {
                            RoundedRectangle(cornerRadius: 12).fill(.white.opacity(value == nil ? 0.25 : 0.55))
                                .frame(width: control.isHorizontal ? size.width * v : size.width,
                                       height: control.isHorizontal ? size.height : size.height * v)
                            Text(control.name ?? output.label).font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    case let .xy(x, y):
                        ZStack {
                            Text(control.name ?? "\(x.label) · \(y.label)").font(.system(size: 13, weight: .semibold))
                            if let value {
                                Circle().fill(.white).frame(width: 14, height: 14)
                                    .position(x: geo.size.width * value.x, y: geo.size.height * (1 - value.y))
                            }
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// The built-in trackpad: what each edge and corner does now.
struct SharedOverlay: View {
    let layout: TapboardCore.Layout

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.5), lineWidth: 1.5)
            VStack {
                HStack(alignment: .top) {
                    corner(.topLeft)
                    Spacer()
                    edge(.top)
                    Spacer()
                    corner(.topRight)
                }
                Spacer()
                HStack {
                    edge(.left)
                    Spacer()
                    edge(.right)
                }
                Spacer()
                HStack(alignment: .bottom) {
                    corner(.bottomLeft)
                    Spacer()
                    edge(.bottom)
                    Spacer()
                    corner(.bottomRight)
                }
            }
            .padding(14)
        }
    }

    private func edge(_ edge: TapboardCore.Edge) -> some View {
        Text(layout.zone(edge).label(on: edge) ?? "–")
            .font(.system(size: 14, weight: .semibold))
            .opacity(layout.zone(edge).isOff ? 0.4 : 1)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 150)
    }

    private func corner(_ corner: Corner) -> some View {
        let zone = layout.zone(corner)
        let lines = [(String(localized: "tap"), zone.tap?.shortLabel), (String(localized: "double"), zone.double?.shortLabel), (String(localized: "long"), zone.long?.shortLabel),
                     (String(localized: "hold"), zone.hold?.description)].compactMap { name, label in label.map { "\(name): \($0)" } }
        return VStack(alignment: corner == .topLeft || corner == .bottomLeft ? .leading : .trailing, spacing: 2) {
            ForEach(lines, id: \.self) { Text($0).font(.system(size: 12, weight: .medium)) }
            if lines.isEmpty { Text("–").opacity(0.4) }
        }
        .frame(width: 130, alignment: corner == .topLeft || corner == .bottomLeft ? .leading : .trailing)
    }
}

extension Action {
    /// As short as possible, for a button.
    var shortLabel: String {
        switch self {
        case let .key(combo): combo.description
        case .script: String(localized: "Script")
        default: title
        }
    }
}

extension GridControl.Output {
    var label: String {
        switch self {
        case let .level(level): level.spokenName
        case let .midi(controller, channel): channel == 1 ? String(localized: "CC \(controller)") : String(localized: "CC \(controller) · ch \(channel)")
        }
    }
}

extension EdgeZone {
    /// What the edge does, a split one with the halves in use by name; nil when it does nothing.
    func label(on edge: TapboardCore.Edge) -> String? {
        describe(on: edge) { $0.label }
    }

    /// `text` for a whole edge, "Lower half: …" for each half in use of a split one.
    func describe(on edge: TapboardCore.Edge, text: (EdgeZone) -> String?) -> String? {
        guard isSplit else { return text(self) }
        let halves = EdgeHalf.allCases.compactMap { half in text(self[half]).map { "\(half.title(on: edge)): \($0)" } }
        return halves.isEmpty ? nil : halves.joined(separator: " · ")
    }

    /// Without the names of the halves: for a whole edge or one half.
    var label: String? {
        switch self {
        case .off: nil
        case .split: parts.compactMap(\.label).joined(separator: " · ")
        case let .level(level): level.spokenName
        case let .stepper(forward, backward, _): "\(backward.shortLabel) ↔ \(forward.shortLabel)"
        case let .swipe(forward, backward, _): String(localized: "Swipe: \(backward.shortLabel) / \(forward.shortLabel)")
        case let .midi(controller, channel): String(localized: "MIDI CC \(controller)") + (channel == 1 ? "" : String(localized: " · ch \(channel)"))
        case .history(.clipboard): String(localized: "Clipboard history")
        case .history(.windows): String(localized: "Windows")
        }
    }
}

extension CornerZone {
    /// One line, e.g. "double tap: Mute · long: ⌘Z"; nil when the corner does nothing.
    var summary: String? {
        var parts = [(String(localized: "tap"), tap?.shortLabel), (String(localized: "double tap"), double?.shortLabel), (String(localized: "long press"), long?.shortLabel),
                     (String(localized: "hold"), hold?.description)].compactMap { name, label in label.map { "\(name): \($0)" } }
        if !patterns.isEmpty { parts.append(patterns.count == 1 ? String(localized: "1 rhythm") : String(localized: "\(patterns.count) rhythms")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
