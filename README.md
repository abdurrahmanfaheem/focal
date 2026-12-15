# Focal

**Noise-cancelling for your screen.** Everything except the window you're using is softly blurred, so your eyes stay on the one thing you're working on. Built in, there are focus timers and checklists that float in the corner of your screen.

![Focal blurring everything except the active window](docs/screenshot.png)

**[⬇ Download Focal for Mac](https://github.com/abdurrahmanfaheem/focal/releases/latest)** · macOS 14 Sonoma or later · Apple Silicon and Intel

Focal is a free to use open source app intended to make your goals addicting! Set timers with themes and colours, smash off that to-do list, or even zone in with Focal blur. 

## Features

- **Focus blur.** Every window except the one you're using is blurred, with optional tint, grain and black-and-white. Focus glides smoothly as you switch windows.
- **Works with multiple monitors.** Blur each display on its own or all of them together. Stage Manager is detected.
- **Pick several windows.** Keep more than one window sharp at once, or pin windows so they always stay in focus.
- **Peek.** Shake the mouse or push it into a screen corner to see everything for a moment.
- **Focus timers.** Floating timer bubbles that snap to the screen corners, with colour themes, sounds, volume control and repeat options.
- **Checklists inside timers.** Add steps, subtasks and dividers; drag to reorder; edit titles inline; hide timers you're not using.
- **Automation.** Control everything from Shortcuts, scripts or other apps with `focal://` links (see below).
- **Lives in the menu bar.** No Dock icon; right-click the menu bar icon for quick settings.

## Install

1. Download `Focal.zip` from the [latest release](https://github.com/abdurrahmanfaheem/focal/releases/latest) and double-click it to unzip.
2. Drag **Focal.app** into your **Applications** folder and open it.
3. The first time, macOS may say it can't check the app for malware, because it isn't signed with a paid Apple Developer ID. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once.
4. Give Focal **Accessibility** access when asked (System Settings → Privacy & Security → Accessibility). It needs this to see which window is in front.

## Build from source

You only need Apple's Command Line Tools (no Xcode).

```bash
./build.sh --run              # build and launch build/Focal.app
./build.sh --install --run    # copy to /Applications and launch
```

Builds are ad-hoc signed, so after a rebuild you may need to switch Focal off and on again in the Accessibility list.

## How it's built

Swift, AppKit and SwiftUI, built with Swift Package Manager. No third-party libraries.

| File | What it does |
|---|---|
| `Overlay.swift` | One overlay window per display: WindowServer backdrop blur, tint, grain, monochrome, hole mask, ambient gradient, reveal animations |
| `FocusController.swift` | Decides what's in focus on each display, keeps the overlay directly beneath it, glides between windows |
| `WindowTracking.swift` | CGWindowList snapshot, Accessibility observer, Stage Manager detection |
| `Input.swift` | Shake detection, corner peek, file-drag detection, Carbon global hotkeys |
| `Timers/` | Timer store, floating timer bubbles, checklist/step editor, sounds and themes |
| `Preferences.swift` | All settings (UserDefaults-backed) |
| `SettingsView.swift` / `SettingsWindow.swift` | Settings UI |
| `StatusBar.swift` | Menu bar icon and right-click menu |
| `URLCommands.swift` | `focal://` automation |

## Automation

`focal://toggle`, `on`, `off`, `peek?seconds=3`, `mode?value=deep|ambient`, `blur?radius=30`,
`monochrome?amount=1`, `grain?amount=0.3`, `tint?preset=warm` / `tint?hex=FF8800&opacity=0.2`,
`screens?mode=perScreen|global`, `appwide?enabled=toggle`, `pin`, `unpin-all`, `exclude[?bundle=…]`, `include?bundle=…`, `settings`.

## Version history

Focal has been built up one feature at a time since October 2026. See every step in the [commit history](https://github.com/abdurrahmanfaheem/focal/commits/main) and the [releases](https://github.com/abdurrahmanfaheem/focal/releases).
