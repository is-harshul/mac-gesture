// Portions MIT License, Copyright (c) 2026 0x1p0. See THIRD_PARTY_NOTICES.md.
import AppKit
import Carbon.HIToolbox

enum EdgeControlKind: String, CaseIterable {
    case off, brightness, volume, tabs, zoom, undo

    var title: String {
        switch self {
        case .off: return "Off"
        case .brightness: return "Brightness"
        case .volume: return "Volume"
        case .tabs: return "Switch tabs"
        case .zoom: return "Zoom"
        case .undo: return "Undo / redo"
        }
    }

    var symbolName: String {
        switch self {
        case .off: return "circle.slash"
        case .brightness: return "sun.max.fill"
        case .volume: return "speaker.wave.2.fill"
        case .tabs: return "square.on.square"
        case .zoom: return "plus.magnifyingglass"
        case .undo: return "arrow.uturn.backward"
        }
    }

    var control: LevelControl? {
        switch self {
        case .brightness: return BrightnessControl.shared
        case .volume: return VolumeControl.shared
        default: return nil
        }
    }

    /// Steps instead of a level: one key press per stretch of travel.
    var isDiscrete: Bool { self == .tabs || self == .zoom || self == .undo }

    /// Up or right is forward. Posts keys and pauses: never inside an event tap.
    func step(forward: Bool) {
        switch self {
        case .tabs: simulateKeyCombo(key: kVK_Tab, flags: forward ? .maskControl : [.maskControl, .maskShift])
        case .zoom: simulateKeyCombo(key: forward ? kVK_ANSI_Equal : kVK_ANSI_Minus, flags: .maskCommand)
        case .undo: simulateKeyCombo(key: kVK_ANSI_Z, flags: forward ? [.maskCommand, .maskShift] : .maskCommand)
        default: break
        }
    }
}

/// rawValue matches TapRegion's rawValue.
enum Corner: String, CaseIterable {
    case topLeftCorner, topRightCorner, bottomLeftCorner, bottomRightCorner

    var title: String {
        switch self {
        case .topLeftCorner: return "Top Left"
        case .topRightCorner: return "Top Right"
        case .bottomLeftCorner: return "Bottom Left"
        case .bottomRightCorner: return "Bottom Right"
        }
    }
}

/// Edge slides and edge and corner taps, as the current EdgeLayout sets them
/// up. Owns an input tap for clicks and keys while either feature is on, a
/// pointer-hold tap only while a one-finger slide is in progress, and a scroll
/// tap only around a two-finger touch on an edge.
final class EdgeController {
    static let shared = EdgeController()

    // Master switches, main thread.
    var slidesEnabled = false
    var cornersEnabled = false

    var isActive: Bool { eventTap != nil }
    /// The layout in force now, profiles applied.
    private(set) var layout = EdgeLayout()

    private var recognizer = EdgeGestureRecognizer()
    private var taps = EdgeTapRecognizer()
    private var gestureConfiguration = GestureConfiguration()
    private var tapConfiguration = TapConfiguration()
    private var lastFrameTime = 0.0
    private var lastContactCount = 0
    /// Where the fingers were last, in trackpad coordinates: places an edge tap's drop.
    private var lastTouch = (x: 0.5, y: 0.5)

    // The slide in progress.
    private var control: LevelControl?
    private var value: RelativeGestureValue?
    private var bounds: ClosedRange<Double> = 0...1
    private var notches: [Double] = []
    private var discrete: EdgeControlKind?
    private var steps = StepAccumulator()
    private var detents = DetentHaptics()
    private var feel = GestureFeel()
    private var fineEngaged = false
    private var lastTargetCheck = 0.0
    private var inputWatchdog: Timer?
    /// Set while frames are drained inside the input tap, where a slide must not
    /// begin: beginning reads Core Audio or DisplayServices, and the click that
    /// triggered the drain cancels the slide anyway.
    private var drainingForClick = false
    private var sliding: Bool { control != nil || discrete != nil }
    // For the settings window's live view and practice.
    private var slideSlot: SlideSlot?
    private var slideKind: EdgeControlKind = .off
    private var slideTravel = 0.0
    private var monitor: GestureMonitor? { GestureMonitor.shared.isWatching ? GestureMonitor.shared : nil }

    // Pointer hold: where the pointer was when the finger landed, before the slide could move it.
    private var captureCursor: CGPoint?
    private var wasCapturing = false
    private var pointerHeld = false
    private var heldPosition = CGPoint.zero
    private var warpScheduled = false

    // Taps.
    private var eventTap: CFMachPort?
    private var eventSource: CFRunLoopSource?
    private var holdTap: CFMachPort?
    private var holdSource: CFRunLoopSource?
    private var scrollTap: CFMachPort?
    private var scrollSource: CFRunLoopSource?
    /// After a two-finger slide, the scroll momentum macOS still sends is swallowed until this time.
    private var momentumUntil = 0.0
    private var tapRecovery = TapRecovery()
    private var claimedButtons = Set<Int64>()
    private var accessObserver: NSObjectProtocol?
    private var tapRestart: DispatchWorkItem?

    private init() {
        // The watchdog switched the taps off while the main thread was stuck: start clean.
        MainThreadWatchdog.shared.onRecovered = { [weak self] in
            guard let self, let tap = self.eventTap else { return }
            self.reset()
            if self.tapRecovery.mayResume(trusted: Self.accessIsLive(), at: ProcessInfo.processInfo.systemUptime) {
                CGEvent.tapEnable(tap: tap, enable: true)
                if debugMode { print("🛑 Main thread recovered; event tap resumed") }
            } else {
                self.removeTaps()
                if debugMode { print("🛑 Main thread recovered; event tap removed") }
            }
        }
        // macOS posts this whenever the Accessibility list changes; the answer can
        // lag the notice, so ask again a little later too.
        accessObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            for delay in [0.0, 0.3, 1.0, 2.5, 5, 10] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.checkAccess() }
            }
        }
    }

    /// Whether macOS still lets the app filter input, asked fresh. AXIsProcessTrusted()
    /// can keep answering yes for minutes after access is removed, so this also
    /// creates a tap and throws it away. Never call it inside a tap callback.
    static func accessIsLive() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let mask = CGEventMask(1 << CGEventType.otherMouseDown.rawValue)
        guard let probe = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                                            eventsOfInterest: mask, callback: { _, _, event, _ in Unmanaged.passUnretained(event) },
                                            userInfo: nil) else { return false }
        CGEvent.tapEnable(tap: probe, enable: false)
        CFMachPortInvalidate(probe)
        return true
    }

    private var wanted: Bool {
        guard isEnabled else { return false }
        return !gestureConfiguration.enabledRegions.isEmpty || !tapConfiguration.slots.isEmpty
    }

    /// The action a tap slot runs now, or nil. Custom shortcuts belong to finger taps only.
    func tapAction(_ region: TapRegion, _ gesture: TapGesture) -> TapAction? {
        guard let action = TapAction(rawValue: layout.tap(region, gesture)), action.isEnabled,
              action != .customShortcut else { return nil }
        return action
    }

    // MARK: Settings

    /// Call after any setting changes, on launch, when isEnabled changes and when the
    /// front app or the displays change. Installs or removes the tap.
    func settingsChanged() {
        layout = AppContext.shared.layout
        var taps = layout.tapConfiguration(enabled: cornersEnabled, typingCooldown: 0.45)
        taps.slots = taps.slots.filter { key in
            let parts = key.split(separator: ".").map(String.init)
            guard parts.count == 2, let region = TapRegion(rawValue: parts[0]), let gesture = TapGesture(rawValue: parts[1]) else { return false }
            return tapAction(region, gesture) != nil
        }
        tapConfiguration = taps
        gestureConfiguration = layout.gestureConfiguration(enabled: slidesEnabled, typingCooldown: 0.45, taps: taps)

        if wanted {
            if eventTap == nil {
                if installEventTap(), debugMode { print("🎚 Event tap installed") }
            } else {
                checkAccess()
            }
        } else if eventTap != nil {
            reset()
            removeTaps()
            if debugMode { print("🎚 Event tap removed") }
        }
    }

    private func checkAccess() {
        guard eventTap != nil, !Self.accessIsLive() else { return }
        reset()
        removeTaps()
        print("⚠️ Accessibility was taken away; edge sliders and corner taps paused")
    }

    // MARK: Frames

    /// Main thread, from handleTouchFrame: palm-filtered fingers, or nil when the pipeline cancelled.
    func handle(fingers: [TouchContact]?, timestamp: Double) {
        guard isActive else { return }
        guard let contacts = fingers else {
            // Whatever follows, its lift must reach the recognizers.
            lastContactCount = max(lastContactCount, 1)
            taps.cancel()
            _ = recognizer.cancel(reason: "Touch input was cancelled.")
            endSlide(cancelled: true)
            return
        }
        // A resting palm repeats empty frames; there is nothing to do.
        if contacts.isEmpty && lastContactCount == 0 { return }
        defer { updateWatchdog() }
        lastFrameTime = timestamp
        lastContactCount = contacts.count
        if !contacts.isEmpty {
            let count = Double(contacts.count)
            lastTouch = (contacts.reduce(0) { $0 + $1.x } / count, contacts.reduce(0) { $0 + $1.y } / count)
        }

        handleTaps(contacts, at: timestamp)

        let decision = recognizer.process(contacts: contacts, timestamp: timestamp, configuration: gestureConfiguration)
        // Remember where the pointer was the moment a finger lands on an edge. macOS
        // moves the pointer while the slide is still being confirmed; acceptance puts it back.
        let capturing = recognizer.isCapturing
        if capturing && !wasCapturing { captureCursor = contacts.count == 1 ? CGEvent(source: nil)?.location : nil }
        if !capturing { captureCursor = nil }
        wasCapturing = capturing
        // Two fingers on an edge would also scroll the app under the pointer.
        if capturing && contacts.count >= 2 { installScrollTap() }

        if contacts.isEmpty || decision.phase == .rejected || decision.ended {
            if decision.justRejected, decision.region != .none {
                if debugMode { print("↕️ Slide rejected: \(decision.reason)") }
                monitor?.report(.rejected(decision.reason))
            }
            endSlide(cancelled: decision.phase == .rejected)
            return
        }
        guard decision.phase == .accepted else { return }
        if decision.justAccepted {
            beginSlide(decision)
        } else if sliding, decision.delta != 0 {
            apply(decision)
        }
        // The bezel pulls in as a drop on the matching screen edge and follows the finger.
        if sliding, let edge = ScreenEdge(decision.region) {
            EdgeDroplet.shared.update(edge: edge, along: edge.isVertical ? decision.y : decision.x)
        }
    }

    func keyDown(at timestamp: Double) {
        guard isActive else { return }
        _ = recognizer.keyDown(at: timestamp)
        taps.keyDown(at: timestamp)
        endSlide(cancelled: true)
    }

    /// Ends any slide and forgets recognizer state, for restart, wake, sleep and disable.
    func reset() {
        recognizer.reset()
        taps.cancel()
        endSlide(cancelled: true)
        claimedButtons.removeAll()
        lastContactCount = 0
        wasCapturing = false
        captureCursor = nil
    }

    // MARK: Slides

    private func beginSlide(_ decision: GestureDecision) {
        guard !drainingForClick else {
            _ = recognizer.cancel(reason: "Click detected.")
            return
        }
        let option = CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
        guard let slot = layout.slot(for: decision.region, fingers: decision.fingers, option: option),
              let kind = EdgeControlKind(rawValue: layout.slide(slot)), kind != .off else {
            _ = recognizer.cancel(reason: "This edge has no control.")
            return
        }
        let settings = AppSettings.shared
        let now = ProcessInfo.processInfo.systemUptime
        feel = settings.feel
        slideSlot = slot
        slideKind = kind
        slideTravel = 0
        monitor?.report(.slideBegan(slot, kind))
        if kind.isDiscrete {
            discrete = kind
            steps.reset()
            if settings.tapOnSlideStart { HapticOutput.play(hapticStyle == .off ? .off : .soft) }
            if settings.holdPointer && decision.fingers == 1 { holdPointer() }
            if debugMode { print("↕️ Slide accepted: \(slot.rawValue) → \(kind.title)") }
            return
        }
        guard let control = kind.control else { return }
        guard let start = control.begin() else {
            LevelHUD.shared.showMessage(symbolName: control.symbolName, text: "\(control.title) not available")
            _ = recognizer.cancel(reason: "\(control.title) is not available on the current device.")
            if debugMode { print("↕️ Slide on \(slot.rawValue): \(control.title) not available") }
            return
        }
        self.control = control
        bounds = settings.bounds(for: control)
        notches = settings.notches(for: control)
        value = RelativeGestureValue(value: start)
        fineEngaged = false
        lastTargetCheck = now
        detents.spacing = settings.hapticSteps
        if let strength = detents.begin(value: start, at: now), settings.tapOnSlideStart { play(strength) }
        LevelHUD.shared.show(symbolName: control.symbolName, title: control.title, value: start)
        if settings.holdPointer && decision.fingers == 1 { holdPointer() }
        if debugMode { print("↕️ Slide accepted: \(slot.rawValue) → \(control.title) at \(Int((start * 100).rounded()))%") }
    }

    private func apply(_ decision: GestureDecision) {
        let settings = AppSettings.shared
        slideTravel += abs(decision.delta)
        if let kind = discrete {
            let direction = settings.reverseDirection ? -1.0 : 1.0
            let travel = decision.delta * direction * max(0.1, settings.sensitivity) * feel.accelerationScale(speed: decision.speed)
            let count = steps.add(travel, stepSize: kDiscreteStepTravel)
            guard count != 0 else { return }
            HapticOutput.play(hapticStyle)
            if monitor?.practicing == true { return }
            // A flick never fires a burst: at most three steps a frame.
            DispatchQueue.main.async { for _ in 0..<min(3, abs(count)) { kind.step(forward: count > 0) } }
            return
        }
        guard let control, var level = value else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Headphones connecting or a display going away ends the slide without a jump.
        if now - lastTargetCheck >= 0.25 {
            lastTargetCheck = now
            if control.targetChanged() {
                _ = recognizer.cancel(reason: "The output changed. Lift your finger to reset.")
                endSlide(cancelled: true)
                if debugMode { print("↕️ Slide ended: \(control.title) target changed") }
                return
            }
        }
        let fine = feel.isFine(inward: decision.inward)
        let entersFine = fine && !fineEngaged
        fineEngaged = fine
        let previous = level.value
        let requested = level.apply(delta: decision.delta, sensitivity: settings.sensitivity, inverted: settings.reverseDirection,
                                    bounds: bounds, scale: feel.scale(speed: decision.speed, inward: decision.inward),
                                    notches: notches, capture: 0.015)
        value = level
        guard abs(requested - previous) > 0.000_01 else {
            if entersFine { softCue(at: now) }
            return
        }
        LevelWriter.shared.request(requested, on: control)
        LevelHUD.shared.show(symbolName: control.symbolName, title: control.title, value: requested)
        // Arriving on a favourite or the middle notch: a soft tap, and the level rests there.
        let landed = notches.contains { abs($0 - requested) < 0.000_01 }
        if let strength = detents.update(value: requested, bounds: bounds, at: now) {
            play(strength)
        } else if landed || entersFine {
            softCue(at: now)
        }
    }

    /// The only way a slide ends. Safe to call when no slide is in progress.
    private func endSlide(cancelled: Bool) {
        let wasSliding = sliding
        if let slot = slideSlot {
            slideSlot = nil
            monitor?.report(.slideEnded(slot, slideKind, travel: slideTravel, cancelled: cancelled))
        }
        EdgeDroplet.shared.end()
        if control != nil {
            detents.end()
            // A normal lift lets the last value land; a cancel drops it.
            if cancelled {
                LevelWriter.shared.cancel()
            } else if control === VolumeControl.shared, AppSettings.shared.playsVolumeClick {
                // After the last write has had a moment to land, like the volume keys.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { Self.volumeClick?.stop(); Self.volumeClick?.play() }
            }
            control = nil
            value = nil
        }
        if scrollTap != nil {
            // Only a real slide's momentum is swallowed; a rejected touch scrolls on as normal.
            if wasSliding { momentumUntil = ProcessInfo.processInfo.systemUptime + 1.0 }
            scheduleScrollTapRemoval()
        }
        discrete = nil
        releasePointer()
        inputWatchdog?.invalidate()
        inputWatchdog = nil
    }

    private static let volumeClick = NSSound(contentsOfFile: "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff",
                                             byReference: true)

    /// Precision engaging, or landing on a notch: a soft tick.
    private func softCue(at time: Double) {
        guard hapticStyle != .off, detents.cue(at: time) else { return }
        HapticOutput.play(.soft)
    }

    private func play(_ strength: DetentStrength) {
        guard hapticStyle != .off else { return }
        switch strength {
        case .step: HapticOutput.play(hapticStyle)
        case .stop: HapticOutput.play(hapticStyle == .strong ? .strong : .crisp)
        }
    }

    /// If touch frames stop arriving mid-slide (sleep, a device going away), the
    /// pointer must not stay held.
    private func updateWatchdog() {
        guard recognizer.isCapturing else {
            inputWatchdog?.invalidate()
            inputWatchdog = nil
            return
        }
        guard inputWatchdog == nil else { return }
        scheduleWatchdog(after: 0.25)
    }

    private func scheduleWatchdog(after delay: Double) {
        let timer = Timer(timeInterval: max(0.001, delay), repeats: false) { [weak self] _ in
            guard let self else { return }
            self.inputWatchdog = nil
            guard self.recognizer.isCapturing else { return }
            let remaining = 0.25 - (ProcessInfo.processInfo.systemUptime - self.lastFrameTime)
            if remaining <= 0 {
                _ = self.recognizer.cancel(reason: "Touch tracking stopped. Lift your finger to reset.")
                self.endSlide(cancelled: true)
            } else {
                self.scheduleWatchdog(after: remaining)
            }
        }
        inputWatchdog = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: Pointer hold

    private func holdPointer() {
        guard !pointerHeld, let current = CGEvent(source: nil)?.location else { return }
        // CGEvent.location and CGWarpMouseCursorPosition share global display coordinates.
        heldPosition = captureCursor ?? current
        CGWarpMouseCursorPosition(heldPosition)
        installHoldTap()
        pointerHeld = true
        NSCursor.hide()
    }

    private func releasePointer() {
        guard pointerHeld else { return }
        pointerHeld = false
        removeHoldTap()
        NSCursor.unhide()
    }

    // MARK: Edge and corner taps

    private func handleTaps(_ contacts: [TouchContact], at timestamp: Double) {
        let pendingBefore = taps.pendingTap?.end
        guard let event = taps.process(contacts: contacts, timestamp: timestamp, configuration: tapConfiguration) else {
            // A first tap just landed in a corner: answer it where it happened.
            if let pending = taps.pendingTap, pending.end != pendingBefore,
               let corner = Corner(rawValue: pending.region.rawValue),
               TapGesture.allCases.contains(where: { tapAction(pending.region, $0) != nil }) {
                DispatchQueue.main.async { CornerFeedback.shared.ping(corner) }
            }
            if let pending = taps.pendingTap, pending.end != pendingBefore,
               let edge = ScreenEdge(pending.region),
               TapGesture.allCases.contains(where: { tapAction(pending.region, $0) != nil }) {
                let along = edge.isVertical ? lastTouch.y : lastTouch.x
                DispatchQueue.main.async { EdgeDroplet.shared.ping(edge: edge, along: along) }
            }
            if let pending = taps.pendingTap, pending.end != pendingBefore, let monitor {
                let region = pending.region
                DispatchQueue.main.async { monitor.report(.firstTap(region)) }
            }
            return
        }
        guard let action = tapAction(event.region, event.gesture) else { return }
        HapticOutput.play(hapticStyle)
        if debugMode { print("◰ \(event.region.rawValue) \(event.gesture.rawValue) → \(action.displayName)") }
        // Never inside the input tap: actions post events and pause between them.
        let monitor = self.monitor
        let edge = ScreenEdge(event.region)
        let along = edge.map { $0.isVertical ? lastTouch.y : lastTouch.x } ?? 0.5
        DispatchQueue.main.async {
            if let edge {
                EdgeDroplet.shared.fire(edge: edge, along: along, gesture: event.gesture, symbolName: action.symbolName)
            }
            monitor?.report(.tap(event.region, event.gesture, action))
            if monitor?.practicing == true {
                if let corner = Corner(rawValue: event.region.rawValue), CornerFeedback.shared.glows {
                    CornerSwell.shared.fire(corner, symbolName: action.symbolName)
                }
                return
            }
            if let corner = Corner(rawValue: event.region.rawValue) {
                CornerFeedback.shared.fire(corner, action: action)
            } else if CornerFeedback.shared.enabled {
                LevelHUD.shared.showMessage(symbolName: action.symbolName, text: action.shortName)
            }
            action.execute()
        }
    }

    // MARK: Event taps

    private func installEventTap() -> Bool {
        guard eventTap == nil else { return true }
        // No scrolling, no pointer movement and no typing: those stay entirely with
        // macOS. Every event this tap sees waits for the main thread, so keystrokes
        // come from the passive key monitor instead (AppDelegate.installKeyMonitor).
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: { _, type, event, _ in
            EdgeController.shared.handleEvent(type: type, event: event)
        }, userInfo: nil) else { return false }
        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        eventSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        watchTaps()
        return true
    }

    private func installHoldTap() {
        guard holdTap == nil else { return }
        let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: { _, type, event, _ in
            EdgeController.shared.handleHoldEvent(type: type, event: event)
        }, userInfo: nil) else { return }
        holdTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        holdSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        watchTaps()
    }

    private func installScrollTap() {
        guard scrollTap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: { _, type, event, _ in
            EdgeController.shared.handleScrollEvent(type: type, event: event)
        }, userInfo: nil) else { return }
        scrollTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        scrollSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        watchTaps()
    }

    private func removeScrollTap() {
        if let scrollTap {
            CGEvent.tapEnable(tap: scrollTap, enable: false)
            CFMachPortInvalidate(scrollTap)
        }
        if let scrollSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), scrollSource, .commonModes) }
        scrollTap = nil
        scrollSource = nil
        watchTaps()
    }

    /// Scroll events pass through this app only around a two-finger edge touch.
    private func scheduleScrollTapRemoval() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
            guard let self, self.scrollTap != nil, !self.recognizer.isCapturing, !self.sliding,
                  ProcessInfo.processInfo.systemUptime >= self.momentumUntil else { return }
            self.removeScrollTap()
        }
    }

    private func removeHoldTap() {
        if let holdTap {
            CGEvent.tapEnable(tap: holdTap, enable: false)
            CFMachPortInvalidate(holdTap)
        }
        if let holdSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), holdSource, .commonModes) }
        holdTap = nil
        holdSource = nil
        watchTaps()
    }

    private func removeTaps() {
        releasePointer()
        removeHoldTap()
        removeScrollTap()
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            CFMachPortInvalidate(eventTap)
        }
        if let eventSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), eventSource, .commonModes) }
        eventTap = nil
        eventSource = nil
        watchTaps()
    }

    /// The watchdog guards whichever taps are in the input path right now.
    private func watchTaps() {
        MainThreadWatchdog.shared.watch([eventTap, holdTap, scrollTap].compactMap { $0 })
    }

    /// macOS switched a tap off. It comes back only if access is really still
    /// there, and only now and then; otherwise the app steps out of the input path.
    private func recoverTap(_ tap: CFMachPort?, _ type: CGEventType) {
        let kind = type == .tapDisabledByTimeout ? "timeout" : "user input"
        DispatchQueue.main.async { [weak self] in
            guard let self, let tap, tap == self.eventTap || tap == self.holdTap || tap == self.scrollTap else { return }
            let trusted = Self.accessIsLive()
            if self.tapRecovery.mayResume(trusted: trusted, at: ProcessInfo.processInfo.systemUptime) {
                CGEvent.tapEnable(tap: tap, enable: true)
                if debugMode { print("🛑 Event tap disabled by \(kind); resumed") }
                return
            }
            self.reset()
            self.removeTaps()
            print("🛑 Event tap disabled by \(kind); removed")
            guard trusted else { return }
            // Trusted but timing out again and again: stand down, then come back.
            self.tapRestart?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.settingsChanged() }
            self.tapRestart = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
        }
    }

    // Runs in the input path, on the main thread: memory updates only.
    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reset()
            recoverTap(eventTap, type)
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == kSyntheticEventMarker { return pass }
        let now = ProcessInfo.processInfo.systemUptime
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        switch type {
        case .leftMouseUp, .rightMouseUp:
            return claimedButtons.remove(button) != nil ? nil : pass
        case .leftMouseDown, .rightMouseDown:
            // Tap-to-click arrives after the lift of a corner tap; that click belongs
            // to the corner, not the app under the pointer. A press with a finger down
            // is a real click. Apply every frame already received before deciding.
            drainingForClick = true
            drainTouchFrames()
            drainingForClick = false
            if lastContactCount == 0, now <= taps.claimsClicksUntil {
                claimedButtons.insert(button)
                return nil
            }
            taps.click()
            _ = recognizer.cancel(reason: "Click detected. Lift your finger before sliding.")
            endSlide(cancelled: true)
            return pass
        default:
            return pass
        }
    }

    /// Swallows scrolling while two fingers slide on an edge, and the momentum after.
    private func handleScrollEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            recoverTap(scrollTap, type)
            return pass
        }
        if recognizer.isCapturing || sliding { return nil }
        let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
        if momentum, ProcessInfo.processInfo.systemUptime < momentumUntil { return nil }
        // A new scroll began: the slide's momentum is over.
        if !momentum { momentumUntil = 0 }
        return pass
    }

    private func handleHoldEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            recoverTap(holdTap, type)
            return Unmanaged.passUnretained(event)
        }
        guard pointerHeld else { return Unmanaged.passUnretained(event) }
        // Never call back into the window server from inside its own tap: put the
        // pointer back on the next turn, once, however many moves arrive.
        if !warpScheduled {
            warpScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.warpScheduled = false
                if self.pointerHeld { CGWarpMouseCursorPosition(self.heldPosition) }
            }
        }
        return nil
    }
}

// MARK: - Main thread watchdog

/// An active event tap holds up every click and key until its callback returns.
/// If the main thread stops answering for a second, this switches the taps off
/// from its own queue so input keeps flowing.
private final class MainThreadWatchdog {
    static let shared = MainThreadWatchdog()
    static let limit: TimeInterval = 1.0

    private let queue = DispatchQueue(label: "MacGesture.watchdog", qos: .userInteractive)
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var lastAnswer = ProcessInfo.processInfo.systemUptime
    private var asked = false
    private var taps: [CFMachPort] = []
    private var tripped: TimeInterval?
    /// Main thread: called once the main thread is back after a trip.
    var onRecovered: (() -> Void)?

    /// Main thread: the taps currently in the input path (empty stops watching).
    func watch(_ taps: [CFMachPort]) {
        lock.lock()
        self.taps = taps
        lastAnswer = ProcessInfo.processInfo.systemUptime
        asked = false
        lock.unlock()
        if taps.isEmpty { timer?.cancel(); timer = nil; return }
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25, leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.check() }
        timer.resume()
        self.timer = timer
    }

    private func check() {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let silent = now - lastAnswer
        let watched = taps
        let alreadyTripped = tripped != nil
        let shouldAsk = !asked
        if shouldAsk { asked = true }
        if !alreadyTripped, silent > Self.limit, !watched.isEmpty { tripped = now }
        let trips = !alreadyTripped && tripped != nil
        lock.unlock()
        if trips {
            for tap in watched { CGEvent.tapEnable(tap: tap, enable: false) }
            print(String(format: "🛑 Main thread silent for %.1fs; event taps switched off", silent))
        }
        if shouldAsk {
            DispatchQueue.main.async { [weak self] in self?.answer() }
        }
    }

    private func answer() {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        lastAnswer = now
        asked = false
        let trippedAt = tripped
        tripped = nil
        lock.unlock()
        if trippedAt != nil { onRecovered?() }
    }
}
