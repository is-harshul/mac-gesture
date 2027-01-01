// Portions MIT License, Copyright (c) 2026 0x1p0. See THIRD_PARTY_NOTICES.md.
import Foundation

// MARK: - Slots

/// Where a slide can carry an action: each edge, plus two second layers on the
/// sides, one with ⌥ held and one with the other finger count.
enum SlideSlot: String, CaseIterable, Codable {
    case left, right, top, bottom, leftOption, rightOption, leftAlternate, rightAlternate

    var isLayer: Bool { ![.left, .right, .top, .bottom].contains(self) }
}

/// "region.gesture", the key TapConfiguration.slots already uses.
func tapSlotKey(_ region: TapRegion, _ gesture: TapGesture) -> String { "\(region.rawValue).\(gesture.rawValue)" }

/// Values that mean "nothing here", for slides and for taps.
let kSlideOff = "off"
let kTapNone = "none"

// MARK: - Layout

/// Everything the edges and corners do. Pure data: actions are stored by their
/// raw names, so this file stays free of AppKit and can be tested on its own.
struct EdgeLayout: Codable, Equatable {
    /// Fingers for a slide and an edge tap. Corners always take one.
    var fingers = 1
    var leftWidth = 0.2
    var rightWidth = 0.2
    var topEnabled = false
    var bottomEnabled = false
    var topHeight = 0.15
    var bottomHeight = 0.15
    /// SlideSlot.rawValue → slide kind (EdgeControlKind.rawValue).
    var slides: [String: String] = [SlideSlot.left.rawValue: "brightness", SlideSlot.right.rawValue: "volume"]
    /// tapSlotKey → action (TapAction.rawValue).
    var taps: [String: String] = [:]

    func slide(_ slot: SlideSlot) -> String { slides[slot.rawValue] ?? kSlideOff }
    func tap(_ region: TapRegion, _ gesture: TapGesture) -> String { taps[tapSlotKey(region, gesture)] ?? kTapNone }

    mutating func setSlide(_ slot: SlideSlot, _ kind: String) {
        slides[slot.rawValue] = kind == kSlideOff ? nil : kind
    }
    mutating func setTap(_ region: TapRegion, _ gesture: TapGesture, _ action: String) {
        taps[tapSlotKey(region, gesture)] = action == kTapNone ? nil : action
    }

    private func has(_ slot: SlideSlot) -> Bool { slide(slot) != kSlideOff }

    /// The slot a slide fills. The other finger count always picks the second
    /// layer; ⌥ picks its layer only when that layer has something, so an
    /// empty ⌥ layer changes nothing.
    func slot(for region: GestureRegion, fingers: Int, option: Bool) -> SlideSlot? {
        switch region {
        case .left, .right:
            let left = region == .left
            if fingers != self.fingers { return left ? .leftAlternate : .rightAlternate }
            if option, has(left ? .leftOption : .rightOption) { return left ? .leftOption : .rightOption }
            return left ? .left : .right
        case .top, .topLeft, .topRight: return .top
        case .bottom: return .bottom
        case .none: return nil
        }
    }

    // MARK: Recognizer settings

    /// What the tap recognizer listens for. With taps off, nothing.
    func tapConfiguration(enabled: Bool, typingCooldown: Double) -> TapConfiguration {
        var taps = TapConfiguration()
        taps.requiredFingers = fingers
        taps.cornerFingers = 1
        taps.leftWidth = leftWidth
        taps.rightWidth = rightWidth
        taps.topEnabled = topEnabled
        taps.topHeight = topHeight
        taps.bottomEnabled = bottomEnabled
        taps.bottomHeight = bottomHeight
        taps.cornerSize = 0.14
        taps.typingCooldown = typingCooldown
        taps.slots = enabled ? Set(self.taps.filter { $0.value != kTapNone && Self.isTapSlotUsable($0.key, layout: self) }.map(\.key)) : []
        return taps
    }

    /// A tap on the top or bottom strip needs that strip switched on.
    private static func isTapSlotUsable(_ key: String, layout: EdgeLayout) -> Bool {
        guard let region = TapRegion(rawValue: String(key.split(separator: ".").first ?? "")) else { return false }
        switch region {
        case .top: return layout.topEnabled
        case .bottom: return layout.bottomEnabled
        default: return true
        }
    }

    /// What the slide recognizer listens for. With slides off, no regions.
    func gestureConfiguration(enabled: Bool, typingCooldown: Double, taps: TapConfiguration) -> GestureConfiguration {
        var slides = GestureConfiguration()
        slides.requiredFingers = fingers
        slides.leftWidth = leftWidth
        slides.rightWidth = rightWidth
        slides.topEnabled = topEnabled
        slides.topHeight = topHeight
        slides.topHorizontal = true
        slides.bottomEnabled = bottomEnabled
        slides.bottomHeight = bottomHeight
        slides.activationThreshold = 4
        slides.typingCooldown = typingCooldown
        var regions = Set<GestureRegion>()
        var alternates = Set<GestureRegion>()
        if enabled {
            if has(.left) || has(.leftOption) || has(.leftAlternate) { regions.insert(.left) }
            if has(.right) || has(.rightOption) || has(.rightAlternate) { regions.insert(.right) }
            if topEnabled && has(.top) { regions.formUnion([.topLeft, .topRight]) }
            if bottomEnabled && has(.bottom) { regions.insert(.bottom) }
            if has(.leftAlternate) { alternates.insert(.left) }
            if has(.rightAlternate) { alternates.insert(.right) }
        }
        slides.enabledRegions = regions
        slides.fingerLayers = !alternates.isEmpty
        slides.alternateRegions = alternates
        // A touch that starts on a tap spot must travel further to become a slide.
        slides.tapGuard = taps
        return slides
    }
}

// MARK: - Master switches

/// Which master switches a change should turn on. Giving a slot something to do
/// is asking to use it, so an edge or corner assigned while its switch is off
/// turns the switch back on. Clearing a slot never turns anything off.
struct SwitchRequest: Equatable {
    var slides = false
    var taps = false

    static func between(_ old: EdgeLayout, _ new: EdgeLayout) -> SwitchRequest {
        var request = between(slides: old.slides, new.slides, taps: old.taps, new.taps)
        // Switching the top or bottom strip on, with a slide already on it.
        if !old.topEnabled && new.topEnabled && new.slide(.top) != kSlideOff { request.slides = true }
        if !old.bottomEnabled && new.bottomEnabled && new.slide(.bottom) != kSlideOff { request.slides = true }
        return request
    }

    static func between(_ old: LayoutProfile, _ new: LayoutProfile) -> SwitchRequest {
        between(slides: old.slides, new.slides, taps: old.taps, new.taps)
    }

    private static func between(slides oldSlides: [String: String], _ newSlides: [String: String],
                                taps oldTaps: [String: String], _ newTaps: [String: String]) -> SwitchRequest {
        SwitchRequest(slides: gained(oldSlides, newSlides, empty: kSlideOff),
                      taps: gained(oldTaps, newTaps, empty: kTapNone))
    }

    private static func gained(_ old: [String: String], _ new: [String: String], empty: String) -> Bool {
        new.contains { key, value in value != empty && old[key] != value }
    }
}

// MARK: - Practice

/// One gesture to try in the practice sheet.
enum PracticeGoal: Hashable {
    case slide(SlideSlot)
    case tap(TapRegion, TapGesture)
}

extension EdgeLayout {
    /// Every gesture this layout sets up, in the order worth learning them:
    /// the main edges, their second layers, then taps. A top or bottom strip
    /// that is switched off has nothing to try.
    func practiceGoals() -> [PracticeGoal] {
        var goals: [PracticeGoal] = []
        let slots: [SlideSlot] = [.left, .right, .top, .bottom, .leftOption, .rightOption, .leftAlternate, .rightAlternate]
        for slot in slots where slide(slot) != kSlideOff {
            if slot == .top && !topEnabled { continue }
            if slot == .bottom && !bottomEnabled { continue }
            goals.append(.slide(slot))
        }
        for region in TapRegion.allCases {
            if region == .top && !topEnabled { continue }
            if region == .bottom && !bottomEnabled { continue }
            for gesture in TapGesture.allCases where tap(region, gesture) != kTapNone {
                goals.append(.tap(region, gesture))
            }
        }
        return goals
    }
}

/// A slide counts as practised once it travels this far (trackpad heights) and ends with a lift.
let kPracticeSlideTravel = 0.05

// MARK: - Profiles

/// Only the slots a profile changes; everything else keeps the everyday setup.
struct LayoutProfile: Codable, Equatable {
    var slides: [String: String] = [:]
    var taps: [String: String] = [:]

    var isEmpty: Bool { slides.isEmpty && taps.isEmpty }
    var count: Int { slides.count + taps.count }

    /// An overridden slot set to "off" or "none" switches that slot off.
    func applied(to base: EdgeLayout) -> EdgeLayout {
        var layout = base
        for (key, value) in slides { layout.slides[key] = value == kSlideOff ? nil : value }
        for (key, value) in taps { layout.taps[key] = value == kTapNone ? nil : value }
        return layout
    }
}

struct AppProfile: Codable, Equatable, Identifiable {
    var bundleID: String
    var name: String
    var profile = LayoutProfile()
    var id: String { bundleID }
}

/// The app's profile first, then the docked one, then the everyday edges.
func effectiveLayout(base: EdgeLayout, docked: LayoutProfile?, app: LayoutProfile?) -> EdgeLayout {
    var layout = base
    if let docked { layout = docked.applied(to: layout) }
    if let app { layout = app.applied(to: layout) }
    return layout
}

// MARK: - Presets

enum EdgePreset: String, CaseIterable {
    case classic, media, browsing, clear

    var title: String {
        switch self {
        case .classic: return "Classic: brightness and volume"
        case .media: return "Media: volume and playback"
        case .browsing: return "Browsing: tabs and zoom"
        case .clear: return "Clear everything"
        }
    }

    /// Keeps the finger count and strip sizes; replaces what the slots do.
    func applied(to base: EdgeLayout) -> EdgeLayout {
        var layout = base
        layout.slides = [:]
        layout.taps = [:]
        switch self {
        case .classic:
            layout.slides = ["left": "brightness", "right": "volume"]
            layout.taps = [tapSlotKey(.topLeftCorner, .doubleTap): "mission_control",
                           tapSlotKey(.topRightCorner, .doubleTap): "play_pause"]
        case .media:
            layout.slides = ["left": "brightness", "right": "volume"]
            layout.taps = [tapSlotKey(.right, .doubleTap): "play_pause",
                           tapSlotKey(.topRightCorner, .doubleTap): "next_track",
                           tapSlotKey(.topLeftCorner, .doubleTap): "previous_track",
                           tapSlotKey(.bottomRightCorner, .doubleTap): "mute"]
        case .browsing:
            layout.slides = ["left": "brightness", "right": "volume", "leftOption": "zoom", "rightOption": "tabs"]
            layout.taps = [tapSlotKey(.topRightCorner, .doubleTap): "new_tab",
                           tapSlotKey(.topLeftCorner, .doubleTap): "reopen_tab",
                           tapSlotKey(.bottomRightCorner, .doubleTap): "close_tab"]
        case .clear:
            break
        }
        return layout
    }
}

// MARK: - Level shaping

/// Limits and favourites for one level (volume or brightness).
struct LevelLimits: Codable, Equatable {
    var lowest = 0.0
    var highest = 1.0

    /// Always a valid range, however the two sliders were left.
    var range: ClosedRange<Double> {
        let low = min(1, max(0, lowest.isFinite ? lowest : 0))
        let high = min(1, max(0, highest.isFinite ? highest : 1))
        return low <= high ? low...high : high...low
    }
}

/// How far below the lowest brightness "extra dim" reaches, in slider units.
let kExtraDimSpan = 0.3

/// Discrete slides (tabs, zoom, undo) fire one step per this much travel at 1× sensitivity.
let kDiscreteStepTravel = 0.07

/// Counts whole steps from continuous travel, keeping the remainder, so a slow
/// slide and a fast one take the same distance per step and reversing is immediate.
struct StepAccumulator {
    private(set) var carried = 0.0

    mutating func add(_ travel: Double, stepSize: Double) -> Int {
        guard travel.isFinite, stepSize.isFinite, stepSize > 0 else { return 0 }
        // A reversal drops what was carried the other way.
        if carried != 0, (carried > 0) != (travel > 0) { carried = 0 }
        carried += travel
        let steps = Int((carried / stepSize).rounded(.towardZero))
        carried -= Double(steps) * stepSize
        return steps
    }

    mutating func reset() { carried = 0 }
}
