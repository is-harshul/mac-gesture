import Cocoa
import Carbon

// ============================================================================
// MARK: - Global Hot Keys
// ============================================================================
// Carbon's RegisterEventHotKey is still the only global-shortcut API that needs
// no Accessibility permission, and it reports releases too, which "hold to show
// the edge map" depends on.

/// A global shortcut, stored in Carbon terms so it can be registered as is.
struct HotKeyBinding: Codable, Equatable {
    var keyCode: UInt32          // virtual key code
    var carbonModifiers: UInt32  // cmdKey | optionKey | controlKey | shiftKey

    /// F13–F20, which formatShortcut doesn't name.
    private static let extraKeyNames: [Int: String] = [
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16",
        kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    private static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    var displayString: String {
        var flags: CGEventFlags = []
        if carbonModifiers & UInt32(controlKey) != 0 { flags.insert(.maskControl) }
        if carbonModifiers & UInt32(optionKey) != 0  { flags.insert(.maskAlternate) }
        if carbonModifiers & UInt32(shiftKey) != 0   { flags.insert(.maskShift) }
        if carbonModifiers & UInt32(cmdKey) != 0     { flags.insert(.maskCommand) }
        let code = Int(keyCode)
        let text = formatShortcut(keyCode: code, modifiers: flags)
        if let name = Self.extraKeyNames[code], text.hasSuffix("Key\(code)") {
            return String(text.dropLast("Key\(code)".count)) + name
        }
        return text
    }

    /// From a key-down NSEvent; nil unless it has at least one of ⌘ ⌃ ⌥, or is an F-key (F1–F20).
    /// Shift alone isn't enough: it would swallow ordinary typing system-wide.
    static func from(event: NSEvent) -> HotKeyBinding? {
        guard event.type == .keyDown else { return nil }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        if mods.contains(.command) { carbon |= UInt32(cmdKey) }
        if mods.contains(.option)  { carbon |= UInt32(optionKey) }
        if mods.contains(.control) { carbon |= UInt32(controlKey) }
        if mods.contains(.shift)   { carbon |= UInt32(shiftKey) }
        let hasPrimary = carbon & UInt32(cmdKey | optionKey | controlKey) != 0
        guard hasPrimary || functionKeys.contains(Int(event.keyCode)) else { return nil }
        return HotKeyBinding(keyCode: UInt32(event.keyCode), carbonModifiers: carbon)
    }
}

enum HotKeyID: String, CaseIterable {
    case pauseResume, edgeMap

    var title: String {
        switch self {
        case .pauseResume: return "Pause or resume"
        case .edgeMap:     return "Show the edge map"
        }
    }

    /// Carbon identifies hot keys by number; 1-based so 0 never means anything.
    fileprivate var number: UInt32 { UInt32((Self.allCases.firstIndex(of: self) ?? 0) + 1) }
    fileprivate static func from(number: UInt32) -> HotKeyID? {
        let index = Int(number) - 1
        return allCases.indices.contains(index) ? allCases[index] : nil
    }
}

final class HotKeys {
    static let shared = HotKeys()

    var onPress: ((HotKeyID) -> Void)?
    var onRelease: ((HotKeyID) -> Void)?

    fileprivate static let signature: OSType = 0x4D47_686B   // "MGhk"

    private var handlerRef: EventHandlerRef?
    private var registered: [HotKeyID: EventHotKeyRef] = [:]
    private var suspended = false

    private init() {}

    private func defaultsKey(_ id: HotKeyID) -> String { "hotkey_\(id.rawValue)" }

    func binding(for id: HotKeyID) -> HotKeyBinding? {
        guard let data = defaults.data(forKey: defaultsKey(id)) else { return nil }
        return try? JSONDecoder().decode(HotKeyBinding.self, from: data)
    }

    /// Saves and re-registers that id; nil removes it.
    func set(_ binding: HotKeyBinding?, for id: HotKeyID) {
        if let binding = binding, let data = try? JSONEncoder().encode(binding) {
            defaults.set(data, forKey: defaultsKey(id))
        } else {
            defaults.removeObject(forKey: defaultsKey(id))
        }
        unregister(id)
        if handlerRef != nil && !suspended { register(id) }
    }

    /// Installs the Carbon event handler once and registers saved bindings.
    func start() {
        guard handlerRef == nil else { return }
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(GetApplicationEventTarget(), hotKeyEventHandler,
                                         specs.count, &specs, nil, &handlerRef)
        guard status == noErr else {
            print("⚠️ Hot keys: could not install event handler (\(status))")
            handlerRef = nil
            return
        }
        if !suspended { HotKeyID.allCases.forEach(register) }
    }

    /// While recording a new shortcut in settings, existing hot keys must not fire: suspend unregisters all, resume re-registers.
    func suspend() {
        suspended = true
        HotKeyID.allCases.forEach(unregister)
    }

    func resume() {
        guard suspended else { return }
        suspended = false
        if handlerRef != nil { HotKeyID.allCases.forEach(register) }
    }

    private func register(_ id: HotKeyID) {
        guard registered[id] == nil, let binding = binding(for: id) else { return }
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id.number)
        let status = RegisterEventHotKey(binding.keyCode, binding.carbonModifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref = ref {
            registered[id] = ref
        } else {
            // Usually another app (or the system) already owns this shortcut.
            print("⚠️ Hot keys: \(binding.displayString) for \"\(id.title)\" is unavailable (\(status))")
        }
    }

    private func unregister(_ id: HotKeyID) {
        guard let ref = registered.removeValue(forKey: id) else { return }
        UnregisterEventHotKey(ref)
    }

    fileprivate func dispatch(_ id: HotKeyID, pressed: Bool) {
        let fire = { [weak self] in
            guard let self = self, !self.suspended else { return }
            if pressed { self.onPress?(id) } else { self.onRelease?(id) }
        }
        if Thread.isMainThread { fire() } else { DispatchQueue.main.async(execute: fire) }
    }
}

/// A plain function because Carbon takes a C function pointer, which can't capture.
private func hotKeyEventHandler(_ next: EventHandlerCallRef?, _ event: EventRef?,
                                _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event = event else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                   EventParamType(typeEventHotKeyID), nil,
                                   MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    guard status == noErr, hotKeyID.signature == HotKeys.signature,
          let id = HotKeyID.from(number: hotKeyID.id) else { return OSStatus(eventNotHandledErr) }
    HotKeys.shared.dispatch(id, pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
    return noErr
}
