import MultitouchBridge
import SwiftUI
import TapboardCore

/// The trackpad as tapboard shows it everywhere (docs/UX.md "Trackpad canvas"): the real pad's
/// proportions and rounded corners, each edge as a small instrument that shows what it does (a
/// level with its live value, detents, swipe directions), each corner with its gestures, fingers as
/// soft dots, and a flash when a zone fires. In the app window it is the editor: click a zone to
/// select it, drag the inner border of an edge or a corner to resize them all.
struct TrackpadView: View {
    enum Mode {
        /// The app window: selection, hover, resize handles.
        case edit
        /// Menu bar, overlay: read-only, live.
        case live
        /// Onboarding: zones tick off once used.
        case practice
    }

    @Bindable var engine: EdgeEngine
    /// The zones this layout sets.
    let layout: TapboardCore.Layout
    /// For a profile: where the zones it doesn't set come from.
    var base: TapboardCore.Layout?
    var mode: Mode = .edit
    var selection: ZoneID?
    var select: ((ZoneID?) -> Void)?
    /// Whose fingers to show; nil: the built-in trackpad.
    var deviceID: UInt64?
    /// How strongly zones from `base` show: faint in the preset gallery, so the preset's own stand out.
    var inheritedOpacity = 0.55

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered: ZoneID?
    @State private var hoveredHalf: EdgeHalf = .lower
    @State private var isHovering = false
    @State private var dragging: DragTarget?
    @State private var flash: ZoneID?

    private enum DragTarget: Equatable {
        case strip(TapboardCore.Edge)
        case corner
    }

    private var surface: Surface {
        let pad = deviceID.flatMap { id in engine.trackpads.first { $0.id == id } }
            ?? engine.trackpads.first(where: \.isBuiltIn) ?? engine.trackpads.first
        return pad?.surface ?? Surface(widthMM: 156, heightMM: 96)
    }

    private var fingersDevice: UInt64? { deviceID ?? engine.trackpads.first(where: \.isBuiltIn)?.id }

    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / surface.widthMM
            let size = geo.size
            ZStack(alignment: .topLeading) {
                pad(size: size, scale: scale)
                ForEach(TapboardCore.Edge.allCases, id: \.self) { edge in
                    edgeBand(edge, size: size, scale: scale)
                }
                ForEach(Corner.allCases, id: \.self) { corner in
                    cornerTile(corner, size: size, scale: scale)
                }
                fingers(size: size, scale: scale)
                if mode == .edit { handles(size: size, scale: scale) }
                centre(size: size)
            }
            .contentShape(Rectangle())
            .gesture(mode == .edit ? drag(scale: scale) : nil)
            .simultaneousGesture(SpatialTapGesture().onEnded { value in
                guard mode == .edit else { return }
                let zone = zone(at: value.location, scale: scale)
                if case let .edge(edge) = zone { engine.editedHalf = half(at: value.location, of: edge, scale: scale) }
                select?(zone)
            })
            .onContinuousHover { phase in
                guard mode == .edit else { return }
                if case let .active(location) = phase {
                    isHovering = true
                    hovered = zone(at: location, scale: scale)
                    if case let .edge(edge) = hovered { hoveredHalf = half(at: location, of: edge, scale: scale) }
                } else {
                    isHovering = false
                    hovered = nil
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityChildren { accessibilityZones }
        }
        .aspectRatio(surface.widthMM / surface.heightMM, contentMode: .fit)
        .onChange(of: engine.lastFire) { _, fire in
            guard let fire else { return }
            flash = fire.zone
            withAnimation(.easeOut(duration: 0.7)) { flash = nil }
        }
    }

    // MARK: Pad

    private var dark: Bool { colorScheme == .dark }

    private func radius(_ scale: Double) -> Double { min(7 * scale, 40) }

    private func pad(size: CGSize, scale: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius(scale), style: .continuous)
        return shape
            .fill(LinearGradient(colors: dark ? [Color(white: 0.26), Color(white: 0.19)] : [Color(white: 0.985), Color(white: 0.91)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.25 : 0.9), .black.opacity(dark ? 0.4 : 0.12)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .overlay(shape.inset(by: 1).stroke(.black.opacity(dark ? 0.35 : 0.06), lineWidth: 2).blur(radius: 2).clipShape(shape))
            .shadow(color: .black.opacity(dark ? 0.5 : 0.16), radius: 14, y: 7)
            .frame(width: size.width, height: size.height)
    }

    // MARK: Edges

    private func edgeZone(_ edge: TapboardCore.Edge) -> EdgeZone { layout.edges[edge] ?? base?.zone(edge) ?? .off }
    private func cornerZone(_ corner: Corner) -> CornerZone { layout.corners[corner] ?? base?.zone(corner) ?? .off }
    private func isOwn(_ zone: ZoneID) -> Bool {
        guard base != nil else { return true }
        return switch zone {
        case let .edge(e): layout.edges[e] != nil
        case let .corner(c): layout.corners[c] != nil
        }
    }

    private func stripRect(_ edge: TapboardCore.Edge, size: CGSize, scale: Double) -> CGRect {
        let strip = engine.settings.stripMM * scale, corner = engine.settings.cornerMM * scale
        let inset = 3.0
        switch edge {
        case .left: return CGRect(x: inset, y: corner, width: strip - inset, height: size.height - 2 * corner)
        case .right: return CGRect(x: size.width - strip, y: corner, width: strip - inset, height: size.height - 2 * corner)
        case .top: return CGRect(x: corner, y: inset, width: size.width - 2 * corner, height: strip - inset)
        case .bottom: return CGRect(x: corner, y: size.height - strip, width: size.width - 2 * corner, height: strip - inset)
        }
    }

    private func tint(for zone: ZoneID) -> Color {
        switch zone {
        case .edge: .accentColor
        case .corner: .orange
        }
    }

    /// A whole edge is one band, a split one a band per half.
    @ViewBuilder
    private func edgeBand(_ edge: TapboardCore.Edge, size: CGSize, scale: Double) -> some View {
        let rect = stripRect(edge, size: size, scale: scale)
        if edgeZone(edge).isSplit {
            ForEach(EdgeHalf.allCases, id: \.self) { half in
                let part = rect.half(half, of: edge)
                band(EdgeSpot(edge, half), rect: edge == .left || edge == .right ? part.insetBy(dx: 0, dy: 1.5) : part.insetBy(dx: 1.5, dy: 0), scale: scale)
            }
        } else {
            band(EdgeSpot(edge), rect: rect, scale: scale)
        }
    }

    private func band(_ spot: EdgeSpot, rect: CGRect, scale: Double) -> some View {
        let edge = spot.edge
        let id = ZoneID.edge(edge)
        let zone = edgeZone(edge)[spot.half]
        let vertical = edge == .left || edge == .right
        let length = vertical ? rect.height : rect.width, thickness = vertical ? rect.width : rect.height
        // On a split edge only the half that was touched lights up, and only the edited one is selected.
        let whole = !edgeZone(edge).isSplit
        let states = (lit: whole || engine.activeHalf[edge] ?? .lower == spot.half,
                      selected: whole || engine.editedHalf == spot.half, hot: whole || hoveredHalf == spot.half)
        return EdgeInstrument(zone: zone, value: engine.values[spot], detentPX: zone.detentMM.map { $0 * scale },
                              reversed: edge == .right, trackFirst: edge == .bottom, thickness: thickness)
            .frame(width: length, height: thickness)
            .background(zoneBackground(id, isOff: zone.isOff, cornerRadius: thickness / 2.2, half: states))
            .overlay(practiceMark(done: engine.practicedEdges.contains(edge), isOff: zone.isOff))
            .opacity(isOwn(id) ? 1 : inheritedOpacity)
            .rotationEffect(edge == .left ? .degrees(-90) : edge == .right ? .degrees(90) : .zero)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }

    // MARK: Corners

    private func cornerRect(_ corner: Corner, size: CGSize, scale: Double) -> CGRect {
        let side = engine.settings.cornerMM * scale, inset = 3.0
        let x = corner == .topLeft || corner == .bottomLeft ? inset : size.width - side
        let y = corner == .topLeft || corner == .topRight ? inset : size.height - side
        return CGRect(x: x, y: y, width: side - inset, height: side - inset)
    }

    @ViewBuilder
    private func cornerTile(_ corner: Corner, size: CGSize, scale: Double) -> some View {
        let rect = cornerRect(corner, size: size, scale: scale)
        let id = ZoneID.corner(corner)
        let zone = cornerZone(corner)
        let outer = radius(scale) - 3
        CornerBadges(zone: zone, side: rect.width, showsAdd: mode == .edit && (hovered == id || selection == id))
            .frame(width: rect.width, height: rect.height)
            .background(zoneBackground(id, isOff: zone.isOff, cornerRadius: 8, outerCorner: corner, outerRadius: outer))
            .overlay(practiceMark(done: engine.practicedCorners.contains(corner), isOff: zone.isOff))
            .opacity(isOwn(id) ? 1 : inheritedOpacity)
            .position(x: rect.midX, y: rect.midY)
    }

    /// The zone's tinted shape: stronger when it does something, accent stroke when selected,
    /// brighter on hover, dashed when it comes from the standard layout, a glow when it fires.
    private func zoneBackground(_ id: ZoneID, isOff: Bool, cornerRadius: Double, outerCorner: Corner? = nil,
                                outerRadius: Double = 0,
                                half: (lit: Bool, selected: Bool, hot: Bool) = (true, true, true)) -> some View {
        let shape = ZoneShape(radius: cornerRadius, outerCorner: outerCorner, outerRadius: max(cornerRadius, outerRadius))
        let color = tint(for: id)
        let selected = half.selected && selection == id, hot = half.hot && hovered == id
        let base = isOff ? (dark ? 0.06 : 0.05) : (dark ? 0.24 : 0.16)
        return shape
            .fill(color.opacity(base + (hot ? 0.1 : 0) + (selected ? 0.08 : 0)))
            .overlay(shape.stroke(selected ? color : color.opacity(isOff ? 0.25 : 0.4),
                                  style: StrokeStyle(lineWidth: selected ? 2.5 : 1, dash: isOwn(id) ? [] : [4, 3])))
            .overlay(shape.fill(color.opacity(half.lit && flash == id ? 0.55 : 0)).blur(radius: flash == id ? 2 : 0))
    }

    @ViewBuilder
    private func practiceMark(done: Bool, isOff: Bool) -> some View {
        if mode == .practice, !isOff {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dotted")
                .font(.title3)
                .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(4)
        }
    }

    // MARK: Fingers, handles, centre

    private func fingers(size: CGSize, scale: Double) -> some View {
        Canvas { context, _ in
            guard let frame = engine.latestFrame, frame.deviceID == fingersDevice else { return }
            for touch in frame.touches where touch.state.isOnSurface {
                let center = CGPoint(x: touch.position.x * size.width, y: (1 - touch.position.y) * size.height)
                let r = max(9, touch.minorAxisMM * scale / 2)
                let rect = CGRect(x: center.x - r * 1.6, y: center.y - r * 1.6, width: r * 3.2, height: r * 3.2)
                context.fill(Path(ellipseIn: rect), with: .radialGradient(
                    Gradient(colors: [Color.accentColor.opacity(0.55), Color.accentColor.opacity(0)]),
                    center: center, startRadius: r * 0.6, endRadius: r * 1.6))
                context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)),
                             with: .color(dark ? .white.opacity(0.75) : .white.opacity(0.95)))
                context.stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)),
                               with: .color(.accentColor.opacity(0.8)), lineWidth: 1.5)
            }
        }
        .allowsHitTesting(false)
    }

    /// Grips on the inner border of each edge and the inner corner of each corner, while the pointer
    /// is over the pad; a label with the size while dragging.
    @ViewBuilder
    private func handles(size: CGSize, scale: Double) -> some View {
        let s = engine.settings
        let strip = s.stripMM * scale, corner = s.cornerMM * scale
        if isHovering || dragging != nil {
            ForEach(TapboardCore.Edge.allCases, id: \.self) { edge in
                let vertical = edge == .left || edge == .right
                Capsule().fill(Color.accentColor.opacity(dragging == .strip(edge) ? 1 : 0.6))
                    .frame(width: vertical ? 4 : 28, height: vertical ? 28 : 4)
                    .position(x: edge == .left ? strip : edge == .right ? size.width - strip : size.width / 2,
                              y: edge == .top ? strip : edge == .bottom ? size.height - strip : size.height / 2)
            }
            ForEach(Corner.allCases, id: \.self) { c in
                Circle().fill(Color.orange.opacity(dragging == .corner ? 1 : 0.7)).frame(width: 9, height: 9)
                    .position(x: c == .topLeft || c == .bottomLeft ? corner : size.width - corner,
                              y: c == .topLeft || c == .topRight ? corner : size.height - corner)
            }
        }
        if let dragging {
            Text(dragging == .corner ? String(format: String(localized: "Corners %.0f mm"), s.cornerMM) : String(format: String(localized: "Edges %.1f mm"), s.stripMM))
                .font(.callout.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.regularMaterial, in: .capsule)
                .position(x: size.width / 2, y: size.height / 2 + 34)
        }
    }

    @ViewBuilder
    private func centre(size: CGSize) -> some View {
        VStack(spacing: 4) {
            switch mode {
            case .edit:
                if selection == nil {
                    Text("Click an edge or a corner").font(.callout).foregroundStyle(.secondary)
                    Text("Drag the grips to resize").font(.caption).foregroundStyle(.tertiary)
                }
            case .live, .practice:
                EmptyView()
            }
        }
        .position(x: size.width / 2, y: size.height / 2)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var accessibilityZones: some View {
        ForEach([TapboardCore.Edge.right, .left, .top, .bottom], id: \.self) { edge in
            Rectangle()
                .accessibilityLabel(edge.title)
                .accessibilityValue(edgeZone(edge).label(on: edge) ?? String(localized: "Off"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { select?(.edge(edge)) }
        }
        ForEach(Corner.allCases, id: \.self) { corner in
            Rectangle()
                .accessibilityLabel("\(corner.title) corner")
                .accessibilityValue(cornerZone(corner).summary ?? String(localized: "Off"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { select?(.corner(corner)) }
        }
    }

    // MARK: Interaction

    /// Distances of a point (view coordinates) from each edge, in mm.
    private func distances(_ p: CGPoint, scale: Double) -> [TapboardCore.Edge: Double] {
        let w = surface.widthMM, h = surface.heightMM
        let x = p.x / scale, y = p.y / scale
        return [.left: x, .right: w - x, .top: y, .bottom: h - y]
    }

    private func zone(at p: CGPoint, scale: Double) -> ZoneID? {
        let d = distances(p, scale: scale), s = engine.settings
        if let c = Corner.allCases.first(where: { d[$0.edges.0]! <= s.cornerMM && d[$0.edges.1]! <= s.cornerMM }) {
            return .corner(c)
        }
        let (edge, distance) = d.min { $0.value < $1.value }!
        return distance <= s.stripMM ? .edge(edge) : nil
    }

    private func half(at p: CGPoint, of edge: TapboardCore.Edge, scale: Double) -> EdgeHalf {
        surface.half(Point(x: p.x / scale / surface.widthMM, y: 1 - p.y / scale / surface.heightMM), on: edge)
    }

    private func drag(scale: Double) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                let s = engine.settings
                if dragging == nil {
                    let d = distances(value.startLocation, scale: scale)
                    let grab = 3.0
                    if Corner.allCases.contains(where: { c in
                        let a = d[c.edges.0]!, b = d[c.edges.1]!
                        return max(a, b) <= s.cornerMM + grab && (abs(a - s.cornerMM) <= grab || abs(b - s.cornerMM) <= grab)
                    }) {
                        dragging = .corner
                    } else if let (edge, _) = d.first(where: { abs($0.value - s.stripMM) <= grab }) {
                        dragging = .strip(edge)
                    }
                }
                let d = distances(value.location, scale: scale)
                switch dragging {
                case let .strip(edge):
                    let range = Settings.ranges.stripMM
                    engine.settings.stripMM = min(max((d[edge]! * 2).rounded() / 2, range.lowerBound), range.upperBound)
                case .corner:
                    let c = Corner.allCases.min { max(d[$0.edges.0]!, d[$0.edges.1]!) < max(d[$1.edges.0]!, d[$1.edges.1]!) }!
                    let range = Settings.ranges.cornerMM
                    engine.settings.cornerMM = min(max(max(d[c.edges.0]!, d[c.edges.1]!).rounded(), range.lowerBound), range.upperBound)
                case nil:
                    break
                }
            }
            .onEnded { _ in dragging = nil }
    }
}

/// A rounded rectangle whose corner at the pad's own corner follows the pad's larger radius.
struct ZoneShape: InsettableShape {
    var radius: Double
    var outerCorner: Corner?
    var outerRadius: Double
    var inset = 0.0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        func cornerRadius(_ corner: Corner) -> Double { corner == outerCorner ? outerRadius : radius }
        return Path(roundedRect: r, cornerRadii: RectangleCornerRadii(
            topLeading: cornerRadius(.topLeft), bottomLeading: cornerRadius(.bottomLeft),
            bottomTrailing: cornerRadius(.bottomRight), topTrailing: cornerRadius(.topRight)), style: .continuous)
    }

    func inset(by amount: CGFloat) -> ZoneShape {
        var copy = self
        copy.inset += amount
        return copy
    }
}

/// What an edge does, drawn along it: symbol and name, and a track that shows the live level, the
/// detents of a stepper or the two directions of a swipe. Laid out horizontally; the canvas rotates it.
struct EdgeInstrument: View {
    let zone: EdgeZone
    let value: Double?
    let detentPX: Double?
    /// The right edge is rotated clockwise, so "forward" (up) is at the leading end there.
    let reversed: Bool
    /// The bottom edge's inner side is at the top.
    let trackFirst: Bool
    let thickness: Double

    var body: some View {
        let compact = thickness < 40
        if thickness < 28 {
            Image(systemName: zone.isOff ? "minus" : zone.symbol)
                .font(.system(size: max(7, thickness * 0.5)))
                .foregroundStyle(zone.isOff ? .tertiary : .secondary)
        } else {
            full(compact: compact)
        }
    }

    private func full(compact: Bool) -> some View {
        VStack(spacing: compact ? 2 : 5) {
            if trackFirst { track }
            label(compact: compact)
            if !trackFirst { track }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, compact ? 3 : 6)
    }

    /// The fullest version that fits: half an edge is short, and names are long in some languages.
    @ViewBuilder
    private func label(compact: Bool) -> some View {
        let font = compact ? Font.caption.weight(.semibold) : .callout.weight(.semibold)
        let small = Font.caption.weight(.semibold)
        switch zone {
        case let .swipe(forward, backward, _), let .stepper(forward, backward, _):
            ViewThatFits(in: .horizontal) {
                directions(forward, backward, symbol: true).font(font)
                directions(forward, backward, symbol: false).font(small)
                directions(forward, backward, symbol: true, names: false).font(font)
            }
        default:
            ViewThatFits(in: .horizontal) {
                name(icon: true).font(font)
                name(icon: true).font(small)
                name(icon: false).font(small)
                name(icon: true).font(small) // cut off
            }
            .foregroundStyle(zone.isOff ? .tertiary : .primary)
        }
    }

    private func name(icon: Bool) -> some View {
        HStack(spacing: 6) {
            if icon, !zone.isOff { Image(systemName: zone.symbol) }
            Text(zone.label ?? String(localized: "Off"))
            if let value, zone.showsValue {
                Text(zone.valueText(value)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }

    /// Backward and forward at their ends; without `names` as the actions' symbols.
    private func directions(_ forward: Action, _ backward: Action, symbol: Bool, names: Bool = true) -> some View {
        HStack(spacing: 6) {
            end(reversed ? forward : backward, arrow: reversed ? "chevron.up" : "chevron.backward", leading: true, name: names)
            Spacer(minLength: 8)
            if symbol {
                Image(systemName: zone.symbol).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 8)
            }
            end(reversed ? backward : forward, arrow: reversed ? "chevron.down" : "chevron.forward", leading: false, name: names)
        }
    }

    private func end(_ action: Action, arrow: String, leading: Bool, name: Bool) -> some View {
        HStack(spacing: 3) {
            if leading { Image(systemName: arrow).foregroundStyle(.secondary) }
            if name { Text(action.displayName).lineLimit(1) } else { Image(systemName: action.symbol) }
            if !leading { Image(systemName: arrow).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder
    private var track: some View {
        switch zone {
        case .level, .midi:
            GeometryReader { geo in
                let v = min(max(value ?? 0, 0), 1)
                ZStack(alignment: reversed ? .trailing : .leading) {
                    Capsule().fill(.primary.opacity(0.12))
                    Capsule().fill(Color.accentColor).frame(width: max(4, geo.size.width * v))
                    // The 16 steps of a level slider. A path, as spacers have a minimum width that
                    // pushed the track out of half an edge.
                    Path { path in
                        for i in 1..<16 {
                            path.addRect(CGRect(x: geo.size.width * Double(i) / 16 - 0.5, y: 0, width: 1, height: geo.size.height))
                        }
                    }
                    .fill(.background.opacity(0.6))
                }
            }
            .frame(height: 4)
        case .stepper:
            GeometryReader { geo in
                let step = max(4, detentPX ?? 8)
                Path { path in
                    var x = 0.0
                    while x <= geo.size.width {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: geo.size.height))
                        x += step
                    }
                }
                .stroke(.primary.opacity(0.3), lineWidth: 1)
            }
            .frame(height: 5)
        case .swipe:
            HStack {
                Image(systemName: "arrow.left").font(.caption2)
                Rectangle().fill(.primary.opacity(0.2)).frame(height: 1)
                Image(systemName: "arrow.right").font(.caption2)
            }
            .foregroundStyle(.secondary)
            .frame(height: 6)
        case .history:
            HStack(spacing: 3) {
                ForEach(0..<7, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5).fill(.primary.opacity(i == 2 ? 0.5 : 0.15)).frame(height: 4)
                }
            }
        case .off, .split: // the canvas draws a split edge as two instruments
            EmptyView()
        }
    }
}

/// A corner's gestures as small rows: marker (● tap, ●● double, ▬ long, ⇩ hold, ♪ rhythm) and the
/// action's symbol.
struct CornerBadges: View {
    let zone: CornerZone
    let side: Double
    let showsAdd: Bool

    private var rows: [(gesture: Activity.CornerGesture, symbol: String)] {
        var rows: [(Activity.CornerGesture, String)] = []
        if let tap = zone.tap { rows.append((.tap, tap.symbol)) }
        if let double = zone.double { rows.append((.double, double.symbol)) }
        if let long = zone.long { rows.append((.long, long.symbol)) }
        if zone.hold != nil { rows.append((.hold, "keyboard")) }
        if !zone.patterns.isEmpty { rows.append((.rhythm, "\(min(zone.patterns.count, 50)).circle")) }
        return rows
    }

    var body: some View {
        let shown = rows.prefix(side < 40 ? 1 : side < 70 ? 2 : 3)
        VStack(alignment: .leading, spacing: side < 70 ? 1 : 4) {
            if rows.isEmpty {
                if showsAdd { Image(systemName: "plus").foregroundStyle(.secondary) }
            } else if side < 40 {
                Image(systemName: rows[0].symbol).font(.system(size: max(7, side * 0.4)))
            } else {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 5) {
                        GestureMarker(gesture: row.gesture).frame(width: 16, alignment: .trailing)
                        Image(systemName: row.symbol).font(side < 70 ? .caption : .callout)
                    }
                }
                if rows.count > shown.count {
                    Text("+\(rows.count - shown.count)").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EdgeZone {
    var symbol: String {
        switch self {
        case .off: "circle.dashed"
        case .split: parts.first { !$0.isOff }?.symbol ?? "circle.dashed"
        case .level(.volume): "speaker.wave.2.fill"
        case .level(.brightness): "sun.max.fill"
        case .level(.keyboardLight): "light.max"
        case .stepper: "dial.medium"
        case .swipe: "arrow.left.arrow.right"
        case .midi: "pianokeys"
        case .history(.clipboard): "doc.on.clipboard"
        case .history(.windows): "macwindow.on.rectangle"
        }
    }

    var detentMM: Double? { if case let .stepper(_, _, detent) = self { detent } else { nil } }

    var showsValue: Bool {
        switch self {
        case .level, .midi: true
        default: false
        }
    }

    func valueText(_ value: Double) -> String {
        if case .midi = self { return "\(Int((value * 127).rounded()))" }
        return "\(Int((value * 100).rounded())) %"
    }
}

extension CornerZone {
    var gestureCount: Int {
        [tap, double, long].compactMap { $0 }.count + (hold == nil ? 0 : 1) + patterns.count
    }
}

extension Action {
    var symbol: String {
        switch self {
        case let .builtin(b):
            switch b {
            case .mute: "speaker.slash.fill"
            case .playPause: "playpause.fill"
            case .nextTrack: "forward.fill"
            case .previousTrack: "backward.fill"
            case .volumeUp, .volumeDown: "speaker.wave.2.fill"
            case .brightnessUp, .brightnessDown: "sun.max.fill"
            case .keyboardLightUp, .keyboardLightDown: "light.max"
            }
        case let .key(combo): CommonKeys.entry(for: combo)?.symbol ?? "keyboard"
        case .shortcut: "square.2.layers.3d"
        case let .url(url): url.hasPrefix("file://") && url.hasSuffix(".app/") || url.hasSuffix(".app") ? "app" : "link"
        case .shell: "terminal"
        case .appleScript: "applescript"
        case .script: "curlybraces"
        case let .named(_, action): action.symbol
        }
    }

    /// A readable name: its own if it has one, "Undo" for ⌘Z, the app's name for an app, otherwise the title.
    var displayName: String {
        switch self {
        case let .key(combo): CommonKeys.entry(for: combo)?.name ?? combo.description
        case let .url(url):
            if let file = URL(string: url), file.isFileURL { file.deletingPathExtension().lastPathComponent } else { url }
        default: title
        }
    }
}

/// How a corner gesture is drawn: one dot for a tap, two for a double tap, a bar for a long press,
/// an arrow for a held key, a note for rhythms.
struct GestureMarker: View {
    let gesture: Activity.CornerGesture

    var body: some View {
        Group {
            switch gesture {
            case .tap: Circle().frame(width: 5, height: 5)
            case .double: HStack(spacing: 2) { Circle().frame(width: 5, height: 5); Circle().frame(width: 5, height: 5) }
            case .long: Capsule().frame(width: 11, height: 4)
            case .hold: Image(systemName: "arrow.down.to.line").font(.system(size: 9, weight: .bold))
            case .rhythm: Image(systemName: "music.note").font(.system(size: 9, weight: .bold))
            }
        }
        .foregroundStyle(.secondary)
    }
}
