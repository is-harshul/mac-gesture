// Portions adapted from Kinara (https://github.com/0x1p0/kinara), MIT License, Copyright (c) 2026 0x1p0.
import AppKit
import CoreAudio

/// One level an edge slider can drive. begin() runs on the main thread once per
/// slide; write() runs on LevelWriter's queue.
protocol LevelControl: AnyObject {
    var title: String { get }
    var symbolName: String { get }
    /// Chooses the device or display for one slide. Its current level 0...1, or nil when it cannot be controlled.
    func begin() -> Double?
    /// Background queue. Writes to the target chosen by begin(). false = failed.
    func write(_ value: Double) -> Bool
    /// True when the target chosen by begin() is no longer the right one.
    func targetChanged() -> Bool
}

// MARK: - Volume (Core Audio)

final class VolumeControl: LevelControl {
    static let shared = VolumeControl()
    let title = "Volume"
    let symbolName = "speaker.wave.2.fill"

    private let lock = NSLock()
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var elements: [UInt32] = []
    /// Read on the writer queue: set from the settings when a slide begins.
    private var mutesAtZero = true

    private func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput,
                         element: UInt32 = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private func defaultOutputDevice() -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    private func settable(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, element: UInt32) -> Bool {
        var addr = address(selector, element: element)
        guard AudioObjectHasProperty(device, &addr) else { return false }
        var ok: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &addr, &ok) == noErr && ok.boolValue
    }

    private func readVolume(_ device: AudioObjectID, element: UInt32) -> Double? {
        var addr = address(kAudioDevicePropertyVolumeScalar, element: element)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr, value.isFinite else { return nil }
        return Double(value)
    }

    private func stereoChannels(_ device: AudioObjectID) -> [UInt32] {
        var addr = address(kAudioDevicePropertyPreferredChannelsForStereo)
        var channels: [UInt32] = [1, 2]
        var size = UInt32(MemoryLayout<UInt32>.size * 2)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &channels) == noErr else { return [1, 2] }
        return channels
    }

    func begin() -> Double? {
        guard let id = defaultOutputDevice() else { return nil }
        var chosen: [UInt32] = []
        if settable(id, kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain) {
            chosen = [kAudioObjectPropertyElementMain]
        } else {
            chosen = stereoChannels(id).filter { settable(id, kAudioDevicePropertyVolumeScalar, element: $0) }
        }
        let levels = chosen.compactMap { readVolume(id, element: $0) }
        guard !chosen.isEmpty, levels.count == chosen.count else { return nil }
        let mutes = AppSettings.shared.muteAtZero
        lock.lock()
        device = id
        elements = chosen
        mutesAtZero = mutes
        lock.unlock()
        return min(1, max(0, levels.reduce(0, +) / Double(levels.count)))
    }

    func write(_ value: Double) -> Bool {
        lock.lock()
        let id = device, targets = elements, mutes = mutesAtZero
        lock.unlock()
        guard id != kAudioObjectUnknown, !targets.isEmpty, value.isFinite else { return false }
        var level = Float32(min(1, max(0, value)))
        var ok = true
        for element in targets {
            var addr = address(kAudioDevicePropertyVolumeScalar, element: element)
            ok = AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &level) == noErr && ok
        }
        // Raising the volume unmutes, as the volume keys do; reaching zero mutes, if asked.
        if (level > 0 || mutes), settable(id, kAudioDevicePropertyMute, element: kAudioObjectPropertyElementMain) {
            var addr = address(kAudioDevicePropertyMute)
            var muted: UInt32 = level > 0 ? 0 : 1
            _ = AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muted)
        }
        return ok
    }

    func targetChanged() -> Bool {
        lock.lock()
        let id = device
        lock.unlock()
        return defaultOutputDevice() != id
    }

    /// The default output device's persistent identifier, which keys its own limits.
    func deviceUID() -> String? {
        guard let id = defaultOutputDevice() else { return nil }
        var addr = address(kAudioDevicePropertyDeviceUID, scope: kAudioObjectPropertyScopeGlobal)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }

    /// The default output device's name, for the popover.
    func deviceName() -> String? {
        guard let id = defaultOutputDevice() else { return nil }
        var addr = address(kAudioObjectPropertyName, scope: kAudioObjectPropertyScopeGlobal)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr, let name else { return nil }
        return name.takeRetainedValue() as String
    }
}

// MARK: - Brightness (private DisplayServices, as Kinara and MonitorControl use it)

private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

private let displayServices: (get: GetBrightnessFn, set: SetBrightnessFn)? = {
    guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW | RTLD_LOCAL),
          let get = dlsym(handle, "DisplayServicesGetBrightness"),
          let set = dlsym(handle, "DisplayServicesSetBrightness") else { return nil }
    return (unsafeBitCast(get, to: GetBrightnessFn.self), unsafeBitCast(set, to: SetBrightnessFn.self))
}()

final class BrightnessControl: LevelControl {
    static let shared = BrightnessControl()
    let title = "Brightness"
    let symbolName = "sun.max.fill"

    private let lock = NSLock()
    private var display: CGDirectDisplayID?
    /// Extra dim: how far below `floor` the level sits, 0…kExtraDimSpan, per display.
    /// The panel stays at `floor` and the rest is a darker gamma.
    private var dims: [CGDirectDisplayID: Double] = [:]
    private var floor = 0.0

    private func read(_ id: CGDirectDisplayID) -> Double? {
        guard let api = displayServices else { return nil }
        var value: Float = 0
        guard api.get(id, &value) == 0, value.isFinite else { return nil }
        return min(1, max(0, Double(value)))
    }

    private func candidates() -> [CGDirectDisplayID] {
        var result: [CGDirectDisplayID] = []
        if AppSettings.shared.followPointer, let point = CGEvent(source: nil)?.location {
            var under = CGDirectDisplayID(0)
            var count: UInt32 = 0
            if CGGetDisplaysWithPoint(point, 1, &under, &count) == .success, count > 0 { result.append(under) }
        }
        var active = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        if CGGetActiveDisplayList(16, &active, &count) == .success {
            for id in active.prefix(Int(count)) where CGDisplayIsBuiltin(id) != 0 && !result.contains(id) { result.append(id) }
        }
        return result
    }

    func begin() -> Double? {
        let low = AppSettings.shared.brightnessLimits.range.lowerBound
        for id in candidates() {
            if let level = read(id) {
                lock.lock()
                display = id
                floor = low
                let dim = dims[id] ?? 0
                lock.unlock()
                return dim > 0 ? low - dim : level
            }
        }
        return nil
    }

    /// Main thread. Puts every display's gamma back, for "Extra dim" off and quit.
    func clearExtraDim() {
        lock.lock()
        let any = !dims.isEmpty
        dims.removeAll()
        lock.unlock()
        if any { CGDisplayRestoreColorSyncSettings() }
    }

    func write(_ value: Double) -> Bool {
        lock.lock()
        let id = display
        lock.unlock()
        guard let id, let api = displayServices, value.isFinite else { return false }
        lock.lock()
        let low = floor
        let wasDim = (dims[id] ?? 0) > 0
        let dim = value < low ? min(kExtraDimSpan, low - value) : 0
        dims[id] = dim > 0 ? dim : nil
        lock.unlock()
        if dim > 0 || wasDim {
            // Down to a quarter of the light at the bottom of the extra range.
            let scale = Float(1 - dim / kExtraDimSpan * 0.75)
            CGSetDisplayTransferByFormula(id, 0, scale, 1, 0, scale, 1, 0, scale, 1)
        }
        return api.set(id, Float(min(1, max(0, max(value, low))))) == 0
    }

    func targetChanged() -> Bool {
        lock.lock()
        let id = display
        lock.unlock()
        guard let id else { return true }
        return CGDisplayIsActive(id) == 0
    }

    /// The display chosen by the last begin(), for the popover.
    func displayName() -> String? {
        lock.lock()
        let id = display
        lock.unlock()
        guard let id else { return nil }
        if CGDisplayIsBuiltin(id) != 0 { return "Built-in display" }
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
        return screen?.localizedName ?? "Display"
    }
}

// MARK: - Writer

/// Latest value wins: a slow device never queues writes behind each other, and
/// Core Audio and DisplayServices stay off the main thread during a slide.
final class LevelWriter {
    static let shared = LevelWriter()
    private let queue = DispatchQueue(label: "MacGesture.levels", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: (value: Double, control: LevelControl)?
    private var inFlight = false

    /// Main thread. Queues the latest value; older unwritten values are dropped.
    func request(_ value: Double, on control: LevelControl) {
        lock.lock()
        pending = (value, control)
        let start = !inFlight
        inFlight = true
        lock.unlock()
        guard start else { return }
        queue.async { [weak self] in self?.drain() }
    }

    /// Main thread. Drops any value not yet written.
    func cancel() {
        lock.lock()
        pending = nil
        lock.unlock()
    }

    private func drain() {
        while true {
            lock.lock()
            guard let next = pending else {
                inFlight = false
                lock.unlock()
                return
            }
            pending = nil
            lock.unlock()
            _ = next.control.write(next.value)
        }
    }
}
