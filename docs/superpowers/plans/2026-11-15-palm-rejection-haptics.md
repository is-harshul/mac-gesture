# Palm Rejection, Haptics and Touch-Core Rewrite Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give MacGesture palm rejection, per-finger tap recognition, a typing cooldown, haptic feedback and sleep/wake recovery, using techniques ported from the MIT-licensed Kinara app.

**Architecture:** The touch logic moves out of `Sources/main.swift` into a new pure-Foundation file, `Sources/TouchCore.swift`, built from small deterministic structs (contact parser, palm filter, tap recognizer, pipeline) that a plain `swiftc` test executable exercises with synthetic frames. The MultitouchSupport callback only parses the frame and hops to the main thread; all recognition state lives on the main thread. Haptics live in `Sources/Haptics.swift`.

**Tech Stack:** Swift (language mode 5, compiled directly with `swiftc`, no Xcode project, no SwiftPM), AppKit, the private MultitouchSupport framework via `dlopen`/`dlsym`.

**Spec:** There is no separate spec document. This plan is the spec. Reference implementation, for reading only: `https://github.com/0x1p0/kinara` (`Kinara/MultitouchBridge.c`, `Kinara/PalmRejectionManager.swift`, `Kinara/HapticFeedback.swift`). Clone it into a temp directory if you want to compare; every value you need is already copied below.

## Background the implementer needs

- The app is one file today, `Sources/main.swift` (1309 lines): private-framework bridge, global mutable state, the tap state machine inside `touchCallback`, an AppKit popover built bottom-up with manual `y` coordinates, and `AppDelegate`.
- Today the callback guesses the contact record size (`detectStride`), reads only x/y, counts every reported contact as a finger (including hovering and lifting ones) and measures movement by centroid. It runs on the framework's thread and mutates globals the main thread reads.
- Known bug this plan fixes: after a 4-finger tap is evaluated at the 4→3 drop, the old code starts tracking the remaining 3 fingers as a new gesture and can fire the 3-finger action as well.
- Timestamps passed to the callback are in the `ProcessInfo.processInfo.systemUptime` timebase, the same as `NSEvent.timestamp`. Kinara relies on this; Task 5 has a manual check for it.
- Verified on the maintainer's Mac (macOS 26.7.1, arm64): `MTDeviceGetDeviceID`, `MTActuatorCreateFromDeviceID`, `MTActuatorOpen`, `MTActuatorActuate` and `MTUnregisterContactFrameCallback` all resolve with `dlsym`. `/System/Applications/Launchpad.app` does not exist; `/System/Applications/Apps.app` does.
- You cannot touch a trackpad. Every task ends with automated tests where logic is pure; hardware checks are collected in the final task for the maintainer to run.

## Global Constraints

- No new dependencies. No Xcode project, no SwiftPM. Build stays `./build.sh`.
- `Sources/TouchCore.swift` imports only `Foundation`. No AppKit, no clocks, no globals: every time value is passed in.
- Existing preference keys and their meaning must keep working: `action_3finger`, `action_4finger`, `action_5finger`, `tapThreshold`, `maxMovement`, `isEnabled`, `custom_key_Nfinger`, `custom_mod_Nfinger`.
- Existing defaults stay: tap duration max 0.12 s, min 0.02 s, movement tolerance 0.03.
- Every private-framework symbol added by this plan is optional: a missing symbol degrades the feature and never calls `fatalError`.
- Ported files carry this header comment: `// Portions adapted from Kinara (https://github.com/0x1p0/kinara), MIT License, Copyright (c) 2026 0x1p0.`
- Do not bump the version in `Info.plist` and do not run `release.sh`; the maintainer releases.
- Commit after each task. Commit messages end with `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`.

## Review Focus

Inputs the requirements imply that are most likely to bite a real user. Each has a test or check in the task named.

1. **A wide thumb in a 4- or 5-finger tap is judged a palm**, so the tap is counted one finger short and fires the wrong action. Mitigated by the "Palm Rejection" setting and per-contact size logging (Task 5), and listed in the hardware checklist (Task 7).
2. **The app's own synthesized shortcut (for example ⌘W) triggers the typing cooldown**, so tapping repeatedly to close several tabs stops working. Pinned by the synthetic-event marker in Task 5 and its checklist line.
3. **A 4-finger tap also fires the 3-finger action** while the remaining fingers lift. Pinned by `testNoSecondVerdictUntilFullLift` (Task 3).
4. **A finger already resting when monitoring starts or restarts** (launch, wake, "Restart Touch Detection") becomes part of a tap. Pinned by `testCancelBlocksUntilFullLift` (Task 3) and the `cancel()` call on restart (Task 5).
5. **A trackpad that reports no contact size** (major and minor both zero) has every contact treated as a palm, or crashes the filter. Pinned by `testZeroShapeIsFinger` (Task 2).

## File Structure

| File | Responsibility |
|---|---|
| `Sources/TouchCore.swift` (create) | Pure logic: `TouchContact`, `parseContacts`, `PalmFilter`, `TapConfig`, `TapVerdict`, `MultiFingerTapRecognizer`, `TouchPipeline`, `HapticGate`, `RetrySchedule`. |
| `Sources/Haptics.swift` (create) | `HapticStyle`, `HapticOutput`, the private actuator bridge. AppKit. |
| `Sources/main.swift` (modify) | Framework bridge, callback → main-thread hop, key monitor, actions, preferences, popover UI, app delegate. |
| `Tests/main.swift` (create) | Test executable: a tiny `expect` helper and all test functions, run top to bottom. |
| `test.sh` (create) | Compiles `Sources/TouchCore.swift` + `Tests/main.swift` and runs the result. |
| `build.sh` (modify) | Compile `Sources/*.swift` instead of `Sources/main.swift`. |
| `.github/workflows/release.yml` (modify) | Run `./test.sh` before the release script. |
| `THIRD_PARTY_NOTICES.md` (create) | Kinara's MIT license text. |
| `README.md` (modify) | Document the new settings and credit Kinara. |

---

### Task 1: Test harness and contact parsing

**Files:**
- Create: `Sources/TouchCore.swift`, `Tests/main.swift`, `test.sh`, `THIRD_PARTY_NOTICES.md`
- Modify: `build.sh` (the `swiftc` invocation), `.github/workflows/release.yml` (the "Run release script" step)

**Interfaces:**
- Produces:
  ```swift
  struct TouchContact: Equatable {
      let id: Int32
      let x: Double
      let y: Double
      var major: Double = 0   // sensor ellipse, millimetres; 0 = not reported
      var minor: Double = 0
  }
  enum MTLayout {
      static let stride = 96
      static let pathIndex = 16   // Int32
      static let state = 20       // Int32
      static let normX = 32       // Float
      static let normY = 36       // Float
      static let majorAxis = 60   // Float
      static let minorAxis = 64   // Float
      static let maxContacts = 16
  }
  /// nil means the frame is malformed and the caller must cancel the gesture.
  func parseContacts(_ data: UnsafeRawPointer?, count: Int) -> [TouchContact]?
  ```
- Test helper in `Tests/main.swift`: `func expect(_ condition: Bool, _ message: String, line: Int = #line)` records a failure and prints it; the file ends by printing `N passed, M failed` and calling `exit(M == 0 ? 0 : 1)`.

**Parsing rules (from Kinara's `MultitouchBridge.c`):**
- `count < 0`, `count > 16`, or `count > 0` with a nil pointer → `nil`.
- Any record with `state < 0` or `state > 7` → `nil`.
- Only records with `state == 3` (making contact) or `state == 4` (touching) become contacts; other states are skipped silently.
- A kept record whose x or y is non-finite or outside `0...1` → `nil` for the whole frame.
- Size is kept only when both axes are finite, `> 0` and `< 200`; otherwise both are `0`.

- [ ] **Step 1: Write `test.sh`**

```bash
#!/bin/bash
set -e
mkdir -p build
swiftc -O -o build/touch-core-tests Sources/TouchCore.swift Tests/main.swift
./build/touch-core-tests
```

`chmod +x test.sh`.

- [ ] **Step 2: Write the failing tests in `Tests/main.swift`**

Add a helper that builds a raw buffer of `n` records (`n * 96` zeroed bytes) and writes one record's fields at the `MTLayout` offsets: `func makeFrame(_ records: [(id: Int32, state: Int32, x: Float, y: Float, major: Float, minor: Float)]) -> UnsafeMutableRawPointer`.

Tests and assertions:
- `testParseKeepsOnlyTouchingStates`: records with states 4, 3, 7 and ids 5, 6, 7 → result has 2 contacts, ids `[5, 6]`, and the first has `x == 0.25`, `y == 0.75`, `major == 9`, `minor == 7` (use those input values; compare doubles with a `1e-6` tolerance).
- `testParseEmptyFrame`: `parseContacts(nil, count: 0)` → `[]`.
- `testParseRejectsNilPointerWithCount`: `parseContacts(nil, count: 2)` → `nil`.
- `testParseRejectsTooManyContacts`: `count: 17` → `nil`.
- `testParseRejectsBadState`: a record with `state: 9` → `nil`.
- `testParseRejectsOutOfRangePosition`: a state-4 record with `x: 1.5` → `nil`; another with `x: .nan` → `nil`.
- `testParseDropsImplausibleSize`: state 4, `major: 250, minor: 7` → one contact with `major == 0 && minor == 0`.
- `testParseSkipsHoverWithBadPosition`: a state-1 record with `x: .nan` next to a valid state-4 record → 1 contact (position is validated only for kept records).

- [ ] **Step 3: Run the tests and confirm they fail to compile**

Run: `./test.sh`
Expected: compile error, `cannot find 'parseContacts' in scope`.

- [ ] **Step 4: Implement `TouchContact`, `MTLayout` and `parseContacts` in `Sources/TouchCore.swift`**

Start the file with the Kinara attribution header from Global Constraints. Read fields with `data.load(fromByteOffset:as:)`.

- [ ] **Step 5: Run the tests**

Run: `./test.sh`
Expected: `8 passed, 0 failed`, exit code 0.

- [ ] **Step 6: Wire the build and CI**

In `build.sh`, replace the last `swiftc` argument `Sources/main.swift` with `Sources/*.swift`. In `.github/workflows/release.yml`, in the "Run release script" step, add `test.sh` to the `chmod +x` line and run `./test.sh` on the line before `./release.sh`.

Create `THIRD_PARTY_NOTICES.md` with a "Kinara" heading, the repository URL, and the full MIT license text with the line `Copyright (c) 2026 0x1p0`.

- [ ] **Step 7: Confirm the app still builds**

Run: `./build.sh`
Expected: ends with `✅ Build successful! (v4.0.1)`. `TouchCore.swift` is compiled in but nothing uses it yet.

- [ ] **Step 8: Commit**

```bash
git add Sources/TouchCore.swift Tests/main.swift test.sh build.sh .github/workflows/release.yml THIRD_PARTY_NOTICES.md
git commit -m "feat: fixed-layout contact parsing with test harness"
```

---

### Task 2: Palm filter

**Files:**
- Modify: `Sources/TouchCore.swift`, `Tests/main.swift`

**Interfaces:**
- Consumes: `TouchContact` (Task 1).
- Produces:
  ```swift
  struct PalmFilter {
      static let palmWidth = 10.0    // mm, narrow axis
      static let palmLength = 17.0   // mm, long axis, only while nearly still
      static let stillStep = 0.012   // normalized movement per frame
      struct Result {
          var fingers: [TouchContact] = []
          var withdrewFinger = false  // a contact already passed as a finger became a palm
          var newPalms = 0            // contacts first judged palms in this frame
          var palmSize = 0.0          // largest axis among newPalms, mm
      }
      static func isPalm(_ contact: TouchContact, still: Bool = true) -> Bool
      mutating func filter(_ contacts: [TouchContact]) -> Result
  }
  ```

**Rules (from Kinara's `PalmFilter`):**
- Let `major = max(contact.major, contact.minor)` and `minor = min(...)`. If either is non-finite or `minor <= 0`, it is not a palm (no evidence).
- Palm when `minor >= 10.0`, or when `still && major >= 17.0`.
- `still` is true for a contact not seen before; for one seen as a finger in the previous frame it is `hypot(dx, dy) <= 0.012` against that previous position.
- Once an id is a palm it stays a palm until that id disappears from the frame. An empty frame clears all state. Ids are reused by the sensor after a lift, so forget ids that are no longer present.

- [ ] **Step 1: Write the failing tests**

Use `func c(_ id: Int32, _ x: Double, _ y: Double, major: Double = 8, minor: Double = 7) -> TouchContact` as a test helper.

- `testWideContactIsPalm`: `filter([c(1, 0.5, 0.5, major: 20, minor: 12)])` → `fingers.isEmpty`, `newPalms == 1`, `palmSize == 20`.
- `testLongStillContactIsPalm`: `major: 18, minor: 7` first seen → `fingers.isEmpty`.
- `testLongMovingContactStaysFinger`: frame 1 `c(1, 0.50, 0.5)`; frame 2 `c(1, 0.55, 0.5, major: 18, minor: 7)` → frame 2 `fingers.count == 1` (a fast swipe smears a fingertip).
- `testPalmIsSticky`: frame 1 `minor: 12`; frame 2 same id with `major: 8, minor: 6` → `fingers.isEmpty` and `newPalms == 0` in frame 2.
- `testIdReuseAfterLift`: palm frame, then `filter([])`, then same id with `minor: 6` → `fingers.count == 1`.
- `testIdForgottenWhenAbsent`: frame 1 ids 1 (palm) and 2 (finger); frame 2 only id 2; frame 3 ids 1 (`minor: 6`) and 2 → frame 3 `fingers.count == 2`.
- `testFingerGrowingIntoPalmWithdraws`: frame 1 `c(1, 0.5, 0.5)`; frame 2 same id `minor: 11` → `withdrewFinger == true`, `fingers.isEmpty`.
- `testZeroShapeIsFinger`: `c(1, 0.5, 0.5, major: 0, minor: 0)` → `fingers.count == 1`, `newPalms == 0`.
- `testFingersBesidePalmSurvive`: one palm plus three normal contacts → `fingers.count == 3`.

- [ ] **Step 2: Run and confirm failure**

Run: `./test.sh`
Expected: compile error, `cannot find 'PalmFilter' in scope`.

- [ ] **Step 3: Implement `PalmFilter` in `Sources/TouchCore.swift`**

State: `private var palms: Set<Int32>` and `private var fingers: [Int32: TouchContact]`.

- [ ] **Step 4: Run the tests**

Run: `./test.sh`
Expected: `17 passed, 0 failed`.

- [ ] **Step 5: Commit**

```bash
git add Sources/TouchCore.swift Tests/main.swift
git commit -m "feat: palm filter on contact footprint"
```

---

### Task 3: Multi-finger tap recognizer

**Files:**
- Modify: `Sources/TouchCore.swift`, `Tests/main.swift`

**Interfaces:**
- Consumes: `TouchContact`.
- Produces:
  ```swift
  struct TapConfig: Equatable {
      var maxDuration = 0.12
      var minDuration = 0.02
      var maxTravel = 0.03
      var typingCooldown = 0.45       // 0 disables the cooldown
      var enabledCounts: Set<Int> = [3]
  }
  enum RejectReason: String { case duration, movement, notConfigured, typing, unstable }
  enum TapVerdict: Equatable {
      case tap(fingers: Int)
      case rejected(fingers: Int, reason: RejectReason, duration: Double, travel: Double)
  }
  struct MultiFingerTapRecognizer {
      mutating func keyDown(at timestamp: Double)
      /// Abandon the touch in progress; nothing is recognized until every finger lifts.
      mutating func cancel()
      mutating func process(contacts: [TouchContact], timestamp: Double, config: TapConfig) -> TapVerdict?
  }
  ```

**Behavior:**
- Idle until a frame has 3 or more contacts. Then tracking starts: record `startTime = timestamp`, `peak = count`, and each contact's origin by id.
- While tracking, a frame with more contacts than `peak` is an upgrade: `peak = count`, `startTime = timestamp`, travel resets to 0, and origins are re-recorded for every contact present.
- While tracking, a frame with exactly `peak` contacts whose id set differs from the tracked set means a finger was replaced: mark the gesture `unstable`.
- Travel is the largest `hypot` distance of any tracked finger from its own origin, updated on every frame while tracking. (This replaces the old centroid measure, so lifting fingers no longer shift it.)
- The first frame with fewer contacts than `peak` evaluates the gesture and returns exactly one verdict. Duration is `timestamp - startTime`. Check in this order and return the first failure: `typing`, `unstable`, `notConfigured` (`peak` not in `enabledCounts`), `duration` (not strictly between `minDuration` and `maxDuration`), `movement` (`travel >= maxTravel`). Otherwise `.tap(fingers: peak)`.
- After a verdict, and after `cancel()`, the recognizer is blocked: every frame returns `nil` until a frame with zero contacts arrives.
- `typing` applies when tracking started less than `typingCooldown` after the last `keyDown`, or when `keyDown` arrives while tracking. With `typingCooldown == 0` neither applies.
- `keyDown` time survives lifts and `cancel()`.
- Frames with fewer than 3 contacts while idle return `nil` and change nothing.

- [ ] **Step 1: Write the failing tests**

Helper: `func fingers(_ n: Int, dx: Double = 0) -> [TouchContact]` returns ids `1...n` at `x = 0.2 * Double(id) + dx`, `y = 0.5`. Use `var config = TapConfig(); config.enabledCounts = [3, 4]` unless stated.

- `testThreeFingerTap`: 3 fingers at t=0.00 and 0.05, 2 fingers at 0.06 → last call returns `.tap(fingers: 3)`; earlier calls return `nil`.
- `testTooLongRejected`: 3 fingers at 0.00, 2 at 0.20 → `.rejected` with `reason == .duration`, `fingers == 3`.
- `testTooShortRejected`: 3 at 0.00, 2 at 0.01 → `reason == .duration`.
- `testMovementRejected`: 3 at 0.00; at 0.04 the same ids with id 2 moved by `dx: 0.05` only; 2 at 0.06 → `reason == .movement`.
- `testUniformSmallMovementAccepted`: all three moved by 0.01 → `.tap(fingers: 3)`.
- `testUpgradeResetsTimer`: 3 at 0.00, 4 at 0.10, 3 at 0.15 → `.tap(fingers: 4)` (0.05 s since the upgrade).
- `testNoSecondVerdictUntilFullLift`: 4 at 0.00, 3 at 0.05 → `.tap(fingers: 4)`; then 3 at 0.06, 2 at 0.09, 1 at 0.10 → all `nil`; then 0 at 0.11; then a fresh 3-finger tap at 1.00–1.06 → `.tap(fingers: 3)`.
- `testNotConfiguredRejected`: `enabledCounts = [3]`, 5-finger tap → `reason == .notConfigured`, `fingers == 5`.
- `testTypingCooldownRejects`: `keyDown(at: 1.0)`; tap from 1.20 to 1.26 → `reason == .typing`; after a zero frame, tap from 1.50 to 1.56 → `.tap(fingers: 3)`.
- `testKeyDownDuringTouchRejects`: 3 at 2.00, `keyDown(at: 2.03)`, 2 at 2.06 → `reason == .typing`.
- `testCooldownZeroDisablesTyping`: `typingCooldown = 0`, `keyDown(at: 1.0)`, tap from 1.01 to 1.07 → `.tap(fingers: 3)`.
- `testCancelBlocksUntilFullLift`: 3 at 0.00, `cancel()`, 3 at 0.03, 2 at 0.06 → all `nil`; 0 at 0.07; tap at 1.00–1.06 → `.tap(fingers: 3)`.
- `testReplacedFingerRejected`: ids 1, 2, 3 at 0.00; ids 1, 2, 4 at 0.04; ids 1, 2 at 0.06 → `reason == .unstable`.
- `testTwoFingersNeverTrack`: 2 at 0.00, 1 at 0.05, 0 at 0.06 → all `nil`.
- `testRejectionCarriesMeasurements`: in `testTooLongRejected`'s sequence the verdict has `duration` within `1e-9` of `0.20` and `travel == 0`.

- [ ] **Step 2: Run and confirm failure**

Run: `./test.sh`
Expected: compile error, `cannot find 'MultiFingerTapRecognizer' in scope`.

- [ ] **Step 3: Implement `TapConfig`, `RejectReason`, `TapVerdict` and `MultiFingerTapRecognizer`**

- [ ] **Step 4: Run the tests**

Run: `./test.sh`
Expected: `32 passed, 0 failed`.

- [ ] **Step 5: Commit**

```bash
git add Sources/TouchCore.swift Tests/main.swift
git commit -m "feat: per-finger multi-finger tap recognizer"
```

---

### Task 4: Touch pipeline

**Files:**
- Modify: `Sources/TouchCore.swift`, `Tests/main.swift`

**Interfaces:**
- Consumes: `parseContacts` output, `PalmFilter`, `MultiFingerTapRecognizer`, `TapConfig`, `TapVerdict`.
- Produces:
  ```swift
  struct TouchPipeline {
      static let maximumFrameAge = 0.12   // seconds
      struct Output {
          var verdict: TapVerdict?
          var palmsIgnored = 0     // palms first seen in this frame
          var palmSize = 0.0       // mm, largest of them
          var cancelled: String?   // "stale", "malformed" or "palm" when this frame cancelled the gesture
      }
      var palmRejection = true
      mutating func keyDown(at timestamp: Double)
      mutating func cancel()
      /// contacts == nil means parseContacts reported a malformed frame.
      mutating func handle(contacts: [TouchContact]?, timestamp: Double, now: Double, config: TapConfig) -> Output
  }
  ```

**Behavior, in order:**
1. `contacts == nil` → cancel the recognizer, `cancelled = "malformed"`, return.
2. `now - timestamp > 0.12` → cancel the recognizer, `cancelled = "stale"`. Still pass an empty frame through to the recognizer if `contacts` is empty, so a late lift unblocks it. Return without a verdict.
3. If `palmRejection`, run the palm filter and continue with `result.fingers`; copy `newPalms` and `palmSize` to the output. If `withdrewFinger`, cancel the recognizer, `cancelled = "palm"`, and return. If `palmRejection` is false, skip the filter entirely.
4. Return the recognizer's verdict for the remaining contacts.

- [ ] **Step 1: Write the failing tests**

Reuse the `fingers` and `c` helpers. `now` equals `timestamp` unless stated.

- `testPipelinePalmPlusThreeFingersTaps`: frames contain a palm `c(9, 0.5, 0.1, major: 26, minor: 16)` plus 3 fingers at 0.00 and 0.05, then the palm plus 2 fingers at 0.06 → `.tap(fingers: 3)`; first frame has `palmsIgnored == 1`, `palmSize == 26`.
- `testPipelinePalmPlusTwoFingersNoTap`: the palm plus 2 fingers, then the palm plus 1 → every `verdict == nil`.
- `testPipelinePalmRejectionOffCountsPalm`: `palmRejection = false`, `enabledCounts = [3]`, the palm plus 2 fingers at 0.00, palm plus 1 at 0.06 → `.tap(fingers: 3)` (documents what the setting turns off).
- `testPipelineStaleFrameCancels`: 3 fingers at `timestamp: 0.00, now: 0.00`; 3 at `timestamp: 0.04, now: 0.30` → `cancelled == "stale"`; 2 at 0.06 → `verdict == nil`; 0 at 0.07; fresh tap at 1.00–1.06 → `.tap(fingers: 3)`.
- `testPipelineMalformedCancels`: 3 fingers at 0.00; `contacts: nil` at 0.03 → `cancelled == "malformed"`; 2 at 0.06 → `nil`.
- `testPipelineFingerBecomingPalmCancels`: 3 fingers at 0.00; at 0.03 the same three with id 1 at `minor: 12` → `cancelled == "palm"`; 2 fingers at 0.06 → `verdict == nil`.
- `testPipelineKeyDownForwards`: `keyDown(at: 1.0)`, tap at 1.10–1.16 → `reason == .typing`.

- [ ] **Step 2: Run and confirm failure**

Run: `./test.sh`
Expected: compile error, `cannot find 'TouchPipeline' in scope`.

- [ ] **Step 3: Implement `TouchPipeline`**

- [ ] **Step 4: Run the tests**

Run: `./test.sh`
Expected: `39 passed, 0 failed`.

- [ ] **Step 5: Commit**

```bash
git add Sources/TouchCore.swift Tests/main.swift
git commit -m "feat: touch pipeline with stale and malformed frame handling"
```

---

### Task 5: Wire the pipeline into the app

**Files:**
- Modify: `Sources/main.swift`
  - remove lines 49–83 (`kNormXOffset`, `kNormYOffset`, `detectedStride`, `detectStride`, `readAveragePosition`)
  - remove the touch-tracking globals at lines 332–336 (`touchStartTime`, `isTrackingTouch`, `maxFingersInGesture`, `startCentroid`, `maxDeviation`)
  - replace `touchCallback` (lines 393–495)
  - `simulateKeyCombo`, `openMissionControl`, `openLaunchpad` (lines 267–296)
  - `loadPreferences` / `savePreferences` (lines 344–387)
  - `restartMonitoring` (lines 519–523)
  - `GesturePopoverVC.rebuildUI` TOOLS section (lines 703–729)
  - `AppDelegate` (new handlers, key monitor start)

**Interfaces:**
- Consumes: `parseContacts`, `TouchPipeline`, `TapConfig`, `TapVerdict` (Tasks 1–4).
- Produces (globals in `main.swift`, main thread only):
  ```swift
  var pipeline = TouchPipeline()
  var palmRejectionEnabled = true      // pref key "palmRejection"
  var ignoreWhileTyping = true         // pref key "ignoreWhileTyping"
  let kSyntheticEventMarker: Int64 = 0x4D47_5354   // "MGST"
  func currentTapConfig() -> TapConfig
  func handleTouchFrame(contacts: [TouchContact]?, timestamp: Double)
  func gestureDidFire(fingers: Int)    // empty hook; Task 6 adds the haptic here
  var lastTouchedDevice: UnsafeMutableRawPointer?   // Task 6 reads this
  ```

**Decisions:**
- `touchCallback` does only this: `let contacts = parseContacts(UnsafeRawPointer(touchData), count: Int(numTouches))`, then `DispatchQueue.main.async { lastTouchedDevice = device; handleTouchFrame(contacts: contacts, timestamp: timestamp) }`. It reads no globals. The first callback parameter is the device pointer.
- `handleTouchFrame` returns immediately when `!isEnabled`. Otherwise it calls `pipeline.handle(..., now: ProcessInfo.processInfo.systemUptime, config: currentTapConfig())`. On `.tap(fingers)` it calls `gestureDidFire(fingers:)` and then `executeGestureAction` with that count's configured action (already on the main thread, so no extra dispatch).
- `currentTapConfig()` maps `tapThreshold` → `maxDuration`, `minTapDuration` → `minDuration`, `Double(maxMovement)` → `maxTravel`, `ignoreWhileTyping ? 0.45 : 0` → `typingCooldown`, and `enabledCounts` to the finger counts whose action `isEnabled`.
- `pipeline.palmRejection` is set from `palmRejectionEnabled` in `loadPreferences` and in the checkbox handler.
- Call `pipeline.cancel()` when `isEnabled` is toggled, and in `restartMonitoring` before stopping devices.
- **Typing monitor:** in `applicationDidFinishLaunching`, install `NSEvent.addGlobalMonitorForEvents(matching: .keyDown)`. In the handler, skip the event when `event.cgEvent?.getIntegerValueField(.eventSourceUserData) == kSyntheticEventMarker`; otherwise call `pipeline.keyDown(at: event.timestamp)`. Global monitors run on the main thread.
- **Synthetic marker:** every `CGEvent` the app posts sets `.eventSourceUserData` to `kSyntheticEventMarker` before posting: both events in `simulateKeyCombo`, and the key events in `openMissionControl`. This keeps the app's own shortcuts from triggering the cooldown.
- **Launchpad fix:** `openLaunchpad()` stops posting key code 160 (that is Mission Control). It opens `/System/Applications/Launchpad.app` if that path exists, otherwise `/System/Applications/Apps.app`, with `NSWorkspace.shared.open`. Keep the action's raw value `launchpad`; change its `displayName` to `"Launchpad / Apps"`.
- **Debug logging** (when `debugMode`): on a verdict print the same style as today, for example `✅ 3-FINGER TAP! → Middle Click` or `❌ Rejected 4F: 180ms, moved 0.0120 — duration`. On `palmsIgnored > 0` print `🖐 Palm ignored (26 mm)`. On `cancelled` print `⚠️ Gesture cancelled: stale`. While at least 3 parsed contacts are down, print each contact's size once per touch sequence, for example `👆 4 contacts: 8.1×7.0 8.4×7.2 9.0×7.5 11.2×10.4 mm`, so the maintainer can calibrate the palm thresholds. On the first frame after launch print `⏱ frame age: 3 ms` (`now - timestamp`) once.
- **UI:** in the TOOLS section of `rebuildUI`, add two checkboxes using the existing `makeCheckbox` helper and the same 22-point row height, placed directly above "Debug Logging" on screen (the view is built bottom-up, so add them after the debug checkbox in code): `"Palm Rejection"` → `AppDelegate.togglePalmRejection(_:)`, and `"Ignore Taps While Typing"` → `AppDelegate.toggleIgnoreWhileTyping(_:)`. Both handlers update the global, call `savePreferences()`, and the palm handler also sets `pipeline.palmRejection`.
- **Preferences:** load both new keys with `defaults.object(forKey:) != nil` guards so they default to `true`; save both in `savePreferences`.

- [ ] **Step 1: Replace the callback and remove the old state machine**

Make the removals listed under Files, add the globals from Interfaces, and write `touchCallback`, `currentTapConfig`, `handleTouchFrame` and an empty `gestureDidFire(fingers:)`.

- [ ] **Step 2: Add the synthetic marker, the typing monitor and the Launchpad fix**

- [ ] **Step 3: Add the two settings (globals, preferences, checkboxes, handlers)**

- [ ] **Step 4: Add the debug logging described above**

- [ ] **Step 5: Build and run the unit tests**

Run: `./test.sh && ./build.sh`
Expected: `39 passed, 0 failed`, then `✅ Build successful! (v4.0.1)` with no compiler warnings about unused variables from the removed code.

- [ ] **Step 6: Confirm the removed symbols are gone**

Run: `grep -n -E "detectedStride|readAveragePosition|startCentroid|maxDeviation|isTrackingTouch" Sources/main.swift`
Expected: no output.

- [ ] **Step 7: Smoke-launch the binary**

Run: `./build/MacGesture.app/Contents/MacOS/MacGesture & sleep 3; kill %1`
Expected: the startup banner prints, `📱 Monitoring N/N device(s)` appears, and there is no crash. (An Accessibility alert may block on a machine where the ad-hoc build is not trusted; in that case report this step as skipped rather than passed.)

- [ ] **Step 8: Commit**

```bash
git add Sources/main.swift
git commit -m "feat: palm rejection, per-finger taps and typing cooldown in the app"
```

---

### Task 6: Haptic feedback

**Files:**
- Create: `Sources/Haptics.swift`
- Modify: `Sources/TouchCore.swift` (add `HapticGate`), `Tests/main.swift`, `Sources/main.swift` (`gestureDidFire`, preferences, GENERAL section of `rebuildUI`, `restartMonitoring`)

**Interfaces:**
- Consumes: `gestureDidFire(fingers:)` and `lastTouchedDevice` (Task 5); the existing `mtFramework` handle and `_MTDeviceCreateList` in `main.swift`.
- Produces:
  ```swift
  // TouchCore.swift
  struct HapticGate {
      static let minimumInterval = 0.05
      mutating func allow(at time: Double) -> Bool
  }
  // Haptics.swift
  enum HapticStyle: String, CaseIterable {
      case off, soft, standard, crisp, strong
      var label: String   // "Off", "Soft", "Standard", "Crisp", "Strongest"
  }
  var hapticStyle: HapticStyle = .standard   // pref key "hapticStyle"
  enum HapticOutput {
      static func play(_ style: HapticStyle)   // main thread only
      static func forgetActuators()            // called when devices are restarted
  }
  ```

**Decisions:**
- Public patterns via `NSHapticFeedbackManager.defaultPerformer.perform(_:performanceTime: .now)`: `soft` → `.alignment`, `standard` → `.generic`, `crisp` and `strong` → `.levelChange`. Fetch `defaultPerformer` on every call (the active input device can change).
- `strong` first tries the private actuator and falls back to `.levelChange` when that returns false.
- `play` does nothing for `.off`, and nothing when `HapticGate.allow(at: systemUptime)` is false (at most one pulse per 0.05 s; non-finite time is refused).
- **Private actuator** (signatures from Kinara's `MultitouchBridge.c`; resolve each with `dlsym` on the existing `mtFramework` handle, once, lazily; if any is missing the actuator path returns false forever):
  - `MTDeviceGetDeviceID(device: UnsafeMutableRawPointer, id: UnsafeMutablePointer<UInt64>) -> Int32` (0 = success)
  - `MTActuatorCreateFromDeviceID(id: UInt64) -> UnsafeMutableRawPointer?` (returns an owned CF object)
  - `MTActuatorOpen(actuator: UnsafeMutableRawPointer) -> Int32` (0 = success)
  - `MTActuatorActuate(actuator: UnsafeMutableRawPointer, actuationID: Int32, unknown: UInt32, a: Float, b: Float) -> Int32` (0 = success)
  - Fire with `actuationID: 6, unknown: 0, a: 0, b: 2`.
  - Target device: `lastTouchedDevice` if set, otherwise the first entry of `_MTDeviceCreateList()` whose actuator opens (this covers the settings preview before any touch).
  - Cache opened actuators in a `[UInt64: UnsafeMutableRawPointer]` keyed by device id, at most 4. An actuator that fails `MTActuatorOpen` is released with `Unmanaged<AnyObject>.fromOpaque(ptr).release()` and not cached.
  - `forgetActuators()` releases and clears the cache; `restartMonitoring` calls it, because macOS can replace the trackpad device across sleep and the old actuator stops answering.
- `gestureDidFire(fingers:)` calls `HapticOutput.play(hapticStyle)`.
- **UI:** in the GENERAL section of `rebuildUI`, add a `"Haptic Feedback"` label and an `NSPopUpButton` built exactly like the existing "Tap Duration" popup (same frame, font and control size, 16-point label row then 28-point popup row), with one item per `HapticStyle.allCases` using `label`, `representedObject` set to the style's `rawValue`. Its action `AppDelegate.hapticChanged(_:)` sets `hapticStyle`, saves, and calls `HapticOutput.play(hapticStyle)` once as a preview.
- **Preferences:** key `hapticStyle` stores the raw value; an absent or unknown value means `.standard`.

- [ ] **Step 1: Write the failing `HapticGate` tests**

- `testHapticGateFirstPulseAllowed`: `allow(at: 10.0)` → `true`.
- `testHapticGateBlocksWithinInterval`: after `allow(at: 10.0)`, `allow(at: 10.03)` → `false`, and then `allow(at: 10.05)` → `true` (the refused call must not move the window).
- `testHapticGateRejectsNonFiniteTime`: `allow(at: .nan)` → `false`, and a following `allow(at: 1.0)` → `true`.

- [ ] **Step 2: Run and confirm failure**

Run: `./test.sh`
Expected: compile error, `cannot find 'HapticGate' in scope`.

- [ ] **Step 3: Implement `HapticGate` in `Sources/TouchCore.swift`**

- [ ] **Step 4: Run the tests**

Run: `./test.sh`
Expected: `42 passed, 0 failed`.

- [ ] **Step 5: Create `Sources/Haptics.swift`**

Start with the Kinara attribution header. Implement `HapticStyle`, the `hapticStyle` global, `HapticOutput.play`, `HapticOutput.forgetActuators` and the private actuator bridge as decided above. `mtFramework` is `private` in `main.swift`; change it to `fileprivate`-free internal (`let mtFramework`) so `Haptics.swift` can use it.

- [ ] **Step 6: Wire it into `main.swift`**

`gestureDidFire`, `restartMonitoring`, preferences load and save, the popup and `hapticChanged(_:)`.

- [ ] **Step 7: Build**

Run: `./test.sh && ./build.sh`
Expected: `42 passed, 0 failed`, then `✅ Build successful! (v4.0.1)`.

- [ ] **Step 8: Commit**

```bash
git add Sources/Haptics.swift Sources/TouchCore.swift Sources/main.swift Tests/main.swift
git commit -m "feat: haptic feedback on gesture with private-actuator Strongest style"
```

---

### Task 7: Sleep/wake recovery, docs and hardware checklist

**Files:**
- Modify: `Sources/TouchCore.swift` (add `RetrySchedule`), `Tests/main.swift`, `Sources/main.swift` (`startMultitouchMonitoring`, `restartMonitoring`, `applicationDidFinishLaunching`), `README.md`

**Interfaces:**
- Consumes: `pipeline.cancel()`, `HapticOutput.forgetActuators()`.
- Produces:
  ```swift
  // TouchCore.swift
  struct RetrySchedule {
      static let delays: [Double] = [0.5, 1, 2, 3, 5, 8, 12]
      /// The pause before the next attempt, or nil when attempts are used up.
      mutating func nextDelay() -> Double?
  }
  // main.swift
  @discardableResult func startMultitouchMonitoring() -> Int   // number of devices started
  func restartMonitoring()   // stop, forget, then start with retries
  ```

**Decisions:**
- `startMultitouchMonitoring` returns the count of started devices and, instead of printing an error and returning when the list is empty, returns 0.
- `restartMonitoring`: `pipeline.cancel()`, `HapticOutput.forgetActuators()`, stop and clear `registeredDevices`, then attempt a start after each `RetrySchedule` delay until one returns more than 0 or the schedule ends (about 31 s in total). A newer `restartMonitoring` call supersedes an older retry chain: keep a generation counter and let a scheduled attempt return early when its generation is stale. Print `✅ Touch detection restarted (N device(s))` on success and `❌ No trackpad found after waking` when the schedule ends.
- In `applicationDidFinishLaunching`, observe `NSWorkspace.shared.notificationCenter` for `NSWorkspace.didWakeNotification` and call `restartMonitoring()`. A fresh `MTDeviceCreateList` on every start is what recovers a trackpad that macOS replaced during sleep.
- Stopping devices: if `MTUnregisterContactFrameCallback` resolves with `dlsym` (same signature as the register call), call it for each device before `MTDeviceStop`. It is optional.
- Keep the existing 5-second accessibility timer as is.
- **README:** add a "Palm rejection and haptics" section covering the three new settings (Palm Rejection, Ignore Taps While Typing, Haptic Feedback with its five styles), a sentence that "Strongest" uses a private actuator and falls back to Crisp, a note that Launchpad opens Apps on macOS 26, and an Acknowledgements line crediting Kinara with a link to `THIRD_PARTY_NOTICES.md`. Add `./test.sh` to the build instructions.

- [ ] **Step 1: Write the failing `RetrySchedule` tests**

- `testRetryScheduleYieldsDelaysInOrder`: seven calls return `0.5, 1, 2, 3, 5, 8, 12`.
- `testRetryScheduleEnds`: the eighth call returns `nil`, and so does the ninth.

- [ ] **Step 2: Run and confirm failure**

Run: `./test.sh`
Expected: compile error, `cannot find 'RetrySchedule' in scope`.

- [ ] **Step 3: Implement `RetrySchedule`, then the monitoring changes and the wake observer in `main.swift`**

- [ ] **Step 4: Update `README.md`**

- [ ] **Step 5: Run everything**

Run: `./test.sh && ./build.sh`
Expected: `44 passed, 0 failed`, then `✅ Build successful! (v4.0.1)`.

- [ ] **Step 6: Commit**

```bash
git add Sources/TouchCore.swift Sources/main.swift Tests/main.swift README.md
git commit -m "feat: recover touch detection after wake; document new settings"
```

- [ ] **Step 7: Hand the hardware checklist to the maintainer**

These cannot be automated. Report them as outstanding, not as passed. Run the build from a terminal with Debug Logging on.

1. On launch, `⏱ frame age` prints a small number (under 20 ms). A large or negative number means the timestamp timebase assumption is wrong and every tap will be cancelled as stale.
2. 3-finger tap fires the configured action and a haptic tick is felt.
3. 4-finger tap fires only the 4-finger action, never the 3-finger one as well.
4. Rest a palm on the trackpad and tap with 3 fingers: the 3-finger action fires and `🖐 Palm ignored` prints. Rest a palm and tap with 2 fingers: nothing fires.
5. 4- and 5-finger taps that include the thumb still count the right number of fingers. Read the logged contact sizes: if the thumb reports 10 mm or more on its narrow axis it is being dropped, and `PalmFilter.palmWidth` needs raising (or Palm Rejection turned off).
6. Type a key, then tap within half a second: rejected with reason `typing`. Turn "Ignore Taps While Typing" off: the same tap fires.
7. With a 3-finger action of Close Tab, tap four times quickly: four tabs close (the app's own ⌘W must not trigger the cooldown).
8. Each haptic style feels different; "Strongest" is firmer than "Crisp"; "Off" is silent.
9. Sleep the Mac, wake it, tap: gestures work without using "Restart Touch Detection".
10. The Launchpad action opens Apps (macOS 26) or Launchpad (earlier).
11. Taps feel no stricter than before at the default 3 mm tolerance. Movement is now the largest single-finger travel, not centroid travel, so it can read slightly higher than the old measure.

---

## Out of scope

Edge and corner zones, edge slides, per-app profiles, on-screen indicators, ownership arbitration between two trackpads, replacing the 5-second accessibility poll, and a version bump or release.
