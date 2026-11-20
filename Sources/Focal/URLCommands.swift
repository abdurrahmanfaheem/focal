import AppKit

/// focal://<command>?<params> — for Shortcuts, AppleScript (`open location`), shell (`open focal://toggle`), Raycast, etc.
enum URLCommands {
    static func handle(_ url: URL) {
        guard url.scheme?.lowercased() == "focal" else { return }
        let prefs = Preferences.shared
        let focus = FocusController.shared
        let command = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        var q: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            q[item.name.lowercased()] = item.value ?? ""
        }
        func number(_ keys: String...) -> Double? { keys.lazy.compactMap { q[$0].flatMap(Double.init) }.first }
        func flag(_ current: Bool) -> Bool {
            switch (q["enabled"] ?? q["value"] ?? "toggle").lowercased() {
            case "1", "true", "on", "yes": return true
            case "0", "false", "off", "no": return false
            default: return !current
            }
        }

        switch command {
        case "toggle": focus.toggle()
        case "on", "enable": prefs.isActive = true
        case "off", "disable": prefs.isActive = false
        case "peek":
            if focus.peeking { focus.endPeek() } else { focus.beginPeek(duration: number("seconds", "duration") ?? 3) }
        case "mode":
            if let m = FocusMode(rawValue: (q["value"] ?? q["mode"] ?? "").lowercased()) { prefs.mode = m } else { focus.switchMode() }
        case "timer":
            if let m = number("minutes", "min", "duration") {
                let theme = TimerTheme(rawValue: (q["color"] ?? q["colour"] ?? q["theme"] ?? "").lowercased()) ?? TimerStore.shared.lastTheme
                let sound = TimerSound.allCases.first { $0.rawValue.lowercased() == (q["sound"] ?? "").lowercased() }
                let alert = AlertRepeat.allCases.first { $0.rawValue.lowercased() == (q["repeat"] ?? "").lowercased() }
                TimerStore.shared.start(duration: m * 60, task: q["task"] ?? "", theme: theme, sound: sound,
                                        alert: alert, alertCount: number("times", "count").map { Int($0) })
            } else {
                (NSApp.delegate as? AppDelegate)?.showTimerCreator()
            }
        case "timers":
            switch (q["value"] ?? q["action"] ?? "toggle").lowercased() {
            case "hide": TimerStore.shared.hidden = true
            case "show": TimerStore.shared.hidden = false
            default: TimerStore.shared.toggleHidden()
            }
        case "pin": focus.togglePinUnderCursor()
        case "unpin-all", "unpinall", "clear-pins": focus.clearPinned()
        case "deep": prefs.mode = .deep
        case "ambient": prefs.mode = .ambient
        case "blur":
            if let r = number("radius", "value", "amount") { prefs.blurRadius = min(max(r, 0), 80) }
        case "monochrome", "mono", "grayscale":
            if let a = number("amount", "value") { prefs.monochrome = min(max(a, 0), 1) }
        case "grain":
            if let a = number("amount", "value") { prefs.grain = min(max(a, 0), 1) }
        case "tint":
            if let hex = q["hex"], NSColor(hex: hex) != nil {
                prefs.tintHex = hex.hasPrefix("#") ? hex : "#" + hex
                prefs.tintPreset = .custom
            } else if let p = TintPreset(rawValue: (q["preset"] ?? q["value"] ?? "").lowercased()) {
                prefs.tintPreset = p
            }
            if let o = number("opacity", "alpha") { prefs.tintOpacity = min(max(o, 0), 1) }
        case "screens", "display":
            let v = (q["mode"] ?? q["value"] ?? "").lowercased()
            if v.hasPrefix("per") { prefs.screenMode = .perScreen } else if v == "global" { prefs.screenMode = .global }
        case "appwide", "app-wide":
            prefs.appWide = flag(prefs.appWide)
        case "exclude", "ignore":
            if let id = q["bundle"] ?? q["id"] {
                if !prefs.excludedApps.contains(id) { prefs.excludedApps.append(id) }
            } else { focus.toggleExcludeFrontApp() }
        case "include", "unignore":
            if let id = q["bundle"] ?? q["id"] { prefs.excludedApps.removeAll { $0 == id } }
        case "reveal":
            if let e = RevealEffect(rawValue: (q["value"] ?? q["effect"] ?? "").lowercased()) { prefs.revealEffect = e }
        case "settings", "preferences":
            SettingsWindowController.shared.show()
        default:
            NSLog("Focal: unknown URL command \(url.absoluteString)")
        }
    }
}
