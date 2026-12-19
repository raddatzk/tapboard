import SwiftUI
import TapboardCore

/// The activity timeline (docs/UX.md "Activity timeline"): what tapboard just did and why, newest
/// first; "?" explains an entry and offers the setting that would have changed it.
struct ActivityList: View {
    @Bindable var engine: EdgeEngine
    var limit = 100
    /// Selects the zone an entry is about (the app window's canvas).
    var select: ((ZoneID) -> Void)?
    @AppStorage("activityShowsMinor") private var showsMinor = false

    private var entries: [Activity] {
        engine.activity.reversed().filter { showsMinor || !$0.isMinor }.prefix(limit).map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("Show touches that were let go", isOn: $showsMinor)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                Button("Clear") { engine.clearActivity() }
                    .controlSize(.small)
                    .disabled(engine.activity.isEmpty)
            }
            if entries.isEmpty {
                Text("Nothing yet. Use an edge or a corner: what tapboard does, and what it ignores, shows up here.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }
            ForEach(entries) { entry in
                ActivityRow(entry: entry, engine: engine, select: select)
            }
        }
    }
}

struct ActivityRow: View {
    let entry: Activity
    @Bindable var engine: EdgeEngine
    var select: ((ZoneID) -> Void)?
    @State private var explains = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(entry.date.formatted(date: .omitted, time: .standard))
                .font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                .frame(width: 64, alignment: .leading)
            Image(systemName: entry.symbol)
                .foregroundStyle(entry.isMinor ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
                .frame(width: 18)
            Text(entry.title)
                .foregroundStyle(entry.isMinor ? .secondary : .primary)
                .lineLimit(2)
            Spacer(minLength: 4)
            if let zone = entry.zone, let select {
                Button { select(zone) } label: { Image(systemName: "scope") }
                    .buttonStyle(.borderless)
                    .help("Show this zone")
            }
            if suggestion != nil {
                Button { explains = true } label: { Image(systemName: "questionmark.circle") }
                    .buttonStyle(.borderless)
                    .help("Not what you meant?")
                    .popover(isPresented: $explains, arrowEdge: .leading) { explanation }
            }
        }
        .font(.callout)
        .padding(.vertical, 2)
    }

    private var suggestion: Suggestion? { entry.suggestion(settings: engine.settings, layout: engine.layout) }

    @ViewBuilder
    private var explanation: some View {
        if let suggestion {
            VStack(alignment: .leading, spacing: 12) {
                Text("Not what you meant?").font(.headline)
                Text(suggestion.text).fixedSize(horizontal: false, vertical: true)
                if let change = suggestion.change {
                    Button(change.title) {
                        engine.apply(change)
                        explains = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
            .frame(width: 300)
        }
    }
}
