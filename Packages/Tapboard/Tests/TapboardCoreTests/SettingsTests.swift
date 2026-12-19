import Foundation
import Testing
@testable import TapboardCore

@Suite("Settings")
struct SettingsTests {
    @Test("The standard layout is the concept's default profile, with the measured defaults")
    func standard() {
        let s = Settings.standard
        #expect(s.assignment(of: .right) == .volume)
        #expect(s.assignment(of: .left) == .brightness)
        #expect(s.assignment(of: .top) == .keyboardLight)
        #expect(s.assignment(of: .bottom) == .trackSwipe)
        #expect(s.assignment(of: .topRight) == .mute)
        #expect(s.assignment(of: .bottomLeft) == .playPause)
        #expect(s.stripMM == 12)
        #expect(s.doubleTapWindow == 0.25)
        #expect(s.recognizerConfig.edges == Set(Edge.allCases))
        #expect(s.recognizerConfig.corners == [.topRight, .bottomLeft])
    }

    @Test("Edges and corners that are off are not watched; tuning reaches the recognizer")
    func recognizerConfig() {
        var s = Settings.standard
        s.edges[.top] = .off
        s.corners[.bottomLeft] = .off
        s.stripMM = 14
        s.doubleTapWindow = 0.3
        let config = s.recognizerConfig
        #expect(config.edges == [.left, .right, .bottom])
        #expect(config.corners == [.topRight])
        #expect(config.stripMM == 14)
        #expect(config.doubleTapWindow == 0.3)
    }

    @Test("Round trip through JSON, with readable keys")
    func roundTrip() throws {
        var s = Settings.standard
        s.edges[.bottom] = .volume
        s.hapticStrength = .strong
        s.sliderSpanMM = 45
        s.dedicatedTrackpads = [504403158265495724]
        s.layoutYAML = "name: Standard\nzones: { left: volume }\n"
        s.excludedApps = ["com.example.game"]
        s.clipboardHistoryLength = 50
        s.pauseShortcut = "ctrl+opt+cmd+p"
        s.downloadPresets = false
        s.activePresets = ["davinci-resolve", "pomodoro"]
        s.pinnedPresets = ["pomodoro": "abc"]
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(Settings.self, from: data) == s)
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains(#""right":"volume""#))
    }

    @Test("Missing, unknown and out-of-range values fall back instead of failing")
    func forgivingDecoding() throws {
        let json = #"{"edges":{"right":"laser","top":"off"},"hapticStrength":"extreme","stripMM":50,"doubleTapWindow":0.01,"typingGuard":-1,"longPressDuration":9,"announceChanges":true,"profilesFolder":"/tmp/p","clipboardHistoryLength":1000}"#
        let s = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
        #expect(s.assignment(of: .right) == .volume) // unknown value: default
        #expect(s.assignment(of: .top) == .off)
        #expect(s.assignment(of: .left) == .brightness) // missing: default
        #expect(s.hapticStrength == .medium)
        #expect(s.stripMM == 20)
        #expect(s.doubleTapWindow == 0.15)
        #expect(s.typingGuard == 0)
        #expect(s.longPressDuration == 1.5)
        #expect(s.announceChanges)
        #expect(s.profilesFolder == "/tmp/p")
        #expect(s.clipboardHistoryLength == 100)
        #expect(Settings.standard.clipboardHistoryLength == 20)
        #expect(s.recognizerConfig.longPressDuration == 1.5)
        #expect(try JSONDecoder().decode(Settings.self, from: Data("{}".utf8)) == .standard)
    }
}

@Suite("Actions and layouts")
struct ActionTests {
    @Test("Key combos parse modifiers and keys, and reject nonsense")
    func keyCombos() throws {
        let combo = try #require(KeyCombo("cmd+shift+4"))
        #expect(combo.modifiers == [.command, .shift])
        #expect(combo.keyCode == 0x15)
        #expect(KeyCombo("left")?.keyCode == 0x7B)
        #expect(KeyCombo("Space")?.keyCode == 0x31)
        #expect(KeyCombo("opt+f5")?.keyCode == 0x60)
        #expect(KeyCombo("cmd+=")?.keyCode == 0x18)
        #expect(KeyCombo("cmd+-")?.keyCode == 0x1B)
        #expect(KeyCombo("enter")?.key == "return")
        #expect(KeyCombo("cmd+shift") == nil)
        #expect(KeyCombo("cmd+a+b") == nil)
        #expect(KeyCombo("hyper+x") == nil)
        #expect(combo.description == "⇧⌘4")
    }

    @Test("Profile action values: built-in names and one-key objects")
    func profileValues() {
        #expect(Action(profileValue: "mute") == .builtin(.mute))
        #expect(Action(profileValue: "play-pause") == .builtin(.playPause))
        #expect(Action(profileValue: ["key": "space"]) == .key(KeyCombo("space")!))
        #expect(Action(profileValue: ["shortcut": "Focus"]) == .shortcut("Focus"))
        #expect(Action(profileValue: ["url": "https://example.com"]) == .url("https://example.com"))
        #expect(Action(profileValue: ["js": "tapboard.hud('hi')"]) == .script("tapboard.hud('hi')"))
        #expect(Action(profileValue: "laser") == nil)
        #expect(Action(profileValue: ["key": "nokey"]) == nil)
        #expect(Action(profileValue: ["key": "a", "shell": "b"]) == nil)
    }

    @Test("The Layout tab becomes a layout; corners with double taps and long presses reach the recognizer")
    func layoutFromSettings() {
        let layout = Settings.standard.layout
        #expect(layout.zone(.right) == .level(.volume))
        #expect(layout.zone(.topRight).double == .builtin(.mute))
        var withLong = layout
        withLong.corners[.topLeft] = CornerZone(hold: KeyCombo("space"))
        let config = withLong.recognizerConfig(base: EdgeRecognizerConfig())
        #expect(config.corners == [.topRight, .bottomLeft, .topLeft])
        #expect(config.doubleTapCorners == [.topRight, .bottomLeft])
        #expect(config.longPressCorners == [.topLeft])
    }

    @Test("A stepper fires a step per detent, in both directions, without drift")
    func stepper() {
        var s = Stepper(detentMM: 2)
        #expect(s.move(toAlongMM: 10) == 0)
        #expect(s.move(toAlongMM: 11.9) == 0)
        #expect(s.move(toAlongMM: 12.1) == 1)
        #expect(s.move(toAlongMM: 17) == 2)
        #expect(s.move(toAlongMM: 13.5) == -1)
        #expect(s.move(toAlongMM: 9.9) == -2)
    }
}
