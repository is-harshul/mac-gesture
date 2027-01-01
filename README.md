# <img src="icon.svg" width="28" height="28" alt="icon" /> Mac Gesture

**Custom multi-finger trackpad gestures for macOS.**

![macOS 12+](https://img.shields.io/badge/macOS-12%2B-black?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-5.7+-F05138?logo=swift&logoColor=white)
![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)
![Build](https://github.com/is-harshul/mac-gesture/actions/workflows/release.yml/badge.svg)
![GitHub Release](https://img.shields.io/github/v/release/is-harshul/mac-gesture?label=Latest)

---

## ⬇️ Download

**[Download Latest Release (DMG)](https://github.com/is-harshul/mac-gesture/releases/latest)**

### First-time setup after download:

1. Open the DMG → drag **MacGesture.app** into **Applications**
2. **Remove the quarantine flag** (required because the app is not notarized):
   ```bash
   xattr -cr /Applications/MacGesture.app
   ```
3. Open MacGesture → grant **Accessibility** permission when prompted
4. Tap your trackpad!

> Without the `xattr` step, macOS will show "the app is damaged" — this is normal for unsigned apps downloaded from the internet. You only need to do this once per version.

---

## What It Does

Mac Gesture maps **3-finger, 4-finger, and 5-finger trackpad taps** to configurable actions — each independently. Tap with 4 fingers to middle-click a link, 3 fingers to copy, 5 fingers to launch Spotlight. Or bind **any keyboard shortcut** you want: ⌘⇧S, ⌥F4, or whatever your apps support. Each gesture can use its own custom shortcut.

All your existing swipe, pinch, and drag gestures continue working — Mac Gesture only triggers on quick taps, not holds or swipes.

### Default Configuration

| Gesture | Default Action | Customizable? |
|---|---|---|
| **3-finger tap** | Middle Click | ✅ Yes |
| **4-finger tap** | Off | ✅ Yes |
| **5-finger tap** | Off | ✅ Yes |

### Available Actions

Each gesture can be mapped to any of these:

| Category | Actions |
|---|---|
| **Mouse** | Middle Click · Right Click |
| **Browser** | Close Tab `⌘W` · New Tab `⌘T` · Reopen Closed Tab `⇧⌘T` · Refresh `⌘R` |
| **Edit** | Copy `⌘C` · Paste `⌘V` · Undo `⌘Z` |
| **System** | Mission Control · Launchpad · Spotlight `⌘Space` |
| **Custom** | **Keyboard Shortcut** — bind any key combo (⌘⇧S, ⌥F4, etc.) to 3, 4, or 5 finger taps |
| **Off** | Disabled (gesture passes through to macOS) |

### Tap vs Swipe Detection

Mac Gesture distinguishes taps from swipes/pinches using two filters:

| Check | What it does | Default |
|---|---|---|
| **Duration** | Rejects anything held too long | ≤ 120ms |
| **Movement** | Rejects if fingers drift | ≤ 3mm |

Real taps are 30–100ms with almost no movement. Swipes are 200ms+. The combination catches all taps and rejects everything else.

| Gesture | Result |
|---|---|
| Quick 3/4/5-finger tap | ✅ Fires the configured action |
| Multi-finger swipe | ❌ Ignored — passes through to macOS |
| Multi-finger pinch | ❌ Ignored — passes through to macOS |
| Long press | ❌ Ignored (exceeds tap duration) |

---

## Settings window

Open **Settings** from the popover (or launch MacGesture again) for the full setup:

| Page | What's there |
|---|---|
| **Edges & corners** | Clickable trackpad map; slide with 1 or 2 fingers; per edge: slide (brightness, volume, switch tabs, zoom, undo/redo), double-tap, tap and hold, width. Advanced: presets, top and bottom edges, second actions with ⌥ or the other finger count. The map shows your fingers live; **Try your gestures** walks through every gesture you've set up |
| **Finger taps** | 3/4/5-finger tap actions, tap duration, movement, palm rejection |
| **Feel** | Haptic strength, indicator, tap results, edge drop, corner swell, glow colour, light colour, ambient light; fine control, speed curve, 50% notch, reverse. Advanced: sensitivity, hold pointer, 1/5/10% steps, indicator width, volume click |
| **Sound & display** | Lowest/highest volume and brightness, mute at zero, follow the pointer, extra dim. Advanced: limits per output device, favourite levels |
| **Apps** | Per-app profiles that override only the slots you pick, a docked profile for external displays, paused apps |
| **General** | Open at login, Dock icon, theme, menu bar level, scroll the icon for volume (⌥ brightness), clipboard history (in memory only), global shortcuts, update check |

## Installation

### Download (Recommended)

Grab the DMG from the [latest release](https://github.com/is-harshul/mac-gesture/releases/latest), open it, and drag to Applications.

### Build from Source

```bash
git clone https://github.com/is-harshul/mac-gesture.git
cd mac-gesture
chmod +x build.sh
./build.sh
./test.sh   # optional: run the pure-logic tests
cp -r build/MacGesture.app /Applications/
open /Applications/MacGesture.app
```

**Requirements:** macOS 12+, Xcode Command Line Tools (`xcode-select --install`). Optional: `brew install librsvg` for icon generation.

### Accessibility Permission

On first launch, grant Accessibility access:

**System Settings → Privacy & Security → Accessibility → toggle MacGesture ON**

The app starts and reads the trackpad without it; actions, edge sliders and corner taps wait until access is granted and start on their own within a few seconds. If the switch is on but the popover still says "Needs Accessibility" (common after an update), click **Allow Accessibility access…**: it clears MacGesture's stale entry and asks again.

> Mac Gesture uses `CGEvent` to simulate mouse/keyboard events. It never collects any data. Its only network access is the optional update check (General → Updates, off by default), which asks GitHub for the latest version number.

### Open at Login

**Enabled by default (macOS 13.0+)**. MacGesture registers itself to launch at login on first run. Turning it off in Settings sticks across launches.

For manual setup on older systems:

`System Settings → General → Login Items → + → MacGesture`

---

## Configuration

Click the trackpad icon in the menu bar. You'll see three independently configurable gesture sections:

<img width="322" height="450" alt="Screenshot 2026-12-25 at 18 25 58" src="https://github.com/user-attachments/assets/b8153291-54af-4748-a235-8868c6f662e3" />



### Custom Keyboard Shortcuts

Assign **any keyboard shortcut** to 3, 4, or 5 finger taps. In the popover, select "Custom Keyboard Shortcut" for the desired gesture, then click **Click to record shortcut...** and press your key combo (⌘⇧S, ⌥F4, ⌃Space, etc.). Each finger count has its own shortcut — e.g. 3 fingers could trigger ⌘C while 4 fingers triggers ⌘⇧T.

### Tap Duration & Movement Tolerance

These settings are shared across all gesture types (3/4/5 finger):

**Tap Duration** — max time fingers can be on the trackpad:

| Setting | Value |
|---|---|
| Very fast | 80ms |
| Fast | 100ms |
| **Default** | **120ms** |
| Comfortable | 150ms |
| Relaxed | 200ms |
| Generous | 250ms |
| Very generous | 350ms |

**Movement Tolerance** — max finger drift allowed:

| Setting | Value |
|---|---|
| Strict | ~1.5mm |
| **Default** | **~3mm** |
| Loose | ~5mm |
| Very Loose | ~8mm |
| Disabled | No check |

All preferences persist across restarts.

---

## How It Works

### Touch Detection

Mac Gesture loads Apple's private `MultitouchSupport.framework` via `dlopen`. This provides raw touch data at ~60–100 fps, before macOS processes it into system gestures.

### Gesture Algorithm

```
When 3+ fingers land:
  → Record start time, finger count, each finger's landing position
  → Track peak finger count + the largest distance any single finger
    has traveled from where it landed

When the finger count first drops below its peak:
  → Determine gesture type from peak finger count (3, 4, or 5)
  → Look up the action for that finger count
  → Nothing else fires until every finger lifts

  ✅ Fire action if ALL:
     • duration > 20ms             (not phantom)
     • duration < threshold         (default 120ms)
     • peak fingers == exactly 3/4/5 (no "passing through" counts)
     • largest single-finger travel < tolerance (default 3mm)
     • an action is configured for that finger count

  ❌ Reject otherwise → gesture passes through to macOS
```

### Why It Doesn't Conflict with macOS Gestures

System gestures (swipes, pinches, Mission Control) all involve sustained finger movement over 200ms+. Mac Gesture only fires on sub-120ms taps with <3mm drift. The two never overlap.

For 3-finger gestures specifically: if you use 3-finger drag in macOS, it involves holding fingers down and moving — which exceeds both the duration and movement thresholds. Quick 3-finger taps are distinct from drags.

---

## Debugging

```bash
/Applications/MacGesture.app/Contents/MacOS/MacGesture
```

Enable **Debug Logging** from the menu:

```
👆 4-finger touch started at (0.450, 0.520)
✅ 4-FINGER TAP! 67ms, moved 0.0042 → Middle Click
🖱️ Middle-click at (834, 502)

👆 3-finger touch started at (0.320, 0.410)
✅ 3-FINGER TAP! 54ms, moved 0.0018 → Copy  (⌘C)
⌨️ Key combo executed

👆 5-finger touch started at (0.500, 0.500)
❌ Rejected 5F: 245ms, moved 0.0031 — duration(245ms)
```

---

## Troubleshooting

### "The app is damaged and can't be opened" / "modified or damaged"
This is macOS quarantine — run this in Terminal, then try again:
```bash
xattr -cr /Applications/MacGesture.app
```

### Taps aren't detected
- Verify **Accessibility permission** is on
- **After updates/rebuilds:** click **Allow Accessibility access…** in the popover (it resets MacGesture's stale entry). Local builds signed with an Apple Development certificate keep the permission across rebuilds; `build.sh` picks one up automatically (or set `MACGESTURE_SIGN_IDENTITY`)
- A Magic Trackpad connected after launch is picked up automatically within a second
- Run from Terminal, check for `✅ Device 0: started`
- Use **Restart Touch Detection** from the menu

### 3-finger tap conflicts with 3-finger drag
- Make sure you're doing a quick tap (< 120ms), not a press-and-hold
- If needed, increase **Tap Duration** to give yourself more time
- Or disable 3-finger tap and use only 4/5-finger gestures

### Swipes also trigger
- Decrease **Tap Duration** to 80–100ms
- Decrease **Movement Tolerance** to Strict (1.5mm)

### Some finger counts work but not others
- Check the menu — each gesture is configured independently
- A gesture set to "Disabled (Off)" won't fire

---

## CI/CD

Every push to `main` triggers [GitHub Actions](.github/workflows/release.yml):

1. Runs `./release.sh` (build + DMG)
2. Creates/updates a GitHub Release with the DMG

To publish a new version: bump version in `Info.plist`, push to `main`.

---

## Project Structure

```
mac-gesture/
├── .github/workflows/release.yml   # CI: auto-release on push
├── Sources/main.swift               # App: menu bar, actions, device management
├── Sources/PopoverView.swift        # SwiftUI menu bar popover
├── Sources/TouchCore.swift          # Pure touch logic (palm filter, tap recognizer, pipeline, frame inbox)
├── Sources/EdgeCore.swift           # Pure edge slider, corner tap, level and detent models
├── Sources/EdgeController.swift     # Edge sliders and corner taps: event taps, pointer hold
├── Sources/SystemLevels.swift       # Volume (Core Audio) and brightness (DisplayServices)
├── Sources/LevelHUD.swift           # On-screen level indicator
├── Sources/CornerFeedback.swift     # Corner swell and action chip for corner taps
├── Sources/ScreenLights.swift       # Edge drop and corner swell
├── Sources/Practice.swift           # Try your gestures: live fingers, gesture glyphs, checklist
├── Sources/EdgeMap.swift            # Floating map of edges, corners and taps
├── Sources/DeviceWatcher.swift      # Restarts touch detection when trackpads come and go
├── Sources/Haptics.swift            # Haptic output
├── Tests/main.swift                 # Pure-logic tests
├── test.sh                          # Build and run the tests
├── Info.plist                       # Bundle metadata + version
├── icon.svg                         # App icon
├── build.sh                         # Compile + bundle
├── release.sh                       # Build + DMG
├── package_dmg.sh                   # DMG packaging
├── generate_icon.sh                 # SVG → .icns
├── DISTRIBUTION.md                  # Notarization guide
├── LICENSE
├── .gitignore
└── README.md
```

Plain Swift sources, no Xcode project, no dependencies.

---

## Try your gestures

**Settings → Edges & corners → Try your gestures** lists every slide and tap you've set up, with a small animation of where and how to touch. Your fingers show up live on the trackpad map, each gesture is ticked off as **Tested** when you get it right, and a touch that didn't count says why (too far from the edge, a second finger, palm). Shortcuts and tap actions don't run while the sheet is open, so trying Lock Screen is safe. Edges and corners whose switch is off are dimmed; assigning one turns its switch back on.

## Edge drop and glow

The screen answers on the edge you touch, all four of them: a drop rides along while you slide, beads on the first tap, bounces out with the action's icon on a double-tap, and swells slowly while you tap and hold. Corners swell the same way. A soft glow surrounds the drop and the swell, white by default; pick another colour, or none, under **Feel → Glow**.

---

## Palm rejection and haptics

Three settings in the menu bar control how taps are filtered and confirmed:

- **Palm Rejection**: contacts that look like a resting palm are ignored, so a palm on the trackpad no longer changes the finger count. A 3-finger tap with a palm resting still fires; a 2-finger tap with a palm does not.
- **Ignore Taps While Typing**: taps within about half a second of a key press are rejected. MacGesture's own simulated shortcuts do not trigger this.
- **Haptic Feedback**: a tick when a gesture fires, in one of five styles (Off and four strengths). "Strongest" uses a private actuator and falls back to Crisp if it is unavailable.

On macOS 26 the Launchpad action opens Apps, which replaced Launchpad.

Touch detection restarts automatically after the Mac wakes from sleep, retrying for about 30 seconds if the trackpad is not back yet.

---

## Edge sliders and corner taps

Both are off until you turn them on in the popover.

- **Edge Sliders**: slide one finger up or down along the left or right edge of the trackpad, like a physical slider. By default the left edge controls brightness and the right edge volume; each edge can be Off, Brightness or Volume. The strips are the outer 20% of the trackpad.
  - Haptic ticks: one when the slider catches, one every 5%, and a firmer one at 0% and 100%. Sliding inward from the edge gives finer control (with a soft tick as it engages); a quick flick covers more range.
  - The pointer stays where it was and is hidden while you slide. The screen's black bezel pulls in from the matching edge as a drop, like a waterdrop camera notch, rides along with your finger and trails a tail as you move (turn it off with **Edge drop**).
  - Scrolling, pinching and every other macOS gesture are untouched: the app never sees scroll events, and a second finger cancels a slide. A one-finger pointer move that starts inside a strip and travels straight up or down becomes a slide.
  - Brightness works on built-in and Apple displays; volume needs an output device with adjustable volume. A small indicator shows the level.
- **Corners**: double-tap one finger in a corner (the outer 14% of both axes) to run any action, including Mission Control, App Windows, Show Desktop, Toggle Full Screen, Play / Pause, Mute and Lock Screen. The matching screen corner swells inward like black liquid: a little on the first tap, fully with the action's icon when it runs (**Corner swell**). **Show action name** adds a chip naming the action. With tap to click on, a single tap in a corner that has an action does not click.
- **Edge map**: the Edge map tile, or the Show Edge Map action, shows what every edge, corner and tap does right now. It hides after a few seconds or at the next click.

An input event tap for clicks and key presses exists only while one of these is on; a second tap that holds the pointer exists only during a slide. Both switch themselves off if the app stops responding or Accessibility is removed.

---

## Contributing

Ideas:

- **More actions** — do not disturb, window tiling
- **Double-tap** — two quick taps for a different action
- **Per-gesture duration/movement** — separate thresholds for 3/4/5-finger taps

---

## Acknowledgements

The palm rejection, edge sliders, corner taps, haptic detents and slider feel include MIT-licensed third-party code. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

[MIT](LICENSE)
