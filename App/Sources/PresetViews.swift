import AppKit
import Profiles
import SwiftUI
import TapboardCore

/// The header of a switched-on preset nobody changed yet: what it is, its version, and that
/// changing a zone makes a profile of one's own on top.
struct PresetHeader: View {
    @Bindable var engine: EdgeEngine
    let id: String
    let profile: Profile
    let select: (LayoutTarget) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(profile.name).font(.largeTitle.bold())
                Text("Preset").font(.caption).padding(.horizontal, 7).padding(.vertical, 2)
                    .background(.quaternary, in: .capsule)
                Spacer()
                if profile == engine.activeProfile {
                    Text("In use now").font(.caption).padding(.horizontal, 7).padding(.vertical, 2)
                        .background(.green.opacity(0.2), in: .capsule)
                }
            }
            HStack(spacing: 6) {
                Text("For").foregroundStyle(.secondary)
                let installed = profile.match.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
                ForEach(installed.isEmpty ? profile.match : installed, id: \.self) { app in
                    HStack(spacing: 4) {
                        AppIcon(bundleIDs: [app]).frame(width: 16, height: 16)
                        Text(AppPicker.name(of: app))
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.quaternary, in: .capsule)
                }
            }
            if let summary = engine.presets.preset(id)?.entry.summary {
                Text(summary).foregroundStyle(.secondary)
            }
            PresetControls(engine: engine, id: id)
            Label("Change any zone to make it yours: your changes are saved as your own profile on top of the preset, and updates still reach the zones you leave alone.",
                  systemImage: "square.2.layers.3d")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

/// Version and options of a switched-on preset: follow updates or hold this version, update a
/// held one, switch it off.
struct PresetControls: View {
    @Bindable var engine: EdgeEngine
    let id: String
    @State private var confirmOff = false

    private var held: Bool { engine.settings.pinnedPresets[id] != nil }
    private var newer: Bool {
        guard let pinned = engine.settings.pinnedPresets[id], let current = engine.presets.preset(id)?.entry.sha256 else { return false }
        return pinned != current
    }
    private var name: String { engine.presets.preset(id)?.profile.name ?? engine.profiles.library.presets[id]?.name ?? id }

    var body: some View {
        HStack(spacing: 10) {
            if engine.profiles.library.presets[id] == nil {
                Label("Builds on the preset “\(id)”, which is switched off: unset zones come from Standard.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                if engine.presets.preset(id) != nil {
                    Button("Switch It On") { engine.activate(id) }
                }
            } else {
                Label(held ? "Held at this version" : "Follows updates from the catalog",
                      systemImage: held ? "pin.fill" : "arrow.triangle.2.circlepath")
                    .foregroundStyle(.secondary)
                if newer {
                    Button("Update to the Newest") { engine.hold(id) }
                        .buttonStyle(.borderedProminent)
                        .help("Hold the catalog's newest version instead")
                }
                Menu {
                    if held {
                        Button("Follow Updates") { engine.follow(id) }
                    } else {
                        Button("Hold This Version") { engine.hold(id) }
                    }
                    Divider()
                    Button("Switch Preset Off…", role: .destructive) { confirmOff = true }
                } label: {
                    Text("Preset “\(name)”")
                }
                .fixedSize()
            }
        }
        .font(.callout)
        .confirmationDialog("Switch “\(name)” off?", isPresented: $confirmOff) {
            Button("Switch Off", role: .destructive) { engine.deactivate(id) }
        } message: {
            let mine = engine.profiles.library.covering(id)
            Text(mine.isEmpty ? "Its zones stop applying. You can switch it on again in Presets."
                 : "Your profile “\(mine[0].name)” stays; its unset zones then come from Standard instead of the preset.")
        }
    }
}

/// Zones an update of the preset changed that this profile changed too: keep mine or take the
/// preset's.
struct PresetNoticeList: View {
    @Bindable var engine: EdgeEngine
    let id: String
    let profile: Profile

    private var parts: [(part: LayoutPart, before: String)] {
        (engine.presetNotices[id] ?? [:]).compactMap { key, before in LayoutPart(key: key).map { ($0, before) } }
            .filter { profile.layout.parts.contains($0.part) }
            .sorted { $0.part < $1.part }
    }

    var body: some View {
        if !parts.isEmpty, let preset = engine.profiles.library.presets[id] {
            VStack(alignment: .leading, spacing: 10) {
                Label("The preset changed zones you changed too", systemImage: "arrow.triangle.branch")
                    .font(.headline)
                ForEach(parts, id: \.part) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.part.title).font(.callout.weight(.semibold))
                            Text("Preset now: \(item.part.describe(in: preset.layout, apps: profile.match)) (was \(item.before))")
                                .font(.callout).foregroundStyle(.secondary)
                            Text("Yours: \(item.part.describe(in: profile.layout, apps: profile.match))").font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Use the Preset’s") { engine.resolveNotice(item.part, of: id, in: profile, takePreset: true) }
                        Button("Keep Mine") { engine.resolveNotice(item.part, of: id, in: profile, takePreset: false) }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: 820, alignment: .leading)
            .background(.orange.opacity(0.1), in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.orange.opacity(0.4)))
        }
    }
}
