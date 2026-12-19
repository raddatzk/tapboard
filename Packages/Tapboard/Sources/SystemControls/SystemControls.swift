import AppKit
import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation
import IOKit
import ObjectiveC

/// A system setting with a level from 0 to 1 that an edge slider can drive.
///
/// Brightness and keyboard light have no public API; they go through private frameworks
/// (DisplayServices, CoreBrightness), loaded with `dlopen`, and this module is the only place that
/// touches them (CONCEPT.md "Architecture", "Risks"). Everything fails soft: a control whose API is
/// missing reports `nil` and ignores writes.
@MainActor
public protocol LevelControl: AnyObject {
    var name: String { get }
    /// The current level, or nil if the control is unavailable.
    func read() -> Double?
    func write(_ level: Double)
}

// MARK: - Volume

/// Output volume of the default output device (CoreAudio, public API). Level 0 mutes, any other
/// level unmutes, like the volume keys.
@MainActor
public final class VolumeControl: LevelControl {
    public let name = String(localized: "Volume")

    public init() {}

    public func read() -> Double? {
        guard let device = Self.defaultOutputDevice() else { return nil }
        if Self.get(device, kAudioDevicePropertyMute, as: UInt32.self) == 1 { return 0 }
        return Self.get(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, as: Float32.self).map(Double.init)
    }

    public func write(_ level: Double) {
        guard let device = Self.defaultOutputDevice() else { return }
        let level = min(max(level, 0), 1)
        if level > 0 {
            Self.set(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, Float32(level))
        }
        Self.set(device, kAudioDevicePropertyMute, UInt32(level == 0 ? 1 : 0))
    }

    private static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    fileprivate static func defaultOutputDevice() -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    fileprivate static func get<T: BitwiseCopyable>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, as: T.Type) -> T? {
        var address = address(selector)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var size = UInt32(MemoryLayout<T>.size)
        let value = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<T>.size, alignment: MemoryLayout<T>.alignment)
        defer { value.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, value) == noErr else { return nil }
        return value.load(as: T.self)
    }

    fileprivate static func set<T: BitwiseCopyable>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: T) {
        var address = address(selector)
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return }
        var value = value
        _ = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value)
    }
}

// MARK: - Display brightness

/// Brightness of the display the pointer is on: the built-in display through the private
/// DisplayServices, an external one through DDC/CI (`DDC`). Without a pointer on an external
/// display, or without DDC, the built-in display.
@MainActor
public final class BrightnessControl: LevelControl {
    public let name = String(localized: "Brightness")

    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private let getBrightness: Get?
    private let setBrightness: Set?
    private let ddc = DDC.shared

    public init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
        getBrightness = dlsym(handle, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: Get.self) }
        setBrightness = dlsym(handle, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Set.self) }
    }

    /// Whether the slider drives an external display through DDC right now.
    public var isExternal: Bool { Self.pointerDisplay().map { CGDisplayIsBuiltin($0) == 0 } == true && ddc.isAvailable }

    public func read() -> Double? {
        if isExternal, let level = ddc.brightness() { return level }
        guard let getBrightness, let display = Self.builtInDisplay() else { return nil }
        var level = Float(0)
        return getBrightness(display, &level) == 0 ? Double(level) : nil
    }

    public func write(_ level: Double) {
        let level = min(max(level, 0), 1)
        if isExternal {
            ddc.setBrightness(level)
            return
        }
        guard let setBrightness, let display = Self.builtInDisplay() else { return }
        _ = setBrightness(display, Float(level))
    }

    private static func builtInDisplay() -> CGDirectDisplayID? {
        var count = UInt32(0)
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.first { CGDisplayIsBuiltin($0) != 0 }
    }

    private static func pointerDisplay() -> CGDirectDisplayID? {
        guard let location = CGEvent(source: nil)?.location else { return nil }
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        return CGGetDisplaysWithPoint(location, 1, &display, &count) == .success && count > 0 ? display : nil
    }
}

// MARK: - DDC

/// Brightness of external displays over DDC/CI (VCP code 0x10), through the private IOAVService
/// calls in IOKit on Apple silicon, the way MonitorControl and m1ddc do it. Checked on a Samsung
/// C34J79x over USB-C (19 Dec 2026): reads reply in one try, a write of the same value is accepted.
/// Every external display gets the same level: matching a DDC service to a screen needs EDID
/// parsing, left for later. I²C is slow (a read waits 50 ms), so all traffic runs on its own queue;
/// the level is cached, and only the latest write is sent.
@MainActor
public final class DDC {
    public static let shared = DDC()

    private let bus = Bus()
    private var cached: Double?
    private var lastRefresh = 0.0

    public var isAvailable: Bool { bus.isAvailable }

    /// The cached level, refreshed in the background (a slider starts from it).
    public func brightness() -> Double? {
        let now = ProcessInfo.processInfo.systemUptime
        if cached == nil || now - lastRefresh > 5 {
            lastRefresh = now
            if cached == nil {
                cached = bus.syncRead() // the first time, wait for it (≈ 50 ms)
            } else {
                bus.read { [weak self] level in
                    Task { @MainActor in if let level { self?.cached = level } }
                }
            }
        }
        return cached
    }

    public func setBrightness(_ level: Double) {
        cached = level
        lastRefresh = ProcessInfo.processInfo.systemUptime
        bus.write(level)
    }

    /// The I²C side, used only on its queue.
    private final class Bus: @unchecked Sendable {
        private typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
        private typealias Transfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
        private let queue = DispatchQueue(label: "me.raddatz.tapboard.ddc")
        private let create: Create?
        private let readI2C: Transfer?
        private let writeI2C: Transfer?
        private var services: [CFTypeRef] = []
        private var maximum: [Int] = []
        private var pending: Double?
        private let lock = NSLock()
        let isAvailable: Bool

        init() {
            let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
            create = dlsym(handle, "IOAVServiceCreateWithService").map { unsafeBitCast($0, to: Create.self) }
            readI2C = dlsym(handle, "IOAVServiceReadI2C").map { unsafeBitCast($0, to: Transfer.self) }
            writeI2C = dlsym(handle, "IOAVServiceWriteI2C").map { unsafeBitCast($0, to: Transfer.self) }
            var found: [CFTypeRef] = []
            if let create {
                var iterator: io_iterator_t = 0
                if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS {
                    var service = IOIteratorNext(iterator)
                    while service != 0 {
                        let location = IORegistryEntryCreateCFProperty(service, "Location" as CFString, kCFAllocatorDefault, 0)?
                            .takeRetainedValue() as? String
                        if location == "External", let av = create(kCFAllocatorDefault, service)?.takeRetainedValue() {
                            found.append(av)
                        }
                        IOObjectRelease(service)
                        service = IOIteratorNext(iterator)
                    }
                    IOObjectRelease(iterator)
                }
            }
            services = found
            maximum = Array(repeating: 100, count: found.count)
            isAvailable = !found.isEmpty && readI2C != nil && writeI2C != nil
        }

        func syncRead() -> Double? { queue.sync { readNow() } }

        func read(_ done: @escaping @Sendable (Double?) -> Void) {
            queue.async { done(self.readNow()) }
        }

        func write(_ level: Double) {
            lock.withLock { pending = level }
            queue.async {
                guard let level = self.lock.withLock({ () -> Double? in defer { self.pending = nil }; return self.pending }) else { return }
                for (i, service) in self.services.enumerated() {
                    let value = Int((level * Double(self.maximum[i])).rounded())
                    var packet: [UInt8] = [0x84, 0x03, 0x10, UInt8(value >> 8), UInt8(value & 0xFF), 0]
                    packet[5] = Self.checksum(packet[0...4])
                    _ = self.writeI2C?(service, 0x37, 0x51, &packet, UInt32(packet.count))
                }
            }
        }

        /// VCP 0x10 of the first display: request, wait, reply `6e 88 02 result 10 type maxH maxL curH curL chk`.
        private func readNow() -> Double? {
            guard let readI2C, let writeI2C else { return nil }
            for (i, service) in services.enumerated() {
                for _ in 0..<3 {
                    var request: [UInt8] = [0x82, 0x01, 0x10, 0]
                    request[3] = Self.checksum(request[0...2])
                    guard writeI2C(service, 0x37, 0x51, &request, UInt32(request.count)) == kIOReturnSuccess else { continue }
                    usleep(50_000)
                    var reply = [UInt8](repeating: 0, count: 11)
                    guard readI2C(service, 0x37, 0x51, &reply, UInt32(reply.count)) == kIOReturnSuccess,
                          reply[2] == 0x02, reply[3] == 0x00, reply[4] == 0x10 else { continue }
                    let max = Int(reply[6]) << 8 | Int(reply[7]), current = Int(reply[8]) << 8 | Int(reply[9])
                    guard max > 0 else { continue }
                    maximum[i] = max
                    return min(1, Double(current) / Double(max))
                }
            }
            return nil
        }

        private static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt8 {
            bytes.reduce(UInt8(0x6E ^ 0x51)) { $0 ^ $1 }
        }
    }
}

// MARK: - Keyboard light

/// Keyboard backlight (private CoreBrightness `KeyboardBrightnessClient`).
@MainActor
public final class KeyboardLightControl: LevelControl {
    public let name = String(localized: "Keyboard light")

    private let client: NSObject?
    private let keyboardID: UInt64?

    public init() {
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)
        let client = (NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type)?.init()
        self.client = client
        let ids = client.flatMap { client -> [NSNumber]? in
            let selector = NSSelectorFromString("copyKeyboardBacklightIDs")
            guard client.responds(to: selector) else { return nil }
            return client.perform(selector)?.takeRetainedValue() as? [NSNumber]
        }
        keyboardID = ids?.first?.uint64Value
    }

    public func read() -> Double? {
        typealias Get = @convention(c) (NSObject, Selector, UInt64) -> Float
        let selector = NSSelectorFromString("brightnessForKeyboard:")
        guard let client, let keyboardID, let method = Self.implementation(of: selector, in: client) else { return nil }
        return Double(unsafeBitCast(method, to: Get.self)(client, selector, keyboardID))
    }

    public func write(_ level: Double) {
        typealias Set = @convention(c) (NSObject, Selector, Float, UInt64) -> Bool
        let selector = NSSelectorFromString("setBrightness:forKeyboard:")
        guard let client, let keyboardID, let method = Self.implementation(of: selector, in: client) else { return }
        _ = unsafeBitCast(method, to: Set.self)(client, selector, Float(min(max(level, 0), 1)), keyboardID)
    }

    private static func implementation(of selector: Selector, in object: NSObject) -> IMP? {
        guard object.responds(to: selector) else { return nil }
        return object.method(for: selector)
    }
}

// MARK: - Mute

extension VolumeControl {
    public var isMuted: Bool? {
        Self.defaultOutputDevice().flatMap { Self.get($0, kAudioDevicePropertyMute, as: UInt32.self) }.map { $0 != 0 }
    }

    /// Toggles mute; returns the new state, or nil if the device can't be muted.
    @discardableResult
    public func toggleMute() -> Bool? {
        guard let device = Self.defaultOutputDevice(), let muted = isMuted else { return nil }
        Self.set(device, kAudioDevicePropertyMute, UInt32(muted ? 0 : 1))
        return isMuted
    }
}

// MARK: - Media keys

/// Play/pause, next and previous for whatever is playing. First through MediaRemote (private), the
/// way Control Center and the media keys reach the app that plays; the Apple TV app ignored
/// synthesized key events (field log, 19 Dec 2026). If MediaRemote is missing or refuses, the
/// keyboard's media key as a system-defined event (CONCEPT.md "Architecture").
public enum MediaKey: Int32, Sendable {
    // NX_KEYTYPE_* from IOKit/hidsystem/ev_keymap.h
    case playPause = 16
    case next = 17
    case previous = 18

    /// MRMediaRemoteCommand: kMRTogglePlayPause, kMRNextTrack, kMRPreviousTrack.
    private var remoteCommand: UInt32 {
        switch self {
        case .playPause: 2
        case .next: 4
        case .previous: 5
        }
    }

    /// Sends the command; returns how ("MediaRemote" or "key event"), for the log.
    @MainActor
    @discardableResult
    public func press() -> String {
        if let send = MediaRemote.send, send(remoteCommand, nil) { return "MediaRemote" }
        postKey()
        return "key event"
    }

    @MainActor
    private func postKey() {
        for down in [true, false] {
            let state: Int = down ? 0xA : 0xB
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                           modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                           timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                           data1: Int(rawValue) << 16 | state << 8, data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

/// The private MediaRemote framework, looked up at run time; nil where it is missing.
enum MediaRemote {
    typealias SendCommand = @convention(c) (UInt32, CFDictionary?) -> Bool

    nonisolated(unsafe) static let send: SendCommand? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
              let symbol = dlsym(handle, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(symbol, to: SendCommand.self)
    }()
}
