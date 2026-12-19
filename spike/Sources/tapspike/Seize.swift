import ApplicationServices
import CMultitouch
import Foundation
import IOKit.hid

// MARK: - hid

func property(_ device: IOHIDDevice, _ key: String) -> Any? { IOHIDDeviceGetProperty(device, key as CFString) }

func hidDevices() -> (IOHIDManager, [IOHIDDevice]) {
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(manager, nil)
    let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
    return (manager, Array(set))
}

func describe(_ d: IOHIDDevice) -> String {
    let product = property(d, kIOHIDProductKey) as? String ?? "?"
    let transport = property(d, kIOHIDTransportKey) as? String ?? "?"
    let page = property(d, kIOHIDPrimaryUsagePageKey) as? Int ?? -1
    let usage = property(d, kIOHIDPrimaryUsageKey) as? Int ?? -1
    let vendor = property(d, kIOHIDVendorIDKey) as? Int ?? 0
    let productID = property(d, kIOHIDProductIDKey) as? Int ?? 0
    return String(format: "%@ [%@] usage %d:%d (0x%X:0x%X) vendor=0x%X product=0x%X", product, transport, page, usage, page, usage, vendor, productID)
}

func commandHID() {
    let (_, devices) = hidDevices()
    let filter = option("--match")?.lowercased()
    for d in devices {
        let text = describe(d)
        if let filter, !text.lowercased().contains(filter) { continue }
        print(text)
    }
}

// MARK: - seize

/// Opens matching HID devices with kIOHIDOptionsTypeSeizeDevice for a few seconds and counts
/// multitouch frames meanwhile: does seizing stop the pointer, and do frames keep arriving?
func commandSeize() {
    let match = (option("--match") ?? "trackpad").lowercased()
    let usage = (option("--usage") ?? "1:2").split(separator: ":").compactMap { Int($0) }
    let duration = min(doubleOption("--seconds", 8), 15)
    let (_, all) = hidDevices()
    let targets = all.filter {
        describe($0).lowercased().contains(match)
            && property($0, kIOHIDPrimaryUsagePageKey) as? Int == usage.first
            && property($0, kIOHIDPrimaryUsageKey) as? Int == usage.last
    }
    guard !targets.isEmpty else { fatal("no HID device matches '\(match)' with usage \(usage)") }

    let mtDevices = allDevices()
    let counts = Locked([Int: Int]())
    startFrames(mtDevices) { device, touches, _, _, _ in
        guard !touches.isEmpty else { return }
        counts.with { $0[device, default: 0] += 1 }
    }

    print("Seizing for \(Int(duration)) s (auto-release, keyboard keeps working). Move the pointer and watch the frame counts.")
    for t in targets {
        let status = IOHIDDeviceOpen(t, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        print(String(format: "seize %@ -> 0x%08X%@", describe(t), status, status == kIOReturnSuccess ? " (ok)" : ""))
    }
    for second in 1...Int(duration) {
        pause(1)
        let snapshot = counts.with { c -> [Int: Int] in defer { c = [:] }; return c }
        print("t=\(second)s frames with touches: \(snapshot.isEmpty ? "none" : snapshot.map { "dev\($0.key)=\($0.value)" }.joined(separator: " "))")
    }
    for t in targets { IOHIDDeviceClose(t, IOOptionBits(kIOHIDOptionsTypeSeizeDevice)) }
    stopFrames(mtDevices)
    print("released. Did the pointer stop while seized? Did frames keep arriving?")
}

// MARK: - permissions

func commandPermissions() {
    func access(_ a: IOHIDAccessType) -> String {
        switch a {
        case kIOHIDAccessTypeGranted: return "granted"
        case kIOHIDAccessTypeDenied: return "denied"
        default: return "unknown"
        }
    }
    if flag("--request") {
        print("requesting Accessibility, Input Monitoring and post-event access…")
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        _ = CGRequestListenEventAccess()
        _ = CGRequestPostEventAccess()
    }
    print("Accessibility / Device Control (AXIsProcessTrusted): \(AXIsProcessTrusted())")
    print("Input Monitoring (CGPreflightListenEventAccess): \(CGPreflightListenEventAccess())")
    print("Input Monitoring (IOHIDCheckAccess listen): \(access(IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)))")
    print("Post events (CGPreflightPostEventAccess): \(CGPreflightPostEventAccess())")
    print("Note: for a command-line tool, macOS attributes these to the app that runs it (Terminal, iTerm, …).")
}
