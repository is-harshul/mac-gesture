import Cocoa
import SwiftUI
import Foundation
import Carbon.HIToolbox
import ServiceManagement

// ============================================================================
// MARK: - MultitouchSupport Framework Bridge
// ============================================================================

typealias MTContactCallbackFunction = @convention(c) (
    UnsafeMutableRawPointer,
    UnsafeMutableRawPointer,
    Int32,
    Double,
    Int32
) -> Void

private let mtFrameworkPath = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
let mtFramework: UnsafeMutableRawPointer? = dlopen(mtFrameworkPath, RTLD_LAZY)

let _MTDeviceCreateList: @convention(c) () -> CFArray = {
    guard let handle = mtFramework, let sym = dlsym(handle, "MTDeviceCreateList") else {
        fatalError("Cannot load MTDeviceCreateList")
    }
    return unsafeBitCast(sym, to: (@convention(c) () -> CFArray).self)
}()

private let _MTDeviceStart: @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32 = {
    guard let handle = mtFramework, let sym = dlsym(handle, "MTDeviceStart") else {
        fatalError("Cannot load MTDeviceStart")
    }
    return unsafeBitCast(sym, to: (@convention(c) (UnsafeMutableRawPointer, Int32) -> Int32).self)
}()

private let _MTDeviceStop: @convention(c) (UnsafeMutableRawPointer) -> Void = {
    guard let handle = mtFramework, let sym = dlsym(handle, "MTDeviceStop") else {
        fatalError("Cannot load MTDeviceStop")
    }
    return unsafeBitCast(sym, to: (@convention(c) (UnsafeMutableRawPointer) -> Void).self)
}()

private let _MTRegisterContactFrameCallback: @convention(c) (UnsafeMutableRawPointer, MTContactCallbackFunction) -> Void = {
    guard let handle = mtFramework, let sym = dlsym(handle, "MTRegisterContactFrameCallback") else {
        fatalError("Cannot load MTRegisterContactFrameCallback")
    }
    return unsafeBitCast(sym, to: (@convention(c) (UnsafeMutableRawPointer, MTContactCallbackFunction) -> Void).self)
}()

// Optional: absent on some systems, in which case devices are only stopped.
private let _MTUnregisterContactFrameCallback: (@convention(c) (UnsafeMutableRawPointer, MTContactCallbackFunction) -> Void)? = {
    guard let handle = mtFramework, let sym = dlsym(handle, "MTUnregisterContactFrameCallback") else { return nil }
    return unsafeBitCast(sym, to: (@convention(c) (UnsafeMutableRawPointer, MTContactCallbackFunction) -> Void).self)
}()

// ============================================================================
// MARK: - Action Definitions
// ============================================================================

enum TapAction: String, CaseIterable {
    case none             = "none"
    case middleClick      = "middle_click"
    case rightClick       = "right_click"
    case closeTab         = "close_tab"
    case newTab           = "new_tab"
    case reopenTab        = "reopen_tab"
    case refreshPage      = "refresh_page"
    case copySelection    = "copy"
    case pasteClipboard   = "paste"
    case undo             = "undo"
    case missionControl   = "mission_control"
    case launchpad        = "launchpad"
    case spotlight        = "spotlight"
    case appWindows       = "app_windows"
    case showDesktop      = "show_desktop"
    case toggleFullScreen = "toggle_full_screen"
    case minimizeWindow   = "minimize_window"
    case playPause        = "play_pause"
    case nextTrack        = "next_track"
    case previousTrack    = "previous_track"
    case muteToggle       = "mute"
    case lockScreen       = "lock_screen"
    case screenshotTools  = "screenshot_tools"
    case showEdgeMap      = "show_edge_map"
    case clipboardHistory = "clipboard_history"
    case ambientLight     = "ambient_light"
    case customShortcut   = "custom_shortcut"

    var displayName: String {
        switch self {
        case .none:           return "Disabled"
        case .middleClick:    return "Middle Click"
        case .rightClick:     return "Right Click"
        case .closeTab:       return "Close Tab  (⌘W)"
        case .newTab:         return "New Tab  (⌘T)"
        case .reopenTab:      return "Reopen Closed Tab  (⇧⌘T)"
        case .refreshPage:    return "Refresh Page  (⌘R)"
        case .copySelection:  return "Copy  (⌘C)"
        case .pasteClipboard: return "Paste  (⌘V)"
        case .undo:           return "Undo  (⌘Z)"
        case .missionControl: return "Mission Control"
        case .launchpad:      return "Launchpad / Apps"
        case .spotlight:      return "Spotlight  (⌘Space)"
        case .appWindows:     return "App Windows  (⌃↓)"
        case .showDesktop:    return "Show Desktop"
        case .toggleFullScreen: return "Toggle Full Screen  (⌃⌘F)"
        case .minimizeWindow: return "Minimize Window  (⌘M)"
        case .playPause:      return "Play / Pause"
        case .nextTrack:      return "Next Track"
        case .previousTrack:  return "Previous Track"
        case .muteToggle:     return "Mute / Unmute"
        case .lockScreen:     return "Lock Screen  (⌃⌘Q)"
        case .screenshotTools: return "Screenshot  (⇧⌘5)"
        case .showEdgeMap:    return "Show Edge Map"
        case .clipboardHistory: return "Clipboard History"
        case .ambientLight:   return "Ambient Light"
        case .customShortcut: return "Custom Shortcut"
        }
    }

    /// Short name for the edge map and the corner animation, without the shortcut.
    var shortName: String {
        switch self {
        case .closeTab: return "Close Tab"
        case .newTab: return "New Tab"
        case .reopenTab: return "Reopen Tab"
        case .refreshPage: return "Refresh"
        case .copySelection: return "Copy"
        case .pasteClipboard: return "Paste"
        case .undo: return "Undo"
        case .spotlight: return "Spotlight"
        case .appWindows: return "App Windows"
        case .toggleFullScreen: return "Full Screen"
        case .minimizeWindow: return "Minimize"
        case .lockScreen: return "Lock Screen"
        case .screenshotTools: return "Screenshot"
        case .launchpad: return "Apps"
        default: return displayName
        }
    }

    var symbolName: String {
        switch self {
        case .none: return "circle.slash"
        case .middleClick: return "computermouse"
        case .rightClick: return "contextualmenu.and.cursorarrow"
        case .closeTab: return "xmark.square"
        case .newTab: return "plus.square.on.square"
        case .reopenTab: return "arrow.uturn.backward.square"
        case .refreshPage: return "arrow.clockwise"
        case .copySelection: return "doc.on.doc"
        case .pasteClipboard: return "doc.on.clipboard"
        case .undo: return "arrow.uturn.backward"
        case .missionControl: return "rectangle.3.group"
        case .launchpad: return "square.grid.3x3"
        case .spotlight: return "magnifyingglass"
        case .appWindows: return "rectangle.stack"
        case .showDesktop: return "menubar.dock.rectangle"
        case .toggleFullScreen: return "arrow.up.left.and.arrow.down.right"
        case .minimizeWindow: return "minus.square"
        case .playPause: return "playpause.fill"
        case .nextTrack: return "forward.fill"
        case .previousTrack: return "backward.fill"
        case .muteToggle: return "speaker.slash.fill"
        case .lockScreen: return "lock.fill"
        case .screenshotTools: return "camera.viewfinder"
        case .showEdgeMap: return "map"
        case .clipboardHistory: return "list.bullet.clipboard"
        case .ambientLight: return "sparkles"
        case .customShortcut: return "command"
        }
    }

    var category: String {
        switch self {
        case .none: return "Off"
        case .middleClick, .rightClick: return "Mouse"
        case .closeTab, .newTab, .reopenTab, .refreshPage: return "Browser"
        case .copySelection, .pasteClipboard, .undo: return "Edit"
        case .missionControl, .launchpad, .spotlight, .lockScreen, .screenshotTools, .showEdgeMap,
             .clipboardHistory, .ambientLight: return "System"
        case .appWindows, .showDesktop, .toggleFullScreen, .minimizeWindow: return "Window"
        case .playPause, .nextTrack, .previousTrack, .muteToggle: return "Media"
        case .customShortcut: return "Custom"
        }
    }

    var isEnabled: Bool { return self != .none }

    func execute() {
        guard self != .none else { return }
        switch self {
        case .none:             break
        case .middleClick:      simulateMiddleClick()
        case .rightClick:       simulateRightClick()
        case .closeTab:         simulateKeyCombo(key: kVK_ANSI_W, flags: .maskCommand)
        case .newTab:           simulateKeyCombo(key: kVK_ANSI_T, flags: .maskCommand)
        case .reopenTab:        simulateKeyCombo(key: kVK_ANSI_T, flags: [.maskCommand, .maskShift])
        case .refreshPage:      simulateKeyCombo(key: kVK_ANSI_R, flags: .maskCommand)
        case .copySelection:    simulateKeyCombo(key: kVK_ANSI_C, flags: .maskCommand)
        case .pasteClipboard:   simulateKeyCombo(key: kVK_ANSI_V, flags: .maskCommand)
        case .undo:             simulateKeyCombo(key: kVK_ANSI_Z, flags: .maskCommand)
        case .missionControl:   openMissionControl()
        case .launchpad:        openLaunchpad()
        case .spotlight:        simulateKeyCombo(key: kVK_Space, flags: .maskCommand)
        case .appWindows:       simulateKeyCombo(key: kVK_DownArrow, flags: [.maskControl, .maskSecondaryFn])
        case .showDesktop:      simulateKeyCombo(key: kVK_F11, flags: .maskSecondaryFn)
        case .toggleFullScreen: simulateKeyCombo(key: kVK_ANSI_F, flags: [.maskCommand, .maskControl])
        case .minimizeWindow:   simulateKeyCombo(key: kVK_ANSI_M, flags: .maskCommand)
        case .playPause:        postMediaKey(16)
        case .nextTrack:        postMediaKey(17)
        case .previousTrack:    postMediaKey(18)
        case .muteToggle:       postMediaKey(7)
        case .lockScreen:       simulateKeyCombo(key: kVK_ANSI_Q, flags: [.maskCommand, .maskControl])
        case .screenshotTools:  simulateKeyCombo(key: kVK_ANSI_5, flags: [.maskCommand, .maskShift])
        case .showEdgeMap:      EdgeMapHUD.shared.toggle()
        case .clipboardHistory: ClipboardHistory.shared.showPicker()
        case .ambientLight:     AmbientLight.shared.toggle()
        case .customShortcut:   break // handled separately with finger count context
        }
    }
}

// ── Custom Shortcut Storage ──

struct CustomShortcut {
    var keyCode: Int
    var modifiers: UInt64 // CGEventFlags.rawValue

    var isEmpty: Bool { return keyCode == -1 }

    func execute() {
        guard !isEmpty else { return }
        simulateKeyCombo(key: keyCode, flags: CGEventFlags(rawValue: modifiers))
    }

    var displayString: String {
        guard !isEmpty else { return "Not set" }
        return formatShortcut(keyCode: keyCode, modifiers: CGEventFlags(rawValue: modifiers))
    }
}

var customShortcut3 = CustomShortcut(keyCode: -1, modifiers: 0)
var customShortcut4 = CustomShortcut(keyCode: -1, modifiers: 0)
var customShortcut5 = CustomShortcut(keyCode: -1, modifiers: 0)

func customShortcutFor(fingerCount: Int) -> CustomShortcut {
    switch fingerCount {
    case 3: return customShortcut3
    case 4: return customShortcut4
    case 5: return customShortcut5
    default: return CustomShortcut(keyCode: -1, modifiers: 0)
    }
}

func executeGestureAction(action: TapAction, fingerCount: Int) {
    if action == .customShortcut {
        customShortcutFor(fingerCount: fingerCount).execute()
    } else {
        action.execute()
    }
}

func formatShortcut(keyCode: Int, modifiers: CGEventFlags) -> String {
    var parts: [String] = []
    if modifiers.contains(.maskControl)   { parts.append("⌃") }
    if modifiers.contains(.maskAlternate) { parts.append("⌥") }
    if modifiers.contains(.maskShift)     { parts.append("⇧") }
    if modifiers.contains(.maskCommand)   { parts.append("⌘") }

    let keyNames: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫",
        kVK_Escape: "⎋", kVK_ForwardDelete: "⌦",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
        kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "PgUp", kVK_PageDown: "PgDn",
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
        kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
        kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
        kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
        kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[",
        kVK_ANSI_RightBracket: "]", kVK_ANSI_Backslash: "\\", kVK_ANSI_Semicolon: ";",
        kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".",
        kVK_ANSI_Slash: "/", kVK_ANSI_Grave: "`",
    ]

    parts.append(keyNames[keyCode] ?? "Key\(keyCode)")
    return parts.joined()
}

let selectableActions = TapAction.allCases.filter { $0 != .none && $0 != .customShortcut }

// ============================================================================
// MARK: - Action Execution Helpers
// ============================================================================

func simulateMiddleClick() {
    guard let sourceEvent = CGEvent(source: nil) else { return }
    let cgPoint = sourceEvent.location
    guard let down = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown,
                              mouseCursorPosition: cgPoint, mouseButton: .center),
          let up = CGEvent(mouseEventSource: nil, mouseType: .otherMouseUp,
                            mouseCursorPosition: cgPoint, mouseButton: .center) else { return }
    down.setIntegerValueField(.mouseEventButtonNumber, value: 2)
    up.setIntegerValueField(.mouseEventButtonNumber, value: 2)
    down.setIntegerValueField(.eventSourceUserData, value: kSyntheticEventMarker)
    up.setIntegerValueField(.eventSourceUserData, value: kSyntheticEventMarker)
    down.post(tap: .cghidEventTap)
    usleep(15_000)
    up.post(tap: .cghidEventTap)
    if debugMode { print("🖱️ Middle-click at (\(Int(cgPoint.x)), \(Int(cgPoint.y)))") }
}

func simulateRightClick() {
    guard let sourceEvent = CGEvent(source: nil) else { return }
    let cgPoint = sourceEvent.location
    guard let down = CGEvent(mouseEventSource: nil, mouseType: .rightMouseDown,
                              mouseCursorPosition: cgPoint, mouseButton: .right),
          let up = CGEvent(mouseEventSource: nil, mouseType: .rightMouseUp,
                            mouseCursorPosition: cgPoint, mouseButton: .right) else { return }
    down.setIntegerValueField(.eventSourceUserData, value: kSyntheticEventMarker)
    up.setIntegerValueField(.eventSourceUserData, value: kSyntheticEventMarker)
    down.post(tap: .cghidEventTap)
    usleep(15_000)
    up.post(tap: .cghidEventTap)
    if debugMode { print("🖱️ Right-click at (\(Int(cgPoint.x)), \(Int(cgPoint.y)))") }
}

func simulateKeyCombo(key: Int, flags: CGEventFlags) {
    guard let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: true),
          let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: false) else { return }
    keyDown.flags = flags
    keyUp.flags = flags
    keyDown.setIntegerValueField(.eventSourceUserData, value: kSyntheticEventMarker)
    keyUp.setIntegerValueField(.eventSourceUserData, value: kSyntheticEventMarker)
    keyDown.post(tap: .cghidEventTap)
    usleep(15_000)
    keyUp.post(tap: .cghidEventTap)
    if debugMode { print("⌨️ Key combo executed") }
}

/// A media key (IOKit NX_KEYTYPE: 7 mute, 16 play, 17 next, 18 previous), as the
/// keyboard sends it, so macOS routes it and shows its own indicator.
func postMediaKey(_ code: Int) {
    var events: [CGEvent] = []
    for state in [0xA, 0xB] {
        guard let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                             modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)), timestamp: 0,
                                             windowNumber: 0, context: nil, subtype: 8,
                                             data1: (code << 16) | (state << 8), data2: -1)?.cgEvent else { return }
        event.setIntegerValueField(.eventSourceUserData, value: kSyntheticEventMarker)
        events.append(event)
    }
    // Both made before either is posted: a key is never left held down.
    for event in events { event.post(tap: .cghidEventTap) }
}

func openMissionControl() {
    // Key code 160 = Mission Control (F3/Exposé key).
    // Falls back to launching Mission Control.app if the key event doesn't work.
    if let kd = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(160), keyDown: true),
       let ku = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(160), keyDown: false) {
        kd.setIntegerValueField(.eventSourceUserData, value: kSyntheticEventMarker)
        ku.setIntegerValueField(.eventSourceUserData, value: kSyntheticEventMarker)
        kd.post(tap: .cghidEventTap); usleep(15_000); ku.post(tap: .cghidEventTap)
    } else {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
    }
}

func openLaunchpad() {
    // Launchpad was removed in macOS 26, where the Apps app replaces it.
    let launchpad = "/System/Applications/Launchpad.app"
    let path = FileManager.default.fileExists(atPath: launchpad) ? launchpad : "/System/Applications/Apps.app"
    NSWorkspace.shared.open(URL(fileURLWithPath: path))
}

// ============================================================================
// MARK: - Gesture Configuration
// ============================================================================

struct GestureConfig {
    let fingerCount: Int
    var action: TapAction
    var label: String { return "\(fingerCount)-Finger Tap" }
    var prefKey: String { return "action_\(fingerCount)finger" }
}

var gesture3 = GestureConfig(fingerCount: 3, action: .middleClick)
var gesture4 = GestureConfig(fingerCount: 4, action: .none)
var gesture5 = GestureConfig(fingerCount: 5, action: .none)

func gestureConfig(for fingerCount: Int) -> GestureConfig? {
    switch fingerCount {
    case 3: return gesture3
    case 4: return gesture4
    case 5: return gesture5
    default: return nil
    }
}

// ============================================================================
// MARK: - Global State
// ============================================================================

var isEnabled = true
var debugMode = false
var tapThreshold: TimeInterval = 0.12
let minTapDuration: TimeInterval = 0.02
var maxMovement: Float = 0.03

var pipeline = TouchPipeline()
var palmRejectionEnabled = true
var ignoreWhileTyping = true
let kSyntheticEventMarker: Int64 = 0x4D47_5354   // "MGST"
var lastTouchedDevice: UnsafeMutableRawPointer?
var registeredDevices: [UnsafeMutableRawPointer] = []

let defaults = UserDefaults.standard
let kSensitivity = "tapThreshold"
let kEnabled = "isEnabled"
let kMaxMovement = "maxMovement"
let kPalmRejection = "palmRejection"
let kIgnoreWhileTyping = "ignoreWhileTyping"
let kHapticStyle = "hapticStyle"
let kEdgeSlidesEnabled = "edgeSlidesEnabled"
let kCornerTapsEnabled = "cornerTapsEnabled"

func loadPreferences() {
    if let s = defaults.string(forKey: gesture3.prefKey), let a = TapAction(rawValue: s) { gesture3.action = a }
    if let s = defaults.string(forKey: gesture4.prefKey), let a = TapAction(rawValue: s) { gesture4.action = a }
    if let s = defaults.string(forKey: gesture5.prefKey), let a = TapAction(rawValue: s) { gesture5.action = a }
    if defaults.object(forKey: kSensitivity) != nil { tapThreshold = defaults.double(forKey: kSensitivity) }
    if defaults.object(forKey: kEnabled) != nil { isEnabled = defaults.bool(forKey: kEnabled) }
    if defaults.object(forKey: kMaxMovement) != nil { maxMovement = Float(defaults.double(forKey: kMaxMovement)) }
    if defaults.object(forKey: kPalmRejection) != nil { palmRejectionEnabled = defaults.bool(forKey: kPalmRejection) }
    if defaults.object(forKey: kIgnoreWhileTyping) != nil { ignoreWhileTyping = defaults.bool(forKey: kIgnoreWhileTyping) }
    hapticStyle = defaults.string(forKey: kHapticStyle).flatMap(HapticStyle.init(rawValue:)) ?? .standard
    pipeline.palmRejection = palmRejectionEnabled

    let edges = EdgeController.shared
    edges.slidesEnabled = defaults.bool(forKey: kEdgeSlidesEnabled)
    edges.cornersEnabled = defaults.bool(forKey: kCornerTapsEnabled)

    // Load custom shortcuts
    for fc in [3, 4, 5] {
        let keyVal = defaults.object(forKey: "custom_key_\(fc)finger") as? Int ?? -1
        let modVal = defaults.object(forKey: "custom_mod_\(fc)finger") as? UInt64 ?? 0
        let cs = CustomShortcut(keyCode: keyVal, modifiers: modVal)
        switch fc {
        case 3: customShortcut3 = cs
        case 4: customShortcut4 = cs
        case 5: customShortcut5 = cs
        default: break
        }
    }

    // Migrate old single-action preference
    if let old = defaults.string(forKey: "selectedAction"), let a = TapAction(rawValue: old) {
        gesture4.action = a
        defaults.removeObject(forKey: "selectedAction")
        savePreferences()
    }
}

func savePreferences() {
    defaults.set(gesture3.action.rawValue, forKey: gesture3.prefKey)
    defaults.set(gesture4.action.rawValue, forKey: gesture4.prefKey)
    defaults.set(gesture5.action.rawValue, forKey: gesture5.prefKey)
    defaults.set(tapThreshold, forKey: kSensitivity)
    defaults.set(isEnabled, forKey: kEnabled)
    defaults.set(Double(maxMovement), forKey: kMaxMovement)
    defaults.set(palmRejectionEnabled, forKey: kPalmRejection)
    defaults.set(ignoreWhileTyping, forKey: kIgnoreWhileTyping)
    defaults.set(hapticStyle.rawValue, forKey: kHapticStyle)

    let edges = EdgeController.shared
    defaults.set(edges.slidesEnabled, forKey: kEdgeSlidesEnabled)
    defaults.set(edges.cornersEnabled, forKey: kCornerTapsEnabled)

    // Save custom shortcuts
    for fc in [3, 4, 5] {
        let cs = customShortcutFor(fingerCount: fc)
        defaults.set(cs.keyCode, forKey: "custom_key_\(fc)finger")
        defaults.set(cs.modifiers, forKey: "custom_mod_\(fc)finger")
    }
}

// ============================================================================
// MARK: - Multitouch Callback
// ============================================================================

let frameInbox = FrameInbox()

// Runs on the multitouch thread: parse only, then hand off to the main thread.
// Frames are stamped with the uptime they arrived at: the device's own
// timestamp runs on a different clock (it counts sleep), so comparing it with key
// presses or the current uptime silently disabled the typing cooldown and the stale check.
let touchCallback: MTContactCallbackFunction = { device, touchData, numTouches, _, _ in
    let receivedAt = ProcessInfo.processInfo.systemUptime
    let contacts = parseContacts(UnsafeRawPointer(touchData), count: Int(numTouches))
    if frameInbox.enqueue(TouchFrame(contacts: contacts, timestamp: receivedAt, device: device)) {
        DispatchQueue.main.async { drainTouchFrames() }
    }
}

/// Main thread. Applies every frame received so far; safe to call at any time.
func drainTouchFrames() {
    for frame in frameInbox.takeBatch() {
        // Frames queued before a restart can arrive after it; ignore stopped devices.
        guard let device = frame.device, registeredDevices.contains(where: { $0 == device }) else { continue }
        lastTouchedDevice = device
        handleTouchFrame(contacts: frame.contacts, timestamp: frame.timestamp)
    }
}

func currentTapConfig() -> TapConfig {
    var counts = Set<Int>()
    for fc in [3, 4, 5] where gestureConfig(for: fc)?.action.isEnabled == true { counts.insert(fc) }
    return TapConfig(maxDuration: tapThreshold,
                     minDuration: minTapDuration,
                     maxTravel: Double(maxMovement),
                     typingCooldown: ignoreWhileTyping ? 0.45 : 0,
                     enabledCounts: counts)
}

/// Hook called when a tap gesture is accepted, before its action runs.
func gestureDidFire(fingers: Int) {
    HapticOutput.play(hapticStyle)
}

private var loggedFrameAge = false
private var loggedContactSizes = false

func handleTouchFrame(contacts: [TouchContact]?, timestamp: Double) {
    guard isEnabled, !AppContext.shared.isPausedHere else { return }
    let now = ProcessInfo.processInfo.systemUptime
    if debugMode {
        if !loggedFrameAge {
            loggedFrameAge = true
            print("⏱ frame age: \(String(format: "%.0f", (now - timestamp) * 1000)) ms")
        }
        if let c = contacts {
            if c.isEmpty {
                loggedContactSizes = false
            } else if c.count >= 3 && !loggedContactSizes {
                loggedContactSizes = true
                let sizes = c.map { String(format: "%.1f×%.1f", $0.major, $0.minor) }.joined(separator: " ")
                print("👆 \(c.count) contacts: \(sizes) mm")
            }
        }
    }

    let out = pipeline.handle(contacts: contacts, timestamp: timestamp, now: now, config: currentTapConfig())

    if debugMode {
        if out.palmsIgnored > 0 { print("🖐 Palm ignored (\(String(format: "%.0f", out.palmSize)) mm)") }
        if let why = out.cancelled { print("⚠️ Gesture cancelled: \(why)") }
    }

    if GestureMonitor.shared.isWatching { GestureMonitor.shared.feed(out.fingers, at: now) }

    let edges = EdgeController.shared
    if edges.isActive {
        let fingers = out.cancelled == nil ? out.fingers : nil
        edges.handle(fingers: fingers, timestamp: timestamp)
        // A cancelled lift still ends the touch, so the next one starts fresh.
        if fingers == nil, contacts?.isEmpty == true { edges.handle(fingers: [], timestamp: timestamp) }
    }

    guard let verdict = out.verdict else { return }
    switch verdict {
    case .tap(let fingers):
        let action = gestureConfig(for: fingers)?.action ?? .none
        if debugMode { print("✅ \(fingers)-FINGER TAP! → \(action.displayName)") }
        gestureDidFire(fingers: fingers)
        // Frames can be drained inside an event tap callback; actions post events and pause.
        DispatchQueue.main.async { executeGestureAction(action: action, fingerCount: fingers) }
    case .rejected(let fingers, let reason, let duration, let travel):
        if debugMode {
            print("❌ Rejected \(fingers)F: \(String(format: "%.0f", duration * 1000))ms, moved \(String(format: "%.4f", travel)) — \(reason.rawValue)")
        }
    }
}

// ============================================================================
// MARK: - Device Management
// ============================================================================

/// Unregisters and stops every running device and clears the list.
func stopMultitouchMonitoring() {
    for d in registeredDevices {
        _MTUnregisterContactFrameCallback?(d, touchCallback)
        _MTDeviceStop(d)
    }
    registeredDevices.removeAll()
}

@discardableResult
func startMultitouchMonitoring() -> Int {
    stopMultitouchMonitoring()  // never leak devices that are already running
    // The returned CFArray is intentionally not released: it keeps the unretained
    // device pointers in registeredDevices/lastTouchedDevice alive. Releasing it
    // would require retaining each started device first.
    let cfList = _MTDeviceCreateList()
    let count = CFArrayGetCount(cfList)

    for i in 0..<count {
        guard let rawPtr = CFArrayGetValueAtIndex(cfList, i) else { continue }
        let device = UnsafeMutableRawPointer(mutating: rawPtr)
        _MTRegisterContactFrameCallback(device, touchCallback)
        if _MTDeviceStart(device, 0) == 0 {
            registeredDevices.append(device)
            print("✅ Device \(i): started")
        }
    }
    if !registeredDevices.isEmpty {
        print("📱 Monitoring \(registeredDevices.count)/\(count) device(s)")
    }
    return registeredDevices.count
}

private var restartGeneration = 0

func restartMonitoring() {
    pipeline.cancel()
    frameInbox.clear()
    EdgeController.shared.reset()
    HapticOutput.forgetActuators()
    lastTouchedDevice = nil
    stopMultitouchMonitoring()

    restartGeneration += 1
    let generation = restartGeneration
    var schedule = RetrySchedule()

    func attempt() {
        guard let delay = schedule.nextDelay() else {
            print("❌ No trackpad found after restart")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard generation == restartGeneration else { return }
            if !registeredDevices.isEmpty {
                print("✅ Touch detection restarted (\(registeredDevices.count) device(s))")
                return
            }
            let started = startMultitouchMonitoring()
            if started > 0 {
                print("✅ Touch detection restarted (\(started) device(s))")
            } else {
                attempt()
            }
        }
    }
    attempt()
}

// ============================================================================
// MARK: - Menu Bar Icon
// ============================================================================

func createMenuBarIcon(enabled: Bool) -> NSImage {
    let size = NSSize(width: 18, height: 18)
    let image = NSImage(size: size, flipped: false) { rect in
        let ctx = NSGraphicsContext.current!.cgContext
        let color: NSColor = enabled ? .labelColor : .tertiaryLabelColor
        ctx.setFillColor(color.cgColor)

        let dotR: CGFloat = 1.6
        let y: CGFloat = 12.0
        let dotCount = 4
        let totalWidth: CGFloat = 14.0
        let spacing = totalWidth / CGFloat(dotCount - 1)
        let startX: CGFloat = 2.0
        for i in 0..<dotCount {
            ctx.fillEllipse(in: CGRect(x: startX + CGFloat(i) * spacing - dotR,
                                        y: y, width: dotR * 2, height: dotR * 2))
        }

        let padRect = CGRect(x: 1.5, y: 1.0, width: 15, height: 9)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(1.2)
        let path = CGPath(roundedRect: padRect, cornerWidth: 2, cornerHeight: 2, transform: nil)
        ctx.addPath(path)
        ctx.strokePath()

        return true
    }
    image.isTemplate = true
    return image
}

// ============================================================================
// MARK: - Accessibility Helper
// ============================================================================

/// Check accessibility WITHOUT prompting (for UI status display)
func isAccessibilityGranted() -> Bool {
    return AXIsProcessTrusted()
}

/// Check accessibility WITH prompt (for first launch)
func checkAccessibilityWithPrompt() -> Bool {
    let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
    return AXIsProcessTrustedWithOptions(opts)
}

func openAccessibilitySettings() {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
}

/// A rebuilt or updated app keeps its old Accessibility entry, which then looks
/// switched on but no longer applies. Clears this app's own entry (no other app's)
/// so macOS asks again for the current build, then opens the settings pane.
func requestAccessibilityFresh() {
    guard !isAccessibilityGranted() else { return }
    if let bundleID = Bundle.main.bundleIdentifier {
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Accessibility", bundleID]
        try? reset.run()
        reset.waitUntilExit()
    }
    _ = checkAccessibilityWithPrompt()
    openAccessibilitySettings()
}

// ============================================================================
// MARK: - External Links
// ============================================================================

let kBuyMeACoffeeURL = "https://www.buymeacoffee.com/is.harshul"

// ============================================================================
// MARK: - Login Item Management
// ============================================================================

func setupLoginItem() {
    if #available(macOS 13.0, *) {
        let service = SMAppService.mainApp
        let status = service.status
        
        switch status {
        case .notRegistered:
            // Open at login is on by default once; after that, turning it off sticks.
            guard !defaults.bool(forKey: "loginItemDefaultApplied") else {
                print("ℹ️  Login item off (user choice)")
                return
            }
            defaults.set(true, forKey: "loginItemDefaultApplied")
            do {
                try service.register()
                print("✅ Login item registered successfully")
            } catch {
                print("⚠️  Failed to register login item: \(error.localizedDescription)")
            }
        case .enabled:
            defaults.set(true, forKey: "loginItemDefaultApplied")
            print("✅ Login item already enabled")
        case .requiresApproval:
            print("⚠️  Login item requires user approval in System Settings")
        case .notFound:
            print("❌ Login item service not found")
        @unknown default:
            print("⚠️  Unknown login item status")
        }
    } else {
        print("⚠️  Login item management requires macOS 13.0+")
    }
}

func isLoginItemEnabled() -> Bool {
    if #available(macOS 13.0, *) {
        return SMAppService.mainApp.status == .enabled
    }
    return false
}

func setLoginItem(_ enabled: Bool) {
    if #available(macOS 13.0, *) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status != .enabled {
                    try service.register()
                    print("✅ Login item enabled")
                }
            } else {
                if service.status == .enabled {
                    try service.unregister()
                    print("✅ Login item disabled")
                }
            }
        } catch {
            print("❌ Failed to toggle login item: \(error.localizedDescription)")
        }
    }
}

// ============================================================================
// MARK: - AppDelegate
// ============================================================================

class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    var statusItem: NSStatusItem!
    var popover = NSPopover()
    /// Closes the popover on a click in another app. .transient alone misses these
    /// while an accessory app isn't frontmost, which macOS 14+ often refuses to make it.
    var outsideClickMonitor: Any?
    var popoverHost: NSHostingController<PopoverView>!
    var accessibilityTimer: Timer?
    var keyMonitor: Any?
    var accessibilityWasGranted = false
    var menuBarTimer: Timer?
    var scrollMonitor: Any?

    /// Typing cooldown: global monitors run on the main thread. Skip the app's own synthetic keys.
    /// A global key monitor created before Accessibility was granted never receives
    /// events, so this is called again when access arrives.
    func installKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == kSyntheticEventMarker { return }
            pipeline.keyDown(at: event.timestamp)
            EdgeController.shared.keyDown(at: event.timestamp)
        }
    }

    func accessibilityCheck() {
        let granted = isAccessibilityGranted()
        if granted != accessibilityWasGranted {
            accessibilityWasGranted = granted
            print(granted ? "✅ Accessibility granted" : "⚠️ Accessibility removed")
            if granted { installKeyMonitor() }
            PopoverModel.shared.refresh()
        }
        if registeredDevices.isEmpty {
            if debugMode { print("🔁 No trackpad running, retrying") }
            restartMonitoring()
        }
        EdgeController.shared.settingsChanged()
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        print("========================================")
        print("  MacGesture v\(version)")
        print("========================================")

        loadPreferences()
        setupLoginItem()
        NSApp.appearance = AppSettings.shared.theme.appearance
        AppContext.shared.start()
        startExtras()

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            print("💤 Woke from sleep, restarting touch detection")
            restartMonitoring()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { _ in
            EdgeController.shared.reset()
        }

        // The menu bar icon and touch detection come up first: reading the trackpad
        // needs no permission, and nothing here may wait on a dialog.
        setupStatusBar()
        if startMultitouchMonitoring() == 0 {
            print("❌ No multitouch devices found, retrying")
            restartMonitoring()
        }
        DeviceWatcher.shared.start()

        // Shows the system's own prompt once if access is missing; never blocks.
        let granted = checkAccessibilityWithPrompt()
        accessibilityWasGranted = granted
        print(granted ? "✅ Accessibility: GRANTED" : "⚠️  Accessibility: NOT YET GRANTED (actions and edge controls wait for it)")
        installKeyMonitor()
        EdgeController.shared.settingsChanged()
        if !granted {
            // Point at the status and the button that fixes it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self, !isAccessibilityGranted(), !self.popover.isShown else { return }
                self.togglePopover()
            }
        }

        // Periodic re-check (every 5s): picks up a newly granted or revoked permission.
        accessibilityTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.accessibilityCheck()
        }

        // `--settings` or `--settings=edges` opens the settings window at launch.
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--settings") }) {
            let page = arg.split(separator: "=").dropFirst().first.flatMap { SettingsPage(rawValue: String($0)) }
            DispatchQueue.main.async { SettingsWindow.shared.show(page: page) }
        }

        print("")
        print("🚀 Running!")
        for (g, fc) in [(gesture3, 3), (gesture4, 4), (gesture5, 5)] {
            let name = g.action == .customShortcut
                ? "\(g.action.displayName) (\(customShortcutFor(fingerCount: fc).displayString))"
                : g.action.displayName
            print("   \(fc)-finger: \(name)")
        }
        print("   Tap window:   \(Int(tapThreshold * 1000))ms")
        print("   Max movement: \(String(format: "%.2f", maxMovement))")
        print("========================================")
    }

    func applicationWillTerminate(_ notification: Notification) {
        BrightnessControl.shared.clearExtraDim()
    }

    /// Opening the app again (Finder, Spotlight) opens its settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindow.shared.show()
        return false
    }

    /// Hot keys, update checks, clipboard history and the menu bar level.
    private func startExtras() {
        let hotKeys = HotKeys.shared
        hotKeys.onPress = { id in
            switch id {
            case .pauseResume: PopoverModel.shared.enabled = !isEnabled
            case .edgeMap: EdgeMapHUD.shared.show()
            }
        }
        // Held to see the map: letting go hides it.
        hotKeys.onRelease = { id in if id == .edgeMap { EdgeMapHUD.shared.hide() } }
        hotKeys.start()
        UpdateChecker.shared.startSchedule()
        ClipboardHistory.shared.setWatching(AppSettings.shared.usesAction(.clipboardHistory))
        menuBarTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard AppSettings.shared.menuBar != .icon else { return }
            self?.updateIcon()
        }
        // Scrolling over the menu bar icon changes the volume; with ⌥, the brightness.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, AppSettings.shared.scrollIcon, let button = self.statusItem?.button,
                  event.window === button.window else { return event }
            self.scrollIcon(event)
            return nil
        }
    }

    private func scrollIcon(_ event: NSEvent) {
        let brightness = event.modifierFlags.contains(.option)
        let control: LevelControl = brightness ? BrightnessControl.shared : VolumeControl.shared
        guard let current = control.begin() else { return }
        var delta = Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.004 : 0.03)
        if event.isDirectionInvertedFromDevice { delta = -delta }
        guard delta != 0 else { return }
        let range = AppSettings.shared.bounds(for: control)
        let next = min(range.upperBound, max(range.lowerBound, current + delta))
        LevelWriter.shared.request(next, on: control)
        LevelHUD.shared.show(symbolName: control.symbolName, title: control.title, value: next)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.updateIcon() }
    }

    // MARK: - Status Bar

    func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateIcon()

        popoverHost = NSHostingController(rootView: PopoverView())
        if #available(macOS 13.0, *) { popoverHost.sizingOptions = .preferredContentSize }
        popover.contentViewController = popoverHost
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        // macOS 12 has no automatic sizing: follow the content when sections open or close.
        PopoverModel.shared.onResize = { [weak self] in
            guard let self, #unavailable(macOS 13.0) else { return }
            self.popover.contentSize = self.popoverHost.view.fittingSize
        }
        // While a section unfolds the content steps its own height every frame;
        // the popover's animation would chase each step and lag behind.
        PopoverModel.shared.onRevealing = { [weak self] revealing in
            self?.popover.animates = !revealing
        }

        if let button = statusItem.button {
            button.action = #selector(togglePopover)
            button.target = self
        }
    }

    func updateIcon() {
        guard let statusItem else { return }
        let content = AppSettings.shared.menuBar
        let level: Double? = content == .volume ? VolumeControl.shared.begin()
            : content == .brightness ? BrightnessControl.shared.begin() : nil
        if let level {
            let symbol = content == .volume ? "speaker.wave.2.fill" : "sun.max.fill"
            statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: content.title)
            statusItem.button?.imagePosition = .imageLeading
            statusItem.button?.title = " \(Int((max(0, level) * 100).rounded()))%"
            statusItem.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            statusItem.button?.appearsDisabled = !isEnabled
        } else {
            statusItem.button?.title = ""
            statusItem.button?.imagePosition = .imageOnly
            statusItem.button?.appearsDisabled = false
            statusItem.button?.image = createMenuBarIcon(enabled: isEnabled)
        }
        if isEnabled {
            var active: [String] = []
            for (g, fc) in [(gesture3, 3), (gesture4, 4), (gesture5, 5)] {
                guard g.action.isEnabled else { continue }
                let name = g.action == .customShortcut
                    ? customShortcutFor(fingerCount: fc).displayString
                    : g.action.displayName
                active.append("\(fc)F→\(name)")
            }
            let edges = EdgeController.shared
            if edges.slidesEnabled { active.append("edges") }
            if edges.cornersEnabled { active.append("corners") }
            statusItem.button?.toolTip = active.isEmpty
                ? "MacGesture — No gestures configured"
                : "MacGesture — \(active.joined(separator: ", "))"
        } else {
            statusItem.button?.toolTip = "MacGesture — Disabled"
        }
    }

    // MARK: - Popover

    @objc func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            PopoverModel.shared.willShow()
            PopoverModel.shared.refresh()
            popover.contentSize = popoverHost.view.fittingSize
            if let button = statusItem.button {
                popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                // Activate the app so the popover's window becomes key,
                // which allows .transient behavior to dismiss on outside click.
                NSApp.activate(ignoringOtherApps: true)
                popover.contentViewController?.view.window?.makeKey()
                watchOutsideClicks()
            }
        }
    }

    private func watchOutsideClicks() {
        guard outsideClickMonitor == nil else { return }
        // Global monitors only see events bound for other apps, so clicks inside
        // the popover, and on the menu bar icon that toggles it, never land here.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            guard let self, self.popover.isShown else { return }
            self.popover.performClose(nil)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        PopoverModel.shared.didClose()
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
    }
}

// ============================================================================
// MARK: - Entry Point
// ============================================================================

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
