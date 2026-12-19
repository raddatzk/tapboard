import CoreMIDI
import Foundation

/// A virtual MIDI source named "tapboard" (CONCEPT.md v0.4): music apps see it like a hardware
/// controller and can MIDI-learn its control changes. Created on first use.
public final class MIDIOutput: @unchecked Sendable {
    public static let shared = MIDIOutput()

    public enum MIDIError: Error { case client(OSStatus), source(OSStatus) }

    private let lock = NSLock()
    private var client = MIDIClientRef()
    private var source = MIDIEndpointRef()

    public init() {}

    /// The source endpoint, created if needed.
    public func endpoint(name: String = "tapboard") throws -> MIDIEndpointRef {
        try lock.withLock {
            if source != 0 { return source }
            if client == 0 {
                let status = MIDIClientCreateWithBlock("tapboard" as CFString, &client, nil)
                guard status == noErr else { throw MIDIError.client(status) }
            }
            let status = MIDISourceCreateWithProtocol(client, name as CFString, ._1_0, &source)
            guard status == noErr else { throw MIDIError.source(status) }
            return source
        }
    }

    /// Sends a control change. `channel` is 1–16, `controller` and `value` 0–127.
    public func controlChange(controller: Int, value: Int, channel: Int) throws {
        let source = try endpoint()
        var list = MIDIEventList()
        let packet = MIDIEventListInit(&list, ._1_0)
        var word = Self.controlChangeWord(controller: controller, value: value, channel: channel)
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, 1, &word)
        MIDIReceivedEventList(source, &list)
    }

    /// A MIDI 1.0 channel voice message as a Universal MIDI Packet (message type 2, group 0).
    public static func controlChangeWord(controller: Int, value: Int, channel: Int) -> UInt32 {
        let status = UInt32(0xB0 | (min(max(channel, 1), 16) - 1))
        return 0x2000_0000 | status << 16 | UInt32(min(max(controller, 0), 127)) << 8 | UInt32(min(max(value, 0), 127))
    }
}
