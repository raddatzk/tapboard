import Darwin
import Foundation
import JavaScriptCore
import TapboardCore

/// What a script can do: the app implements it, tests record it.
@MainActor
public protocol ScriptHost: AnyObject {
    func run(_ action: Action)
    func showHUD(_ text: String, symbol: String?)
    func haptic(strong: Bool)
    var frontmostApp: String? { get }
    func log(_ message: String)
    /// A system level, 0…1 (nil: unavailable or unknown).
    func level(_ level: Level) -> Double?
    func setLevel(_ level: Level, to value: Double)
    /// A MIDI control change on the "tapboard" source.
    func midi(controller: Int, value: Int, channel: Int)
    /// The profile in use, nil for the Layout tab.
    var profileName: String? { get }
    /// The zone that ran the script: `right`, `corner.topLeft`, `grid`.
    var trigger: String? { get }
}

extension ScriptHost {
    public func level(_ level: Level) -> Double? { nil }
    public func setLevel(_ level: Level, to value: Double) {}
    public func midi(controller: Int, value: Int, channel: Int) {}
    public var profileName: String? { nil }
    public var trigger: String? { nil }
}

/// Runs `{ js: … }` actions (CONCEPT.md "Scripted actions") in one JavaScriptCore context, so
/// `tapboard.state` survives between runs. The API:
///
///     tapboard.run("mute")                 // a built-in, or an action object: { shortcut: "Focus" }
///     tapboard.key("cmd+shift+4")          // false if the key is unknown
///     tapboard.hud("Saved", "checkmark")   // text and an optional SF Symbol
///     tapboard.haptic("tick" | "strong")
///     tapboard.app                         // bundle identifier of the frontmost app
///     tapboard.state                       // an object kept between runs
///     tapboard.log("…")                    // and console.log
///     tapboard.level("volume")             // 0…1, or null; also brightness, keyboardLight
///     tapboard.setLevel("volume", 0.5)
///     tapboard.midi(20, 64)                // controller, value 0–127, channel 1–16 (default 1)
///     tapboard.profile, tapboard.zone      // the profile in use and the zone that ran the script
///
/// A script that runs longer than `timeLimit` is stopped (a loop that never ends would otherwise
/// freeze tapboard: scripts run on the main thread).
@MainActor
public final class ScriptEngine {
    /// Seconds a single run may take.
    public static let timeLimit = 0.5
    private let context: JSContext
    private weak var host: (any ScriptHost)?
    private var lastError: String?

    public init(host: any ScriptHost) {
        self.host = host
        context = JSContext()
        context.name = "tapboard"
        context.exceptionHandler = { [weak self] _, exception in
            let line = exception?.objectForKeyedSubscript("line")?.toInt32() ?? 0
            let message = "\(exception?.toString() ?? "error") (line \(line))"
            MainActor.assumeIsolated { self?.lastError = message }
        }
        isTimeLimited = Self.setTimeLimit(context, seconds: Self.timeLimit)
        install()
    }

    /// Whether runaway scripts are stopped (the call is private JavaScriptCore API; without it they aren't).
    public private(set) var isTimeLimited = false

    /// `JSContextGroupSetExecutionTimeLimit` from JSContextRefPrivate.h: public JavaScriptCore has no
    /// time limit. Looked up at run time so a missing symbol only loses the limit. With a NULL
    /// callback the script is terminated when the limit is reached.
    private static func setTimeLimit(_ context: JSContext, seconds: Double) -> Bool {
        typealias SetLimit = @convention(c) (JSContextGroupRef?, Double, UnsafeRawPointer?, UnsafeMutableRawPointer?) -> Void
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit"),
              let global = context.jsGlobalContextRef else { return false }
        let setLimit = unsafeBitCast(symbol, to: SetLimit.self)
        setLimit(JSContextGetGroup(global), seconds, nil, nil)
        return true
    }

    /// Runs a script; returns the error message if it threw.
    @discardableResult
    public func run(_ source: String) -> String? {
        lastError = nil
        let api = context.objectForKeyedSubscript("tapboard")
        api?.setObject(host?.frontmostApp ?? NSNull(), forKeyedSubscript: "app" as NSString)
        api?.setObject(host?.profileName ?? NSNull(), forKeyedSubscript: "profile" as NSString)
        api?.setObject(host?.trigger ?? NSNull(), forKeyedSubscript: "zone" as NSString)
        let start = ProcessInfo.processInfo.systemUptime
        context.evaluateScript(source)
        if lastError == nil, isTimeLimited, ProcessInfo.processInfo.systemUptime - start >= Self.timeLimit {
            // A terminated script reports no exception.
            lastError = "stopped after \(Self.timeLimit) s"
        }
        if let lastError { host?.log("script error: \(lastError)") }
        return lastError
    }

    private func install() {
        let api = JSValue(newObjectIn: context)!
        api.setObject(JSValue(newObjectIn: context), forKeyedSubscript: "state" as NSString)

        let run: @convention(block) (JSValue) -> Bool = { [weak self] value in
            MainActor.assumeIsolated {
                guard let action = Self.action(from: value) else {
                    self?.host?.log("tapboard.run: unknown action \(value.toString() ?? "")")
                    return false
                }
                self?.host?.run(action)
                return true
            }
        }
        let key: @convention(block) (String) -> Bool = { [weak self] text in
            MainActor.assumeIsolated {
                guard let combo = KeyCombo(text) else { return false }
                self?.host?.run(.key(combo))
                return true
            }
        }
        let hud: @convention(block) (String, JSValue) -> Void = { [weak self] text, symbol in
            MainActor.assumeIsolated {
                self?.host?.showHUD(text, symbol: symbol.isString ? symbol.toString() : nil)
            }
        }
        let haptic: @convention(block) (JSValue) -> Void = { [weak self] kind in
            MainActor.assumeIsolated { self?.host?.haptic(strong: kind.toString() == "strong") }
        }
        let log: @convention(block) () -> Void = { [weak self] in
            let parts = (JSContext.currentArguments() as? [JSValue] ?? []).map { $0.toString() ?? "" }
            MainActor.assumeIsolated { self?.host?.log(parts.joined(separator: " ")) }
        }
        let level: @convention(block) (String) -> JSValue = { [weak self] name in
            let value: Double? = MainActor.assumeIsolated {
                Level(scriptName: name).flatMap { self?.host?.level($0) }
            }
            let context = JSContext.current()
            return value.map { JSValue(double: $0, in: context) } ?? JSValue(nullIn: context)
        }
        let setLevel: @convention(block) (String, Double) -> Bool = { [weak self] name, value in
            MainActor.assumeIsolated {
                guard let level = Level(scriptName: name), value.isFinite else { return false }
                self?.host?.setLevel(level, to: min(max(value, 0), 1))
                return true
            }
        }
        let midi: @convention(block) (Int, Int, JSValue) -> Bool = { [weak self] controller, value, channel in
            MainActor.assumeIsolated {
                let channel = channel.isNumber ? Int(channel.toInt32()) : 1
                guard (0...127).contains(controller), (0...127).contains(value), (1...16).contains(channel) else { return false }
                self?.host?.midi(controller: controller, value: value, channel: channel)
                return true
            }
        }
        api.setObject(level, forKeyedSubscript: "level" as NSString)
        api.setObject(setLevel, forKeyedSubscript: "setLevel" as NSString)
        api.setObject(midi, forKeyedSubscript: "midi" as NSString)
        api.setObject(run, forKeyedSubscript: "run" as NSString)
        api.setObject(key, forKeyedSubscript: "key" as NSString)
        api.setObject(hud, forKeyedSubscript: "hud" as NSString)
        api.setObject(haptic, forKeyedSubscript: "haptic" as NSString)
        api.setObject(log, forKeyedSubscript: "log" as NSString)
        context.setObject(api, forKeyedSubscript: "tapboard" as NSString)
        let console = JSValue(newObjectIn: context)!
        console.setObject(log, forKeyedSubscript: "log" as NSString)
        context.setObject(console, forKeyedSubscript: "console" as NSString)
    }

    private static func action(from value: JSValue) -> Action? {
        if value.isString, let text = value.toString() { return Action(profileValue: text) }
        guard value.isObject, let dictionary = value.toDictionary() else { return nil }
        var map: [String: Any] = [:]
        for (key, item) in dictionary { map["\(key)"] = item }
        return Action(profileValue: map)
    }
}

extension Level {
    /// `volume`, `brightness`, `keyboardLight` (any case).
    init?(scriptName: String) {
        guard let level = Level.allCases.first(where: { $0.rawValue.lowercased() == scriptName.lowercased() }) else { return nil }
        self = level
    }
}
