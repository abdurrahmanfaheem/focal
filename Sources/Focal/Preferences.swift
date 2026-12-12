import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement

// MARK: - Option enums

enum FocusMode: String, CaseIterable, Identifiable {
    case deep, ambient
    var id: String { rawValue }
    var title: String { self == .deep ? "Deep" : "Ambient" }
    var blurb: String {
        self == .deep
            ? "Everything behind the active window is blurred evenly."
            : "Blur fades in gradually the further you get from the active window."
    }
}

enum ScreenMode: String, CaseIterable, Identifiable {
    case perScreen, global
    var id: String { rawValue }
    var title: String { self == .perScreen ? "Per Screen" : "Global" }
    var blurb: String {
        self == .perScreen
            ? "Each display keeps its most recently used window in focus."
            : "Only the active window is in focus; other displays are fully blurred."
    }
}

enum RevealEffect: String, CaseIterable, Identifiable {
    case fade, cursor
    var id: String { rawValue }
    var title: String { self == .fade ? "Fade" : "Cursor" }
}

enum TransitionStyle: String, CaseIterable, Identifiable {
    case glide, instant
    var id: String { rawValue }
    var title: String { self == .glide ? "Glide" : "Instant" }
}

enum ShakeAction: String, CaseIterable, Identifiable {
    case toggle, peek, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .toggle: return "Toggle Focus"
        case .peek: return "Peek"
        case .off: return "Off"
        }
    }
}

enum MenuBarClick: String, CaseIterable, Identifiable {
    case toggle, settings
    var id: String { rawValue }
    var title: String { self == .toggle ? "Toggle Focus" : "Open Settings" }
}

enum Theme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum HotCorner: String, CaseIterable, Identifiable {
    case off, any, topLeft, topRight, bottomLeft, bottomRight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .any: return "Any Corner"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        }
    }
}

enum TintPreset: String, CaseIterable, Identifiable {
    case none, black, white, accent, warm, cool, custom
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    func color(customHex: String) -> NSColor {
        switch self {
        case .none: return .clear
        case .black: return .black
        case .white: return .white
        case .accent: return .controlAccentColor
        case .warm: return NSColor(srgbRed: 1.0, green: 0.62, blue: 0.32, alpha: 1)
        case .cool: return NSColor(srgbRed: 0.30, green: 0.52, blue: 1.0, alpha: 1)
        case .custom: return NSColor(hex: customHex) ?? .black
        }
    }
}

// MARK: - Shortcuts

enum ShortcutAction: String, CaseIterable, Identifiable, Codable {
    case toggle, peek, togglePin, clearPins, newTimer, toggleTimers, hideTimerUnderPointer, timersOverview, switchMode, toggleExclude, toggleAppWide, openSettings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .toggle: return "Toggle Focus"
        case .peek: return "Peek (hold)"
        case .togglePin: return "Pin Window Under Pointer"
        case .clearPins: return "Unpin All Windows"
        case .newTimer: return "New Timer"
        case .toggleTimers: return "Hide / Show Timers"
        case .hideTimerUnderPointer: return "Hide Timer Under Pointer"
        case .timersOverview: return "Timers Overview"
        case .switchMode: return "Switch Deep / Ambient"
        case .toggleExclude: return "Ignore Current App"
        case .toggleAppWide: return "Highlight All App Windows"
        case .openSettings: return "Open Settings"
        }
    }
    var subtitle: String {
        switch self {
        case .toggle: return "Turn the blur on or off."
        case .peek: return "Reveal everything while the keys are held."
        case .togglePin: return "Keep the window under the pointer in focus too. Press again to unpin."
        case .clearPins: return "Release every pinned window at once."
        case .newTimer: return "Open the timer popup from anywhere."
        case .toggleTimers: return "Slide every timer off screen, and bring them back."
        case .hideTimerUnderPointer: return "Tuck away just the timer you're pointing at."
        case .timersOverview: return "See every timer at a glance and bring hidden ones back."
        case .switchMode: return "Flip between the two focus modes."
        case .toggleExclude: return "Add or remove the frontmost app from Ignored Apps."
        case .toggleAppWide: return "Keep every window of the active app in focus."
        case .openSettings: return "Bring up this window from anywhere."
        }
    }
}

struct Shortcut: Codable, Equatable, Hashable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon modifier mask

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    static let functionKeys: [UInt32: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19",
    ]

    static let specialKeys: [UInt32: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
    ]

    static func isFunctionKey(_ code: UInt32) -> Bool { functionKeys[code] != nil }

    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + Shortcut.keyName(keyCode)
    }

    static func keyName(_ code: UInt32) -> String {
        if let f = functionKeys[code] { return f }
        if let s = specialKeys[code] { return s }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return "#\(code)" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { buf -> OSStatus in
            guard let layout = buf.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return -1 }
            return UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                                  UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                  &dead, 4, &length, &chars)
        }
        guard status == noErr, length > 0 else { return "#\(code)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

// MARK: - App groups

struct AppGroup: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var bundleIDs: [String]
}

// MARK: - Preferences store

final class Preferences: ObservableObject {
    static let shared = Preferences()
    private let d = UserDefaults.standard

    // Core
    @Published var isActive: Bool { didSet { d.set(isActive, forKey: "isActive") } }
    @Published var mode: FocusMode { didSet { d.set(mode.rawValue, forKey: "mode") } }

    // Appearance
    @Published var blurRadius: Double { didSet { d.set(blurRadius, forKey: "blurRadius") } }
    @Published var monochrome: Double { didSet { d.set(monochrome, forKey: "monochrome") } }
    @Published var tintPreset: TintPreset { didSet { d.set(tintPreset.rawValue, forKey: "tintPreset") } }
    @Published var tintHex: String { didSet { d.set(tintHex, forKey: "tintHex") } }
    @Published var tintOpacity: Double { didSet { d.set(tintOpacity, forKey: "tintOpacity") } }
    @Published var grain: Double { didSet { d.set(grain, forKey: "grain") } }
    @Published var ambientSpread: Double { didSet { d.set(ambientSpread, forKey: "ambientSpread") } }

    // Behavior
    @Published var appWide: Bool { didSet { d.set(appWide, forKey: "appWide") } }
    @Published var screenMode: ScreenMode { didSet { d.set(screenMode.rawValue, forKey: "screenMode") } }
    @Published var transition: TransitionStyle { didSet { d.set(transition.rawValue, forKey: "transition") } }
    @Published var transitionDuration: Double { didSet { d.set(transitionDuration, forKey: "transitionDuration") } }
    @Published var revealEffect: RevealEffect { didSet { d.set(revealEffect.rawValue, forKey: "revealEffect") } }
    @Published var hideWhileDragging: Bool { didSet { d.set(hideWhileDragging, forKey: "hideWhileDragging") } }
    @Published var blurStageManager: Bool { didSet { d.set(blurStageManager, forKey: "blurStageManager") } }

    // Gestures
    @Published var shakeAction: ShakeAction { didSet { d.set(shakeAction.rawValue, forKey: "shakeAction") } }
    @Published var shiftShakeAction: ShakeAction { didSet { d.set(shiftShakeAction.rawValue, forKey: "shiftShakeAction") } }
    @Published var shakeSensitivity: Double { didSet { d.set(shakeSensitivity, forKey: "shakeSensitivity") } }
    @Published var cornerPeek: HotCorner { didSet { d.set(cornerPeek.rawValue, forKey: "cornerPeek") } }

    // Rules
    @Published var excludedApps: [String] { didSet { d.set(excludedApps, forKey: "excludedApps") } }
    @Published var appGroups: [AppGroup] { didSet { save(appGroups, "appGroups") } }

    // Shortcuts
    @Published var shortcuts: [String: Shortcut] { didSet { save(shortcuts, "shortcuts") } }

    // General
    @Published var menuBarClick: MenuBarClick { didSet { d.set(menuBarClick.rawValue, forKey: "menuBarClick") } }
    @Published var showDockIcon: Bool { didSet { d.set(showDockIcon, forKey: "showDockIcon") } }
    @Published var theme: Theme { didSet { d.set(theme.rawValue, forKey: "theme") } }
    @Published var hasOnboarded: Bool { didSet { d.set(hasOnboarded, forKey: "hasOnboarded") } }

    private init() {
        isActive = d.object(forKey: "isActive") as? Bool ?? true
        mode = Self.enumValue("mode", .deep)

        blurRadius = d.object(forKey: "blurRadius") as? Double ?? 28
        monochrome = d.object(forKey: "monochrome") as? Double ?? 0
        tintPreset = Self.enumValue("tintPreset", .black)
        tintHex = d.string(forKey: "tintHex") ?? "#1E1E28"
        tintOpacity = d.object(forKey: "tintOpacity") as? Double ?? 0.12
        grain = d.object(forKey: "grain") as? Double ?? 0
        ambientSpread = d.object(forKey: "ambientSpread") as? Double ?? 0.45

        appWide = d.object(forKey: "appWide") as? Bool ?? false
        screenMode = Self.enumValue("screenMode", .perScreen)
        transition = Self.enumValue("transition", .instant)
        transitionDuration = d.object(forKey: "transitionDuration") as? Double ?? 0.38
        revealEffect = Self.enumValue("revealEffect", .fade)
        hideWhileDragging = d.object(forKey: "hideWhileDragging") as? Bool ?? true
        blurStageManager = d.object(forKey: "blurStageManager") as? Bool ?? false

        shakeAction = Self.enumValue("shakeAction", .toggle)
        shiftShakeAction = Self.enumValue("shiftShakeAction", .peek)
        shakeSensitivity = d.object(forKey: "shakeSensitivity") as? Double ?? 0.5
        cornerPeek = Self.enumValue("cornerPeek", .off)

        excludedApps = d.stringArray(forKey: "excludedApps") ?? ["com.apple.finder"]
        appGroups = Self.load("appGroups") ?? []
        let hyper = UInt32(controlKey | optionKey | cmdKey)
        let pinDefault = Shortcut(keyCode: UInt32(kVK_ANSI_A), modifiers: hyper)
        let timerDefault = Shortcut(keyCode: UInt32(kVK_ANSI_T), modifiers: hyper)
        let hideTimersDefault = Shortcut(keyCode: UInt32(kVK_ANSI_H), modifiers: hyper)
        let hideOneDefault = Shortcut(keyCode: UInt32(kVK_ANSI_J), modifiers: hyper)
        let overviewDefault = Shortcut(keyCode: UInt32(kVK_ANSI_L), modifiers: hyper)
        var keys: [String: Shortcut] = Self.load("shortcuts") ?? [
            ShortcutAction.toggle.rawValue: Shortcut(keyCode: UInt32(kVK_ANSI_F), modifiers: hyper),
            ShortcutAction.peek.rawValue: Shortcut(keyCode: UInt32(kVK_ANSI_P), modifiers: hyper),
            ShortcutAction.togglePin.rawValue: pinDefault,
            ShortcutAction.newTimer.rawValue: timerDefault,
            ShortcutAction.toggleTimers.rawValue: hideTimersDefault,
            ShortcutAction.hideTimerUnderPointer.rawValue: hideOneDefault,
            ShortcutAction.timersOverview.rawValue: overviewDefault,
        ]
        // Give existing setups each newly added default shortcut once, unless that combo is taken.
        let ud = UserDefaults.standard
        if ud.bool(forKey: "addedPinShortcut") { ud.set(true, forKey: "addedDefault.togglePin") }
        var changed = false
        for (action, shortcut) in [(ShortcutAction.togglePin, pinDefault), (.newTimer, timerDefault),
                                   (.toggleTimers, hideTimersDefault), (.hideTimerUnderPointer, hideOneDefault),
                                   (.timersOverview, overviewDefault)] {
            let flag = "addedDefault.\(action.rawValue)"
            guard !ud.bool(forKey: flag) else { continue }
            ud.set(true, forKey: flag)
            if keys[action.rawValue] == nil, !keys.values.contains(shortcut) {
                keys[action.rawValue] = shortcut
                changed = true
            }
        }
        if changed, let data = try? JSONEncoder().encode(keys) { ud.set(data, forKey: "shortcuts") }
        shortcuts = keys

        menuBarClick = Self.enumValue("menuBarClick", .toggle)
        showDockIcon = d.object(forKey: "showDockIcon") as? Bool ?? false
        theme = Self.enumValue("theme", .system)
        hasOnboarded = d.bool(forKey: "hasOnboarded")
    }

    // MARK: Derived

    var tintColor: NSColor { tintPreset.color(customHex: tintHex) }

    var overlayStyle: OverlayStyle {
        OverlayStyle(
            blurRadius: CGFloat(blurRadius),
            monochrome: CGFloat(monochrome),
            tint: tintColor,
            tintOpacity: tintPreset == .none ? 0 : Float(tintOpacity),
            grain: Float(grain),
            ambient: mode == .ambient,
            ambientSpread: CGFloat(ambientSpread)
        )
    }

    func resetAppearance() {
        blurRadius = 28
        monochrome = 0
        tintPreset = .black
        tintOpacity = 0.12
        grain = 0
        ambientSpread = 0.45
    }

    func isExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return excludedApps.contains(bundleID)
    }

    func toggleExcluded(_ bundleID: String) {
        if let i = excludedApps.firstIndex(of: bundleID) { excludedApps.remove(at: i) } else { excludedApps.append(bundleID) }
    }

    func group(containing bundleID: String?) -> AppGroup? {
        guard let bundleID else { return nil }
        return appGroups.first { $0.bundleIDs.contains(bundleID) }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Focal: launch at login failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Persistence helpers

    private static func enumValue<E: RawRepresentable>(_ key: String, _ fallback: E) -> E where E.RawValue == String {
        guard let raw = UserDefaults.standard.string(forKey: key), let v = E(rawValue: raw) else { return fallback }
        return v
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { d.set(data, forKey: key) }
    }
}

// MARK: - Color helpers

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255,
                  alpha: 1)
    }

    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X",
                      Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()))
    }
}
