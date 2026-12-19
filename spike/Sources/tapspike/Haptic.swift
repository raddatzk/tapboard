import AppKit
import CMultitouch

func commandHaptic() {
    let mode = arguments.count > 1 && !arguments[1].hasPrefix("--") ? arguments[1] : "both"
    let interval = doubleOption("--interval", 1.2)
    if mode == "public" || mode == "both" { hapticPublic(interval: interval) }
    if mode == "actuator" || mode == "both" { hapticActuator(interval: interval) }
    if mode == "compare" { hapticCompare() }
    if mode == "blind" { hapticBlind() }
}

/// Blind A/B: default arguments vs one variant, in random order, each variant twice.
/// The person only says which of the two pulses was stronger; the mapping is printed afterwards.
func hapticBlind() {
    let id = Int32(intOption("--ids", 6))
    let variants: [(name: String, a2: Float, a3: Float)] = [
        ("arg2=1", 1, 0), ("arg2=2", 2, 0), ("arg2=5", 5, 0), ("arg3=0.5", 0, 0.5), ("arg3=2", 0, 2),
    ]
    guard let device = selectedDevices().first(where: \.builtIn) ?? selectedDevices().first,
          let actuator = mt_actuator_create(device.id), mt_actuator_open(actuator) == 0 else {
        fatal("could not open the actuator")
    }
    var trials = (variants + variants).shuffled().map { ($0, Bool.random()) } // true: variant plays first
    print("\n== blind A/B, id \(id): two pulses per trial, '1' and '2', order random.")
    print("Finger resting lightly. Answer 1 (first stronger), 2 (second stronger), = (same), r (again). Starting in 3 s.")
    pause(3)
    var results: [String] = []
    for (n, trial) in trials.enumerated() {
        let (variant, variantFirst) = trial
        var answer = "r"
        while answer == "r" {
            for slot in 1...2 {
                let isVariant = (slot == 1) == variantFirst
                print("trial \(n + 1)/\(trials.count): pulse \(slot) …"); fflush(stdout)
                pause(0.8)
                _ = mt_actuator_actuate(actuator, id, 0, isVariant ? variant.a2 : 0, isVariant ? variant.a3 : 0)
                pause(0.7)
            }
            answer = ask("trial \(n + 1): 1 / 2 / = / r?") ?? ""
        }
        let verdict: String
        switch answer {
        case "1": verdict = variantFirst ? "variant stronger" : "variant weaker"
        case "2": verdict = variantFirst ? "variant weaker" : "variant stronger"
        case "=": verdict = "same"
        default: verdict = "answer '\(answer)'"
        }
        results.append("\(variant.name): \(verdict)")
    }
    trials.removeAll()
    _ = mt_actuator_close(actuator)
    print("\n--- blind results (variant vs default arguments) ---")
    for r in results.sorted() { print("  \(r)") }
}

/// A/B: the same actuation id with default arguments (A) and with one argument changed (B).
/// Finds out whether the three undocumented arguments of MTActuatorActuate control strength.
func hapticCompare() {
    let ids = intList(option("--ids") ?? "6")
    let variants: [(UInt32, Float, Float)] = [
        (0, 0, 0.5), (0, 0, 1), (0, 0, 2), (0, 0, 5),
        (0, 0.5, 0), (0, 1, 0), (0, 2, 0), (0, 5, 0),
        (1, 0, 0), (2, 0, 0),
    ]
    guard let device = selectedDevices().first(where: \.builtIn) ?? selectedDevices().first,
          let actuator = mt_actuator_create(device.id), mt_actuator_open(actuator) == 0 else {
        fatal("could not open the actuator")
    }
    print("\n== A/B: A = default arguments, B = one argument changed")
    print("Rest one finger lightly on the trackpad. Answer: + (B stronger), - (B weaker), = (same),")
    print("0 (B not felt), r (play the pair again), or a few words. Starting in 3 s.")
    pause(3)
    for id in ids {
        for (a1, a2, a3) in variants {
            var answer = "r"
            while answer == "r" {
                print(String(format: "id %d  A (0, 0, 0) …", id)); fflush(stdout)
                pause(0.8)
                _ = mt_actuator_actuate(actuator, Int32(id), 0, 0, 0)
                pause(1.0)
                print(String(format: "id %d  B (%u, %.1f, %.1f) …", id, a1, a2, a3)); fflush(stdout)
                pause(0.8)
                let status = mt_actuator_actuate(actuator, Int32(id), a1, a2, a3)
                if status != 0 { print("  B returned \(status)") }
                pause(0.3)
                answer = ask(String(format: "id %d B (%u, %.1f, %.1f) vs A: + / - / = / 0 / r?", id, a1, a2, a3)) ?? ""
            }
        }
    }
    _ = mt_actuator_close(actuator)
}

/// NSHapticFeedbackManager: the public API. Three patterns, three times each.
func hapticPublic(interval: Double) {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let performer = NSHapticFeedbackManager.defaultPerformer
    let patterns: [(String, NSHapticFeedbackManager.FeedbackPattern)] = [
        ("generic", .generic), ("alignment", .alignment), ("levelChange", .levelChange),
    ]
    print("\n== public API (NSHapticFeedbackManager)")
    print("First round: do NOT touch the trackpad. Second round: rest one finger lightly on it (no click).")
    for round in ["not touching", "finger resting"] {
        print("\n-- \(round): starting in 3 s"); pause(3)
        for (name, pattern) in patterns {
            for i in 1...3 {
                print("\(name) \(i)/3"); fflush(stdout)
                performer.perform(pattern, performanceTime: .now)
                pause(interval / 2)
            }
            ask("\(name), \(round): felt anything? (Return = nothing, or a few words)")
            pause(interval / 2)
        }
    }
}

/// MTActuatorActuate: the private actuator. Every actuation id in --ids, once each.
func hapticActuator(interval: Double) {
    let devices = selectedDevices()
    let ids = intList(option("--ids") ?? "1-16")
    let arg1 = UInt32(intOption("--arg1", 0))
    let arg2 = Float(doubleOption("--arg2", 0))
    let arg3 = Float(doubleOption("--arg3", 0))
    print("\n== private actuator (MTActuatorActuate), ids \(ids), args (\(arg1), \(arg2), \(arg3))")
    print("Rest one finger lightly on the trackpad (don't press) and keep it there.")
    print("Each id announces itself, pulses once a second later, then asks what you felt. Starting in 3 s.")
    pause(3)
    for device in devices {
        guard let actuator = mt_actuator_create(device.id) else { print("device \(device.index): no actuator"); continue }
        let open = mt_actuator_open(actuator)
        guard open == 0 else { print("device \(device.index): open failed (\(open))"); continue }
        for id in ids {
            if interactive {
                // Count in, pulse, ask; "r" repeats as often as wanted.
                var answer = "r"
                while answer == "r" {
                    print("id \(id): pulse in 1 s…"); fflush(stdout)
                    pause(1)
                    let status = mt_actuator_actuate(actuator, Int32(id), arg1, arg2, arg3)
                    if status != 0 { print("  actuate returned \(status)") }
                    pause(0.3)
                    answer = ask("id \(id): felt? (Return = nothing, r = repeat, or e.g. 'soft tick', 'strong click')") ?? ""
                }
            } else {
                let status = mt_actuator_actuate(actuator, Int32(id), arg1, arg2, arg3)
                print("device \(device.index) id \(id): \(status == 0 ? "ok" : "returned \(status)")"); fflush(stdout)
                pause(interval)
            }
        }
        _ = mt_actuator_close(actuator)
    }
}
