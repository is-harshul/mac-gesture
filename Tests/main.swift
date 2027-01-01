import Foundation

// MARK: - Harness

var totalPassed = 0
var totalFailed = 0
var currentFailures = 0

func expect(_ condition: Bool, _ message: String, line: Int = #line) {
    if !condition {
        currentFailures += 1
        print("  FAIL (line \(line)): \(message)")
    }
}

func test(_ name: String, _ body: () -> Void) {
    currentFailures = 0
    body()
    if currentFailures == 0 {
        totalPassed += 1
        print("PASS \(name)")
    } else {
        totalFailed += 1
        print("FAIL \(name)")
    }
}

func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

// MARK: - Helpers

func makeFrame(_ records: [(id: Int32, state: Int32, x: Float, y: Float, major: Float, minor: Float)]) -> UnsafeMutableRawPointer {
    let bytes = max(records.count, 1) * MTLayout.stride
    let buf = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 16)
    buf.initializeMemory(as: UInt8.self, repeating: 0, count: bytes)
    for (i, r) in records.enumerated() {
        let base = i * MTLayout.stride
        buf.storeBytes(of: r.id, toByteOffset: base + MTLayout.pathIndex, as: Int32.self)
        buf.storeBytes(of: r.state, toByteOffset: base + MTLayout.state, as: Int32.self)
        buf.storeBytes(of: r.x, toByteOffset: base + MTLayout.normX, as: Float.self)
        buf.storeBytes(of: r.y, toByteOffset: base + MTLayout.normY, as: Float.self)
        buf.storeBytes(of: r.major, toByteOffset: base + MTLayout.majorAxis, as: Float.self)
        buf.storeBytes(of: r.minor, toByteOffset: base + MTLayout.minorAxis, as: Float.self)
    }
    return buf
}

// MARK: - Contact parsing tests

func testParseKeepsOnlyTouchingStates() {
    let f = makeFrame([
        (5, 4, 0.25, 0.75, 9, 7),
        (6, 3, 0.5, 0.5, 8, 6),
        (7, 7, 0.1, 0.1, 5, 5),
    ])
    defer { f.deallocate() }
    let c = parseContacts(f, count: 3)
    expect(c?.count == 2, "expected 2 contacts, got \(String(describing: c?.count))")
    expect(c?.map { $0.id } == [5, 6], "ids should be [5, 6]")
    if let first = c?.first {
        expect(near(first.x, 0.25), "x")
        expect(near(first.y, 0.75), "y")
        expect(near(first.major, 9), "major")
        expect(near(first.minor, 7), "minor")
    }
}

func testParseEmptyFrame() {
    let c = parseContacts(nil, count: 0)
    expect(c != nil && c!.isEmpty, "empty frame should parse to []")
}

func testParseRejectsNilPointerWithCount() {
    expect(parseContacts(nil, count: 2) == nil, "nil pointer with count > 0 should be nil")
}

func testParseRejectsTooManyContacts() {
    let f = makeFrame([(1, 4, 0.5, 0.5, 5, 5)])
    defer { f.deallocate() }
    expect(parseContacts(f, count: 17) == nil, "count 17 should be nil")
}

func testParseRejectsBadState() {
    let f = makeFrame([(1, 9, 0.5, 0.5, 5, 5)])
    defer { f.deallocate() }
    expect(parseContacts(f, count: 1) == nil, "state 9 should be nil")
}

func testParseRejectsOutOfRangePosition() {
    let a = makeFrame([(1, 4, 1.5, 0.5, 5, 5)])
    defer { a.deallocate() }
    expect(parseContacts(a, count: 1) == nil, "x 1.5 should be nil")
    let b = makeFrame([(1, 4, .nan, 0.5, 5, 5)])
    defer { b.deallocate() }
    expect(parseContacts(b, count: 1) == nil, "x NaN should be nil")
}

func testParseDropsImplausibleSize() {
    let f = makeFrame([(1, 4, 0.5, 0.5, 250, 7)])
    defer { f.deallocate() }
    let c = parseContacts(f, count: 1)
    expect(c?.count == 1, "one contact expected")
    expect(c?.first?.major == 0 && c?.first?.minor == 0, "size should be zeroed")
}

func testParseSkipsHoverWithBadPosition() {
    let f = makeFrame([
        (1, 1, .nan, 0.5, 5, 5),
        (2, 4, 0.5, 0.5, 5, 5),
    ])
    defer { f.deallocate() }
    let c = parseContacts(f, count: 2)
    expect(c?.count == 1, "hover record skipped, 1 contact expected")
}

// MARK: - Palm filter tests

func c(_ id: Int32, _ x: Double, _ y: Double, major: Double = 8, minor: Double = 7) -> TouchContact {
    TouchContact(id: id, x: x, y: y, major: major, minor: minor)
}

func testWideContactIsPalm() {
    var f = PalmFilter()
    let r = f.filter([c(1, 0.5, 0.5, major: 20, minor: 12)])
    expect(r.fingers.isEmpty, "wide contact is not a finger")
    expect(r.newPalms == 1, "one new palm")
    expect(near(r.palmSize, 20), "palmSize 20, got \(r.palmSize)")
}

func testLongStillContactIsPalm() {
    var f = PalmFilter()
    let r = f.filter([c(1, 0.5, 0.5, major: 18, minor: 7)])
    expect(r.fingers.isEmpty, "long still contact is a palm")
}

func testLongMovingContactStaysFinger() {
    var f = PalmFilter()
    _ = f.filter([c(1, 0.50, 0.5)])
    let r = f.filter([c(1, 0.55, 0.5, major: 18, minor: 7)])
    expect(r.fingers.count == 1, "fast swipe stays a finger")
}

func testPalmIsSticky() {
    var f = PalmFilter()
    _ = f.filter([c(1, 0.5, 0.5, major: 14, minor: 12)])
    let r = f.filter([c(1, 0.5, 0.5, major: 8, minor: 6)])
    expect(r.fingers.isEmpty, "palm stays palm")
    expect(r.newPalms == 0, "not a new palm")
}

func testIdReuseAfterLift() {
    var f = PalmFilter()
    _ = f.filter([c(1, 0.5, 0.5, major: 14, minor: 12)])
    _ = f.filter([])
    let r = f.filter([c(1, 0.5, 0.5, major: 8, minor: 6)])
    expect(r.fingers.count == 1, "reused id is a finger")
}

func testIdForgottenWhenAbsent() {
    var f = PalmFilter()
    _ = f.filter([c(1, 0.3, 0.5, major: 14, minor: 12), c(2, 0.6, 0.5)])
    _ = f.filter([c(2, 0.6, 0.5)])
    let r = f.filter([c(1, 0.3, 0.5, major: 8, minor: 6), c(2, 0.6, 0.5)])
    expect(r.fingers.count == 2, "id 1 forgotten while absent, got \(r.fingers.count)")
}

func testFingerGrowingIntoPalmWithdraws() {
    var f = PalmFilter()
    _ = f.filter([c(1, 0.5, 0.5)])
    let r = f.filter([c(1, 0.5, 0.5, major: 14, minor: 11)])
    expect(r.withdrewFinger, "withdrewFinger")
    expect(r.fingers.isEmpty, "no fingers")
}

func testZeroShapeIsFinger() {
    var f = PalmFilter()
    let r = f.filter([c(1, 0.5, 0.5, major: 0, minor: 0)])
    expect(r.fingers.count == 1, "zero shape is a finger")
    expect(r.newPalms == 0, "no palms")
}

func testFingersBesidePalmSurvive() {
    var f = PalmFilter()
    let r = f.filter([
        c(1, 0.2, 0.5, major: 20, minor: 12),
        c(2, 0.4, 0.5), c(3, 0.5, 0.5), c(4, 0.6, 0.5),
    ])
    expect(r.fingers.count == 3, "three fingers survive, got \(r.fingers.count)")
}

// MARK: - Tap recognizer tests

func fingers(_ n: Int, dx: Double = 0) -> [TouchContact] {
    (0..<n).map { i in
        let id = i + 1
        return TouchContact(id: Int32(id), x: 0.2 * Double(id) + dx, y: 0.5, major: 8, minor: 7)
    }
}

func tapConfig() -> TapConfig {
    var config = TapConfig()
    config.enabledCounts = [3, 4]
    return config
}

func rejection(_ v: TapVerdict?) -> (fingers: Int, reason: RejectReason, duration: Double, travel: Double)? {
    if case let .rejected(fingers, reason, duration, travel)? = v { return (fingers, reason, duration, travel) }
    return nil
}

func testThreeFingerTap() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    expect(r.process(contacts: fingers(3), timestamp: 0.00, config: cfg) == nil, "start nil")
    expect(r.process(contacts: fingers(3), timestamp: 0.05, config: cfg) == nil, "hold nil")
    expect(r.process(contacts: fingers(2), timestamp: 0.06, config: cfg) == .tap(fingers: 3), "tap")
}

func testTooLongRejected() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    _ = r.process(contacts: fingers(3), timestamp: 0.00, config: cfg)
    let v = rejection(r.process(contacts: fingers(2), timestamp: 0.20, config: cfg))
    expect(v?.reason == .duration, "duration")
    expect(v?.fingers == 3, "fingers")
}

func testTooShortRejected() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    _ = r.process(contacts: fingers(3), timestamp: 0.00, config: cfg)
    expect(rejection(r.process(contacts: fingers(2), timestamp: 0.01, config: cfg))?.reason == .duration, "duration")
}

func testMovementRejected() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    _ = r.process(contacts: fingers(3), timestamp: 0.00, config: cfg)
    let base = fingers(3)
    let moved = [base[0], TouchContact(id: 2, x: base[1].x + 0.05, y: 0.5, major: 8, minor: 7), base[2]]
    _ = r.process(contacts: moved, timestamp: 0.04, config: cfg)
    expect(rejection(r.process(contacts: fingers(2), timestamp: 0.06, config: cfg))?.reason == .movement, "movement")
}

func testUniformSmallMovementAccepted() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    _ = r.process(contacts: fingers(3), timestamp: 0.00, config: cfg)
    _ = r.process(contacts: fingers(3, dx: 0.01), timestamp: 0.04, config: cfg)
    expect(r.process(contacts: fingers(2, dx: 0.01), timestamp: 0.06, config: cfg) == .tap(fingers: 3), "tap")
}

func testUpgradeResetsTimer() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    _ = r.process(contacts: fingers(3), timestamp: 0.00, config: cfg)
    _ = r.process(contacts: fingers(4), timestamp: 0.10, config: cfg)
    expect(r.process(contacts: fingers(3), timestamp: 0.15, config: cfg) == .tap(fingers: 4), "tap 4")
}

func testNoSecondVerdictUntilFullLift() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    _ = r.process(contacts: fingers(4), timestamp: 0.00, config: cfg)
    expect(r.process(contacts: fingers(3), timestamp: 0.05, config: cfg) == .tap(fingers: 4), "tap 4")
    expect(r.process(contacts: fingers(3), timestamp: 0.06, config: cfg) == nil, "3 nil")
    expect(r.process(contacts: fingers(2), timestamp: 0.09, config: cfg) == nil, "2 nil")
    expect(r.process(contacts: fingers(1), timestamp: 0.10, config: cfg) == nil, "1 nil")
    expect(r.process(contacts: [], timestamp: 0.11, config: cfg) == nil, "0 nil")
    _ = r.process(contacts: fingers(3), timestamp: 1.00, config: cfg)
    expect(r.process(contacts: fingers(2), timestamp: 1.06, config: cfg) == .tap(fingers: 3), "fresh tap")
}

func testNotConfiguredRejected() {
    var r = MultiFingerTapRecognizer()
    var cfg = tapConfig()
    cfg.enabledCounts = [3]
    _ = r.process(contacts: fingers(5), timestamp: 0.00, config: cfg)
    let v = rejection(r.process(contacts: fingers(4), timestamp: 0.05, config: cfg))
    expect(v?.reason == .notConfigured, "notConfigured")
    expect(v?.fingers == 5, "fingers")
}

func testTypingCooldownRejects() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    r.keyDown(at: 1.0)
    _ = r.process(contacts: fingers(3), timestamp: 1.20, config: cfg)
    expect(rejection(r.process(contacts: fingers(2), timestamp: 1.26, config: cfg))?.reason == .typing, "typing")
    _ = r.process(contacts: [], timestamp: 1.30, config: cfg)
    _ = r.process(contacts: fingers(3), timestamp: 1.50, config: cfg)
    expect(r.process(contacts: fingers(2), timestamp: 1.56, config: cfg) == .tap(fingers: 3), "tap after cooldown")
}

func testKeyDownDuringTouchRejects() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    _ = r.process(contacts: fingers(3), timestamp: 2.00, config: cfg)
    r.keyDown(at: 2.03)
    expect(rejection(r.process(contacts: fingers(2), timestamp: 2.06, config: cfg))?.reason == .typing, "typing")
}

func testCooldownZeroDisablesTyping() {
    var r = MultiFingerTapRecognizer()
    var cfg = tapConfig()
    cfg.typingCooldown = 0
    r.keyDown(at: 1.0)
    _ = r.process(contacts: fingers(3), timestamp: 1.01, config: cfg)
    expect(r.process(contacts: fingers(2), timestamp: 1.07, config: cfg) == .tap(fingers: 3), "tap")
}

func testCancelBlocksUntilFullLift() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    _ = r.process(contacts: fingers(3), timestamp: 0.00, config: cfg)
    r.cancel()
    expect(r.process(contacts: fingers(3), timestamp: 0.03, config: cfg) == nil, "3 nil")
    expect(r.process(contacts: fingers(2), timestamp: 0.06, config: cfg) == nil, "2 nil")
    expect(r.process(contacts: [], timestamp: 0.07, config: cfg) == nil, "0 nil")
    _ = r.process(contacts: fingers(3), timestamp: 1.00, config: cfg)
    expect(r.process(contacts: fingers(2), timestamp: 1.06, config: cfg) == .tap(fingers: 3), "tap")
}

func testReplacedFingerRejected() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    func ids(_ list: [Int32]) -> [TouchContact] {
        list.map { TouchContact(id: $0, x: 0.2 * Double($0), y: 0.5, major: 8, minor: 7) }
    }
    _ = r.process(contacts: ids([1, 2, 3]), timestamp: 0.00, config: cfg)
    _ = r.process(contacts: ids([1, 2, 4]), timestamp: 0.04, config: cfg)
    expect(rejection(r.process(contacts: ids([1, 2]), timestamp: 0.06, config: cfg))?.reason == .unstable, "unstable")
}

func testTwoFingersNeverTrack() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    expect(r.process(contacts: fingers(2), timestamp: 0.00, config: cfg) == nil, "2 nil")
    expect(r.process(contacts: fingers(1), timestamp: 0.05, config: cfg) == nil, "1 nil")
    expect(r.process(contacts: [], timestamp: 0.06, config: cfg) == nil, "0 nil")
}

func testRejectionCarriesMeasurements() {
    var r = MultiFingerTapRecognizer()
    let cfg = tapConfig()
    _ = r.process(contacts: fingers(3), timestamp: 0.00, config: cfg)
    let v = rejection(r.process(contacts: fingers(2), timestamp: 0.20, config: cfg))
    expect(v != nil && abs(v!.duration - 0.20) < 1e-9, "duration")
    expect(v?.travel == 0, "travel")
}

// MARK: - Pipeline tests

func palm() -> TouchContact { c(9, 0.5, 0.1, major: 26, minor: 16) }

func testPipelinePalmPlusThreeFingersTaps() {
    var p = TouchPipeline()
    let cfg = tapConfig()
    let o1 = p.handle(contacts: fingers(3) + [palm()], timestamp: 0.00, now: 0.00, config: cfg)
    expect(o1.palmsIgnored == 1, "palmsIgnored")
    expect(o1.palmSize == 26, "palmSize")
    expect(o1.verdict == nil, "start nil")
    _ = p.handle(contacts: fingers(3) + [palm()], timestamp: 0.05, now: 0.05, config: cfg)
    let o3 = p.handle(contacts: fingers(2) + [palm()], timestamp: 0.06, now: 0.06, config: cfg)
    expect(o3.verdict == .tap(fingers: 3), "tap")
}

func testPipelinePalmPlusTwoFingersNoTap() {
    var p = TouchPipeline()
    let cfg = tapConfig()
    let a = p.handle(contacts: fingers(2) + [palm()], timestamp: 0.00, now: 0.00, config: cfg)
    let b = p.handle(contacts: fingers(1) + [palm()], timestamp: 0.06, now: 0.06, config: cfg)
    expect(a.verdict == nil && b.verdict == nil, "no verdicts")
}

func testPipelinePalmRejectionOffCountsPalm() {
    var p = TouchPipeline()
    p.palmRejection = false
    var cfg = TapConfig()
    cfg.enabledCounts = [3]
    _ = p.handle(contacts: fingers(2) + [palm()], timestamp: 0.00, now: 0.00, config: cfg)
    let o = p.handle(contacts: fingers(1) + [palm()], timestamp: 0.06, now: 0.06, config: cfg)
    expect(o.verdict == .tap(fingers: 3), "palm counted")
}

func testPipelineStaleFrameCancels() {
    var p = TouchPipeline()
    let cfg = tapConfig()
    _ = p.handle(contacts: fingers(3), timestamp: 0.00, now: 0.00, config: cfg)
    let stale = p.handle(contacts: fingers(3), timestamp: 0.04, now: 0.30, config: cfg)
    expect(stale.cancelled == "stale", "stale")
    expect(p.handle(contacts: fingers(2), timestamp: 0.06, now: 0.06, config: cfg).verdict == nil, "blocked")
    _ = p.handle(contacts: [], timestamp: 0.07, now: 0.07, config: cfg)
    _ = p.handle(contacts: fingers(3), timestamp: 1.00, now: 1.00, config: cfg)
    expect(p.handle(contacts: fingers(2), timestamp: 1.06, now: 1.06, config: cfg).verdict == .tap(fingers: 3), "fresh tap")
}

func testPipelineMalformedCancels() {
    var p = TouchPipeline()
    let cfg = tapConfig()
    _ = p.handle(contacts: fingers(3), timestamp: 0.00, now: 0.00, config: cfg)
    expect(p.handle(contacts: nil, timestamp: 0.03, now: 0.03, config: cfg).cancelled == "malformed", "malformed")
    expect(p.handle(contacts: fingers(2), timestamp: 0.06, now: 0.06, config: cfg).verdict == nil, "blocked")
}

func testPipelineFingerBecomingPalmCancels() {
    var p = TouchPipeline()
    let cfg = tapConfig()
    _ = p.handle(contacts: fingers(3), timestamp: 0.00, now: 0.00, config: cfg)
    var grown = fingers(3)
    grown[0] = c(1, grown[0].x, grown[0].y, major: 14, minor: 12)
    expect(p.handle(contacts: grown, timestamp: 0.03, now: 0.03, config: cfg).cancelled == "palm", "palm")
    expect(p.handle(contacts: fingers(2), timestamp: 0.06, now: 0.06, config: cfg).verdict == nil, "blocked")
}

func testPipelineKeyDownForwards() {
    var p = TouchPipeline()
    let cfg = tapConfig()
    p.keyDown(at: 1.0)
    _ = p.handle(contacts: fingers(3), timestamp: 1.10, now: 1.10, config: cfg)
    expect(rejection(p.handle(contacts: fingers(2), timestamp: 1.16, now: 1.16, config: cfg).verdict)?.reason == .typing, "typing")
}

// MARK: - Haptic gate tests

func testHapticGateFirstPulseAllowed() {
    var g = HapticGate()
    expect(g.allow(at: 10.0), "first pulse allowed")
}

func testHapticGateBlocksWithinInterval() {
    var g = HapticGate()
    _ = g.allow(at: 10.0)
    expect(!g.allow(at: 10.03), "within interval blocked")
    expect(g.allow(at: 10.05), "refused call must not move the window")
}

func testHapticGateRejectsNonFiniteTime() {
    var g = HapticGate()
    expect(!g.allow(at: .nan), "nan refused")
    expect(g.allow(at: 1.0), "later finite time allowed")
}

func testRetryScheduleYieldsDelaysInOrder() {
    var schedule = RetrySchedule()
    var got: [Double] = []
    for _ in 0..<7 { if let d = schedule.nextDelay() { got.append(d) } }
    expect(got == [0.5, 1, 2, 3, 5, 8, 12], "delays in order, got \(got)")
}

func testRetryScheduleEnds() {
    var schedule = RetrySchedule()
    for _ in 0..<7 { _ = schedule.nextDelay() }
    expect(schedule.nextDelay() == nil, "eighth call is nil")
    expect(schedule.nextDelay() == nil, "ninth call is nil")
}

// MARK: - Frame inbox tests

func oneContactFrame(_ t: Double) -> TouchFrame { TouchFrame(contacts: [TouchContact(id: 1, x: 0.5, y: 0.5)], timestamp: t) }

func testInboxFirstEnqueueSchedules() {
    let inbox = FrameInbox()
    expect(inbox.enqueue(oneContactFrame(1)), "first enqueue schedules")
    expect(!inbox.enqueue(oneContactFrame(2)), "second does not")
    let batch = inbox.takeBatch()
    expect(batch.count == 2 && batch[0].timestamp == 1 && batch[1].timestamp == 2, "batch in order")
    expect(inbox.enqueue(oneContactFrame(3)), "schedules again after drain")
}

func testInboxOverflowPoisonsUntilLift() {
    let inbox = FrameInbox(capacity: 4)
    for i in 0..<6 { inbox.enqueue(oneContactFrame(Double(i))) }
    inbox.enqueue(TouchFrame(contacts: [], timestamp: 6))
    inbox.enqueue(oneContactFrame(7))
    let batch = inbox.takeBatch()
    expect(batch.count == 3, "poison, lift, fresh frame; got \(batch.count)")
    if batch.count == 3 {
        expect(batch[0].contacts == nil, "poison frame first")
        expect(batch[1].contacts?.isEmpty == true, "lift second")
        expect(batch[2].contacts?.count == 1, "fresh frame third")
    }
}

func testInboxClear() {
    let inbox = FrameInbox()
    inbox.enqueue(oneContactFrame(1))
    inbox.enqueue(oneContactFrame(2))
    inbox.clear()
    expect(inbox.takeBatch().isEmpty, "cleared")
    expect(inbox.enqueue(oneContactFrame(3)), "schedules after clear")
}

func testPipelineOutputCarriesFingers() {
    let palm = TouchContact(id: 9, x: 0.5, y: 0.2, major: 26, minor: 16)
    let f1 = TouchContact(id: 1, x: 0.3, y: 0.6, major: 8, minor: 7)
    let f2 = TouchContact(id: 2, x: 0.4, y: 0.6, major: 8, minor: 7)
    var p = TouchPipeline()
    var out = p.handle(contacts: [palm, f1, f2], timestamp: 1, now: 1, config: TapConfig())
    expect(out.fingers.count == 2, "palm filtered out")
    p = TouchPipeline()
    p.palmRejection = false
    out = p.handle(contacts: [palm, f1, f2], timestamp: 1, now: 1, config: TapConfig())
    expect(out.fingers.count == 3, "palm kept when rejection off")
    out = p.handle(contacts: nil, timestamp: 1, now: 1, config: TapConfig())
    expect(out.fingers.isEmpty, "malformed has no fingers")
}

// MARK: - Edge slide recognizer tests

func t(_ id: Int32, _ x: Double, _ y: Double) -> TouchContact { TouchContact(id: id, x: x, y: y) }

func slideConfig() -> GestureConfiguration {
    var c = GestureConfiguration()
    c.requiredFingers = 1
    c.enabledRegions = [.left, .right]
    return c
}

@discardableResult
func slide(_ r: inout EdgeGestureRecognizer, _ c: GestureConfiguration, start: Double = 1, x: Double = 0.10,
           twoFingers: Bool = false) -> GestureDecision {
    var d = GestureDecision()
    for i in 0...12 {
        let y = 0.40 + 0.004 * Double(i)
        let contacts = twoFingers ? [t(1, x, y), t(2, x + 0.05, y)] : [t(1, x, y)]
        d = r.process(contacts: contacts, timestamp: start + Double(i) * 0.01, configuration: c)
    }
    return d
}

func testSlideAcceptsDeliberateOneFingerSwipe() {
    var r = EdgeGestureRecognizer()
    let d = slide(&r, slideConfig())
    expect(d.phase == .accepted && d.region == .left && d.fingers == 1, "accepted on left with one finger: \(d.reason)")
}

func testSlideDeltaFollowsFinger() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    slide(&r, c)
    let d = r.process(contacts: [t(1, 0.10, 0.450)], timestamp: 1.13, configuration: c)
    expect(abs(d.delta - 0.002) < 1e-9, "delta \(d.delta)")
}

func testSlideRightEdge() {
    var r = EdgeGestureRecognizer()
    let d = slide(&r, slideConfig(), x: 0.90)
    expect(d.phase == .accepted && d.region == .right, "accepted on right")
}

func testSlideCenterStartRejected() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    _ = r.process(contacts: [t(1, 0.5, 0.4)], timestamp: 1, configuration: c)
    for i in 1...15 { _ = r.process(contacts: [t(1, 0.1, 0.4 + Double(i) * 0.01)], timestamp: 1 + Double(i) * 0.01, configuration: c) }
    expect(r.decision.phase == .rejected && r.decision.region == .none, "center-to-edge cannot activate")
}

func testSlideMicroContactRejected() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    _ = r.process(contacts: [t(1, 0.1, 0.4)], timestamp: 1, configuration: c)
    let early = r.process(contacts: [t(1, 0.1, 0.5)], timestamp: 1.02, configuration: c)
    expect(early.phase == .gathering && early.delta == 0, "still gathering")
    expect(r.process(contacts: [], timestamp: 1.03, configuration: c).phase == .rejected, "lift rejects")
}

func testSlideSecondFingerLocksOut() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    slide(&r, c)
    _ = r.process(contacts: [t(1, 0.1, 0.45), t(2, 0.12, 0.45)], timestamp: 1.13, configuration: c)
    expect(r.process(contacts: [t(1, 0.1, 0.46)], timestamp: 1.14, configuration: c).phase == .rejected, "locked out")
}

func testSlideTwoFingerStartNeverAccepts() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    var accepted = false
    for i in 0...12 {
        let y = 0.40 + 0.004 * Double(i)
        if r.process(contacts: [t(1, 0.10, y), t(2, 0.15, y)], timestamp: 1 + Double(i) * 0.01, configuration: c).phase == .accepted { accepted = true }
    }
    expect(!accepted && r.decision.phase == .rejected, "two fingers never slide")
}

func testSlideIdentityReplacementRejected() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    slide(&r, c)
    expect(r.process(contacts: [t(9, 0.1, 0.452)], timestamp: 1.13, configuration: c).phase == .rejected, "new id rejected")
}

func testSlideRestingFingerRejected() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    for i in 0...50 { _ = r.process(contacts: [t(1, 0.1, 0.4)], timestamp: 1 + Double(i) * 0.01, configuration: c) }
    expect(r.decision.phase == .rejected, "resting rejected")
    expect(r.process(contacts: [t(1, 0.1, 0.5)], timestamp: 1.51, configuration: c).phase == .rejected, "cannot rearm without lift")
    _ = r.process(contacts: [], timestamp: 1.52, configuration: c)
    expect(r.process(contacts: [t(2, 0.1, 0.4)], timestamp: 1.53, configuration: c).phase == .gathering, "fresh contact gathers")
}

func testSlideJitterRejected() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    for i in 0...16 { _ = r.process(contacts: [t(1, 0.1, i % 2 == 0 ? 0.4 : 0.405)], timestamp: 1 + Double(i) * 0.01, configuration: c) }
    expect(r.decision.phase == .rejected, "jitter rejected")
}

func testSlideTrackingGapRejected() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    slide(&r, c)
    expect(r.process(contacts: [t(1, 0.1, 0.5)], timestamp: 1.5, configuration: c).phase == .rejected, "gap rejected")
}

func testSlideHorizontalMotionRejected() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    for i in 0...12 { _ = r.process(contacts: [t(1, 0.1 + Double(i) * 0.003, 0.4)], timestamp: 1 + Double(i) * 0.01, configuration: c) }
    expect(r.decision.phase == .rejected, "sideways rejected")
}

func testSlideTypingCooldown() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    _ = r.keyDown(at: 1.0)
    expect(slide(&r, c, start: 1.1).phase == .rejected, "blocked during cooldown")
    _ = r.process(contacts: [], timestamp: 1.3, configuration: c)
    expect(slide(&r, c, start: 2.0).phase == .accepted, "accepted after cooldown")
}

func testSlideRejectedStaysRejectedUntilLift() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    _ = r.process(contacts: [t(1, 0.5, 0.4)], timestamp: 1, configuration: c)
    var stuck = true
    for i in 1...20 {
        if r.process(contacts: [t(1, 0.1, 0.4 + Double(i) * 0.004)], timestamp: 1 + Double(i) * 0.01, configuration: c).phase != .rejected { stuck = false }
    }
    expect(stuck, "stays rejected")
    _ = r.process(contacts: [], timestamp: 1.3, configuration: c)
    expect(slide(&r, c, start: 2).phase == .accepted, "accepts after lift")
}

func testSlideDisabledRegionRejected() {
    var c = slideConfig()
    c.enabledRegions = [.right]
    var r = EdgeGestureRecognizer()
    expect(r.process(contacts: [t(1, 0.1, 0.4)], timestamp: 1, configuration: c).phase == .rejected, "disabled edge")
}

func testSlideSettingsChangeCancels() {
    let c = slideConfig()
    var r = EdgeGestureRecognizer()
    slide(&r, c)
    var changed = c
    changed.leftWidth = 0.3
    expect(r.process(contacts: [t(1, 0.1, 0.452)], timestamp: 1.13, configuration: changed).phase == .rejected, "settings change cancels")
}

// MARK: - Corner tap tests

func cornerConfig() -> TapConfiguration {
    var c = TapConfiguration()
    c.requiredFingers = 1
    c.cornerFingers = 1
    c.slots = ["topLeftCorner.doubleTap"]
    return c
}

@discardableResult
func tap(_ r: inout EdgeTapRecognizer, _ c: TapConfiguration, at start: Double, x: Double = 0.05, y: Double = 0.95,
         hold: Double = 0.06, travel: Double = 0, contacts: Int = 1) -> TapEvent? {
    var steps = [start]
    var s = start + 0.03
    while s < start + hold - 1e-9 { steps.append(s); s += 0.03 }
    for (i, time) in steps.enumerated() {
        let dy = steps.count > 1 ? travel * Double(i) / Double(steps.count - 1) : 0
        let fingers = (0..<contacts).map { t(Int32($0 + 1), x + Double($0) * 0.01, y - dy) }
        _ = r.process(contacts: fingers, timestamp: time, configuration: c)
    }
    return r.process(contacts: [], timestamp: start + hold, configuration: c)
}

func testCornerDoubleTapFires() {
    let c = cornerConfig()
    var r = EdgeTapRecognizer()
    expect(tap(&r, c, at: 1.0) == nil, "first tap waits")
    expect(tap(&r, c, at: 1.20) == TapEvent(region: .topLeftCorner, gesture: .doubleTap), "second tap fires")
}

func testCornerSingleTapDoesNothing() {
    var r = EdgeTapRecognizer()
    expect(tap(&r, cornerConfig(), at: 1.0) == nil, "single tap")
}

func testCornerSlowSecondTapDoesNothing() {
    let c = cornerConfig()
    var r = EdgeTapRecognizer()
    tap(&r, c, at: 1.0)
    expect(tap(&r, c, at: 1.56) == nil, "too slow")
}

func testCornerWithoutActionIgnored() {
    let c = cornerConfig()
    var r = EdgeTapRecognizer()
    tap(&r, c, at: 1.0, x: 0.95)
    expect(tap(&r, c, at: 1.2, x: 0.95) == nil, "no action in top-right")
}

func testCornerTapWithTwoFingersIgnored() {
    let c = cornerConfig()
    var r = EdgeTapRecognizer()
    tap(&r, c, at: 1.0, contacts: 2)
    expect(tap(&r, c, at: 1.2, contacts: 2) == nil, "two fingers ignored")
}

func testCornerTapTooLongIgnored() {
    let c = cornerConfig()
    var r = EdgeTapRecognizer()
    tap(&r, c, at: 1.0, hold: 0.30)
    expect(tap(&r, c, at: 1.40) == nil, "long first tap does not count")
}

func testCornerTapWithTravelIgnored() {
    let c = cornerConfig()
    var r = EdgeTapRecognizer()
    tap(&r, c, at: 1.0, travel: 0.04)
    expect(tap(&r, c, at: 1.2, travel: 0.04) == nil, "moving taps ignored")
}

func testCornerTapClaimsClick() {
    var r = EdgeTapRecognizer()
    tap(&r, cornerConfig(), at: 1.0)
    expect(abs(r.claimsClicksUntil - 1.46) < 1e-9, "claims until \(r.claimsClicksUntil)")
}

func testCornerTapAfterTypingIgnored() {
    let c = cornerConfig()
    var r = EdgeTapRecognizer()
    r.keyDown(at: 1.0)
    tap(&r, c, at: 1.1)
    expect(tap(&r, c, at: 1.3) == nil, "typing blocks")
}

func testCornerClickCancelsPending() {
    let c = cornerConfig()
    var r = EdgeTapRecognizer()
    tap(&r, c, at: 1.0)
    r.click()
    expect(tap(&r, c, at: 1.2) == nil, "click cancels")
}

// MARK: - Tap recovery, level and detent tests

func testTapRecoveryAllowsTwoPerWindow() {
    var r = TapRecovery()
    expect(r.mayResume(trusted: true, at: 1.0), "first")
    expect(r.mayResume(trusted: true, at: 1.5), "second")
    expect(!r.mayResume(trusted: true, at: 1.9), "third refused")
    expect(r.mayResume(trusted: true, at: 3.6), "window passed")
}

func testTapRecoveryRefusesWhenUntrusted() {
    var r = TapRecovery()
    expect(!r.mayResume(trusted: false, at: 1.0), "untrusted refused")
}

func testLevelFollowsDelta() {
    var v = RelativeGestureValue(value: 0.5)
    let out = v.apply(delta: 0.1, sensitivity: 1, inverted: false, bounds: 0...1, scale: 1, notches: [], capture: 0)
    expect(abs(out - 0.59) < 1e-9, "got \(out)")
}

func testLevelClampsAndReversesImmediately() {
    var v = RelativeGestureValue(value: 0.95)
    expect(v.apply(delta: 0.5, sensitivity: 1, inverted: false, bounds: 0...1) == 1.0, "clamped")
    let back = v.apply(delta: -0.1, sensitivity: 1, inverted: false, bounds: 0...1)
    expect(abs(back - 0.91) < 1e-9, "reversed to \(back)")
}

func testLevelInverted() {
    var v = RelativeGestureValue(value: 0.5)
    let out = v.apply(delta: 0.1, sensitivity: 1, inverted: true, bounds: 0...1)
    expect(abs(out - 0.41) < 1e-9, "got \(out)")
}

func testLevelIgnoresNonFinite() {
    var v = RelativeGestureValue(value: 0.5)
    expect(v.apply(delta: .nan, sensitivity: 1, inverted: false, bounds: 0...1) == 0.5, "unchanged")
}

func testDetentBeginTicks() {
    var d = DetentHaptics()
    expect(d.begin(value: 0.5, at: 0) == .step, "catch tick")
}

func testDetentTicksEveryFivePercent() {
    var d = DetentHaptics()
    _ = d.begin(value: 0.50, at: 0)
    expect(d.update(value: 0.548, bounds: 0...1, at: 0.10) == .step, "55 ticks")
    expect(d.update(value: 0.549, bounds: 0...1, at: 0.20) == nil, "no repeat")
}

func testDetentLimitIsStop() {
    var d = DetentHaptics()
    _ = d.begin(value: 0.97, at: 0)
    expect(d.update(value: 1.0, bounds: 0...1, at: 0.10) == .stop, "limit is stop")
    expect(d.update(value: 1.0, bounds: 0...1, at: 0.20) == nil, "no repeat at limit")
}

func testDetentRateLimited() {
    var d = DetentHaptics()
    _ = d.begin(value: 0.50, at: 0)
    expect(d.update(value: 0.548, bounds: 0...1, at: 0.10) == .step, "first")
    expect(d.update(value: 0.598, bounds: 0...1, at: 0.12) == nil, "rate limited")
}

func testDetentNoChatterOnRest() {
    var d = DetentHaptics()
    _ = d.begin(value: 0.50, at: 0)
    _ = d.update(value: 0.548, bounds: 0...1, at: 0.10)
    var quiet = true
    for i in 0..<6 {
        if d.update(value: i % 2 == 0 ? 0.546 : 0.548, bounds: 0...1, at: 0.2 + Double(i) * 0.1) != nil { quiet = false }
    }
    expect(quiet, "no chatter")
}

func testDetentInactiveBeforeBegin() {
    var d = DetentHaptics()
    expect(d.update(value: 0.6, bounds: 0...1, at: 1) == nil, "inactive")
    _ = d.begin(value: 0.5, at: 2)
    d.end()
    expect(d.update(value: 0.6, bounds: 0...1, at: 3) == nil, "inactive after end")
}


// MARK: - Layout tests

func testLayoutSlotRouting() {
    var layout = EdgeLayout()
    layout.setSlide(.leftOption, "zoom")
    expect(layout.slot(for: .left, fingers: 1, option: false) == .left, "base")
    expect(layout.slot(for: .left, fingers: 1, option: true) == .leftOption, "option layer")
    expect(layout.slot(for: .right, fingers: 1, option: true) == .right, "empty option layer falls through")
    expect(layout.slot(for: .left, fingers: 2, option: true) == .leftAlternate, "other finger count wins")
    expect(layout.slot(for: .topRight, fingers: 1, option: false) == .top, "top halves are top")
    expect(layout.slot(for: .none, fingers: 1, option: false) == nil, "no region")
}

func testLayoutGestureConfiguration() {
    var layout = EdgeLayout()
    layout.setSlide(.right, "off")
    layout.setSlide(.rightAlternate, "tabs")
    layout.setSlide(.top, "zoom")
    let taps = layout.tapConfiguration(enabled: true, typingCooldown: 0.45)
    var config = layout.gestureConfiguration(enabled: true, typingCooldown: 0.45, taps: taps)
    expect(config.enabledRegions == [.left, .right], "top needs its strip; right has a layer")
    expect(config.fingerLayers && config.alternateRegions == [.right], "layer on the right only")
    layout.topEnabled = true
    config = layout.gestureConfiguration(enabled: true, typingCooldown: 0.45, taps: taps)
    expect(config.enabledRegions.isSuperset(of: [.topLeft, .topRight]), "top strip on")
    expect(layout.gestureConfiguration(enabled: false, typingCooldown: 0.45, taps: taps).enabledRegions.isEmpty, "master off")
}

func testLayoutTapConfiguration() {
    var layout = EdgeLayout()
    layout.fingers = 2
    layout.setTap(.topLeftCorner, .doubleTap, "mission_control")
    layout.setTap(.top, .doubleTap, "play_pause")
    var taps = layout.tapConfiguration(enabled: true, typingCooldown: 0.45)
    expect(taps.slots == ["topLeftCorner.doubleTap"], "top tap needs the top strip")
    expect(taps.requiredFingers(for: .left) == 2 && taps.requiredFingers(for: .topLeftCorner) == 1, "corners take one finger")
    layout.topEnabled = true
    taps = layout.tapConfiguration(enabled: true, typingCooldown: 0.45)
    expect(taps.slots.count == 2, "top tap usable")
    expect(layout.tapConfiguration(enabled: false, typingCooldown: 0.45).slots.isEmpty, "master off")
}

func testProfilesLayer() {
    var base = EdgeLayout()
    base.setTap(.topRightCorner, .doubleTap, "play_pause")
    var docked = LayoutProfile()
    docked.slides["left"] = "volume"
    var app = LayoutProfile()
    app.slides["left"] = "tabs"
    app.taps["topRightCorner.doubleTap"] = kTapNone
    let both = effectiveLayout(base: base, docked: docked, app: app)
    expect(both.slide(.left) == "tabs", "app wins")
    expect(both.slide(.right) == "volume", "untouched slot keeps everyday")
    expect(both.tap(.topRightCorner, .doubleTap) == kTapNone, "override can switch a slot off")
    expect(effectiveLayout(base: base, docked: docked, app: nil).slide(.left) == "volume", "docked over everyday")
    expect(effectiveLayout(base: base, docked: nil, app: nil) == base, "no profiles")
}

func testLayoutCodableRoundTrip() {
    var layout = EdgeLayout()
    layout.fingers = 2
    layout.setTap(.left, .tapHold, "mute")
    let data = try? JSONEncoder().encode(layout)
    let back = data.flatMap { try? JSONDecoder().decode(EdgeLayout.self, from: $0) }
    expect(back == layout, "round trip")
}

func testPresetKeepsGeometry() {
    var layout = EdgeLayout()
    layout.fingers = 2
    layout.leftWidth = 0.3
    let media = EdgePreset.media.applied(to: layout)
    expect(media.fingers == 2 && media.leftWidth == 0.3, "geometry kept")
    expect(media.tap(.right, .doubleTap) == "play_pause", "preset taps")
    expect(EdgePreset.clear.applied(to: layout).slides.isEmpty, "clear")
}

func testStepAccumulator() {
    var steps = StepAccumulator()
    expect(steps.add(0.05, stepSize: 0.07) == 0, "not yet")
    expect(steps.add(0.05, stepSize: 0.07) == 1, "carried over")
    expect(steps.add(-0.02, stepSize: 0.07) == 0, "reversal drops the carry")
    expect(steps.add(-0.06, stepSize: 0.07) == -1, "back")
    expect(steps.add(0.30, stepSize: 0.07) == 4, "a flick is several")
    expect(steps.add(.nan, stepSize: 0.07) == 0, "nan ignored")
}

func testLevelLimitsRange() {
    expect(LevelLimits(lowest: 0.2, highest: 0.8).range == 0.2...0.8, "normal")
    expect(LevelLimits(lowest: 0.9, highest: 0.1).range == 0.1...0.9, "swapped stays valid")
    expect(LevelLimits(lowest: -1, highest: 3).range == 0...1, "clamped")
}

func testLevelRestsOnNotch() {
    var v = RelativeGestureValue(value: 0.48)
    expect(v.apply(delta: 0.012, sensitivity: 1, inverted: false, bounds: 0...1, notches: [0.5], capture: 0.015) == 0.5, "captured")
    expect(v.apply(delta: 0.03, sensitivity: 1, inverted: false, bounds: 0...1, notches: [0.5], capture: 0.015) > 0.51, "leaves the notch")
}

func testDetentSpacingTenPercent() {
    var d = DetentHaptics()
    d.spacing = 0.1
    _ = d.begin(value: 0.50, at: 0)
    expect(d.update(value: 0.548, bounds: 0...1, at: 0.10) == nil, "no 55% step at 10% spacing")
    expect(d.update(value: 0.598, bounds: 0...1, at: 0.20) == .step, "60% ticks")
}

func testSwitchRequestOnAssign() {
    let base = EdgeLayout()
    var next = base
    next.setSlide(.top, "volume")
    expect(SwitchRequest.between(base, next) == SwitchRequest(slides: true, taps: false), "a new slide asks for slides")
    next = base
    next.setTap(.topLeftCorner, .doubleTap, "mission_control")
    expect(SwitchRequest.between(base, next) == SwitchRequest(slides: false, taps: true), "a new tap asks for taps")
    next = base
    next.setSlide(.left, kSlideOff)
    next.setTap(.left, .doubleTap, kTapNone)
    expect(SwitchRequest.between(base, next) == SwitchRequest(), "clearing asks for nothing")
    next = base
    next.leftWidth = 0.3
    next.fingers = 2
    expect(SwitchRequest.between(base, next) == SwitchRequest(), "geometry asks for nothing")
}

func testSwitchRequestOnStripAndProfile() {
    var base = EdgeLayout()
    base.setSlide(.bottom, "zoom")
    var next = base
    next.bottomEnabled = true
    expect(SwitchRequest.between(base, next).slides, "turning on a strip with a slide on it")
    var empty = EdgeLayout()
    empty.slides = [:]
    var strip = empty
    strip.topEnabled = true
    expect(!SwitchRequest.between(empty, strip).slides, "an empty strip asks for nothing")
    let profile = LayoutProfile()
    var changed = profile
    changed.taps[tapSlotKey(.right, .tapHold)] = "mute"
    expect(SwitchRequest.between(profile, changed).taps, "profile tap")
    changed = profile
    changed.slides[SlideSlot.left.rawValue] = kSlideOff
    expect(SwitchRequest.between(profile, changed) == SwitchRequest(), "profile override to off")
}

func testPracticeGoals() {
    var layout = EdgeLayout()
    layout.setSlide(.top, "zoom")             // strip off: nothing to try
    layout.setSlide(.leftAlternate, "tabs")
    layout.setTap(.topLeftCorner, .doubleTap, "mission_control")
    layout.setTap(.bottom, .tapHold, "mute")  // strip off
    expect(layout.practiceGoals() == [.slide(.left), .slide(.right), .slide(.leftAlternate), .tap(.topLeftCorner, .doubleTap)], "goals")
    layout.topEnabled = true
    expect(layout.practiceGoals().contains(.slide(.top)), "top once its strip is on")
}

func testSecondActionsEndToEnd() {
    var layout = EdgeLayout()
    layout.fingers = 2
    layout.setSlide(.leftAlternate, "tabs")
    layout.setSlide(.rightOption, "zoom")
    let taps = layout.tapConfiguration(enabled: true, typingCooldown: 0.45)
    let c = layout.gestureConfiguration(enabled: true, typingCooldown: 0.45, taps: taps)
    // One finger on the left, where two is the main count: the finger layer.
    var r = EdgeGestureRecognizer()
    var d = GestureDecision()
    for i in 0...30 {
        d = r.process(contacts: [t(1, 0.08, 0.30 + 0.006 * Double(i))], timestamp: 1 + Double(i) * 0.01, configuration: c)
    }
    expect(d.phase == .accepted && d.fingers == 1, "one-finger layer accepted: \(d.reason)")
    expect(layout.slot(for: d.region, fingers: d.fingers, option: false) == .leftAlternate, "routes to the finger layer")
    // Two fingers on the right with ⌥ held: the ⌥ layer.
    r = EdgeGestureRecognizer()
    d = slide(&r, c, x: 0.88, twoFingers: true)
    expect(d.phase == .accepted && d.region == .right && d.fingers == 2, "two fingers on the right: \(d.reason)")
    expect(layout.slot(for: d.region, fingers: d.fingers, option: true) == .rightOption, "routes to the ⌥ layer")
    expect(layout.slot(for: d.region, fingers: d.fingers, option: false) == .right, "plain stays main")
}

// MARK: - Run

test("testParseKeepsOnlyTouchingStates", testParseKeepsOnlyTouchingStates)
test("testParseEmptyFrame", testParseEmptyFrame)
test("testParseRejectsNilPointerWithCount", testParseRejectsNilPointerWithCount)
test("testParseRejectsTooManyContacts", testParseRejectsTooManyContacts)
test("testParseRejectsBadState", testParseRejectsBadState)
test("testParseRejectsOutOfRangePosition", testParseRejectsOutOfRangePosition)
test("testParseDropsImplausibleSize", testParseDropsImplausibleSize)
test("testParseSkipsHoverWithBadPosition", testParseSkipsHoverWithBadPosition)
test("testWideContactIsPalm", testWideContactIsPalm)
test("testLongStillContactIsPalm", testLongStillContactIsPalm)
test("testLongMovingContactStaysFinger", testLongMovingContactStaysFinger)
test("testPalmIsSticky", testPalmIsSticky)
test("testIdReuseAfterLift", testIdReuseAfterLift)
test("testIdForgottenWhenAbsent", testIdForgottenWhenAbsent)
test("testFingerGrowingIntoPalmWithdraws", testFingerGrowingIntoPalmWithdraws)
test("testZeroShapeIsFinger", testZeroShapeIsFinger)
test("testFingersBesidePalmSurvive", testFingersBesidePalmSurvive)
test("testThreeFingerTap", testThreeFingerTap)
test("testTooLongRejected", testTooLongRejected)
test("testTooShortRejected", testTooShortRejected)
test("testMovementRejected", testMovementRejected)
test("testUniformSmallMovementAccepted", testUniformSmallMovementAccepted)
test("testUpgradeResetsTimer", testUpgradeResetsTimer)
test("testNoSecondVerdictUntilFullLift", testNoSecondVerdictUntilFullLift)
test("testNotConfiguredRejected", testNotConfiguredRejected)
test("testTypingCooldownRejects", testTypingCooldownRejects)
test("testKeyDownDuringTouchRejects", testKeyDownDuringTouchRejects)
test("testCooldownZeroDisablesTyping", testCooldownZeroDisablesTyping)
test("testCancelBlocksUntilFullLift", testCancelBlocksUntilFullLift)
test("testReplacedFingerRejected", testReplacedFingerRejected)
test("testTwoFingersNeverTrack", testTwoFingersNeverTrack)
test("testRejectionCarriesMeasurements", testRejectionCarriesMeasurements)
test("testPipelinePalmPlusThreeFingersTaps", testPipelinePalmPlusThreeFingersTaps)
test("testPipelinePalmPlusTwoFingersNoTap", testPipelinePalmPlusTwoFingersNoTap)
test("testPipelinePalmRejectionOffCountsPalm", testPipelinePalmRejectionOffCountsPalm)
test("testPipelineStaleFrameCancels", testPipelineStaleFrameCancels)
test("testPipelineMalformedCancels", testPipelineMalformedCancels)
test("testPipelineFingerBecomingPalmCancels", testPipelineFingerBecomingPalmCancels)
test("testPipelineKeyDownForwards", testPipelineKeyDownForwards)
test("testHapticGateFirstPulseAllowed", testHapticGateFirstPulseAllowed)
test("testHapticGateBlocksWithinInterval", testHapticGateBlocksWithinInterval)
test("testHapticGateRejectsNonFiniteTime", testHapticGateRejectsNonFiniteTime)
test("testRetryScheduleYieldsDelaysInOrder", testRetryScheduleYieldsDelaysInOrder)
test("testRetryScheduleEnds", testRetryScheduleEnds)
test("testInboxFirstEnqueueSchedules", testInboxFirstEnqueueSchedules)
test("testInboxOverflowPoisonsUntilLift", testInboxOverflowPoisonsUntilLift)
test("testInboxClear", testInboxClear)
test("testPipelineOutputCarriesFingers", testPipelineOutputCarriesFingers)
test("testSlideAcceptsDeliberateOneFingerSwipe", testSlideAcceptsDeliberateOneFingerSwipe)
test("testSlideDeltaFollowsFinger", testSlideDeltaFollowsFinger)
test("testSlideRightEdge", testSlideRightEdge)
test("testSlideCenterStartRejected", testSlideCenterStartRejected)
test("testSlideMicroContactRejected", testSlideMicroContactRejected)
test("testSlideSecondFingerLocksOut", testSlideSecondFingerLocksOut)
test("testSlideTwoFingerStartNeverAccepts", testSlideTwoFingerStartNeverAccepts)
test("testSlideIdentityReplacementRejected", testSlideIdentityReplacementRejected)
test("testSlideRestingFingerRejected", testSlideRestingFingerRejected)
test("testSlideJitterRejected", testSlideJitterRejected)
test("testSlideTrackingGapRejected", testSlideTrackingGapRejected)
test("testSlideHorizontalMotionRejected", testSlideHorizontalMotionRejected)
test("testSlideTypingCooldown", testSlideTypingCooldown)
test("testSlideRejectedStaysRejectedUntilLift", testSlideRejectedStaysRejectedUntilLift)
test("testSlideDisabledRegionRejected", testSlideDisabledRegionRejected)
test("testSlideSettingsChangeCancels", testSlideSettingsChangeCancels)
test("testCornerDoubleTapFires", testCornerDoubleTapFires)
test("testCornerSingleTapDoesNothing", testCornerSingleTapDoesNothing)
test("testCornerSlowSecondTapDoesNothing", testCornerSlowSecondTapDoesNothing)
test("testCornerWithoutActionIgnored", testCornerWithoutActionIgnored)
test("testCornerTapWithTwoFingersIgnored", testCornerTapWithTwoFingersIgnored)
test("testCornerTapTooLongIgnored", testCornerTapTooLongIgnored)
test("testCornerTapWithTravelIgnored", testCornerTapWithTravelIgnored)
test("testCornerTapClaimsClick", testCornerTapClaimsClick)
test("testCornerTapAfterTypingIgnored", testCornerTapAfterTypingIgnored)
test("testCornerClickCancelsPending", testCornerClickCancelsPending)
test("testTapRecoveryAllowsTwoPerWindow", testTapRecoveryAllowsTwoPerWindow)
test("testTapRecoveryRefusesWhenUntrusted", testTapRecoveryRefusesWhenUntrusted)
test("testLevelFollowsDelta", testLevelFollowsDelta)
test("testLevelClampsAndReversesImmediately", testLevelClampsAndReversesImmediately)
test("testLevelInverted", testLevelInverted)
test("testLevelIgnoresNonFinite", testLevelIgnoresNonFinite)
test("testDetentBeginTicks", testDetentBeginTicks)
test("testDetentTicksEveryFivePercent", testDetentTicksEveryFivePercent)
test("testDetentLimitIsStop", testDetentLimitIsStop)
test("testDetentRateLimited", testDetentRateLimited)
test("testDetentNoChatterOnRest", testDetentNoChatterOnRest)
test("testDetentInactiveBeforeBegin", testDetentInactiveBeforeBegin)

test("testLayoutSlotRouting", testLayoutSlotRouting)
test("testLayoutGestureConfiguration", testLayoutGestureConfiguration)
test("testLayoutTapConfiguration", testLayoutTapConfiguration)
test("testProfilesLayer", testProfilesLayer)
test("testLayoutCodableRoundTrip", testLayoutCodableRoundTrip)
test("testPresetKeepsGeometry", testPresetKeepsGeometry)
test("testStepAccumulator", testStepAccumulator)
test("testLevelLimitsRange", testLevelLimitsRange)
test("testLevelRestsOnNotch", testLevelRestsOnNotch)
test("testDetentSpacingTenPercent", testDetentSpacingTenPercent)
test("testSwitchRequestOnAssign", testSwitchRequestOnAssign)
test("testSwitchRequestOnStripAndProfile", testSwitchRequestOnStripAndProfile)
test("testPracticeGoals", testPracticeGoals)
test("testSecondActionsEndToEnd", testSecondActionsEndToEnd)

print("\(totalPassed) passed, \(totalFailed) failed")
exit(totalFailed == 0 ? 0 : 1)
