# <img src="icon.svg" width="28" height="28" alt="icon" /> Mac Gesture

**Your trackpad's edges, corners and multi-finger taps, put to work on macOS.**

![macOS 12+](https://img.shields.io/badge/macOS-12%2B-black?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-5.7+-F05138?logo=swift&logoColor=white)
![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)
![Build](https://github.com/is-harshul/mac-gesture/actions/workflows/release.yml/badge.svg)
![GitHub Release](https://img.shields.io/github/v/release/is-harshul/mac-gesture?label=Latest)

Slide along an edge for volume, brightness, tabs or zoom. Double-tap or hold an edge or a corner for Mission Control, Play / Pause, Lock Screen and more. Tap with 3, 4 or 5 fingers to middle-click or run any shortcut. All with real haptic clicks, and without giving up a single gesture macOS already has.

**[See it in action →](https://harshulkansal.in/apps/mac-gesture)**

---

## ⬇️ Install

### One line (recommended)

Paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/is-harshul/mac-gesture/main/install.sh | bash
```

It downloads the latest release, puts **MacGesture.app** in **Applications** (replacing an older copy) and opens it. No "app is damaged" warning: that only appears for apps downloaded in a browser. Run the same line again any time to update. You can read [`install.sh`](install.sh) before running it.

Then:

1. Allow **Accessibility** when asked (System Settings → Privacy & Security → Accessibility)
2. Open **Settings → Edges & corners → Try your gestures** and learn them in a minute

### Or download the DMG

1. Download the DMG from the **[latest release](https://github.com/is-harshul/mac-gesture/releases/latest)**
2. Open it and drag **MacGesture.app** into **Applications**
3. Clear the download flag once (the app isn't notarized yet):
   ```bash
   xattr -cr /Applications/MacGesture.app
   ```
4. Open MacGesture and allow **Accessibility** when asked

> Without step 3, macOS says the app "is damaged". That's how macOS treats apps downloaded in a browser that aren't notarized by Apple. You need it once per version.

### Build from source

```bash
git clone https://github.com/is-harshul/mac-gesture.git
cd mac-gesture
./build.sh
./test.sh   # optional: run the pure-logic tests
cp -r build/MacGesture.app /Applications/
open /Applications/MacGesture.app
```

**Requirements:** macOS 12+, Xcode Command Line Tools (`xcode-select --install`). Optional: `brew install librsvg` for icon generation. The release is built for Apple silicon; on an Intel Mac, build from source.

---

## What it does

| | |
|---|---|
| **Edge sliders** | Slide along an edge like a physical slider: brightness, volume, switch tabs, zoom, or undo / redo. Haptic ticks as the level moves, a firmer stop at the ends, and the pointer stays put. |
| **Four edges, more layers** | Left and right edges by default; turn on the top and bottom edges too. On the left and right, hold ⌥ or slide with the other number of fingers for a second and a third action. |
| **Edge and corner taps** | Double-tap or tap-and-hold any edge or corner, each with its own action. |
| **Multi-finger taps** | A quick tap with 3, 4 or 5 fingers: middle-click, reopen a closed tab, copy, paste, or any shortcut you record. |
| **Try your gestures** | A practice sheet with your fingers shown live on a trackpad map; every gesture you've set up is ticked off as you get it right. |
| **Per-app profiles** | Different edges and corners per app, a separate setup when an external display is connected, and apps where MacGesture pauses. |
| **The screen answers** | A drop on the edge you touch follows your finger, bounces out with the action's icon, or swells while you hold, with a soft glow in the colour you pick. |
| **Your limits** | Lowest and highest volume and brightness, mute at zero, and extra dim below the display's minimum. |

Swipes, pinches, scrolling, Mission Control and tap to click all keep working. MacGesture only acts on quick taps, and on slides that start at an edge you've turned on.

### Actions

Any edge tap, corner or multi-finger tap can run any of these:

| Category | Actions |
|---|---|
| **Mouse** | Middle Click · Right Click |
| **Browser** | Close Tab `⌘W` · New Tab `⌘T` · Reopen Closed Tab `⇧⌘T` · Refresh `⌘R` |
| **Edit** | Copy `⌘C` · Paste `⌘V` · Undo `⌘Z` · Clipboard History |
| **Windows** | Mission Control · App Windows `⌃↓` · Show Desktop · Toggle Full Screen `⌃⌘F` · Minimize `⌘M` |
| **System** | Launchpad / Apps · Spotlight `⌘Space` · Lock Screen `⌃⌘Q` · Screenshot `⇧⌘5` · Ambient Light · Show Edge Map |
| **Media** | Play / Pause · Next Track · Previous Track · Mute / Unmute |
| **Custom** | **Custom Shortcut**: record any key combo (⌘⇧S, ⌥F4, …) |
| **Off** | Disabled (the gesture passes through to macOS) |

Edge slides can be Brightness, Volume, Switch Tabs, Zoom or Undo / Redo.

---

## Settings

Click the trackpad icon in the menu bar for the quick popover: on/off switches, the 3/4/5-finger actions, haptics and tap timing.

<img width="322" height="450" alt="MacGesture menu bar popover" src="https://github.com/user-attachments/assets/b8153291-54af-4748-a235-8868c6f662e3" />

Open **Settings** from the popover (or launch MacGesture again) for the full setup:

| Page | What's there |
|---|---|
| **Edges & corners** | Clickable trackpad map that shows your fingers live; slide with 1 or 2 fingers; per edge: slide, double-tap, tap and hold, width. Advanced: presets, top and bottom edges, second actions with ⌥ or the other finger count. **Try your gestures** walks through everything you've set up |
| **Finger taps** | 3/4/5-finger tap actions, tap duration, movement, palm rejection |
| **Feel** | Haptic strength, indicator, tap results, edge drop, corner swell, glow colour, light colour, ambient light; fine control, speed curve, 50% notch, reverse. Advanced: sensitivity, hold pointer, 1/5/10% steps, indicator width, volume click |
| **Sound & display** | Lowest/highest volume and brightness, mute at zero, follow the pointer, extra dim. Advanced: limits per output device, favourite levels |
| **Apps** | Per-app profiles that override only the slots you pick, a docked profile for external displays, paused apps |
| **General** | Open at login, Dock icon, theme, menu bar level, scroll the icon for volume (⌥ brightness), clipboard history (in memory only), global shortcuts, update check, debug logging |

All preferences persist across restarts.

---

## Try your gestures

**Settings → Edges & corners → Try your gestures** lists every slide and tap you've set up, with a small animation of where and how to touch. Your fingers show up live on the trackpad map, each gesture is ticked off as **Tested** when you get it right, and a touch that didn't count says why (too far from the edge, a second finger, a palm). Shortcuts and tap actions don't run while the sheet is open, so trying Lock Screen is safe; brightness and volume still change.

Edges and corners whose switch is off are dimmed in Settings; assigning one turns its switch back on.

---

## Edge sliders, edge taps and corners

Both switches are off until you turn them on in the popover or in Settings.

- **Edge sliders**: rest a finger on an edge strip and slide along it. By default the left edge controls brightness and the right edge volume; presets add media or browsing setups (tabs and zoom).
  - Haptic ticks: one when the slider catches, one every 5% (1% or 10% in Settings), and a firmer one at 0% and 100%. Sliding inward from the edge gives finer control (with a soft tick as it engages); a quick flick covers more range.
  - Tabs, zoom and undo move one step per stretch of travel, with a tick for each.
  - The pointer stays where it was and is hidden while you slide.
  - Scrolling, pinching and every other macOS gesture are untouched: the app never sees scroll events, and an extra finger cancels a slide.
  - Brightness works on built-in and Apple displays; volume needs an output device with adjustable volume. A small indicator shows the level.
- **Edge taps**: double-tap or tap-and-hold on any edge, each with its own action.
- **Corners**: double-tap or tap-and-hold one finger in a corner (the outer 14% of both axes). **Show action name** adds a chip naming the action. With tap to click on, a single tap in a corner that has an action doesn't click.
- **Edge map**: the Edge map tile, or the Show Edge Map action, shows what every edge, corner and tap does right now. It hides after a few seconds or at the next click.

### Edge drop and glow

The screen answers on the edge you touch, all four of them. The screen's black bezel pulls in as a drop, like a waterdrop camera notch: it rides along with your finger while you slide, beads on the first tap, bounces out with the action's icon on a double-tap, and swells slowly while you tap and hold. Corners swell inward the same way. A soft glow surrounds the drop and the swell, white by default; pick another colour, or none, under **Feel → Glow**. Turn the drop or swell off with **Edge drop** and **Corner swell**.

An input event tap for clicks exists only while edges or corners are on; a second tap that holds the pointer exists only during a slide. Both switch themselves off if the app stops responding or Accessibility is removed. Key presses are read with a passive monitor, so typing never waits on MacGesture.

---

## Multi-finger taps

| Gesture | Default action |
|---|---|
| **3-finger tap** | Middle Click |
| **4-finger tap** | Off |
| **5-finger tap** | Off |

Each finger count has its own action, and its own recorded shortcut if you pick **Custom Shortcut**: select it, click **Record shortcut** and press your key combo.

### Tap vs swipe

MacGesture tells taps from swipes and pinches with two checks, shared by 3/4/5-finger taps:

| Check | What it does | Options |
|---|---|---|
| **Tap duration** | Rejects anything held too long | 80, 100, **120 (default)**, 150, 200, 250, 350 ms |
| **Movement** | Rejects if fingers drift | Strict 1.5 mm · **Default 3 mm** · Loose 5 mm · Very loose 8 mm · Any |

Real taps are 30–100 ms with almost no movement; swipes last 200 ms or more. A quick 3/4/5-finger tap fires its action; swipes, pinches and long presses pass through to macOS.

### Palm rejection and haptics

- **Palm rejection**: contacts that look like a resting palm are ignored, so a palm on the trackpad doesn't change the finger count. A 3-finger tap with a palm resting still fires; a 2-finger tap with a palm doesn't.
- **Ignore taps while typing**: taps within about half a second of a key press are rejected. MacGesture's own simulated shortcuts don't trigger this.
- **Haptic feedback**: a tick when a gesture fires, in one of five styles (Off and four strengths). "Strongest" uses a private actuator and falls back to Crisp if it's unavailable.

On macOS 26 the Launchpad action opens Apps, which replaced Launchpad. Touch detection restarts automatically after the Mac wakes from sleep, retrying for about 30 seconds if the trackpad isn't back yet, and picks up a Magic Trackpad connected after launch.

---

## Permissions and privacy

On first launch, allow Accessibility access:

**System Settings → Privacy & Security → Accessibility → toggle MacGesture ON**

MacGesture needs it to press shortcuts and clicks for you and to hold the pointer still while you slide. The app starts and reads the trackpad without it; actions, sliders and taps start on their own within a few seconds of access being granted. If the switch is on but the popover still says "Needs Accessibility" (common after an update), click **Allow Accessibility access…**: it clears MacGesture's stale entry and asks again.

No account, no analytics, no data collection. The only network access is the optional update check (General → Updates, off by default), which asks GitHub for the latest version number. Clipboard history stays in memory and is gone when the app quits.

### Open at login

**On by default (macOS 13+)**: MacGesture registers itself as a login item on first run. Turning it off in Settings sticks across launches. On macOS 12, add it by hand: System Settings → General → Login Items → + → MacGesture.

### Uninstall

```bash
osascript -e 'quit app "MacGesture"'
rm -rf /Applications/MacGesture.app
defaults delete com.macgesture.app   # optional: remove its settings
```

Then remove MacGesture from System Settings → Privacy & Security → Accessibility, and from Login Items.

---

## How it works

### Touch detection

MacGesture loads Apple's private `MultitouchSupport.framework` via `dlopen`. It provides raw touch data at ~60–100 fps, before macOS turns it into system gestures. Touch frames arrive on a background thread and are handed to the main thread in batches.

### Tap algorithm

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

### Why it doesn't conflict with macOS gestures

System gestures (swipes, pinches, Mission Control) involve sustained finger movement over 200 ms or more. Multi-finger taps fire only under 120 ms with less than 3 mm of drift, so the two never overlap. A 3-finger drag holds the fingers down and moves them, which exceeds both thresholds. Edge slides only start inside an edge strip you've turned on, and end when a second finger lands.

---

## Troubleshooting

### "The app is damaged and can't be opened"
macOS quarantine on a browser download. Either install with the [one-line installer](#one-line-recommended), or run this and try again:
```bash
xattr -cr /Applications/MacGesture.app
```

### Taps or slides aren't detected
- Check that **Accessibility** is on for MacGesture
- **After an update:** click **Allow Accessibility access…** in the popover (it resets MacGesture's stale entry). Local builds signed with an Apple Development certificate keep the permission across rebuilds; `build.sh` picks one up automatically (or set `MACGESTURE_SIGN_IDENTITY`)
- Check that **Edge sliders** / **Edge and corner taps** are switched on, and try them in **Try your gestures**: it says why a touch didn't count
- Use **Restart touch detection** in the popover

### 3-finger tap conflicts with 3-finger drag
- Make sure it's a quick tap (under 120 ms), not a press-and-hold
- If needed, increase **Tap duration** to give yourself more time
- Or turn the 3-finger tap off and use 4/5-finger taps

### Swipes also trigger taps
- Lower **Tap duration** to 80–100 ms
- Set **Movement** to Strict (1.5 mm)

### Debug logging

Turn on **Debug logging** (popover or Settings → General) and run the app from Terminal to see every decision:

```bash
/Applications/MacGesture.app/Contents/MacOS/MacGesture
```

```
👆 4-finger touch started at (0.450, 0.520)
✅ 4-FINGER TAP! 67ms, moved 0.0042 → Middle Click
🖱️ Middle-click at (834, 502)

👆 5-finger touch started at (0.500, 0.500)
❌ Rejected 5F: 245ms, moved 0.0031 — duration(245ms)
```

---

## CI/CD

Every push to `main` triggers [GitHub Actions](.github/workflows/release.yml):

1. Runs `./test.sh`, then `./release.sh` (build + DMG)
2. Creates the GitHub Release for the version in `Info.plist`, or replaces the DMG of an existing one

To publish a new version: bump the version in `Info.plist` and merge to `main`. The one-line installer always fetches the latest release.

---

## Project structure

```
mac-gesture/
├── .github/workflows/release.yml   # CI: test, build and release on push to main
├── Sources/main.swift               # App: menu bar, actions, device management
├── Sources/PopoverView.swift        # SwiftUI menu bar popover
├── Sources/SettingsWindow.swift     # Settings window
├── Sources/Settings.swift           # Stored preferences
├── Sources/TouchCore.swift          # Pure touch logic (palm filter, tap recognizer, pipeline, frame inbox)
├── Sources/EdgeCore.swift           # Pure edge slider, corner tap, level and detent models
├── Sources/EdgeLayout.swift         # Pure edge layout: slots, presets, profiles, practice goals
├── Sources/EdgeController.swift     # Edge sliders and taps: event taps, pointer hold
├── Sources/Practice.swift           # Try your gestures: live fingers, gesture glyphs, checklist
├── Sources/SystemLevels.swift       # Volume (Core Audio) and brightness (DisplayServices)
├── Sources/LevelHUD.swift           # On-screen level indicator
├── Sources/CornerFeedback.swift     # Action chip for corner taps
├── Sources/ScreenLights.swift       # Edge drop, corner swell and glow
├── Sources/EdgeMap.swift            # Floating map of edges, corners and taps
├── Sources/ClipboardHistory.swift   # In-memory clipboard history
├── Sources/AmbientLight.swift       # Ambient light around the screen
├── Sources/DeviceWatcher.swift      # Restarts touch detection when trackpads come and go
├── Sources/Haptics.swift            # Haptic output
├── Sources/HotKeys.swift            # Global shortcuts
├── Sources/UpdateChecker.swift      # Optional update check
├── Tests/main.swift                 # Pure-logic tests
├── test.sh                          # Build and run the tests
├── install.sh                       # One-line installer
├── Info.plist                       # Bundle metadata + version
├── icon.svg                         # App icon
├── build.sh                         # Compile + bundle
├── release.sh                       # Build + DMG
├── package_dmg.sh                   # DMG packaging
├── generate_icon.sh                 # SVG → .icns
├── DISTRIBUTION.md                  # Notarization guide
├── LICENSE
└── README.md
```

Plain Swift sources, no Xcode project, no dependencies.

---

## Contributing

Issues and pull requests are welcome. Ideas:

- **Notarized builds**, so the DMG opens without the `xattr` step
- **Universal build** for Intel Macs
- **More actions**: Do Not Disturb, window tiling
- **Per-gesture thresholds**: separate tap duration and movement for 3/4/5-finger taps

---

## Acknowledgements

The palm rejection, edge sliders, corner taps, haptic detents and slider feel include MIT-licensed third-party code. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

[MIT](LICENSE)
