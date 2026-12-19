import AppKit
import Observation
import SwiftUI
import TapboardCore

/// What the HUD shows: a level (a slider's steps) or the name of an action that just ran.
struct HUDContent: Equatable {
    enum Kind: Equatable {
        case level(Double, steps: Int)
        case action(String)
        /// A list to scrub through (clipboard items, windows), the chosen row highlighted. With
        /// `none`, the first row is the way out ("Don't paste") and `selected` counts it.
        case list([String], selected: Int, none: String? = nil)
    }

    /// Where on the screen: next to the edge or in the corner the finger is on.
    enum Placement: Equatable {
        case edge(TapboardCore.Edge)
        case corner(Corner)
    }

    var symbol: String
    var kind: Kind
    var placement: Placement
}

/// The small Liquid Glass panel near the matching screen edge (CONCEPT.md "HUD"). The system's own
/// volume HUD can't be driven by a third-party app, so tapboard draws its own. One panel, reused;
/// it never takes focus or clicks and fades out shortly after the last update.
@MainActor
final class HUDController {
    private let model = HUDModel()
    private let panel: NSPanel
    private var hideTask: Task<Void, Never>?

    static let visibleFor: Duration = .milliseconds(1200)
    private static let margin: CGFloat = 24

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: HUDView(model: model))
    }

    func show(_ content: HUDContent) {
        let layoutChanged = model.content.map { Self.size(for: $0) != Self.size(for: content) || $0.placement != content.placement } ?? true
        model.content = content
        if layoutChanged || !panel.isVisible { position(for: content) }
        if !panel.isVisible || panel.alphaValue < 1 {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: Self.visibleFor)
            guard !Task.isCancelled else { return }
            self?.fadeOut()
        }
    }

    private func fadeOut() {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.panel.alphaValue == 0 else { return }
                self.panel.orderOut(nil)
            }
        })
    }

    private func position(for content: HUDContent) {
        let size = Self.size(for: content)
        // The screen the pointer is on: the one the person is looking at.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let m = Self.margin
        let left = area.minX + m, right = area.maxX - size.width - m
        let bottom = area.minY + m, top = area.maxY - size.height - m
        let midX = area.midX - size.width / 2, midY = area.midY - size.height / 2
        let origin = switch content.placement {
        case .edge(.left): CGPoint(x: left, y: midY)
        case .edge(.right): CGPoint(x: right, y: midY)
        case .edge(.top): CGPoint(x: midX, y: top)
        case .edge(.bottom): CGPoint(x: midX, y: bottom)
        case .corner(.topLeft): CGPoint(x: left, y: top)
        case .corner(.topRight): CGPoint(x: right, y: top)
        case .corner(.bottomLeft): CGPoint(x: left, y: bottom)
        case .corner(.bottomRight): CGPoint(x: right, y: bottom)
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    static func size(for content: HUDContent) -> CGSize {
        switch (content.kind, content.placement) {
        // Measured on the system volume HUD of macOS 27 (screenshot, 19 Dec 2026): a 305 × 62 pt capsule.
        case (.level, .edge(.left)), (.level, .edge(.right)): CGSize(width: 62, height: 305)
        case (.level, _): CGSize(width: 305, height: 62)
        case (.action, _): CGSize(width: 230, height: 62)
        case let (.list(items, _, none), _):
            CGSize(width: 380, height: CGFloat(min(items.count + (none == nil ? 0 : 1), HUDView.visibleRows)) * 30 + 28)
        }
    }
}

@MainActor
@Observable
final class HUDModel {
    var content: HUDContent?
}

struct HUDView: View {
    let model: HUDModel

    var body: some View {
        if let content = model.content {
            Group {
                switch content.kind {
                case let .level(level, steps):
                    if case .edge(.left) = content.placement {
                        vertical(content.symbol, level: level, steps: steps)
                    } else if case .edge(.right) = content.placement {
                        vertical(content.symbol, level: level, steps: steps)
                    } else {
                        horizontal(content.symbol, level: level, steps: steps)
                    }
                case let .action(name):
                    HStack(spacing: 12) {
                        Image(systemName: content.symbol).font(.system(size: 20, weight: .medium))
                        Text(name).font(.system(size: 15, weight: .semibold))
                    }
                case let .list(items, selected, none):
                    list(items, selected: selected, none: none)
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Like the system volume HUD of macOS 27: a capsule of regular glass, darkened so white
            // content reads on white pages. Grey levels measured on screenshots over a white page
            // (19 Dec 2026): system HUD 213, plain regular glass 234, a 12 % glass tint 239 (tints
            // don't simply darken), clear glass with a 22 % tint 176. A 9 % black layer on regular
            // glass gives 234 × 0.91 ≈ 213.
            .background(shape(for: content).fill(.black.opacity(0.09)))
            .glassEffect(.regular, in: shape(for: content))
        }
    }

    static let visibleRows = 7

    private func shape(for content: HUDContent) -> some Shape {
        if case .list = content.kind { return AnyShape(RoundedRectangle(cornerRadius: 22)) }
        return AnyShape(Capsule())
    }

    /// Up to `visibleRows` rows around the chosen one; lines folded into one. The `none` row comes
    /// first, with a cross, dimmed unless chosen.
    private func list(_ items: [String], selected: Int, none: String?) -> some View {
        let rows = (none.map { [$0] } ?? []) + items
        let first = max(0, min(selected - Self.visibleRows / 2, rows.count - Self.visibleRows))
        let visible = Array(rows.enumerated()).dropFirst(first).prefix(Self.visibleRows)
        return VStack(spacing: 2) {
            ForEach(visible, id: \.offset) { index, item in
                let isNone = none != nil && index == 0
                (isNone ? Text(Image(systemName: "xmark")) + Text(verbatim: "  ") + Text(verbatim: item)
                        : Text(item.replacingOccurrences(of: "\n", with: " ⏎ ").trimmingCharacters(in: .whitespaces)))
                    .font(.system(size: 14, weight: index == selected ? .semibold : .regular))
                    .opacity(isNone && index != selected ? 0.6 : 1)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(index == selected ? 0.25 : 0)))
            }
        }
        .padding(12)
    }

    private func vertical(_ symbol: String, level: Double, steps: Int) -> some View {
        VStack(spacing: 16) {
            VStack(spacing: 1.5) {
                ForEach((0..<steps).reversed(), id: \.self) { segment($0, level: level, steps: steps, width: 3, height: 12) }
            }
            Image(systemName: symbol).font(.system(size: 22, weight: .medium)).frame(height: 28)
        }
    }

    private func horizontal(_ symbol: String, level: Double, steps: Int) -> some View {
        HStack(spacing: 16) {
            Image(systemName: symbol).font(.system(size: 22, weight: .medium)).frame(width: 34)
            HStack(spacing: 1.5) {
                ForEach(0..<steps, id: \.self) { segment($0, level: level, steps: steps, width: 12, height: 3) }
            }
        }
    }

    private func segment(_ index: Int, level: Double, steps: Int, width: CGFloat, height: CGFloat) -> some View {
        let filled = index < Int((level * Double(steps)).rounded())
        return RoundedRectangle(cornerRadius: 1.5)
            // Fixed colours: hierarchical styles (.primary and its opacities) all turned the same
            // grey under the glass's vibrancy, so filled and empty segments looked alike.
            .fill(filled ? Color.white : Color.white.opacity(0.4))
            .frame(width: width, height: height)
    }
}
