import AppKit
import CoreGraphics
import os
import SystemControls
import TapboardCore

/// Performs actions (CONCEPT.md "Modules": ActionRunner): built-in controls, keystrokes, Shortcuts,
/// shell commands, AppleScript, URLs; scripts go to `scriptHandler`. Nothing here blocks: commands
/// run as their own processes.
@MainActor
public final class ActionRunner {
    /// What happened, for the HUD and the haptics.
    public struct Feedback: Sendable {
        public enum Emphasis: Sendable { case tick, strong, double }
        public var name: String
        public var symbol: String
        public var emphasis: Emphasis
    }

    /// Runs `{ js: … }` actions (the script engine, v0.5).
    public var scriptHandler: ((String) -> Void)?
    /// When tapboard itself last posted a key down (system uptime), so the typing guard can tell
    /// its own keys from the person's.
    public private(set) var lastKeyPost: Double = 0

    private let volume: VolumeControl
    private let brightness = BrightnessControl()
    private let keyboardLight = KeyboardLightControl()
    private let log = Logger(subsystem: "me.raddatz.tapboard", category: "actions")

    public init(volume: VolumeControl) {
        self.volume = volume
    }

    @discardableResult
    public func run(_ action: Action) -> Feedback {
        log.debug("run \(action.title, privacy: .public)")
        switch action {
        case let .builtin(builtin):
            return run(builtin)
        case let .key(combo):
            press(combo, down: true)
            press(combo, down: false)
            return Feedback(name: combo.description, symbol: "keyboard", emphasis: .tick)
        case let .shortcut(name):
            launch("/usr/bin/shortcuts", ["run", name])
            return Feedback(name: name, symbol: "square.2.layers.3d", emphasis: .strong)
        case let .shell(command):
            launch("/bin/zsh", ["-c", command])
            return Feedback(name: String(localized: "Shell command"), symbol: "terminal", emphasis: .strong)
        case let .appleScript(source):
            launch("/usr/bin/osascript", ["-e", source])
            return Feedback(name: String(localized: "AppleScript"), symbol: "applescript", emphasis: .strong)
        case let .url(text):
            if let url = URL(string: text) { NSWorkspace.shared.open(url) }
            return Feedback(name: URL(string: text)?.host() ?? text, symbol: "link", emphasis: .strong)
        case let .script(source):
            scriptHandler?(source)
            return Feedback(name: String(localized: "Script"), symbol: "curlybraces", emphasis: .strong)
        case let .named(name, action):
            var feedback = run(action)
            feedback.name = name
            return feedback
        }
    }

    /// A key down or up, for keystrokes and keys held while a finger rests (push-to-talk).
    public func press(_ combo: KeyCombo, down: Bool) {
        let resolved = KeyboardLayout.resolve(combo)
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: resolved?.keyCode ?? combo.keyCode, keyDown: down) else { return }
        var flags = CGEventFlags()
        if combo.modifiers.contains(.command) { flags.insert(.maskCommand) }
        if combo.modifiers.contains(.shift) || resolved?.shift == true { flags.insert(.maskShift) }
        if combo.modifiers.contains(.option) || resolved?.option == true { flags.insert(.maskAlternate) }
        if combo.modifiers.contains(.control) { flags.insert(.maskControl) }
        if combo.modifiers.contains(.function) { flags.insert(.maskSecondaryFn) }
        event.flags = flags
        if down { lastKeyPost = ProcessInfo.processInfo.systemUptime }
        event.post(tap: .cghidEventTap)
    }

    private func run(_ builtin: Action.Builtin) -> Feedback {
        switch builtin {
        case .mute:
            let muted = volume.toggleMute() == true
            return Feedback(name: muted ? String(localized: "Muted") : String(localized: "Sound on"), symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            emphasis: muted ? .strong : .double)
        case .playPause:
            let via = MediaKey.playPause.press()
            log.debug("media key via \(via, privacy: .public)")
            return Feedback(name: String(localized: "Play/Pause"), symbol: "playpause.fill", emphasis: .strong)
        case .nextTrack:
            let via = MediaKey.next.press()
            log.debug("media key via \(via, privacy: .public)")
            return Feedback(name: String(localized: "Next track"), symbol: "forward.fill", emphasis: .tick)
        case .previousTrack:
            let via = MediaKey.previous.press()
            log.debug("media key via \(via, privacy: .public)")
            return Feedback(name: String(localized: "Previous track"), symbol: "backward.fill", emphasis: .tick)
        case .volumeUp: return nudge(volume, by: 1, builtin)
        case .volumeDown: return nudge(volume, by: -1, builtin)
        case .brightnessUp: return nudge(brightness, by: 1, builtin)
        case .brightnessDown: return nudge(brightness, by: -1, builtin)
        case .keyboardLightUp: return nudge(keyboardLight, by: 1, builtin)
        case .keyboardLightDown: return nudge(keyboardLight, by: -1, builtin)
        }
    }

    /// One of 16 steps up or down, like the keys.
    private func nudge(_ control: any LevelControl, by steps: Int, _ builtin: Action.Builtin) -> Feedback {
        let current = control.read() ?? 0
        let next = min(max(((current * 16).rounded() + Double(steps)) / 16, 0), 1)
        control.write(next)
        return Feedback(name: builtin.title, symbol: steps > 0 ? "plus" : "minus", emphasis: next == 0 || next == 1 ? .strong : .tick)
    }

    private func launch(_ executable: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let log = self.log
        process.terminationHandler = { p in
            if p.terminationStatus != 0 {
                log.error("\(executable, privacy: .public) exited with \(p.terminationStatus)")
            }
        }
        do { try process.run() } catch { log.error("could not start \(executable, privacy: .public): \(error)") }
    }
}
