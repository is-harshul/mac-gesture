# Edge Slides and Corner Taps Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add one-finger haptic sliders on the left and right trackpad edges that control brightness and volume, and one-finger double-taps in the four trackpad corners that run any existing MacGesture action.

**Architecture:** The recognizers are ported verbatim from Kinara into a new pure file, `Sources/EdgeCore.swift`, and tested with synthetic frames. A new `EdgeController` owns an active Quartz event tap for clicks and key presses (needed to swallow the click a corner tap would otherwise cause, and to cancel on typing or a real click), plus a short-lived pointer-hold tap that exists only during an accepted slide and keeps the pointer still, exactly as Kinara's one-finger mode does, drives the recognizers from the frames the existing touch pipeline already filters for palms, and writes levels through small Core Audio and DisplayServices wrappers. Both features are off by default, and the event tap exists only while one of them is on. No scroll event ever passes through the app: two-finger scrolling stays entirely native.

**Tech Stack:** Swift (language mode 5, plain `swiftc`), AppKit, CoreGraphics event taps, Core Audio, the private MultitouchSupport and DisplayServices frameworks via `dlopen`/`dlsym`.

**Spec:** There is no separate spec document; this plan is the spec. Source to port from: `https://github.com/0x1p0/kinara` at commit `131e3f47a2427009d3a16a30d3b4e5994855efd8` (MIT). Clone it into a temp directory outside the repo before starting:

```bash
git clone https://github.com/0x1p0/kinara /private/tmp/claude-501/-Users-harshulkansal/79b3a8ff-2c7a-4b75-ae90-c19fd18d3372/scratchpad/kinara && git -C /private/tmp/claude-501/-Users-harshulkansal/79b3a8ff-2c7a-4b75-ae90-c19fd18d3372/scratchpad/kinara checkout 131e3f47a2427009d3a16a30d3b4e5994855efd8
```

**Prerequisite:** `docs/superpowers/plans/2026-11-15-palm-rejection-haptics.md` must be fully implemented first. This plan uses its `TouchContact`, `PalmFilter`, `TouchPipeline`, `HapticStyle`, `HapticOutput`, `HapticGate`, `hapticStyle`, `kSyntheticEventMarker`, `handleTouchFrame`, `pipeline`, `test.sh` and `Tests/main.swift`.

## Product decisions already made

Change these before execution if they are wrong; they shape most tasks.

- **Slides use one finger**, starting inside an edge strip and moving vertically, like a physical slider (Kinara with `minimumFingers = 1` and `cursorFreezeOnOneFinger = true`). When the slide is accepted, the pointer goes back to where the finger landed and is held still and hidden until the finger lifts.
- **Slides are haptic:** a tick when the slide is accepted, a tick every 5%, and a firmer tick at 0% and 100% (Kinara's `GestureHapticFeedback`). They follow the app's Haptic Feedback setting.
- **Defaults when turned on:** left edge = brightness, right edge = volume, edge strip = outer 20% of the trackpad width, activation threshold 4 (Kinara's defaults). Each edge can be set to Off, Brightness or Volume.
- **No change to existing macOS gestures:** the app never sees or swallows scroll events, so two-finger scrolling (including inside the edge strips), pinch, swipe and Mission Control gestures behave exactly as today. A second finger anywhere cancels a slide.
- **Corners use a one-finger double-tap.** A corner is the outer 14% of both axes. Each corner can be Disabled or any existing action except Custom Shortcut.
- **Both features ship off.** Existing users see no change and get no event tap until they opt in.
- **Our own level indicator.** Writing volume and brightness directly does not show the macOS indicator, so the app draws a small one.
- **Known trade-off the maintainer accepted:** with tap-to-click on, a single tap inside a corner that has an action no longer clicks.
- **Inherent to one-finger sliders (as in Kinara), not a trade-off against a macOS feature:** a one-finger pointer move that *starts* inside an enabled edge strip and travels straight up or down becomes a slide. Kinara's acceptance rules (minimum lifetime, samples, displacement, straightness 0.72, typing cooldown, palm filter) keep ordinary pointer use from triggering it; the pointer is put back where it was, so nothing is clicked or dragged by mistake.

## Background the implementer needs

- An active event tap (`options: .defaultTap`) sits in the system input path: macOS waits for its callback before delivering the event. A slow or hung callback delays every scroll and click on the Mac. The tap callback therefore does no I/O, and Task 6 adds two independent safety nets (recovery limits and a watchdog thread).
- Touch frames arrive on the MultitouchSupport thread; click events arrive on the main run loop from the event tap. They race. To decide whether a tap-to-click belongs to a corner tap that just lifted, the tap handler must first apply every touch frame already received.
- The pointer-hold tap (Kinara's `freezeTap`) listens to `.mouseMoved` and the three `Dragged` types, and exists only between slide acceptance and the end of that slide. It swallows movement and schedules one `CGWarpMouseCursorPosition` back to the held position on the next main-loop turn; it never warps from inside the callback. Every way a slide can end (lift, rejection, second finger, key press, click, palm, cancel, restart, sleep, disable, tap timeout, watchdog) must remove it and unhide the cursor. That is why Task 1 replaces the per-frame `DispatchQueue.main.async` hop with a locked inbox that can be drained synchronously.
- Verified on the maintainer's Mac (macOS 26.7.1, arm64, built-in display): `DisplayServicesGetBrightness` and `DisplayServicesSetBrightness` resolve, and reading the main display returns status 0 with a value in `0...1`.
- Kinara's recognizers are deterministic structs with no AppKit or clock dependency. Port them without changing logic; the only edits allowed are the ones listed in each task.
- You cannot touch a trackpad. Hardware checks are collected in the last task for the maintainer.

## Global Constraints

- No new dependencies. Build stays `./build.sh`; tests stay `./test.sh`.
- `Sources/EdgeCore.swift` imports only `Foundation`.
- Files containing ported code start with: `// Portions adapted from Kinara (https://github.com/0x1p0/kinara), MIT License, Copyright (c) 2026 0x1p0.`
- Ported logic is not "improved". Renames and the listed deletions only. If a ported test fails, the port is wrong.
- Every private symbol is optional: missing means the feature reports "not available", never a crash.
- With both features off there is no event tap, no watchdog timer, and no extra work per touch frame beyond one boolean check.
- The event tap callback never blocks: no Core Audio, no DisplayServices, no file or network I/O, no `usleep`.
- All existing preference keys keep their meaning. New keys are listed in Task 7.
- Do not bump the version or run `release.sh`.
- Commit after each task. Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **The app hangs or is slow while its event tap is active**, and scrolling or clicking stalls system-wide. Pinned by `TapRecovery` tests (Task 3), the watchdog (Task 6) and checklist item 9.
2. **Accessibility permission is revoked while the tap is installed.** The tap must be removed, not re-enabled in a loop. Pinned by `testTapRecoveryRefusesWhenUntrusted` (Task 3) and the trust check in Task 6.
3. **The default output device cannot set volume** (HDMI, some USB interfaces) or changes mid-slide (AirPods connect). Expected: the slide does nothing and the indicator says so; a device change ends the slide. Covered in Task 4 and checklist item 6.
4. **An external display that DisplayServices cannot control is under the pointer.** Expected: brightness falls back to the built-in display, or reports not available on a desktop Mac. Covered in Task 4 and checklist item 7.
5. **The pointer is left frozen or hidden** after a slide ends by any path. Pinned by the single `endSlide()` exit in Task 6 and checklist items 4 and 9.
6. **Existing macOS gestures change.** The event tap mask must not contain `.scrollWheel`, and the pointer-hold tap must not exist outside a slide. Pinned by the grep in Task 6 Step 5 and checklist item 1.

## File Structure

| File | Responsibility |
|---|---|
| `Sources/TouchCore.swift` (modify) | Add `FrameInbox`; add `fingers` to `TouchPipeline.Output`. |
| `Sources/EdgeCore.swift` (create) | Pure ports: `EdgeGestureRecognizer`, `EdgeTapRecognizer`, their configurations, `TapRecovery`, `RelativeGestureValue`, `GestureHapticFeedback`. |
| `Sources/SystemLevels.swift` (create) | `VolumeControl`, `BrightnessControl`, `LevelWriter` (latest-value-wins background writes). |
| `Sources/LevelHUD.swift` (create) | The on-screen level indicator panel. |
| `Sources/EdgeController.swift` (create) | Event tap, pointer-hold tap, recovery, watchdog, and the glue from recognizers to levels, actions, indicator and haptics. |
| `Sources/main.swift` (modify) | Inbox wiring, forwarding frames to `EdgeController`, popover pages, preferences. |
| `Tests/main.swift` (modify) | Tests for everything in `TouchCore.swift` and `EdgeCore.swift`. |
| `test.sh` (modify) | Also compile `Sources/EdgeCore.swift`. |
| `build.sh` (modify) | Add `-framework CoreAudio`. |
| `README.md` (modify) | Document the features and their trade-offs. |

---

### Task 1: Frame inbox and filtered fingers

**Files:**
- Modify: `Sources/TouchCore.swift`, `Tests/main.swift`, `Sources/main.swift` (`touchCallback`, `handleTouchFrame`)

**Interfaces:**
- Consumes: `TouchContact`, `TouchPipeline` (prerequisite plan).
- Produces:
  ```swift
  // TouchCore.swift
  struct TouchFrame { let contacts: [TouchContact]?; let timestamp: Double }   // nil contacts = malformed
  final class FrameInbox {
      init(capacity: Int = 64)
      /// Framework thread. Returns true when the caller must schedule one main-thread drain.
      func enqueue(_ frame: TouchFrame) -> Bool
      /// Main thread. Everything received since the last call, oldest first.
      func takeBatch() -> [TouchFrame]
      func clear()
  }
  // TouchPipeline.Output gains:
  var fingers: [TouchContact] = []   // contacts after palm filtering; empty when cancelled
  // main.swift
  let frameInbox = FrameInbox()
  func drainTouchFrames()            // main thread; safe to call at any time
  ```

**Behavior of `FrameInbox`** (port `GestureFrameInbox` from `Kinara/PalmRejectionManager.swift`, dropping its `generation` handling):
- `enqueue` appends under a lock. It returns `true` only when no drain is already scheduled.
- On overflow (count reaches capacity) it discards the backlog, stores one malformed frame (`contacts: nil`) so the pipeline cancels, and then ignores every frame until one with empty contacts arrives; that lift frame is stored.
- `takeBatch` returns and empties the queue and clears the scheduled flag.

**Wiring:** `touchCallback` builds a `TouchFrame` and calls `frameInbox.enqueue`; when it returns `true` it schedules `DispatchQueue.main.async { drainTouchFrames() }`. `drainTouchFrames` loops over `takeBatch()` and calls `handleTouchFrame` for each. `lastTouchedDevice` is still set on the main thread: carry the device pointer in a main-thread variable updated inside the same scheduled closure.

- [ ] **Step 1: Write the failing tests**

- `testInboxFirstEnqueueSchedules`: first `enqueue` returns `true`, second returns `false`; after `takeBatch()` (2 frames, in order) the next `enqueue` returns `true`.
- `testInboxOverflowPoisonsUntilLift`: `FrameInbox(capacity: 4)`; enqueue 6 frames with one contact each, then one empty frame, then one frame with one contact → `takeBatch()` returns exactly 3 frames: `contacts == nil`, `contacts == []`, then the one-contact frame.
- `testInboxClear`: enqueue 2, `clear()`, `takeBatch().isEmpty`, and the next `enqueue` returns `true`.
- `testPipelineOutputCarriesFingers`: a palm (`major: 26, minor: 16`) plus 2 fingers → `output.fingers.count == 2`; with `palmRejection = false` → `3`; a malformed frame → `output.fingers.isEmpty`.

- [ ] **Step 2: Run and confirm failure**

Run: `./test.sh`
Expected: compile error, `cannot find 'FrameInbox' in scope`.

- [ ] **Step 3: Implement `TouchFrame`, `FrameInbox` and the `fingers` field**

- [ ] **Step 4: Rewire `touchCallback` and add `drainTouchFrames` in `main.swift`**

- [ ] **Step 5: Run tests and build**

Run: `./test.sh && ./build.sh`
Expected: all tests pass (4 more than before), then `✅ Build successful!`.

- [ ] **Step 6: Commit**

```bash
git add Sources/TouchCore.swift Sources/main.swift Tests/main.swift
git commit -m "refactor: drainable frame inbox; pipeline exposes filtered fingers"
```

---

### Task 2: Port the edge slide and corner tap recognizers

**Files:**
- Create: `Sources/EdgeCore.swift`
- Modify: `Tests/main.swift`, `test.sh` (add `Sources/EdgeCore.swift` to the `swiftc` line)

**Interfaces:**
- Consumes: `TouchContact`.
- Produces (names and members exactly as in Kinara's `PalmRejectionManager.swift`):
  ```swift
  enum GestureRegion: String, CaseIterable       // none, left, right, topLeft, topRight, top, bottom
  struct GestureConfiguration: Equatable         // requiredFingers, leftWidth, rightWidth, enabledRegions, strict, activationThreshold, typingCooldown, tapGuard, ...
  struct GestureDecision                         // phase, reason, region, delta, justAccepted, justRejected, ended, fingers, ...
  struct EdgeGestureRecognizer {
      var decision: GestureDecision { get }
      var isCapturing: Bool { get }
      mutating func reset()
      mutating func cancel(reason: String) -> GestureDecision
      mutating func keyDown(at timestamp: Double) -> GestureDecision
      mutating func process(contacts: [TouchContact], timestamp: Double, configuration: GestureConfiguration) -> GestureDecision
  }
  enum TapRegion: String, CaseIterable           // left, right, top, bottom, topLeftCorner, topRightCorner, bottomLeftCorner, bottomRightCorner
  enum TapGesture: String, CaseIterable          // doubleTap, tapHold
  struct TapEvent: Equatable                     // region, gesture, slot
  struct TapConfiguration: Equatable             // requiredFingers, cornerSize, cornerFingers, typingCooldown, slots, ...
  struct EdgeTapRecognizer {
      var claimsClicksUntil: Double { get }
      var isTouching: Bool { get }
      mutating func keyDown(at timestamp: Double)
      mutating func click()
      mutating func cancel()
      mutating func process(contacts: [TouchContact], timestamp: Double, configuration: TapConfiguration) -> TapEvent?
  }
  ```

**Port rules:**
- Copy these declarations from `/private/tmp/claude-501/-Users-harshulkansal/79b3a8ff-2c7a-4b75-ae90-c19fd18d3372/scratchpad/kinara/Kinara/PalmRejectionManager.swift`: `GestureRegion`, `GestureConfiguration`, `GestureDecision`, `EdgeGestureRecognizer`, `TapRegion`, `TapGesture`, `TapEvent`, `TapConfiguration`, `EdgeTapRecognizer`.
- Replace the type name `GestureContact` with `TouchContact` everywhere. Change nothing else, including options this app will not use (top and bottom zones, finger layers, tap-and-hold). They stay off through configuration.
- Do not copy `PalmFilter`, `GestureFrameInbox`, `GestureFeel`, `TrackpadWait`, `TapRestDetector`, `GestureTelemetry` or `GestureScrollCapture`.
- Name clash to resolve: the prerequisite plan already defines `TapConfig`, `TapVerdict` and `MultiFingerTapRecognizer`. Kinara's `TapConfiguration` and `TapEvent` are different names and do not collide; leave both sets as they are.

- [ ] **Step 1: Write the failing tests**

Helpers: `func t(_ id: Int32, _ x: Double, _ y: Double) -> TouchContact`. A slide helper feeds 13 frames 10 ms apart starting at `time`, one finger at `x = 0.10`, `y = 0.40 + 0.004 * index` (Kinara's `accepted(_:)` helper in `Tests/gesture_regressions.swift`).

Slide recognizer, with `var config = GestureConfiguration(); config.requiredFingers = 1; config.enabledRegions = [.left, .right]`:
- `testSlideAcceptsDeliberateOneFingerSwipe`: after the slide helper, `decision.phase == .accepted`, `decision.region == .left`, `decision.fingers == 1`.
- `testSlideDeltaFollowsFinger`: after acceptance, one more frame with the finger 0.002 higher → `decision.delta` within `1e-9` of `0.002`.
- `testSlideRightEdge`: same helper mirrored at `x = 0.90` → `region == .right`.
- `testSlideCenterStartRejected`: finger lands at `x = 0.5`, then moves into the left strip and up → `phase == .rejected`, `region == .none` (Kinara: "center-to-edge cannot activate").
- `testSlideMicroContactRejected`: one frame at 1.00, one at 1.02 (`phase == .gathering`, `delta == 0`), lift at 1.03 → `.rejected`.
- `testSlideSecondFingerLocksOut`: accepted slide, then a frame with a second contact, then the first finger alone → `phase == .rejected` (Kinara: "extra contact locks out until full lift"). This is what keeps two-finger scrolling native.
- `testSlideTwoFingerStartNeverAccepts`: the two-finger version of the helper (`x = 0.10` and `0.15`) with `requiredFingers = 1` → never `.accepted`.
- `testSlideIdentityReplacementRejected`: accepted slide, then a frame whose single contact has a new id → `.rejected`.
- `testSlideRestingFingerRejected`: one finger still in the strip for 0.5 s → `.rejected`; it stays rejected when it then moves; after a lift a fresh contact is `.gathering`.
- `testSlideJitterRejected`: y alternating 0.400/0.405 for 17 frames → `.rejected`.
- `testSlideTrackingGapRejected`: accepted slide, then a frame 0.37 s later → `.rejected`.
- `testSlideHorizontalMotionRejected`: one finger in the left strip moving only in x by 0.003 per frame for 13 frames → `phase == .rejected`.
- `testSlideTypingCooldown`: `keyDown(at: 1.0)`, slide helper starting at 1.1 → `phase == .rejected`; after an empty frame, the helper starting at 2.0 → `.accepted`.
- `testSlideRejectedStaysRejectedUntilLift`: after any rejection, 20 more valid-looking frames keep `phase == .rejected`; an empty frame followed by the slide helper accepts.
- `testSlideSettingsChangeCancels`: accepted slide, then a frame processed with `leftWidth = 0.3` → `.rejected`.
- `testSlideDisabledRegionRejected`: `enabledRegions = [.right]`, slide helper on the left → rejected on the first frame.

Corner taps, with `var taps = TapConfiguration(); taps.cornerFingers = 1; taps.slots = ["topLeftCorner.doubleTap"]`. A tap helper feeds one contact at a point for 0.06 s and then an empty frame, returning the last event.
- `testCornerDoubleTapFires`: tap at `(0.05, 0.95)` ending at 1.06, tap again from 1.20 to 1.26 → second lift returns `TapEvent(region: .topLeftCorner, gesture: .doubleTap)`; the first returns `nil`.
- `testCornerSingleTapDoesNothing`: one tap only → `nil`.
- `testCornerSlowSecondTapDoesNothing`: second tap starts 0.50 s after the first lift → `nil`.
- `testCornerWithoutActionIgnored`: double-tap at `(0.95, 0.95)` → `nil`.
- `testCornerTapWithTwoFingersIgnored`: two contacts in the corner → `nil`.
- `testCornerTapTooLongIgnored`: first contact held 0.30 s → no double-tap from a following tap.
- `testCornerTapWithTravelIgnored`: contact moves 0.04 during the tap → `nil`.
- `testCornerTapClaimsClick`: after a valid single tap lifting at 1.06, `claimsClicksUntil` is within `1e-9` of `1.46`.
- `testCornerTapAfterTypingIgnored`: `keyDown(at: 1.0)`, double-tap starting at 1.1 → `nil`.
- `testCornerClickCancelsPending`: valid first tap, then `click()`, then a second tap → `nil`.

- [ ] **Step 2: Run and confirm failure**

Run: `./test.sh`
Expected: compile error, `cannot find 'GestureConfiguration' in scope`.

- [ ] **Step 3: Port the declarations into `Sources/EdgeCore.swift`**

- [ ] **Step 4: Run the tests**

Run: `./test.sh`
Expected: all pass (26 more than after Task 1). If one fails, compare the port against the source before touching the test.

- [ ] **Step 5: Commit**

```bash
git add Sources/EdgeCore.swift Tests/main.swift test.sh
git commit -m "feat: port edge slide and corner tap recognizers from Kinara"
```

---

### Task 3: Port tap recovery, level value and detent haptics

**Files:**
- Modify: `Sources/EdgeCore.swift`, `Tests/main.swift`

**Interfaces:**
- Consumes: `HapticStyle` is **not** available here (it lives in AppKit code), so the haptic port uses its own small enum.
- Produces:
  ```swift
  struct TapRecovery {
      static let window = 2.0
      static let maximumResumes = 2
      mutating func mayResume(trusted: Bool, at time: Double) -> Bool
  }
  struct RelativeGestureValue {
      init(value: Double)
      var value: Double { get }
      mutating func apply(delta: Double, sensitivity: Double, inverted: Bool, bounds: ClosedRange<Double>,
                          scale: Double, notches: [Double], capture: Double) -> Double
  }
  enum DetentStrength { case step, stop }   // stop = a limit was reached
  struct DetentHaptics {
      static let spacing = 0.05
      /// Returns .step: the slider "catches" the finger on acceptance.
      mutating func begin(value: Double, at time: Double) -> DetentStrength?
      mutating func update(value: Double, bounds: ClosedRange<Double>, at time: Double) -> DetentStrength?
      mutating func end()
  }
  ```

**Port rules:**
- `TapRecovery`, `RelativeGestureValue`: copy from `Kinara/PalmRejectionManager.swift`; nothing changes.
- `DetentHaptics`: port `GestureHapticFeedback` from `Kinara/HapticFeedback.swift` with these edits only: the spacing is the constant `0.05` instead of a configuration; there is no `enabled` or `style` (the caller decides whether to play); `begin` returns `.step` where the original returned the start style; `update` returns `.stop` where the original returned `notchStyle` and `.step` where it returned the configured style; drop the `notches` parameter (limits remain stops) and drop `cue`. Keep `minimumInterval`, `tolerance`, `half`, the hysteresis (`rearm`) and the rate limit exactly.

- [ ] **Step 1: Write the failing tests**

Tap recovery:
- `testTapRecoveryAllowsTwoPerWindow`: `mayResume(trusted: true, at: 1.0)` → `true`; at 1.5 → `true`; at 1.9 → `false`; at 3.6 → `true`.
- `testTapRecoveryRefusesWhenUntrusted`: `mayResume(trusted: false, at: 1.0)` → `false`.

Level value:
- `testLevelFollowsDelta`: `RelativeGestureValue(value: 0.5)`, `apply(delta: 0.1, sensitivity: 1, inverted: false, bounds: 0...1, scale: 1, notches: [], capture: 0)` → within `1e-9` of `0.59` (the port multiplies by 0.9).
- `testLevelClampsAndReversesImmediately`: from 0.95 apply `+0.5` → `1.0`; then apply `-0.1` → within `1e-9` of `0.91` (overshoot is not remembered).
- `testLevelInverted`: `inverted: true`, `delta: 0.1` from 0.5 → `0.41`.
- `testLevelIgnoresNonFinite`: `delta: .nan` leaves the value unchanged.

Detents:
- `testDetentTicksEveryFivePercent`: `begin(value: 0.50, at: 0)`; `update(value: 0.548, ..., at: 0.10)` → `.step` (the shown number reaches 55); `update(value: 0.549, at: 0.20)` → `nil`.
- `testDetentLimitIsStop`: from 0.97, `update(value: 1.0, bounds: 0...1, at: 0.10)` → `.stop`; a second `update(value: 1.0, at: 0.20)` → `nil`.
- `testDetentRateLimited`: two step crossings 0.02 s apart → second is `nil`.
- `testDetentNoChatterOnRest`: after a tick at 0.548, alternate `0.546` and `0.548` six times at 0.1 s intervals → every result `nil`.
- `testDetentBeginTicks`: `begin(value: 0.5, at: 0)` → `.step`.
- `testDetentInactiveBeforeBegin`: `update` without `begin` → `nil`; after `end()` → `nil`.

- [ ] **Step 2: Run and confirm failure**

Run: `./test.sh`
Expected: compile error, `cannot find 'TapRecovery' in scope`.

- [ ] **Step 3: Port the three structs**

- [ ] **Step 4: Run the tests**

Run: `./test.sh`
Expected: all pass (12 more than after Task 2).

- [ ] **Step 5: Commit**

```bash
git add Sources/EdgeCore.swift Tests/main.swift
git commit -m "feat: port tap recovery, level value and detent haptics"
```

---

### Task 4: Volume and brightness controls

**Files:**
- Create: `Sources/SystemLevels.swift`
- Modify: `build.sh` (add `-framework CoreAudio` to the `swiftc` flags)

**Interfaces:**
- Produces:
  ```swift
  protocol LevelControl: AnyObject {
      var title: String { get }                 // "Volume" / "Brightness"
      var symbolName: String { get }            // SF Symbol: "speaker.wave.2.fill" / "sun.max.fill"
      /// Chooses the device or display for one slide. Returns its current level 0...1, or nil when it cannot be controlled.
      func begin() -> Double?
      /// Background queue. Writes to the target chosen by begin(). false = failed.
      func write(_ value: Double) -> Bool
      /// True when the target chosen by begin() is no longer the right one (device or display changed).
      func targetChanged() -> Bool
  }
  final class VolumeControl: LevelControl { static let shared: VolumeControl }
  final class BrightnessControl: LevelControl { static let shared: BrightnessControl }
  final class LevelWriter {
      /// Main thread. Queues the latest value; older unwritten values are dropped.
      func request(_ value: Double, on control: LevelControl)
      /// Main thread. Drops any value not yet written.
      func cancel()
  }
  ```

**Decisions:**
- **Volume** (Core Audio, all public API):
  - `begin()`: read `kAudioHardwarePropertyDefaultOutputDevice`. Volume elements are `[kAudioObjectPropertyElementMain]` if that element has `kAudioDevicePropertyVolumeScalar` in the output scope; otherwise the channels from `kAudioDevicePropertyPreferredChannelsForStereo` (fall back to `[1, 2]`) that have it. Return `nil` if there are none or none is settable (`AudioObjectIsPropertySettable`). The level is the mean of the elements' values. Remember the device id and elements.
  - `write`: set every remembered element to the value. If the value is above 0 and `kAudioDevicePropertyMute` exists and is settable on the device, set it to 0, so raising the volume unmutes.
  - `targetChanged()`: the default output device id differs from the remembered one.
- **Brightness** (private DisplayServices, same ABI MonitorControl uses):
  - Load `/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices` once. `DisplayServicesGetBrightness(CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32` and `DisplayServicesSetBrightness(CGDirectDisplayID, Float) -> Int32`; 0 means success.
  - `begin()`: candidate order is the display under the pointer (`CGGetDisplaysWithPoint` at `CGEvent(source: nil)?.location`), then each active display where `CGDisplayIsBuiltin != 0`. The target is the first candidate whose read succeeds with a finite value. None → `nil`.
  - `targetChanged()`: the remembered display is no longer active (`CGDisplayIsActive == 0`).
  - External monitors over DDC/CI are out of scope.
- **`LevelWriter`**: one private serial `DispatchQueue`. `request` stores the pending value under a lock and schedules a write only when none is in flight; the write loop takes the latest pending value until there is none. This keeps slow writes from queueing behind each other and keeps Core Audio and DisplayServices off the main thread during a slide. `begin()` itself runs on the main thread, once per slide.

- [ ] **Step 1: Implement `Sources/SystemLevels.swift` and add the framework flag**

- [ ] **Step 2: Build**

Run: `./test.sh && ./build.sh`
Expected: tests unchanged and passing; `✅ Build successful!`.

- [ ] **Step 3: Read-only probe**

Write a throwaway `main.swift` in a temp directory outside the repo that prints `VolumeControl.shared.begin()` and `BrightnessControl.shared.begin()`, compile it together with `Sources/SystemLevels.swift`, and run it.
Expected: two values in `0...1` on a MacBook with built-in speakers and display. `nil` for volume is correct when the current output device has no settable volume; report what was printed. Do not call `write` in the probe.

- [ ] **Step 4: Commit**

```bash
git add Sources/SystemLevels.swift build.sh
git commit -m "feat: volume and brightness level controls"
```

---

### Task 5: Level indicator

**Files:**
- Create: `Sources/LevelHUD.swift`

**Interfaces:**
- Produces:
  ```swift
  final class LevelHUD {
      static let shared: LevelHUD
      /// Main thread. Shows or updates the indicator; it hides itself 1.0 s after the last call.
      func show(symbolName: String, title: String, value: Double)
      /// Main thread. Shows a message with no bar, for example "Volume not available".
      func showMessage(symbolName: String, text: String)
  }
  ```

**Decisions:**
- One borderless, non-activating `NSPanel`, created on first use: `level = .statusBar`, `ignoresMouseEvents = true`, `isOpaque = false`, clear background, `hasShadow = true`, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`, `hidesOnDeactivate = false`. It never becomes key or main.
- Content: an `NSVisualEffectView` (`material = .hudWindow`, `state = .active`, corner radius 14) sized 220 × 56, containing the SF Symbol on the left (20 pt), a 6 pt tall rounded track with a fill proportional to `value`, and the percentage as monospaced digits on the right (`Int((value * 100).rounded())` followed by `%`).
- Position: horizontally centered, 120 pt above the bottom of the `visibleFrame` of the screen containing the pointer (`NSEvent.mouseLocation`). Reposition on every `show` that finds the panel hidden.
- Appear with a 0.12 s fade; hide with a 0.25 s fade after 1.0 s without a call, using one non-repeating timer that is rescheduled on each call. With "Reduce motion" on (`NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`), show and hide without animation.
- Colors come from `NSColor.labelColor` and `NSColor.tertiaryLabelColor`, so both appearances work.

- [ ] **Step 1: Implement `Sources/LevelHUD.swift`**

- [ ] **Step 2: Build**

Run: `./build.sh`
Expected: `✅ Build successful!`.

- [ ] **Step 3: Commit**

```bash
git add Sources/LevelHUD.swift
git commit -m "feat: on-screen level indicator"
```

---

### Task 6: Edge controller and event tap

**Files:**
- Create: `Sources/EdgeController.swift`
- Modify: `Sources/main.swift` (`handleTouchFrame`, the key monitor, `restartMonitoring`, `toggleEnabled`, `applicationDidFinishLaunching`)

**Interfaces:**
- Consumes: everything from Tasks 1–5; `HapticOutput.play`, `hapticStyle`, `kSyntheticEventMarker`, `executeGestureAction`, `TapAction`, `drainTouchFrames`, `isEnabled`, `debugMode`.
- Produces:
  ```swift
  enum EdgeControlKind: String, CaseIterable { case off, brightness, volume }
  enum Corner: String, CaseIterable {           // rawValue == Kinara TapRegion rawValue
      case topLeftCorner, topRightCorner, bottomLeftCorner, bottomRightCorner
  }
  final class EdgeController {
      static let shared: EdgeController
      // Settings, main thread. Task 7 loads, saves and edits these.
      var slidesEnabled = false
      var cornersEnabled = false
      var leftEdge: EdgeControlKind = .brightness
      var rightEdge: EdgeControlKind = .volume
      var cornerActions: [Corner: TapAction] = [:]   // missing or .none = no action
      /// Call after any setting changes, on launch, and when isEnabled changes. Installs or removes the tap.
      func settingsChanged()
      /// Main thread, from handleTouchFrame: palm-filtered fingers, or nil when the pipeline cancelled.
      func handle(fingers: [TouchContact]?, timestamp: Double)
      func keyDown(at timestamp: Double)
      /// Ends any slide and forgets recognizer state, for restart, wake and disable.
      func reset()
      var isActive: Bool { get }   // a feature is on, isEnabled is true, and the tap is installed
  }
  ```

**Decisions:**

*Frame flow.* `handleTouchFrame` calls `EdgeController.shared.handle(fingers: output.cancelled == nil ? output.fingers : nil, timestamp:)` after the existing tap handling, only when `EdgeController.shared.isActive`. `nil` cancels both recognizers (`recognizer.cancel(reason:)`, `taps.cancel()`) and ends any slide. An empty array is a lift.

*Configurations.* `GestureConfiguration`: `requiredFingers = 1`, `leftWidth = 0.2`, `rightWidth = 0.2`, `activationThreshold = 4`, `typingCooldown = 0.45`, `enabledRegions` = the sides whose kind is not `.off` (empty when `slidesEnabled` is false), and `tapGuard` = the tap configuration below, so a corner tap can never nudge a level (as in Kinara's `rebuildConfigurations`). `TapConfiguration`: `requiredFingers = 1`, `cornerFingers = 1`, `cornerSize = 0.14`, `typingCooldown = 0.45`, `slots` = `"<corner rawValue>.doubleTap"` for each corner with an enabled action (empty when `cornersEnabled` is false). Rebuild both in `settingsChanged()`.

*Pointer hold* (port from `Kinara/TrackpadMonitor.swift`: `captureCursor`, `wasCapturing`, the `cursorFreezeOnOneFinger` branch of `beginAdjustment`, the `cursorFreezeActive` branch of `finishAdjustment`, `installFreezeTap`, `removeFreezeTap`, `handleFreezeEvent`; drop `pointerHeldForPicker`):
- On the frame where `recognizer.isCapturing` turns true with one contact, remember `CGEvent(source: nil)?.location` as `captureCursor`; clear it when capturing stops.
- On `justAccepted` (after the control's `begin()` succeeded): `CGWarpMouseCursorPosition(captureCursor ?? current)`, install the pointer-hold tap, `NSCursor.hide()`.
- `endSlide()` is the only place that removes the pointer-hold tap and calls `NSCursor.unhide()`, guarded by a `pointerHeld` flag so hide and unhide stay balanced. Every end path calls it.

*Slides.* On `decision.justAccepted`: pick the control for `decision.region`, call `begin()`. If `nil`, show `LevelHUD.showMessage` with `"<title> not available"` and cancel the recognizer. Otherwise create `RelativeGestureValue(value:)`, hold the pointer, play the tick `detents.begin` returns, and show the indicator at the starting value. On each later frame with `phase == .accepted` and `delta != 0`: if `control.targetChanged()`, end the slide and cancel the recognizer; else `value.apply(delta: decision.delta, sensitivity: 1, inverted: false, bounds: 0...1, scale: 1, notches: [], capture: 0)`, pass the result to `LevelWriter.request` and `LevelHUD.show`, and play a haptic when `detents.update` returns non-nil: `.step` → `hapticStyle`, `.stop` → `.crisp` (or `.strong` when `hapticStyle == .strong`); nothing when `hapticStyle == .off`. A slide ends on `decision.ended`, on rejection, on lift, on `keyDown`, on a click, on a palm, and on `reset()`, always through `endSlide()`: `detents.end()`, release the pointer, and `LevelWriter.cancel()` only when cancelled (a normal lift lets the last value land).

*Corner taps.* On a `TapEvent`: map `region.rawValue` to `Corner`, look up the action, play `HapticOutput.play(hapticStyle)` and call `action.execute()`.

*Event tap.* Installed only while `isActive` should be true: `CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, ...)` for `.keyDown`, `.leftMouseDown`, `.leftMouseUp`, `.rightMouseDown`, `.rightMouseUp`, added to the main run loop in `.commonModes`. **Never `.scrollWheel` or pointer movement:** the pointer-hold tap is the only thing that sees movement, and only during a slide. If creation fails (no Accessibility), `isActive` stays false and the popover shows the existing accessibility status; retry from the existing 5-second accessibility timer by calling `settingsChanged()`.

*Tap callback rules* (it runs on the main thread, in the input path):
- Events whose `.eventSourceUserData` equals `kSyntheticEventMarker` pass untouched.
- `.tapDisabledByTimeout` / `.tapDisabledByUserInput`: call `reset()`, clear scroll and click state, and re-enable the tap only when `TapRecovery.mayResume(trusted: AXIsProcessTrusted(), at:)` allows it; otherwise remove the tap and leave the features inactive until `settingsChanged()` is called again. Pass the event.
- `.keyDown`: `recognizer.keyDown(at:)`, `taps.keyDown(at:)`, `endSlide()`; pass. (This replaces wiring the global key monitor, which cannot see keys while the app's own popover is key; both may call `keyDown`, it is idempotent.)
- `.leftMouseDown` / `.rightMouseDown`: call `drainTouchFrames()`. If no fingers are down and `now <= taps.claimsClicksUntil`, remember that the button is claimed and return `nil` (swallow). Otherwise call `taps.click()`, `recognizer.cancel(reason:)` and `endSlide()`, and pass.
- `.leftMouseUp` / `.rightMouseUp`: if the button is claimed, clear the claim and return `nil`; otherwise pass.
- Pointer-hold tap callback: on `tapDisabled*` recover it like the main tap; when no slide holds the pointer, pass; otherwise return `nil` and schedule at most one `DispatchQueue.main.async` warp back to the held position.
- Nothing in the callback touches Core Audio, DisplayServices, `usleep` or the indicator directly except through the calls above, all of which only update memory or queue work.

*Watchdog.* Port `MainThreadWatchdog` from `/private/tmp/claude-501/-Users-harshulkansal/79b3a8ff-2c7a-4b75-ae90-c19fd18d3372/scratchpad/kinara/Kinara/KinaraLog.swift` into `EdgeController.swift` as a private class, replacing `KinaraLog` calls with `print` under `debugMode`. It checks the main thread four times a second from its own queue and, after 1.0 s without an answer, disables the taps from that queue. It always watches every installed tap: `watch([eventTap, pointerHoldTap].compactMap { $0 })` after any install or removal (Kinara's `watchTaps`). On recovery call `reset()` and re-enable through the same `TapRecovery` rule.

*Other wiring.* The global key monitor from the prerequisite plan also calls `EdgeController.shared.keyDown(at:)`. Sleep (`NSWorkspace.willSleepNotification`) calls `reset()`. `restartMonitoring` calls `EdgeController.shared.reset()` and `frameInbox.clear()`. `toggleEnabled` calls `settingsChanged()`. `applicationDidFinishLaunching` calls `settingsChanged()` after preferences load.

*Debug logging* (when `debugMode`): `↕️ Slide accepted: left → Brightness at 62%`, `↕️ Slide rejected: <decision.reason>`, `◰ Corner double-tap: topLeftCorner → Mission Control`, `🛑 Event tap disabled by timeout; resumed` or `; removed`.

- [ ] **Step 1: Implement `EdgeController` without the tap** (settings, configurations, `handle`, slides, corner taps, `reset`, `keyDown`)

- [ ] **Step 2: Add the event tap, its callback, recovery and the watchdog**

- [ ] **Step 3: Wire `main.swift`**

- [ ] **Step 4: Build and test**

Run: `./test.sh && ./build.sh`
Expected: all tests pass; `✅ Build successful!`.

- [ ] **Step 5: Check the inactive path costs nothing**

Run: `grep -n "tapCreate\|scrollWheel\|NSCursor.hide\|NSCursor.unhide" Sources/*.swift`
Expected: exactly three `tapCreate` hits, all in `Sources/EdgeController.swift` (the access probe, which is created and thrown away at once; the main tap, reached only from `settingsChanged()` when a feature is on; the pointer-hold tap, reached only from slide acceptance); no `scrollWheel` hit; exactly one `NSCursor.hide` and one `NSCursor.unhide`.

- [ ] **Step 6: Smoke-launch**

Run: `./build/MacGesture.app/Contents/MacOS/MacGesture & sleep 3; kill %1`
Expected: startup banner, no crash, and no "Event tap" line (both features default to off). If an Accessibility alert blocks the launch, report the step as skipped.

- [ ] **Step 7: Commit**

```bash
git add Sources/EdgeController.swift Sources/main.swift
git commit -m "feat: one-finger edge slider and corner tap controller with guarded event taps"
```

---

### Task 7: Popover pages, settings and preferences

**Files:**
- Modify: `Sources/main.swift` (`GesturePopoverVC`, `loadPreferences`, `savePreferences`, `AppDelegate` handlers)

**Interfaces:**
- Consumes: `EdgeController.shared` settings, `EdgeControlKind`, `Corner`, `selectableActions`, `TapAction`.
- Produces: preference keys
  - `edgeSlidesEnabled` (Bool, default false)
  - `cornerTapsEnabled` (Bool, default false)
  - `edge_left`, `edge_right` (String, `EdgeControlKind` raw value; defaults `brightness`, `volume`)
  - `corner_topLeftCorner`, `corner_topRightCorner`, `corner_bottomLeftCorner`, `corner_bottomRightCorner` (String, `TapAction` raw value; default `none`)

**Decisions:**
- The popover is already near the height of a 13-inch screen, so it becomes three pages chosen by a segmented control directly under the header: **Taps**, **Edges**, **Settings**. `GesturePopoverVC` gains `var page = 0` (kept for the life of the view controller; a fresh controller opens on Taps, as today).
- Split `rebuildUI` into `buildTapsPage(_ y: inout CGFloat)`, `buildEdgesPage(_ y: inout CGFloat)` and `buildSettingsPage(_ y: inout CGFloat)`. `rebuildUI` draws, bottom-up as now: the footer (coffee, quit, version), the selected page, the page control, then the Enabled toggle, accessibility status and header exactly as today. Changing the page calls `rebuildUI()` and then sets `appDelegate?.popover.contentSize = preferredContentSize`.
  - **Taps:** the action list and the 3F/4F/5F tab control (unchanged).
  - **Edges:** described below.
  - **Settings:** the GENERAL section (movement tolerance, tap duration, haptic feedback) and the TOOLS section (palm rejection, ignore while typing, debug logging, open at login, restart touch detection, test current tab action), unchanged in content.
- **Edges page**, top to bottom on screen (remember the code builds bottom-up), using the existing `sectionHeader`, `label`, `makeCheckbox` helpers and popups built like the "Tap Duration" popup:
  1. Section header `EDGE SLIDES`.
  2. Checkbox `"Edge Sliders"` → `toggleEdgeSlides(_:)`.
  3. Label `"Left Edge"` + popup with `Off`, `Brightness`, `Volume` → `edgeKindChanged(_:)`; the popup's `tag` is 0 for left and 1 for right.
  4. Label `"Right Edge"` + the same popup.
  5. A secondary-color 10 pt note, wrapped to the inner width: `"Slide one finger up or down along an edge, like a slider. The pointer stays put while you slide."`
  6. Separator, section header `CORNER DOUBLE-TAP`.
  7. Checkbox `"One-Finger Corner Double-Tap"` → `toggleCornerTaps(_:)`.
  8. Four label + popup rows: `"Top Left"`, `"Top Right"`, `"Bottom Left"`, `"Bottom Right"`. Each popup lists `Disabled` then every `selectableActions` entry by `displayName`, with `representedObject` set to the `TapAction` raw value and `tag` set to the corner's index in `Corner.allCases` → `cornerActionChanged(_:)`.
  9. A note in the same style: `"With tap to click on, a single tap in a corner that has an action will not click."`
  - Popups in a section are disabled (and at 0.4 alpha, matching the shortcut recorder) while that section's checkbox is off.
- Every handler updates `EdgeController.shared`, calls `savePreferences()` and `EdgeController.shared.settingsChanged()`. The two checkbox handlers also rebuild the page so the popups enable or disable.
- `loadPreferences` reads the new keys with absent-key defaults as listed, ignoring unknown raw values; `.customShortcut` stored for a corner is treated as `none`.
- The tooltip in `updateIcon` appends `", edges"` and/or `", corners"` when those features are on.

- [ ] **Step 1: Split `rebuildUI` into pages with no new controls, and add the page control**

- [ ] **Step 2: Build and confirm nothing was lost**

Run: `./build.sh`
Expected: `✅ Build successful!`. Then run: `grep -c "makeCheckbox(\|NSPopUpButton(" Sources/main.swift` and confirm the count is not lower than before the split (record both numbers in the task report).

- [ ] **Step 3: Add the Edges page, its handlers and the preferences**

- [ ] **Step 4: Build and test**

Run: `./test.sh && ./build.sh`
Expected: all tests pass; `✅ Build successful!`.

- [ ] **Step 5: Check preference round-trip from the command line**

Run:
```bash
BID=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" Info.plist)
defaults read "$BID" edgeSlidesEnabled 2>&1 | tail -1
```
Expected: `does not exist` on a machine where the feature was never turned on (confirming nothing is written until the user opts in). Do not write preferences from the command line.

- [ ] **Step 6: Commit**

```bash
git add Sources/main.swift
git commit -m "feat: popover pages with edge slide and corner tap settings"
```

---

### Task 8: Documentation and hardware checklist

**Files:**
- Modify: `README.md`, `THIRD_PARTY_NOTICES.md`

- [ ] **Step 1: Update the docs**

README: add an "Edge slides and corner taps" section covering how to turn each on, the defaults (left brightness, right volume, one finger, 20% strips, haptic ticks every 5%; one-finger double-tap, 14% corners), that scrolling and other macOS gestures are untouched, the corner trade-off quoted in the popover note, that brightness works on built-in and Apple displays only, that volume needs an output device with adjustable volume, and that an input event tap is installed only while a feature is on. In `THIRD_PARTY_NOTICES.md`, extend the Kinara entry to list the files that contain ported code.

- [ ] **Step 2: Final verification**

Run: `./test.sh && ./build.sh`
Expected: all tests pass; `✅ Build successful!`.

- [ ] **Step 3: Commit**

```bash
git add README.md THIRD_PARTY_NOTICES.md
git commit -m "docs: edge slides and corner taps"
```

- [ ] **Step 4: Hand the hardware checklist to the maintainer**

These cannot be automated. Report them as outstanding, not as passed. Run from a terminal with Debug Logging on.

1. With both features off: scrolling, clicking and the existing 3/4/5-finger taps behave exactly as before, and no "Event tap" line is logged. With edge sliders on: two-finger scrolling (including with both fingers on an edge), pinch, three-finger swipes and Mission Control behave exactly as before.
2. Turn on edge sliders. One finger sliding up the right edge raises the volume; down lowers it; the indicator follows and hides a second after lifting.
3. One finger on the left edge changes brightness smoothly, with no visible stepping or lag.
4. During a slide the pointer does not move and is hidden; after lifting it reappears exactly where it was before the finger landed. Repeat ending the slide by adding a second finger, pressing a key and clicking: the pointer is never left frozen or hidden.
5. Ordinary pointer use: moving the pointer from the middle of the trackpad over an edge, and short diagonal moves that start at an edge, move the pointer normally and never change a level.
6. With an HDMI or other fixed-volume output selected, the right-edge slide shows "Volume not available". Connecting or disconnecting headphones mid-slide ends the slide without a jump.
7. With an external non-Apple monitor under the pointer, the left-edge slide changes the built-in display.
8. A haptic tick is felt when the slide catches, every 5% and a firmer one at 0% and 100%; with Haptic Feedback off there is none.
9. Stress the tap: while sliding, open a heavy app and switch Spaces. Scrolling and clicking elsewhere never stall. If the log shows the tap being disabled by timeout, note how often.
10. Revoke Accessibility in System Settings while a feature is on: input keeps working normally, and the feature comes back after access is granted again.
11. Turn on corner taps and set the top-left corner to Mission Control. A one-finger double-tap there opens it; a single tap does nothing; the double-tap does not also click what is under the pointer.
12. Single taps and clicks everywhere outside configured corners still click normally with tap-to-click on.
13. Resting a palm on a corner or along an edge triggers nothing.
14. Typing, then sliding or corner-tapping within half a second, triggers nothing.
15. Sleep and wake: both features still work.
16. The popover fits on the built-in screen on each of its three pages.

---

## As built

- Task 7 shipped as a SwiftUI popover (`Sources/PopoverView.swift`) instead of three AppKit pages, at the maintainer's request: header with status and on/off switch, brightness and volume sliders, accordion sections (Taps, Edge Sliders, Corners, Settings), quick tiles (Test tap, Pause 15 min, Restart) and a ⋯ menu.
- Kinara's `GestureFeel` (precision and acceleration, both on) and the soft precision cue were ported so slides feel like Kinara's.
- Start-up and permission fixes made along the way: no blocking alert at launch, key monitor reinstalled once access is granted, Grant resets a stale TCC entry, open-at-login off now sticks, trackpads connected after launch are picked up (`Sources/DeviceWatcher.swift`), and local builds are signed with an Apple Development identity when one exists.

## Out of scope

Two-finger slides, top and bottom strips, tap-and-hold, external monitor brightness over DDC/CI, per-app profiles, adjustable strip width or sensitivity, precision or acceleration shaping, mute as an action, and a version bump or release.
