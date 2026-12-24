import Foundation
import IOKit

/// Restarts touch detection when a trackpad appears or goes away (a Magic
/// Trackpad connecting after launch, or reconnecting over Bluetooth). Without
/// this, a trackpad that was not present at launch is never picked up.
final class DeviceWatcher {
    static let shared = DeviceWatcher()

    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var pending: DispatchWorkItem?
    private var armed = false

    func start() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let callback: IOServiceMatchingCallback = { _, iterator in
            DeviceWatcher.shared.drain(iterator)
            DeviceWatcher.shared.changed()
        }
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            guard IOServiceAddMatchingNotification(port, type, IOServiceMatching("AppleMultitouchDevice"),
                                                   callback, nil, &iterator) == KERN_SUCCESS else { continue }
            // Arms the notification; devices already present are handled by the normal start.
            drain(iterator)
            iterators.append(iterator)
        }
        armed = true
    }

    private func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    /// Devices arrive in bursts and need a moment before they accept a callback.
    private func changed() {
        guard armed else { return }
        pending?.cancel()
        let work = DispatchWorkItem {
            print("🔌 Trackpad connected or removed, restarting touch detection")
            restartMonitoring()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }
}
