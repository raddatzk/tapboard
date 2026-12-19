import Foundation
import Scripting
import TapboardCore
import Testing

@MainActor
final class RecordingHost: ScriptHost {
    var actions: [Action] = []
    var huds: [(String, String?)] = []
    var haptics: [Bool] = []
    var logs: [String] = []
    var frontmostApp: String? = "com.apple.Safari"

    func run(_ action: Action) { actions.append(action) }
    func showHUD(_ text: String, symbol: String?) { huds.append((text, symbol)) }
    func haptic(strong: Bool) { haptics.append(strong) }
    func log(_ message: String) { logs.append(message) }
    var levels: [Level: Double] = [.volume: 0.25]
    var midiSent: [[Int]] = []
    func level(_ level: Level) -> Double? { levels[level] }
    func setLevel(_ level: Level, to value: Double) { levels[level] = value }
    func midi(controller: Int, value: Int, channel: Int) { midiSent.append([controller, value, channel]) }
    var profileName: String? { "Resolve" }
    var trigger: String? { "corner.topLeft" }
}

@MainActor
@Suite("Scripted actions")
struct ScriptEngineTests {
    @Test("The tapboard API reaches the host")
    func api() {
        let host = RecordingHost()
        let engine = ScriptEngine(host: host)
        let error = engine.run("""
        tapboard.run("mute");
        tapboard.run({ shortcut: "Focus" });
        tapboard.key("cmd+shift+4");
        tapboard.hud("Hello", "hand.wave");
        tapboard.haptic("strong");
        console.log("app is", tapboard.app);
        """)
        #expect(error == nil)
        #expect(host.actions == [.builtin(.mute), .shortcut("Focus"), .key(KeyCombo("cmd+shift+4")!)])
        #expect(host.huds.first?.0 == "Hello" && host.huds.first?.1 == "hand.wave")
        #expect(host.haptics == [true])
        #expect(host.logs == ["app is com.apple.Safari"])
    }

    @Test("State survives between runs; unknown actions return false")
    func state() {
        let host = RecordingHost()
        let engine = ScriptEngine(host: host)
        let counter = "tapboard.state.n = (tapboard.state.n || 0) + 1; tapboard.hud('n=' + tapboard.state.n)"
        engine.run(counter)
        engine.run(counter)
        engine.run("if (!tapboard.key('nokey') && !tapboard.run('laser')) tapboard.hud('both refused')")
        #expect(host.huds.map(\.0) == ["n=1", "n=2", "both refused"])
    }

    @Test("Errors are reported with their line, and the engine keeps working")
    func errors() {
        let host = RecordingHost()
        let engine = ScriptEngine(host: host)
        let error = engine.run("let a = 1;\nnoSuchFunction();")
        #expect(error?.contains("noSuchFunction") == true)
        #expect(error?.contains("line 2") == true)
        #expect(host.logs.first?.hasPrefix("script error") == true)
        #expect(engine.run("tapboard.hud('still here')") == nil)
        #expect(host.huds.last?.0 == "still here")
    }

    @Test("The frontmost app is read at each run")
    func frontmost() {
        let host = RecordingHost()
        let engine = ScriptEngine(host: host)
        host.frontmostApp = "us.zoom.xos"
        engine.run("tapboard.hud(tapboard.app)")
        host.frontmostApp = nil
        engine.run("tapboard.hud(String(tapboard.app))")
        #expect(host.huds.map(\.0) == ["us.zoom.xos", "null"])
    }

    @Test("Levels, MIDI, the profile and the zone")
    func moreAPI() {
        let host = RecordingHost()
        let engine = ScriptEngine(host: host)
        let error = engine.run("""
        tapboard.setLevel("volume", tapboard.level("volume") + 0.25);
        if (tapboard.level("brightness") === null) tapboard.hud("no brightness");
        tapboard.midi(20, 64); tapboard.midi(21, 200);
        tapboard.hud(tapboard.profile + " " + tapboard.zone);
        """)
        #expect(error == nil)
        #expect(host.levels[.volume] == 0.5)
        #expect(host.midiSent == [[20, 64, 1]])
        #expect(host.huds.map(\.0) == ["no brightness", "Resolve corner.topLeft"])
    }

    @Test("A script that never ends is stopped")
    func timeLimit() {
        let host = RecordingHost()
        let engine = ScriptEngine(host: host)
        #expect(engine.isTimeLimited)
        let start = Date()
        let error = engine.run("while (true) {}")
        #expect(Date().timeIntervalSince(start) < 2)
        #expect(error != nil)
        #expect(engine.run("tapboard.hud('after')") == nil)
        #expect(host.huds.last?.0 == "after")
    }
}
