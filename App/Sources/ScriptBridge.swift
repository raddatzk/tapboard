import os
import Scripting
import TapboardCore

/// Connects the script engine to the running app: actions through the runner, the HUD, haptics.
@MainActor
final class ScriptBridge: ScriptHost {
    weak var engine: EdgeEngine?
    private let log = Logger(subsystem: "me.raddatz.tapboard", category: "scripts")

    init(engine: EdgeEngine) {
        self.engine = engine
    }

    func run(_ action: Action) { engine?.runFromScript(action) }
    func showHUD(_ text: String, symbol: String?) { engine?.showFromScript(text, symbol: symbol) }
    func haptic(strong: Bool) { engine?.hapticFromScript(strong: strong) }
    var frontmostApp: String? { engine?.profiles.frontmostBundleID }
    func log(_ message: String) {
        log.info("\(message, privacy: .public)")
        engine?.addScriptLog(message)
    }
    func level(_ level: Level) -> Double? { engine?.levelFromScript(level) }
    func setLevel(_ level: Level, to value: Double) { engine?.setLevelFromScript(level, to: value) }
    func midi(controller: Int, value: Int, channel: Int) { engine?.midiSender?(controller, channel, value) }
    var profileName: String? { engine?.activeProfile?.name }
    var trigger: String? { engine?.lastTrigger }
}
