// Portions adapted from Kinara (https://github.com/0x1p0/kinara), MIT License, Copyright (c) 2026 0x1p0.
import AppKit

enum EdgeControlKind: String, CaseIterable {
    case off, brightness, volume

    var title: String {
        switch self {
        case .off: return "Off"
        case .brightness: return "Brightness"
        case .volume: return "Volume"
        }
    }

    var control: LevelControl? {
        switch self {
        case .off: return nil
        case .brightness: return BrightnessControl.shared
        case .volume: return VolumeControl.shared
        }
    }
}

/// rawValue matches Kinara's TapRegion rawValue.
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

/// One-finger edge sliders and one-finger corner double-taps. Owns an input tap
/// for clicks and keys while either feature is on, and a pointer-hold tap only
/// while a slide is in progress. Scroll events never pass through the app.
final class EdgeController {
    static let shared = EdgeController()

    // Settings, main thread.
    var slidesEnabled = false
    var cornersEnabled = false
    var leftEdge: EdgeControlKind = .brightness
    var rightEdge: EdgeControlKind = .volume
    var cornerActions: [Corner: TapAction] = [:]

    var isActive: Bool { eventTap != nil }

    private var recognizer = EdgeGestureRecognizer()
    private var taps = EdgeTapRecognizer()
    private var gestureConfiguration = GestureConfiguration()
    private var tapConfiguration = TapConfiguration()
    private var lastFrameTime = 0.0
    private var lastContactCount = 0

    // The slide in progress.
    private var control: LevelControl?
    private var value: RelativeGestureValue?
    private var detents = DetentHaptics()
    /// Kinara's defaults: sliding inward from the edge trades range for control,
    /// and a quick flick covers more range than a slow, deliberate movement.
    private let feel = GestureFeel(precision: true, acceleration: true)
    private var fineEngaged = false
    private var lastTargetCheck = 0.0
    private var inputWatchdog: Timer?
    /// Set while frames are drained inside the input tap, where a slide must not
    /// begin: beginning reads Core Audio or DisplayServices, and the click that
    /// triggered the drain cancels the slide anyway.
    private var drainingForClick = false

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

    private func action(for corner: Corner) -> TapAction? {
        guard let action = cornerActions[corner], action.isEnabled, action != .customShortcut else { return nil }
        return action
    }

    // MARK: Settings

    /// Call after any setting changes, on launch, and when isEnabled changes. Installs or removes the tap.
    func settingsChanged() {
        var taps = TapConfiguration()
        taps.requiredFingers = 1
        taps.cornerFingers = 1
        taps.cornerSize = 0.14
        taps.typingCooldown = 0.45
        taps.slots = cornersEnabled ? Set(Corner.allCases.filter { action(for: $0) != nil }.map { "\($0.rawValue).doubleTap" }) : []
        tapConfiguration = taps

        var slides = GestureConfiguration()
        slides.requiredFingers = 1
        slides.leftWidth = 0.2
        slides.rightWidth = 0.2
        slides.activationThreshold = 4
        slides.typingCooldown = 0.45
        var regions = Set<GestureRegion>()
        if slidesEnabled && leftEdge != .off { regions.insert(.left) }
        if slidesEnabled && rightEdge != .off { regions.insert(.right) }
        slides.enabledRegions = regions
        // A touch that starts on a corner tap spot must travel further to become a slide.
        slides.tapGuard = taps
        gestureConfiguration = slides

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

        handleTaps(contacts, at: timestamp)

        let decision = recognizer.process(contacts: contacts, timestamp: timestamp, configuration: gestureConfiguration)
        // Remember where the pointer was the moment a finger lands on an edge. macOS
        // moves the pointer while the slide is still being confirmed; acceptance puts it back.
        let capturing = recognizer.isCapturing
        if capturing && !wasCapturing { captureCursor = contacts.count == 1 ? CGEvent(source: nil)?.location : nil }
        if !capturing { captureCursor = nil }
        wasCapturing = capturing

        if contacts.isEmpty || decision.phase == .rejected || decision.ended {
            if debugMode, decision.justRejected, decision.region != .none { print("↕️ Slide rejected: \(decision.reason)") }
            endSlide(cancelled: decision.phase == .rejected)
            return
        }
        guard decision.phase == .accepted else { return }
        if decision.justAccepted {
            beginSlide(decision)
        } else if value != nil, decision.delta != 0 {
            apply(decision)
        }
        // A drop of light on the matching screen edge follows the finger.
        if let control, value != nil {
            EdgeDroplet.shared.update(left: decision.region == .left, along: decision.y,
                                      tint: control is VolumeControl ? .systemTeal : .systemYellow)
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
        let kind = decision.region == .left ? leftEdge : decision.region == .right ? rightEdge : .off
        guard let control = kind.control else {
            _ = recognizer.cancel(reason: "This edge has no control.")
            return
        }
        guard let start = control.begin() else {
            LevelHUD.shared.showMessage(symbolName: control.symbolName, text: "\(control.title) not available")
            _ = recognizer.cancel(reason: "\(control.title) is not available on the current device.")
            if debugMode { print("↕️ Slide on \(decision.region.rawValue): \(control.title) not available") }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        self.control = control
        value = RelativeGestureValue(value: start)
        fineEngaged = false
        lastTargetCheck = now
        if let strength = detents.begin(value: start, at: now) { play(strength) }
        LevelHUD.shared.show(symbolName: control.symbolName, title: control.title, value: start)
        holdPointer()
        if debugMode { print("↕️ Slide accepted: \(decision.region.rawValue) → \(control.title) at \(Int((start * 100).rounded()))%") }
    }

    private func apply(_ decision: GestureDecision) {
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
        let requested = level.apply(delta: decision.delta, sensitivity: 1, inverted: false, bounds: 0...1,
                                    scale: feel.scale(speed: decision.speed, inward: decision.inward))
        value = level
        guard abs(requested - previous) > 0.000_01 else {
            if entersFine { softCue(at: now) }
            return
        }
        LevelWriter.shared.request(requested, on: control)
        LevelHUD.shared.show(symbolName: control.symbolName, title: control.title, value: requested)
        if let strength = detents.update(value: requested, bounds: 0...1, at: now) {
            play(strength)
        } else if entersFine {
            softCue(at: now)
        }
    }

    /// The only way a slide ends. Safe to call when no slide is in progress.
    private func endSlide(cancelled: Bool) {
        EdgeDroplet.shared.end()
        if control != nil {
            detents.end()
            // A normal lift lets the last value land; a cancel drops it.
            if cancelled { LevelWriter.shared.cancel() }
            control = nil
            value = nil
        }
        releasePointer()
        inputWatchdog?.invalidate()
        inputWatchdog = nil
    }

    /// Precision engaging: a soft tick, as in Kinara.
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

    // MARK: Corner taps

    private func handleTaps(_ contacts: [TouchContact], at timestamp: Double) {
        let pendingBefore = taps.pendingTap?.end
        guard let event = taps.process(contacts: contacts, timestamp: timestamp, configuration: tapConfiguration) else {
            // A first tap just landed in a corner: answer it where it happened.
            if let pending = taps.pendingTap, pending.end != pendingBefore,
               let corner = Corner(rawValue: pending.region.rawValue), action(for: corner) != nil {
                DispatchQueue.main.async { CornerFeedback.shared.ping(corner) }
            }
            return
        }
        guard let corner = Corner(rawValue: event.region.rawValue), let action = action(for: corner) else { return }
        HapticOutput.play(hapticStyle)
        if debugMode { print("◰ Corner double-tap: \(corner.rawValue) → \(action.displayName)") }
        // Never inside the input tap: actions post events and pause between them.
        DispatchQueue.main.async {
            CornerFeedback.shared.fire(corner, action: action)
            action.execute()
        }
    }

    // MARK: Event taps

    private func installEventTap() -> Bool {
        guard eventTap == nil else { return true }
        // No scrolling and no pointer movement: those stay entirely with macOS.
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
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
        MainThreadWatchdog.shared.watch([eventTap, holdTap].compactMap { $0 })
    }

    /// macOS switched a tap off. It comes back only if access is really still
    /// there, and only now and then; otherwise the app steps out of the input path.
    private func recoverTap(_ tap: CFMachPort?, _ type: CGEventType) {
        let kind = type == .tapDisabledByTimeout ? "timeout" : "user input"
        DispatchQueue.main.async { [weak self] in
            guard let self, let tap, tap == self.eventTap || tap == self.holdTap else { return }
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
        case .keyDown:
            keyDown(at: now)
            return pass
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
