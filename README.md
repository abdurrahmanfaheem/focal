# Focal

Noise-cancelling for your screen. Everything except the window you're using is softly blurred.

## Build

```bash
./build.sh --run          # build + launch build/Focal.app
./build.sh --install --run  # copy to /Applications and launch
```

Requires macOS 14+. Command Line Tools are enough (no Xcode needed).

On first launch, grant **Accessibility** access (System Settings → Privacy & Security → Accessibility).
Builds are ad-hoc signed, so after a rebuild you may need to toggle Focal off/on in that list.

## Layout

| File | What it does |
|---|---|
| `Overlay.swift` | Per-display overlay window: WindowServer backdrop blur, tint, grain, monochrome, hole mask, ambient gradient, reveal animations |
| `FocusController.swift` | Decides what's in focus per display, orders overlays directly beneath it, glides between windows |
| `WindowTracking.swift` | CGWindowList snapshot, Accessibility observer, Stage Manager detection |
| `Input.swift` | Shake detection, corner peek, file-drag detection, Carbon global hotkeys |
| `Preferences.swift` | All settings (UserDefaults-backed) |
| `SettingsView.swift` / `SettingsWindow.swift` | Settings UI |
| `StatusBar.swift` | Menu bar icon + right-click menu |
| `URLCommands.swift` | `focal://` automation |

## Automation

`focal://toggle`, `on`, `off`, `peek?seconds=3`, `mode?value=deep|ambient`, `blur?radius=30`,
`monochrome?amount=1`, `grain?amount=0.3`, `tint?preset=warm` / `tint?hex=FF8800&opacity=0.2`,
`screens?mode=perScreen|global`, `appwide?enabled=toggle`, `pin`, `unpin-all`, `exclude[?bundle=…]`, `include?bundle=…`, `settings`.
