import Foundation
import IOKit

/// Calls `onChange` when a multitouch device appears or disappears (a Magic Trackpad connected,
/// switched off, or its battery ran out). Public IOKit notifications on `AppleMultitouchDevice`,
/// the class the built-in trackpad has in the IORegistry too. Bursts are coalesced: a Bluetooth
/// trackpad registers several services at once.
@MainActor
public final class DeviceWatcher {
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var pending: Task<Void, Never>?
    private let onChange: @MainActor () -> Void

    public init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
    }

    public func start() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        let context = Unmanaged.passUnretained(self).toOpaque()
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let status = IOServiceAddMatchingNotification(port, type, IOServiceMatching("AppleMultitouchDevice"),
                                                          deviceCallback, context, &iterator)
            guard status == KERN_SUCCESS else { continue }
            Self.drain(iterator) // arms the notification; the devices present now are not a change
            iterators.append(iterator)
        }
    }

    public func stop() {
        pending?.cancel()
        iterators.forEach { IOObjectRelease($0) }
        iterators = []
        if let port { IONotificationPortDestroy(port) }
        port = nil
    }

    fileprivate func changed(_ iterator: io_iterator_t) {
        Self.drain(iterator)
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            self?.onChange()
        }
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }
}

private let deviceCallback: IOServiceMatchingCallback = { context, iterator in
    guard let context else { return }
    let watcher = Unmanaged<DeviceWatcher>.fromOpaque(context).takeUnretainedValue()
    MainActor.assumeIsolated { watcher.changed(iterator) } // the port's source is on the main run loop
}
