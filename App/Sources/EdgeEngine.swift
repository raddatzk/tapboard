import AppKit
import CoreGraphics
import Foundation
import Haptics
import InputGate
import MultitouchBridge
import Observation
import os
import ActionRunner
import Profiles
import Scripting
import SystemControls
import TapboardCore

/// Wires the modules together: touch frames → EdgeRecognizer → InputGate (cursor hold, dropped
/// events) and RelativeSlider/SwipeTrigger → system controls, haptics and the HUD. What each edge
/// and corner does comes from `settings` (default: CONCEPT.md "Features").
@MainActor
@Observable
final class EdgeEngine {
    enum Status: Equatable {
        case stopped
        case needsPermission
        case running
        case failed(String)
    }

    private(set) var status: Status = .stopped
    private(set) var trackpads: [Trackpad] = []

    /// The Layout tab and tuning; saved and applied on every change.
    var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            SettingsStore.save(settings)
            if settings.profilesFolder != oldValue.profilesFolder { profiles.use(folder: profilesFolderURL) }
            if settings.pauseShortcut != oldValue.pauseShortcut { applyPauseShortcut() }
            if settings.downloadPresets, !oldValue.downloadPresets { refreshPresets() }
            if settings.activePresets != oldValue.activePresets || settings.pinnedPresets != oldValue.pinnedPresets { profiles.reload() }
            if settings.layoutYAML != oldValue.layoutYAML || settings.edges != oldValue.edges
                || settings.corners != oldValue.corners { baseLayout = Self.baseLayout(of: settings) }
            reconfigure()
        }
    }
    /// What every edge and corner does now: the Layout tab with the frontmost app's profile on top.
    private(set) var layout: Layout
    /// The standard layout (the trackpad editor's "Standard"), under every profile.
    private(set) var baseLayout: Layout
    private(set) var activeProfile: Profile?
    /// The frontmost app is on the excluded list: edges, corners and glyphs do nothing.
    private(set) var isExcludedApp = false
    /// What scripts logged and how their runs failed, newest last (Settings → MIDI & Scripts).
    private(set) var scriptLog: [ScriptLogEntry] = []
    let profiles = ProfileManager()
    /// The community presets, fetched from GitHub at start when allowed (PresetCatalog).
    let presets = PresetCatalog()
    /// Zones a preset update changed that a profile on top of it sets itself, by preset id → part
    /// key → what the preset said before (PresetLayer.swift). Kept until the user decides.
    var presetNotices: [String: [String: String]] = UserDefaults.standard.dictionary(forKey: "presetNotices") as? [String: [String: String]] ?? [:] {
        didSet { UserDefaults.standard.set(presetNotices, forKey: "presetNotices") }
    }

    @ObservationIgnored private let volume = VolumeControl()
    @ObservationIgnored private let levelControls: [Level: any LevelControl]
    @ObservationIgnored let runner: ActionRunner
    /// Sends a MIDI control change (controller, channel 1–16, value 0–127); set by the app delegate.
    @ObservationIgnored var midiSender: ((Int, Int, Int) -> Void)?

    private enum Gesture {
        case level(RelativeSlider)
        case stepper(Stepper)
        case swipe(SwipeTrigger)
        case midi(RelativeSlider, MIDIKey)
        case history(Stepper, HistorySession)
    }

    /// Scrubbing through the clipboard or the windows: what is listed, and which one is chosen.
    /// The list starts on "nothing" (`HistoryScrub`), so lifting there pastes or raises nothing.
    private struct HistorySession {
        var source: HistorySource
        var titles: [String]
        var scrub = HistoryScrub(count: 0)
        var app: NSRunningApplication?
        var windows: [WindowList.Window] = []

        /// The way out, the first row of the list.
        var noneTitle: String {
            source == .clipboard ? String(localized: "Don’t paste") : String(localized: "Don’t switch")
        }
    }

    @ObservationIgnored private let clipboard = ClipboardHistory()

    /// A letter being drawn with Fn held (`Glyphs`), per trackpad; `nil` points: a second finger
    /// joined, so nothing fires.
    @ObservationIgnored private var glyphStrokes: [UInt64: [Point]?] = [:]

    private struct MIDIKey: Hashable { let controller: Int, channel: Int }

    @ObservationIgnored private var gestures: [Edge: Gesture] = [:]
    @ObservationIgnored private var gridRecognizers: [UInt64: GridRecognizer] = [:]
    /// The page each dedicated trackpad shows, and its controls' current positions.
    @ObservationIgnored private var gridPages: [UInt64: Int] = [:]
    @ObservationIgnored private var controlPositions: [UInt64: [Int: Point]] = [:]
    /// The last value step each control axis sent, so haptics and MIDI only fire on a change.
    @ObservationIgnored private var controlSteps: [String: Int] = [:]
    @ObservationIgnored private var pressedCell: [UInt64: GridCell] = [:]
    /// The layout overlay; set by the app delegate.
    @ObservationIgnored var overlay: LayoutOverlayController?
    @ObservationIgnored private var midiValues: [MIDIKey: Double] = [:]
    @ObservationIgnored private var heldKeys: [Corner: KeyCombo] = [:]
    @ObservationIgnored private var tapExpiry: Task<Void, Never>?
    @ObservationIgnored private var lastFrameUptime = 0.0
    /// The trackpad touched last: where a script's haptics go.
    @ObservationIgnored private var lastDevice: UInt64?
    @ObservationIgnored private var scriptBridge: ScriptBridge?
    @ObservationIgnored private var scripts: ScriptEngine?
    /// The edges' current levels, 0…1, by half for split edges (nil: control unavailable).
    private(set) var values: [EdgeSpot: Double] = [:]
    /// Split edges: the half the last touch on each belongs to.
    private(set) var activeHalf: [Edge: EdgeHalf] = [:]
    /// Split edges: the half the inspector edits; a click on the trackpad drawing picks it.
    var editedHalf: EdgeHalf = .lower
    /// For the touch viewer: the latest frame (at most ~30 per second) and the latest decisions.
    private(set) var latestFrame: TouchFrame?
    private(set) var recentEvents: [String] = []
    /// Edges and corners used since `resetPractice()`, for the practice mode of the onboarding.
    private(set) var practicedEdges: Set<Edge> = []
    private(set) var practicedCorners: Set<Corner> = []
    /// While paused, tapboard is stopped and starts again at this time.
    private(set) var pausedUntil: Date?
    @ObservationIgnored private var pauseTimer: Timer?
    @ObservationIgnored private lazy var deviceWatcher = DeviceWatcher { [weak self] in self?.trackpadsChanged() }
    /// Windows and popovers that show live touches; frames are only published while one is open.
    var viewers: Set<String> = []
    var isViewerOpen: Bool { !viewers.isEmpty }
    /// What tapboard decided lately, newest last (docs/UX.md "Activity timeline").
    private(set) var activity: [Activity] = []
    /// The zone that fired last, so the trackpad drawing can light it up.
    private(set) var lastFire: ZoneFire?
    @ObservationIgnored private var gestureStart: [Edge: Double] = [:]
    @ObservationIgnored private var gestureSteps: [Edge: Int] = [:]
    @ObservationIgnored private var lastLogged: (name: String?, app: String?)?
    /// Shows levels and actions on screen; set by the app delegate.
    @ObservationIgnored var hud: HUDController?

    @ObservationIgnored private let gate = InputGate()
    @ObservationIgnored private var recognizers: [UInt64: EdgeRecognizer] = [:]
    @ObservationIgnored private var actuators: [UInt64: Actuator] = [:]
    @ObservationIgnored private var lastViewerUpdate = 0.0
    @ObservationIgnored private var fingerCounts: [UInt64: Int] = [:]
    @ObservationIgnored private var touchDownCursor: [UInt64: (location: CGPoint, timestamp: Double)] = [:]
    @ObservationIgnored private var currentFrameTimestamp = 0.0
    @ObservationIgnored private var permissionTimer: Timer?
    @ObservationIgnored private let log = Logger(subsystem: "me.raddatz.tapboard", category: "engine")

    init(settings: Settings) {
        self.settings = settings
        let base = Self.baseLayout(of: settings)
        baseLayout = base
        layout = base
        levelControls = [.volume: volume, .brightness: BrightnessControl(), .keyboardLight: KeyboardLightControl()]
        runner = ActionRunner(volume: volume)
        let bridge = ScriptBridge(engine: self)
        scriptBridge = bridge
        let scripts = ScriptEngine(host: bridge)
        self.scripts = scripts
        runner.scriptHandler = { source in scripts.run(source) }
        profiles.onChange = { [weak self] in self?.reconfigure() }
        profiles.presetLayer = { [weak self] in self?.activePresetProfiles() ?? [:] }
        presets.onChange = { [weak self] in self?.profiles.reload() }
        presets.onUpdate = { [weak self] id, old, new in self?.noteUpdate(of: id, from: old, to: new) }
        profiles.start(folder: profilesFolderURL)
        refreshValues()
    }

    private var profilesFolderURL: URL? {
        settings.profilesFolder.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// The recognizer settings for the current layout and tuning.
    var recognizerConfig: EdgeRecognizerConfig { layout.recognizerConfig(base: settings.recognizerConfig) }

    /// The level control on an edge or a half of one, if it is a level slider.
    func control(on spot: EdgeSpot) -> (any LevelControl)? {
        if case let .level(level) = layout.zone(spot.edge)[spot.half] { levelControls[level] } else { nil }
    }

    /// Every edge, split ones as two halves.
    var edgeSpots: [EdgeSpot] {
        Edge.allCases.flatMap { edge in
            layout.zone(edge).isSplit ? EdgeHalf.allCases.map { EdgeSpot(edge, $0) } : [EdgeSpot(edge)]
        }
    }

    /// Where the touch on an edge is, and what it does there.
    private func spot(_ edge: Edge) -> EdgeSpot {
        EdgeSpot(edge, layout.zone(edge).isSplit ? activeHalf[edge] ?? .lower : .lower)
    }

    private func touchedZone(_ edge: Edge) -> EdgeZone { layout.zone(edge)[spot(edge).half] }

    /// Reads every slider's current level (it may have changed through the keyboard).
    func refreshValues() {
        values = [:]
        for spot in edgeSpots { values[spot] = control(on: spot)?.read() }
    }

    /// New settings, profiles or frontmost app: if the layout changed, drop any touch in progress
    /// and start over with it.
    private func reconfigure() {
        var (newLayout, profile) = profiles.layout(base: baseLayout)
        isExcludedApp = profiles.frontmostBundleID.map(settings.excludedApps.contains) ?? false
        if isExcludedApp {
            newLayout.edges = [:]
            newLayout.corners = [:]
            newLayout.glyphs = [:]
        }
        activeProfile = profile
        let app = profiles.frontmostName
        if lastLogged?.name != profile?.name || (isExcludedApp && lastLogged?.app != app) {
            if isExcludedApp, let app { note(.excluded(app: app)) } else if lastLogged != nil || profile != nil {
                note(.profile(profile?.name, app: profile == nil ? nil : app))
            }
            lastLogged = (profile?.name, app)
        }
        updateClipboardWatch()
        let config = newLayout.recognizerConfig(base: settings.recognizerConfig)
        let dedicated = Set(trackpads.filter(isDedicated).map(\.id))
        guard newLayout != layout || recognizers.values.contains(where: { $0.config != config })
            || dedicated != Set(gridRecognizers.keys) else { return }
        layout = newLayout
        releaseHeldKeys()
        gate.release()
        gate.endClickSuppression(after: 0)
        gestures = [:]
        makeRecognizers()
        refreshValues()
        log.info("layout: \(profile?.name ?? "default", privacy: .public)")
    }

    private func releaseHeldKeys() {
        for combo in heldKeys.values { runner.press(combo, down: false) }
        heldKeys = [:]
    }

    var isRunning: Bool { status == .running }

    func start() {
        guard status != .running else { return }
        guard InputGate.isTrusted, gate.start() else {
            status = .needsPermission
            waitForPermission()
            return
        }
        do {
            deviceWatcher.start()
            setUp(try Multitouch.shared.trackpads())
            gate.onButtonDown = { [weak self] dropped in self?.buttonDown(dropped: dropped) }
            let touchDowns = TouchDownCursor()
            try Multitouch.shared.start { [weak self] frame in
                let arrival = DispatchTime.now().uptimeNanoseconds
                // Where the cursor is when a finger touches down, taken on the frame's own thread:
                // the main actor can be late (stalls of up to 100 ms were logged).
                let cursor = touchDowns.cursor(for: frame)
                Task { @MainActor in self?.handle(frame, arrival: arrival, cursorAtTouchDown: cursor) }
            }
            status = .running
            log.info("running with \(self.trackpads.count) trackpad(s)")
        } catch {
            gate.stop()
            status = .failed("\(error)")
            log.error("start failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// One recognizer and actuator per trackpad.
    private func setUp(_ list: [Trackpad]) {
        trackpads = list
        recognizers = [:]
        actuators = [:]
        for trackpad in list {
            actuators[trackpad.id] = Actuator(trackpadID: trackpad.id)
        }
        makeRecognizers()
    }

    /// An edge recognizer per shared trackpad, a grid recognizer per dedicated one. The built-in
    /// trackpad is always shared: it is the only pointer device a MacBook has.
    private func makeRecognizers() {
        recognizers = [:]
        gridRecognizers = [:]
        for trackpad in trackpads {
            if isDedicated(trackpad) {
                let pages = layout.gridPages
                let page = min(gridPages[trackpad.id] ?? 0, pages.count - 1)
                gridPages[trackpad.id] = page
                gridRecognizers[trackpad.id] = GridRecognizer(grid: pages[page], surface: trackpad.surface)
            } else {
                recognizers[trackpad.id] = EdgeRecognizer(surface: trackpad.surface, config: recognizerConfig)
            }
        }
    }

    func isDedicated(_ trackpad: Trackpad) -> Bool {
        !trackpad.isBuiltIn && settings.dedicatedTrackpads.contains(trackpad.id)
    }

    /// The page a dedicated trackpad shows now.
    private func currentGrid(_ device: UInt64) -> Grid {
        let pages = layout.gridPages
        return pages[min(gridPages[device] ?? 0, pages.count - 1)]
    }

    /// A touch on a dedicated trackpad: never moves the pointer; presses buttons, moves faders and
    /// XY pads, switches pages.
    private func applyGrid(_ event: GridEvent, device: UInt64) {
        let grid = currentGrid(device)
        switch event {
        case .touched:
            let recent = touchDownCursor[device].flatMap { currentFrameTimestamp - $0.timestamp < 0.1 ? $0.location : nil }
            gate.hold(at: recent)
            gate.claim()
            showOverlay(device)
        case let .press(row, column), let .repeatPress(row, column):
            guard let action = grid.action(row: row, column: column) else { return }
            lastTrigger = "grid"
            lastDevice = device
            runner.run(action)
            haptic(.tick, device: device)
            if case .press = event {
                note(.grid(action.displayName))
                pressedCell[device] = GridCell(row: row, column: column)
                if settings.showGridOverlay {
                    showOverlay(device)
                    announce(action.title)
                } else {
                    showAction(action.title, symbol: "square.grid.3x3.fill", at: .edge(.top))
                }
            }
        case let .control(index, position):
            guard grid.controls.indices.contains(index) else { return }
            controlPositions[device, default: [:]][index] = position
            let control = grid.controls[index]
            let key = "\(device)/\(gridPages[device] ?? 0)/\(index)"
            switch control.kind {
            case let .fader(output):
                drive(output, to: control.faderValue(at: position), key: key, haptics: true, device: device)
            case let .xy(x, y):
                drive(x, to: position.x, key: key + "x", haptics: false, device: device)
                drive(y, to: position.y, key: key + "y", haptics: false, device: device)
            }
            showOverlay(device)
        case let .controlEnded(index):
            controlPositions[device]?[index] = nil
            showOverlay(device)
        case let .page(delta):
            let pages = layout.gridPages
            guard pages.count > 1 else { return }
            let page = ((gridPages[device] ?? 0) + delta + pages.count) % pages.count
            gridPages[device] = page
            controlPositions[device] = [:]
            gridRecognizers[device]?.grid = pages[page]
            haptic(.endStop, device: device)
            let name = pages[page].name ?? String(localized: "Page \(page + 1)")
            if settings.showGridOverlay { showOverlay(device, force: true) } else {
                showAction(name, symbol: "square.grid.3x3.topleft.filled", at: .edge(.top))
            }
            announce(name)
        case .allLifted:
            gate.release()
            pressedCell[device] = nil
            controlPositions[device] = [:]
            if overlay?.isVisible == true {
                showOverlay(device)
                overlay?.hide()
            }
        }
    }

    private func showOverlay(_ device: UInt64, force: Bool = false) {
        guard settings.showGridOverlay || force, let overlay else { return }
        overlay.show(.grid(currentGrid(device), page: gridPages[device] ?? 0, pageCount: layout.gridPages.count,
                           values: controlPositions[device] ?? [:], pressed: pressedCell[device]))
        if force && !settings.showGridOverlay { overlay.hide(after: .milliseconds(1200)) }
    }

    /// Shows what the edges and corners of the shared trackpad do now ("Show Layout" in the menu).
    func showSharedLayout() {
        overlay?.show(.shared(layout))
        overlay?.hide(after: .seconds(4))
    }

    /// A fader or XY axis moved: set the level (16 steps, like the edges) or send the MIDI value.
    private func drive(_ output: GridControl.Output, to value: Double, key: String, haptics: Bool, device: UInt64) {
        switch output {
        case let .level(level):
            let step = Int((value * 16).rounded())
            guard step != controlSteps[key] else { return }
            controlSteps[key] = step
            levelControls[level]?.write(Double(step) / 16)
            if haptics { haptic(step == 0 || step == 16 ? .endStop : .tick, device: device) }
            refreshValues()
        case let .midi(controller, channel):
            let midi = Int((value * 127).rounded())
            let detent = Int((value * 32).rounded())
            if midi != controlSteps[key] {
                controlSteps[key] = midi
                midiSender?(controller, channel, midi)
            }
            if haptics, detent != controlSteps[key + "d"] {
                controlSteps[key + "d"] = detent
                haptic(detent == 0 || detent == 32 ? .endStop : .tick, device: device)
            }
        }
    }

    /// A trackpad was connected or disconnected.
    func trackpadsChanged() {
        switch status {
        case .running:
            gate.release()
            gate.endClickSuppression(after: 0)
            do {
                setUp(try Multitouch.shared.reload())
                log.info("trackpads changed: \(self.trackpads.count) now")
            } catch {
                log.error("reloading trackpads failed: \(String(describing: error), privacy: .public)")
            }
        case .failed:
            // e.g. started without any trackpad
            _ = try? Multitouch.shared.reload()
            status = .stopped
            start()
        case .stopped, .needsPermission:
            _ = try? Multitouch.shared.reload()
        }
    }

    func scriptLogAppend(_ entry: ScriptLogEntry) {
        scriptLog.append(entry)
        if scriptLog.count > 200 { scriptLog.removeFirst(scriptLog.count - 200) }
    }

    func clearScriptLog() { scriptLog = [] }

    func clearActivity() { activity = [] }

    private func note(_ kind: Activity.Kind, fire zone: ZoneID? = nil) {
        activity.append(Activity(date: Date(), kind: kind))
        if activity.count > 100 { activity.removeFirst(activity.count - 100) }
        if let zone { fire(zone) }
    }

    private func fire(_ zone: ZoneID) { lastFire = ZoneFire(zone: zone) }

    /// A gesture on an edge ended: one line for the timeline.
    private func noteEnd(of edge: Edge) {
        let steps = gestureSteps.removeValue(forKey: edge) ?? 0
        let start = gestureStart.removeValue(forKey: edge)
        let summary: String
        switch touchedZone(edge) {
        case let .level(level):
            func percent(_ v: Double?) -> String { v.map { "\(Int(($0 * 100).rounded())) %" } ?? "?" }
            summary = "\(level.spokenName) \(percent(start)) → \(percent(values[spot(edge)]))"
        case let .stepper(forward, backward, _):
            guard steps != 0 else { return }
            summary = "\(abs(steps)) × \((steps > 0 ? forward : backward).displayName)"
        case let .swipe(forward, backward, _):
            guard steps != 0 else { summary = String(localized: "swipe too short"); break }
            summary = (steps > 0 ? forward : backward).displayName
        case let .midi(controller, _):
            summary = String(localized: "MIDI CC \(controller) → \(Int((values[spot(edge)] ?? 0) * 127))")
        case .history(.clipboard): summary = String(localized: "clipboard history")
        case .history(.windows): summary = "windows"
        case .off, .split: return
        }
        note(.edge(edge, summary: summary))
    }

    /// How many texts the clipboard history holds now, and whether it is watching at all.
    var clipboardItemCount: Int { clipboard.items.count }
    var isClipboardWatched: Bool { clipboard.isRunning }

    func clearClipboardHistory() { clipboard.clear() }

    /// Plays on every trackpad, whatever the haptics switch says (the test button in Settings).
    func playOnEveryTrackpad(_ pattern: Actuator.Pattern) {
        for actuator in actuators.values { actuator.play(pattern, strength: settings.hapticStrength.actuatorArgument) }
    }

    func resetPractice() {
        practicedEdges = []
        practicedCorners = []
    }

    /// Stops for a while ("Pause for 1 hour" in the menu); `resume()` or the timer starts again.
    func pause(for duration: TimeInterval) {
        stop()
        let until = Date().addingTimeInterval(duration)
        pausedUntil = until
        pauseTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.resume() }
        }
    }

    /// Fetches the preset catalog from GitHub, if the user allows it (Settings → General).
    func refreshPresets() {
        guard settings.downloadPresets else { return }
        Task { await presets.refresh() }
    }

    /// The global pause shortcut and the menu bar: pause for an hour, or resume.
    func togglePause() {
        if pausedUntil != nil { resume() } else if isRunning { pause(for: 3600) } else { start() }
    }

    func applyPauseShortcut() {
        GlobalHotKey.shared.action = { [weak self] in self?.togglePause() }
        GlobalHotKey.shared.set(settings.pauseShortcut.flatMap(KeyCombo.init))
    }

    func resume() {
        pauseTimer?.invalidate()
        pauseTimer = nil
        pausedUntil = nil
        start()
    }

    func stop() {
        releaseHeldKeys()
        Multitouch.shared.stop()
        gate.stop()
        permissionTimer?.invalidate()
        permissionTimer = nil
        if status == .running || status == .needsPermission { status = .stopped }
    }

    /// Opens the system prompt and System Settings; starts once the permission is granted.
    func requestPermission() {
        InputGate.requestTrust()
        waitForPermission()
    }

    // MARK: - Frames

    private func handle(_ frame: TouchFrame, arrival: UInt64, cursorAtTouchDown: CGPoint?) {
        if let cursorAtTouchDown { touchDownCursor[frame.deviceID] = (cursorAtTouchDown, frame.timestamp) }
        currentFrameTimestamp = frame.timestamp
        lastFrameUptime = ProcessInfo.processInfo.systemUptime
        guard status == .running else { return }
        if var grid = gridRecognizers[frame.deviceID] {
            let events = grid.process(frame)
            gridRecognizers[frame.deviceID] = grid
            for event in events { applyGrid(event, device: frame.deviceID) }
            if isViewerOpen, !events.isEmpty || frame.timestamp - lastViewerUpdate >= 1.0 / 30 {
                latestFrame = frame
                lastViewerUpdate = frame.timestamp
            }
            return
        }
        guard var recognizer = recognizers[frame.deviceID] else { return }
        let previousCount = fingerCounts[frame.deviceID] ?? 0
        diagnose(frame, arrival: arrival)
        if captureGlyph(frame, isTouchDown: previousCount == 0) { return }
        var events = recognizer.process(frame)
        if events.contains(.hold), isTyping {
            recognizer.ignoreTouch()
            note(.typingGuard(sinceKey: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)))
            events.removeAll { if case .hold = $0 { true } else if case .cornerTouch = $0 { true } else { false } }
            log.debug("typing guard: touch ignored")
        }
        recognizers[frame.deviceID] = recognizer
        for event in events { apply(event, device: frame.deviceID) }
        if !events.isEmpty { scheduleTapExpiry() }
        if isViewerOpen, !events.isEmpty || frame.timestamp - lastViewerUpdate >= 1.0 / 30 {
            latestFrame = frame
            lastViewerUpdate = frame.timestamp
        }
    }

    /// Debug diagnostics: where each touch lands, and how late frames reach the main actor.
    /// `log stream --predicate 'subsystem == "me.raddatz.tapboard"' --level debug`
    private func diagnose(_ frame: TouchFrame, arrival: UInt64) {
        let hopMS = Double(DispatchTime.now().uptimeNanoseconds - arrival) / 1e6
        if hopMS > 4 { log.debug("slow frame: \(hopMS, format: .fixed(precision: 1)) ms to the main actor") }
        let onSurface = frame.touches.filter(\.state.isOnSurface)
        let previous = fingerCounts[frame.deviceID] ?? 0
        fingerCounts[frame.deviceID] = onSurface.count
        if previous > 0, onSurface.isEmpty {
            log.debug("touch-up at \(frame.timestamp, format: .fixed(precision: 3)), states \(frame.touches.map { "\($0.state)" }.joined(separator: ","), privacy: .public)")
        }
        guard previous == 0, let touch = onSurface.first,
              let surface = trackpads.first(where: { $0.id == frame.deviceID })?.surface else { return }
        let (edge, distance) = Edge.allCases.map { ($0, surface.distanceMM(touch.position, from: $0)) }.min { $0.1 < $1.1 }!
        log.debug("""
            touch-down: \(distance, format: .fixed(precision: 1)) mm from the \(edge.rawValue, privacy: .public) edge, \
            \(touch.minorAxisMM, format: .fixed(precision: 1)) × \(touch.majorAxisMM, format: .fixed(precision: 1)) mm, \
            density \(touch.density, format: .fixed(precision: 2)), \(onSurface.count) contact(s), hop \(hopMS, format: .fixed(precision: 1)) ms
            """)
    }

    /// Fn held at a touch-down starts a letter (if the layout has any): the whole touch is tapboard's
    /// until it lifts, then the letter runs its action. Returns true while a letter is being drawn.
    private func captureGlyph(_ frame: TouchFrame, isTouchDown: Bool) -> Bool {
        let device = frame.deviceID
        let touching = frame.touches.filter(\.state.isOnSurface)
        guard let surface = trackpads.first(where: { $0.id == device })?.surface else { return false }
        func mm(_ p: Point) -> Point { Point(x: p.x * surface.widthMM, y: p.y * surface.heightMM) }
        if let stroke = glyphStrokes[device] {
            if touching.isEmpty {
                glyphStrokes[device] = nil
                gate.release()
                if let stroke { finishGlyph(stroke, device: device) }
            } else if touching.count > 1 {
                glyphStrokes[device] = .some(nil)
            } else if let stroke, let touch = touching.first {
                glyphStrokes[device] = stroke + [mm(touch.position)]
            }
            return true
        }
        guard isTouchDown, !layout.glyphs.isEmpty, touching.count == 1, let touch = touching.first,
              NSEvent.modifierFlags.contains(.function) else { return false }
        let recent = touchDownCursor[device].flatMap { currentFrameTimestamp - $0.timestamp < 0.1 ? $0.location : nil }
        gate.hold(at: recent)
        gate.claim()
        glyphStrokes[device] = [mm(touch.position)]
        log.debug("glyph: started")
        return true
    }

    private func finishGlyph(_ stroke: [Point], device: UInt64) {
        guard let (letter, score) = Glyphs.recognize(stroke, among: Set(layout.glyphs.keys)),
              let action = layout.glyphs[letter] else {
            let closest = Glyphs.recognize(stroke, among: Set(layout.glyphs.keys), threshold: 0)
            showAction(String(localized: "No letter recognized"), symbol: "scribble", at: .edge(.top))
            note(.letterMissed(closest: closest?.0, score: closest?.1 ?? 0))
            haptic(.endStop, device: device)
            return
        }
        log.debug("glyph: \(letter, privacy: .public) (\(score, format: .fixed(precision: 2)))")
        perform(action, at: .edge(.top), device: device, trigger: "glyph.\(letter)")
        note(.letter("\(letter): \(action.displayName)"))
    }

    /// A key went down within the typing guard (CONCEPT.md "Touch recognition"). Keys tapboard
    /// posts itself don't count. Needs no permission: the system keeps the time of the last event.
    private var isTyping: Bool {
        guard settings.typingGuard > 0 else { return false }
        let sinceKey = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        guard sinceKey < settings.typingGuard else { return false }
        let sinceOwn = ProcessInfo.processInfo.systemUptime - runner.lastKeyPost
        return abs(sinceKey - sinceOwn) > 0.05
    }

    /// A click: passed to the app (a held touch becomes a click), or dropped because a finger rests
    /// in a corner (a tap there).
    private func buttonDown(dropped: Bool) {
        let now = currentFrameTimestamp + (ProcessInfo.processInfo.systemUptime - lastFrameUptime)
        for (id, var recognizer) in recognizers {
            let events = dropped ? recognizer.cornerClicked(at: now) : recognizer.buttonPressed()
            log.debug("click \(dropped ? "dropped" : "passed", privacy: .public) at \(now, format: .fixed(precision: 3)): \(events.map(Self.describe).joined(separator: ", "), privacy: .public)")
            // Kept even without events: a first click in a corner changes the recognizer silently.
            recognizers[id] = recognizer
            for event in events { apply(event, device: id) }
        }
        scheduleTapExpiry()
    }

    private func apply(_ event: EdgeEvent, device: UInt64) {
        switch event {
        case .hold:
            // Only a position taken for this touch (a hold follows its touch-down within a frame or two).
            let recent = touchDownCursor[device].flatMap { currentFrameTimestamp - $0.timestamp < 0.1 ? $0.location : nil }
            gate.hold(at: recent)
        case let .claim(edge):
            gate.claim()
            practicedEdges.insert(edge)
            gestureSteps[edge] = 0
            activeHalf[edge] = recognizers[device]?.claimedHalf
            gestureStart[edge] = values[spot(edge)]
            beginGesture(on: edge)
            fire(.edge(edge))
        case let .slide(edge, along):
            slide(edge, along: along, device: device)
            return // too frequent for the event list
        case let .release(reason):
            // A pointer move that started in a strip: the cursor catches up with what was held back.
            gate.release(catchUp: reason == .movedAway)
            gate.endClickSuppression()
            if reason != .lifted { note(.released(reason)) }
            log.debug("hold ended: \(self.gate.holdStats.description, privacy: .public)")
        case let .end(edge):
            if case let .level(slider) = gestures[edge], case let .level(level) = touchedZone(edge) {
                announce(String(localized: "\(level.spokenName) \(Int((slider.steppedValue * 100).rounded())) percent"))
            }
            if case let .history(_, session) = gestures[edge] { finishHistory(session, on: edge) }
            noteEnd(of: edge)
            gate.release()
            gate.endClickSuppression()
            log.debug("hold ended: \(self.gate.holdStats.description, privacy: .public)")
            gestures[edge] = nil
        case .cornerTouch:
            gate.suppressClicks()
        case let .tap(corner):
            practicedCorners.insert(corner)
            if let action = layout.zone(corner).tap {
                perform(action, at: .corner(corner), device: device, gesture: .tap)
                note(.corner(corner, gesture: .tap, action: action.displayName), fire: .corner(corner))
            }
        case let .doubleTap(corner):
            practicedCorners.insert(corner)
            if let action = layout.zone(corner).double {
                perform(action, at: .corner(corner), device: device, gesture: .double)
                note(.corner(corner, gesture: .double, action: action.displayName), fire: .corner(corner))
            }
        case let .longPress(corner):
            practicedCorners.insert(corner)
            let zone = layout.zone(corner)
            if let combo = zone.hold {
                runner.press(combo, down: true)
                heldKeys[corner] = combo
                haptic(.tick, device: device)
                showAction(combo.description, symbol: "hand.point.up.left.fill", at: .corner(corner))
                note(.corner(corner, gesture: .hold, action: combo.description), fire: .corner(corner))
            }
            if let action = zone.long {
                perform(action, at: .corner(corner), device: device, gesture: .long)
                note(.corner(corner, gesture: .long, action: action.displayName), fire: .corner(corner))
            }
        case let .longPressEnded(corner):
            if let combo = heldKeys.removeValue(forKey: corner) { runner.press(combo, down: false) }
        case let .pattern(corner, rhythm):
            practicedCorners.insert(corner)
            let shown = rhythm.replacingOccurrences(of: ".", with: "•").replacingOccurrences(of: "-", with: "▬")
            if let action = layout.zone(corner).action(forPattern: rhythm) {
                perform(action, at: .corner(corner), device: device, gesture: .rhythm)
                note(.corner(corner, gesture: .rhythm, action: "\(shown) \(action.displayName)"), fire: .corner(corner))
            } else {
                showAction(String(localized: "\(shown): nothing set"), symbol: "metronome", at: .corner(corner))
            }
        }
        log.debug("\(String(describing: event), privacy: .public)")
        recentEvents = Array(([Self.describe(event)] + recentEvents).prefix(12))
    }

    /// A slider was claimed: set up what its zone needs.
    private func beginGesture(on edge: Edge) {
        switch touchedZone(edge) {
        case let .level(level):
            guard let control = levelControls[level], let value = control.read() else { return }
            let slider = RelativeSlider(value: value, spanMM: settings.sliderSpanMM)
            gestures[edge] = .level(slider)
            showLevel(on: edge, slider)
        case let .stepper(_, _, detent):
            lastTrigger = edge.rawValue
            gestures[edge] = .stepper(Stepper(detentMM: detent))
        case let .swipe(_, _, distance):
            gestures[edge] = .swipe(SwipeTrigger(distanceMM: distance ?? settings.swipeDistanceMM))
        case let .midi(controller, channel):
            let key = MIDIKey(controller: controller, channel: channel)
            gestures[edge] = .midi(RelativeSlider(value: midiValues[key] ?? 0, steps: 32, spanMM: settings.sliderSpanMM), key)
        case let .history(source):
            var session = HistorySession(source: source, titles: [])
            switch source {
            case .clipboard:
                session.titles = clipboard.items
            case .windows:
                guard let (app, windows) = WindowList.frontmost() else { return }
                session.app = app
                session.windows = windows
                session.titles = windows.map(\.title)
            }
            guard !session.titles.isEmpty else {
                showAction(source == .clipboard ? String(localized: "Clipboard history is empty") : String(localized: "No windows"), symbol: "tray", at: .edge(edge))
                return
            }
            session.scrub = HistoryScrub(count: session.titles.count)
            gestures[edge] = .history(Stepper(detentMM: source.detentMM), session)
            showHistory(session, on: edge)
        case .off, .split: // `touchedZone` is never split
            gestures[edge] = nil
        }
    }

    private func showHistory(_ session: HistorySession, on edge: Edge) {
        hud?.show(HUDContent(symbol: "clock.arrow.circlepath",
                             kind: .list(session.titles, selected: session.scrub.position, none: session.noneTitle),
                             placement: .edge(edge)))
    }

    /// The finger lifted: paste the chosen clipboard item or raise the chosen window. On the first
    /// row ("Don't paste", "Don't switch") nothing happens: the way out after sliding too far.
    private func finishHistory(_ session: HistorySession, on edge: Edge) {
        guard let index = session.scrub.chosen else { return }
        switch session.source {
        case .clipboard:
            guard let paste = KeyCombo("cmd+v") else { return }
            clipboard.paste(index) { down in runner.press(paste, down: down) }
            showAction(String(localized: "Pasted"), symbol: "doc.on.clipboard", at: .edge(edge))
        case .windows:
            guard let app = session.app, session.windows.indices.contains(index) else { return }
            WindowList.raise(session.windows[index], of: app)
            showAction(session.titles[index], symbol: "macwindow", at: .edge(edge))
        }
    }

    /// The clipboard is only watched while some layout scrubs through it.
    private func updateClipboardWatch() {
        let uses = { (layout: Layout) in layout.edges.values.contains { $0.parts.contains(.history(.clipboard)) } }
        let needed = uses(baseLayout) || profiles.library.profiles.contains { uses($0.layout) }
        clipboard.limit = settings.clipboardHistoryLength
        if needed { clipboard.start() } else if clipboard.isRunning { clipboard.stop() }
    }

    private func slide(_ edge: Edge, along: Double, device: UInt64) {
        guard let gesture = gestures[edge] else { return }
        switch (gesture, touchedZone(edge)) {
        case (.level(var slider), .level(let level)):
            if let feedback = slider.move(toAlongMM: along) {
                levelControls[level]?.write(slider.steppedValue)
                haptic(feedback == .tick ? .tick : .endStop, device: device)
                values[spot(edge)] = slider.steppedValue
                showLevel(on: edge, slider)
            }
            gestures[edge] = .level(slider)
        case (.stepper(var stepper), .stepper(let forward, let backward, _)):
            let steps = stepper.move(toAlongMM: along)
            gestures[edge] = .stepper(stepper)
            guard steps != 0 else { return }
            gestureSteps[edge, default: 0] += steps
            for _ in 0..<abs(steps) { runner.run(steps > 0 ? forward : backward) }
            haptic(.tick, device: device)
            showAction((steps > 0 ? forward : backward).title, symbol: steps > 0 ? "chevron.forward" : "chevron.backward",
                       at: .edge(edge))
        case (.swipe(var swipe), .swipe(let forward, let backward, _)):
            let direction = swipe.move(toAlongMM: along)
            gestures[edge] = .swipe(swipe)
            guard let direction else { return }
            gestureSteps[edge, default: 0] += direction == .forward ? 1 : -1
            perform(direction == .forward ? forward : backward, at: .edge(edge), device: device)
        case (.history(var stepper, var session), .history):
            let steps = stepper.move(toAlongMM: along)
            if steps != 0 {
                haptic(session.scrub.move(by: steps) ? .tick : .endStop, device: device)
                showHistory(session, on: edge)
            }
            gestures[edge] = .history(stepper, session)
        case (.midi(var slider, let key), .midi):
            if slider.move(toAlongMM: along) != nil {
                let value = Int((slider.value * 127).rounded())
                midiValues[key] = slider.value
                values[spot(edge)] = slider.value
                midiSender?(key.controller, key.channel, value)
                haptic(slider.step == 0 || slider.step == slider.steps ? .endStop : .tick, device: device)
                if settings.showLevelHUD {
                    hud?.show(HUDContent(symbol: "pianokeys", kind: .level(slider.value, steps: 16), placement: .edge(edge)))
                }
            }
            gestures[edge] = .midi(slider, key)
        default:
            gestures[edge] = nil // the layout changed mid-gesture
        }
    }

    // MARK: - Scripts

    func runFromScript(_ action: Action) {
        runner.run(action)
        if case .builtin = action.unnamed { refreshValues() }
    }

    func showFromScript(_ text: String, symbol: String?) {
        hud?.show(HUDContent(symbol: symbol ?? "curlybraces", kind: .action(text), placement: lastPlacement))
    }

    func levelFromScript(_ level: Level) -> Double? { levelControls[level]?.read() }

    func setLevelFromScript(_ level: Level, to value: Double) {
        levelControls[level]?.write(value)
        refreshValues()
    }

    /// The zone that ran the last action, for `tapboard.zone`.
    @ObservationIgnored private(set) var lastTrigger: String?

    func hapticFromScript(strong: Bool) {
        guard let device = lastDevice ?? trackpads.first?.id else { return }
        haptic(strong ? .endStop : .tick, device: device)
    }

    @ObservationIgnored private var lastPlacement: HUDContent.Placement = .corner(.topRight)

    private func perform(_ action: Action, at placement: HUDContent.Placement, device: UInt64, trigger: String? = nil,
                         gesture: Activity.CornerGesture? = nil) {
        lastDevice = device
        lastPlacement = placement
        switch placement {
        case let .edge(edge): lastTrigger = trigger ?? edge.rawValue
        case let .corner(corner): lastTrigger = trigger ?? "corner.\(corner.rawValue)"
        }
        if case .script = action.unnamed {
            // The script decides what to show and feel.
            runner.run(action)
            return
        }
        let feedback = runner.run(action)
        if case .builtin = action.unnamed { refreshValues() }
        switch feedback.emphasis {
        case .tick: haptic(.tick, device: device)
        case .strong: haptic(.endStop, device: device)
        case .double:
            // e.g. two ticks for "sound on" against one strong pulse for "muted" (CONCEPT.md "Haptic feedback")
            haptic(.tick, device: device)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(90))
                self.haptic(.tick, device: device)
            }
        }
        // A corner's HUD says which gesture fired, so a wrong one is noticed at once (docs/UX.md 9.2).
        showAction(gesture.map { "\($0.marker)  \(feedback.name)" } ?? feedback.name, symbol: feedback.symbol, at: placement)
    }

    private func haptic(_ pattern: Actuator.Pattern, device: UInt64) {
        guard settings.hapticsEnabled else { return }
        actuators[device]?.play(pattern, strength: settings.hapticStrength.actuatorArgument)
    }

    private func showAction(_ name: String, symbol: String, at placement: HUDContent.Placement) {
        announce(name)
        guard settings.showActionHUD else { return }
        hud?.show(HUDContent(symbol: symbol, kind: .action(name), placement: placement))
    }

    /// Spoken feedback for VoiceOver users (CONCEPT.md "Accessibility"), if switched on.
    private func announce(_ text: String) {
        guard settings.announceChanges else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    private func showLevel(on edge: Edge, _ slider: RelativeSlider) {
        guard settings.showLevelHUD, case let .level(level) = touchedZone(edge) else { return }
        let v = slider.steppedValue
        let symbol = switch level {
        case .volume: v == 0 ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill" : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        case .brightness: v < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .keyboardLight: v == 0 ? "light.min" : "light.max"
        }
        hud?.show(HUDContent(symbol: symbol, kind: .level(v, steps: slider.steps), placement: .edge(edge)))
    }

    /// A single tap in a corner with a double tap is only known once the window has passed, and no
    /// frames arrive while nothing touches the pad: check from a timer.
    private func scheduleTapExpiry() {
        guard tapExpiry == nil, recognizers.values.contains(where: \.hasPendingTap) else { return }
        let window = max(settings.doubleTapWindow, recognizerConfig.patternGap)
        tapExpiry = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(window + 0.03))
            guard let self else { return }
            self.tapExpiry = nil
            let now = self.currentFrameTimestamp + (ProcessInfo.processInfo.systemUptime - self.lastFrameUptime)
            for (id, var recognizer) in self.recognizers {
                let events = recognizer.expireTaps(at: now)
                self.recognizers[id] = recognizer
                for event in events { self.apply(event, device: id) }
            }
            self.scheduleTapExpiry()
        }
    }

    private static func describe(_ event: EdgeEvent) -> String {
        switch event {
        case .hold: "hold"
        case let .claim(edge): "slider: \(edge.rawValue) edge"
        case let .slide(edge, _): "slide \(edge.rawValue)"
        case let .release(reason): "released: \(reason)"
        case let .end(edge): "slider ended: \(edge.rawValue)"
        case let .cornerTouch(corner): "corner touch: \(corner.rawValue)"
        case let .tap(corner): "tap: \(corner.rawValue)"
        case let .doubleTap(corner): "double tap: \(corner.rawValue)"
        case let .longPress(corner): "long press: \(corner.rawValue)"
        case let .longPressEnded(corner): "long press ended: \(corner.rawValue)"
        case let .pattern(corner, rhythm): "rhythm \(rhythm): \(corner.rawValue)"
        }
    }

    // MARK: - Self-test

    /// Reads every control without changing anything. Run with `--selftest-controls`.
    func selfTestControls() -> String {
        let levels = levelControls.sorted { $0.key.rawValue < $1.key.rawValue }.map { _, control in
            "\(control.name) = \(control.read().map { String(format: "%.3f", $0) } ?? "unavailable")"
        }
        let ddc = DDC.shared.isAvailable
            ? "External brightness (DDC) = \(DDC.shared.brightness().map { String(format: "%.3f", $0) } ?? "no reply")"
            : "External brightness (DDC) = no external display"
        let sinceKey = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        let scripts = "Script time limit = \(scripts?.isTimeLimited == true ? "\(ScriptEngine.timeLimit) s" : "unavailable")"
        return (levels + [ddc, String(format: "Seconds since the last key press = %.1f", sinceKey), scripts]).joined(separator: "\n")
    }

    /// Checks the cursor hold without a person at the trackpad: posts synthetic pointer moves while
    /// a slider is claimed and measures how far the cursor got. Run with `--selftest-gate`.
    func selfTestGate() async -> String {
        guard status == .running, let start = CGEvent(source: nil)?.location else { return "selftest: not running" }
        func post(_ p: CGPoint) {
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
        func distance(_ p: CGPoint?) -> Double { p.map { Double(hypot($0.x - start.x, $0.y - start.y)) } ?? -1 }

        gate.hold()
        gate.claim()
        var maxDistance = 0.0
        for i in 1...20 {
            post(CGPoint(x: start.x + CGFloat(i * 5), y: start.y))
            try? await Task.sleep(for: .milliseconds(10))
            maxDistance = max(maxDistance, distance(CGEvent(source: nil)?.location))
        }
        try? await Task.sleep(for: .milliseconds(100))
        let held = distance(CGEvent(source: nil)?.location)
        let stats = gate.holdStats
        gate.release()

        // Control: the same moves without a hold must move the cursor.
        for i in 1...20 {
            post(CGPoint(x: start.x + CGFloat(i * 5), y: start.y))
            try? await Task.sleep(for: .milliseconds(10))
        }
        try? await Task.sleep(for: .milliseconds(100))
        let free = distance(CGEvent(source: nil)?.location)
        CGWarpMouseCursorPosition(start)
        try? await Task.sleep(for: .milliseconds(100))

        // A pointer move that starts in a strip: held, then released with catch-up. Trackpad events
        // carry their movement as deltas, which the gate adds up; synthetic ones need them set.
        gate.hold()
        for i in 1...20 {
            let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                mouseCursorPosition: CGPoint(x: start.x + CGFloat(i * 5), y: start.y), mouseButton: .left)
            event?.setIntegerValueField(.mouseEventDeltaX, value: 5)
            event?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(10))
        }
        let beforeRelease = distance(CGEvent(source: nil)?.location)
        gate.release(catchUp: true)
        try? await Task.sleep(for: .milliseconds(100))
        let caughtUp = distance(CGEvent(source: nil)?.location)
        CGWarpMouseCursorPosition(start)
        return String(format: "selftest: held cursor ended %.0f pt away (max %.0f during), %@; without hold it moved %.0f pt; "
                      + "a released hold caught up from %.0f to %.0f pt", held, maxDistance, stats.description, free,
                      beforeRelease, caughtUp)
    }

    // MARK: - Permission

    private func waitForPermission() {
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, InputGate.isTrusted else { return }
                self.permissionTimer?.invalidate()
                self.permissionTimer = nil
                self.status = .stopped
                self.start()
            }
        }
    }
}

extension Level {
    var spokenName: String {
        switch self {
        case .volume: String(localized: "Volume")
        case .brightness: String(localized: "Brightness")
        case .keyboardLight: String(localized: "Keyboard light")
        }
    }
}

/// Reads the cursor position whenever a new contact touches down (a new id on the surface).
/// Called on MultitouchSupport's thread.
private final class TouchDownCursor: @unchecked Sendable {
    private let lock = NSLock()
    private var contacts: [UInt64: Set<Int32>] = [:]

    func cursor(for frame: TouchFrame) -> CGPoint? {
        let ids = Set(frame.touches.filter(\.state.isOnSurface).map(\.id))
        let isTouchDown = lock.withLock {
            defer { contacts[frame.deviceID] = ids }
            return !ids.subtracting(contacts[frame.deviceID] ?? []).isEmpty
        }
        return isTouchDown ? CGEvent(source: nil)?.location : nil
    }
}
