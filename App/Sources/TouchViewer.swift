import AppKit
import MultitouchBridge
import SwiftUI
import TapboardCore

/// A live view of what tapboard sees: every trackpad with its strips and corners, the contacts on
/// it (fingers, palms), the sliders' levels and the latest decisions. The "Trackpad" tab of Settings,
/// and the start of the zone editor (CONCEPT.md "Settings and zone editor").
struct TouchViewerView: View {
    let engine: EdgeEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if engine.trackpads.isEmpty {
                Text(engine.status == .needsPermission
                     ? "Waiting for the permission “\(PermissionName.current)”."
                     : "No trackpad.")
                    .foregroundStyle(.secondary)
            }
            ForEach(engine.trackpads, id: \.id) { trackpad in
                VStack(alignment: .leading, spacing: 4) {
                    Text(trackpad.isBuiltIn ? "Built-in trackpad" : "Trackpad \(trackpad.id)")
                        .font(.headline)
                    TrackpadCanvas(trackpad: trackpad, config: engine.recognizerConfig,
                                   frame: engine.latestFrame?.deviceID == trackpad.id ? engine.latestFrame : nil)
                }
            }
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Levels").font(.headline)
                    ForEach(engine.edgeSpots.filter { engine.control(on: $0) != nil }, id: \.self) { spot in
                        HStack {
                            Text(engine.control(on: spot)?.name ?? "").frame(width: 110, alignment: .leading)
                            if let value = engine.values[spot] {
                                ProgressView(value: value).frame(width: 120)
                            } else {
                                Text("unavailable").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Decisions").font(.headline)
                    ForEach(Array(engine.recentEvents.enumerated()), id: \.offset) { _, text in
                        Text(text).font(.callout.monospaced())
                    }
                }
                // Room for all 12 lines from the start, so a growing list doesn't squeeze the trackpad.
                .frame(minHeight: 250, alignment: .top)
            }
            Spacer(minLength: 0)
        }
    }
}

/// The trackpad to scale, origin bottom-left like the sensor.
struct TrackpadCanvas: View {
    let trackpad: Trackpad
    let config: EdgeRecognizerConfig
    let frame: TouchFrame?

    var body: some View {
        Canvas { context, size in
            let surface = trackpad.surface
            let scale = size.width / surface.widthMM
            let pad = CGRect(origin: .zero, size: size)
            context.fill(Path(roundedRect: pad, cornerRadius: 10), with: .color(.secondary.opacity(0.12)))

            let strip = config.stripMM * scale
            let strips: [TapboardCore.Edge: CGRect] = [
                .left: CGRect(x: 0, y: 0, width: strip, height: size.height),
                .right: CGRect(x: size.width - strip, y: 0, width: strip, height: size.height),
                .top: CGRect(x: 0, y: 0, width: size.width, height: strip),
                .bottom: CGRect(x: 0, y: size.height - strip, width: size.width, height: strip),
            ]
            for (edge, rect) in strips where config.edges.contains(edge) {
                for half in config.edgeHalves[edge] ?? Set(EdgeHalf.allCases) {
                    context.fill(Path(rect.half(half, of: edge)), with: .color(.accentColor.opacity(0.10)))
                }
            }
            let corner = config.cornerMM * scale
            for c in config.corners {
                let x = c == .topLeft || c == .bottomLeft ? 0 : size.width - corner
                let y = c == .topLeft || c == .topRight ? 0 : size.height - corner
                context.stroke(Path(CGRect(x: x, y: y, width: corner, height: corner)),
                               with: .color(.orange.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }

            for touch in frame?.touches ?? [] where touch.state.isOnSurface {
                let center = CGPoint(x: touch.position.x * size.width, y: (1 - touch.position.y) * size.height)
                let width = max(touch.minorAxisMM, 3) * scale
                let height = max(touch.majorAxisMM, 3) * scale
                let ellipse = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
                let isPalm = touch.minorAxisMM > config.maxFingerWidthMM
                context.fill(Path(ellipseIn: ellipse), with: .color(isPalm ? .gray.opacity(0.5) : .accentColor.opacity(0.8)))
            }
        }
        .aspectRatio(trackpad.surface.widthMM / trackpad.surface.heightMM, contentMode: .fit)
        .frame(maxWidth: .infinity)
    }
}
