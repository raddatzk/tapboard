import CoreMIDI
import Foundation
import MIDIOut
import Testing

@Suite("MIDI output")
struct MIDIOutputTests {
    @Test("Control changes are packed as MIDI 1.0 universal packets")
    func packing() {
        #expect(MIDIOutput.controlChangeWord(controller: 7, value: 100, channel: 1) == 0x20B0_0764)
        #expect(MIDIOutput.controlChangeWord(controller: 74, value: 0, channel: 16) == 0x20BF_4A00)
        #expect(MIDIOutput.controlChangeWord(controller: 200, value: -3, channel: 0) == 0x20B0_7F00)
    }

    @Test("A client connected to the virtual source receives the control change")
    func roundTrip() async throws {
        let output = MIDIOutput()
        let source = try output.endpoint(name: "tapboard test \(UUID().uuidString.prefix(6))")
        let received = Received()
        var client = MIDIClientRef(), port = MIDIPortRef()
        #expect(MIDIClientCreateWithBlock("tapboard test client" as CFString, &client, nil) == noErr)
        let status = MIDIInputPortCreateWithProtocol(client, "in" as CFString, ._1_0, &port) { list, _ in
            let packets = list.unsafeSequence()
            for packet in packets {
                let words = MIDIEventPacket.WordCollection(packet)
                for word in words { received.append(word) }
            }
        }
        #expect(status == noErr)
        #expect(MIDIPortConnectSource(port, source, nil) == noErr)
        try await Task.sleep(for: .milliseconds(200))
        try output.controlChange(controller: 7, value: 100, channel: 1)
        for _ in 0..<20 where received.words.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(received.words == [0x20B0_0764])
        MIDIClientDispose(client)
    }
}

private final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UInt32] = []
    var words: [UInt32] { lock.withLock { storage } }
    func append(_ word: UInt32) { lock.withLock { storage.append(word) } }
}
