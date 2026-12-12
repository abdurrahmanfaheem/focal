import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, appearance, behavior, gestures, shortcuts, rules, timers, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .behavior: return "Behavior"
        case .gestures: return "Gestures"
        case .shortcuts: return "Shortcuts"
        case .rules: return "Rules"
        case .timers: return "Timers"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .appearance: return "paintpalette.fill"
        case .behavior: return "macwindow.on.rectangle"
        case .gestures: return "cursorarrow.motionlines"
        case .shortcuts: return "command"
        case .rules: return "checklist"
        case .timers: return "timer"
        case .about: return "info"
        }
    }

    var color: Color {
        switch self {
        case .general: return .gray
        case .appearance: return .indigo
        case .behavior: return .blue
        case .gestures: return .orange
        case .shortcuts: return .pink
        case .rules: return .green
        case .timers: return .teal
        case .about: return .secondary
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var prefs: Preferences
    @State private var page: SettingsPage? = .general

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: $page) { p in
                Label { Text(p.title) } icon: { IconBadge(symbol: p.symbol, color: p.color) }
                    .tag(p)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch page ?? .general {
                case .general: GeneralPage()
                case .appearance: AppearancePage()
                case .behavior: BehaviorPage()
                case .gestures: GesturesPage()
                case .shortcuts: ShortcutsPage()
                case .rules: RulesPage()
                case .timers: TimersPage()
                case .about: AboutPage()
                }
            }
            .navigationTitle((page ?? .general).title)
        }
        .frame(minWidth: 700, minHeight: 480)
    }
}

// MARK: - Pages

private struct GeneralPage: View {
    @EnvironmentObject var prefs: Preferences
    @State private var trusted = AXWatcher.isTrusted
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            if !trusted {
                Section {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "hand.raised.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Allow Accessibility access").font(.headline)
                            Text("Lets Focal follow window switches inside an app the instant they happen.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Open Settings") {
                            AXWatcher.requestTrust()
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.large)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                Toggle(isOn: $prefs.isActive) {
                    Caption("Focus", "Blur everything except the window you're using.")
                }
                Toggle("Launch at login", isOn: Binding(get: { prefs.launchAtLogin }, set: { prefs.launchAtLogin = $0 }))
                Toggle("Show icon in Dock", isOn: $prefs.showDockIcon)
            }

            Section {
                Picker("Menu bar icon click", selection: $prefs.menuBarClick) {
                    ForEach(MenuBarClick.allCases) { Text($0.title).tag($0) }
                }
                Picker("Settings appearance", selection: $prefs.theme) {
                    ForEach(Theme.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Right-click the menu bar icon for quick options.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in trusted = AXWatcher.isTrusted }
    }
}

private struct AppearancePage: View {
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        Form {
            Section {
                Picker("Mode", selection: $prefs.mode) {
                    ForEach(FocusMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(prefs.mode.blurb)
                    .font(.callout).foregroundStyle(.secondary)
                if prefs.mode == .ambient {
                    SliderRow("Ambient reach", value: $prefs.ambientSpread, in: 0.1...1, display: percent)
                }
            }

            Section("Background") {
                SliderRow("Blur", value: $prefs.blurRadius, in: 0...60) { $0 < 0.5 ? "Off" : "\(Int($0))" }
                SliderRow("Monochrome", value: $prefs.monochrome, in: 0...1, display: percent)
                SliderRow("Grain", value: $prefs.grain, in: 0...1, display: percent)
            }

            Section("Tint") {
                LabeledContent("Color") {
                    HStack(spacing: 8) {
                        ForEach(TintPreset.allCases.filter { $0 != .custom }) { p in
                            Swatch(color: p == .none ? nil : Color(nsColor: p.color(customHex: prefs.tintHex)),
                                   selected: prefs.tintPreset == p, help: p.title) { prefs.tintPreset = p }
                        }
                        Divider().frame(height: 18)
                        ColorPicker("Custom", selection: customColor, supportsOpacity: false)
                            .labelsHidden()
                            .overlay(
                                Circle().strokeBorder(Color.accentColor, lineWidth: prefs.tintPreset == .custom ? 2 : 0)
                                    .frame(width: 30, height: 30)
                                    .allowsHitTesting(false)
                            )
                    }
                }
                SliderRow("Strength", value: $prefs.tintOpacity, in: 0...0.85, display: percent)
                    .disabled(prefs.tintPreset == .none)
            }

            Section {
                HStack {
                    Spacer()
                    Button("Reset Appearance") { prefs.resetAppearance() }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var customColor: Binding<Color> {
        Binding(
            get: { Color(nsColor: NSColor(hex: prefs.tintHex) ?? .black) },
            set: {
                prefs.tintHex = NSColor($0).hexString
                prefs.tintPreset = .custom
            }
        )
    }
}

private struct BehaviorPage: View {
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $prefs.appWide) {
                    Caption("Highlight all windows of the active app", "Every window of the frontmost app stays sharp, not just the one you clicked.")
                }
            }

            Section("Displays") {
                Picker("Multiple displays", selection: $prefs.screenMode) {
                    ForEach(ScreenMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(prefs.screenMode.blurb).font(.callout).foregroundStyle(.secondary)
            }

            Section("Motion") {
                Picker("Window switching", selection: $prefs.transition) {
                    ForEach(TransitionStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if prefs.transition == .glide {
                    SliderRow("Glide duration", value: $prefs.transitionDuration, in: 0.15...0.8) { String(format: "%.2fs", $0) }
                }
                Picker("Turn on / off effect", selection: $prefs.revealEffect) {
                    ForEach(RevealEffect.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section("Compatibility") {
                Toggle(isOn: $prefs.hideWhileDragging) {
                    Caption("Step aside while dragging files", "So you can drop onto windows that are blurred.")
                }
                Toggle(isOn: $prefs.blurStageManager) {
                    Caption("Blur Stage Manager", StageManager.isEnabled ? "Stage Manager is on." : "Stage Manager is currently off.")
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct GesturesPage: View {
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        Form {
            Section {
                Picker("Shake", selection: $prefs.shakeAction) {
                    ForEach(ShakeAction.allCases) { Text($0.title).tag($0) }
                }
                Picker("⇧ Shift + Shake", selection: $prefs.shiftShakeAction) {
                    ForEach(ShakeAction.allCases) { Text($0.title).tag($0) }
                }
                SliderRow("Sensitivity", value: $prefs.shakeSensitivity, in: 0...1) {
                    $0 < 0.34 ? "Low" : ($0 < 0.67 ? "Medium" : "High")
                }
            } header: {
                Text("Shake Cursor")
            } footer: {
                Text("Wiggle the pointer left and right quickly. A Shift peek lasts while Shift is held; a plain peek ends on your next click.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker("Hot corner", selection: $prefs.cornerPeek) {
                    ForEach(HotCorner.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Corner Peek")
            } footer: {
                Text("Push the pointer into a screen corner to see everything. Move away and the blur comes back.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutsPage: View {
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        Form {
            Section {
                ForEach(ShortcutAction.allCases) { action in
                    LabeledContent {
                        ShortcutRecorder(shortcut: binding(action))
                    } label: {
                        Caption(action.title, action.subtitle)
                    }
                }
            } footer: {
                Text("Click a shortcut, then press the new key combination. Esc cancels, Delete clears.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func binding(_ action: ShortcutAction) -> Binding<Shortcut?> {
        Binding(get: { prefs.shortcuts[action.rawValue] },
                set: { prefs.shortcuts[action.rawValue] = $0 })
    }
}

private struct RulesPage: View {
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        Form {
            Section {
                if prefs.excludedApps.isEmpty {
                    Text("No ignored apps").foregroundStyle(.secondary)
                }
                ForEach(prefs.excludedApps, id: \.self) { id in
                    HStack(spacing: 10) {
                        Image(nsImage: AppInfo.icon(id, size: 22))
                        Text(AppInfo.name(id))
                        Spacer()
                        Button { prefs.excludedApps.removeAll { $0 == id } } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Stop ignoring")
                    }
                }
                HStack {
                    Spacer()
                    AddAppMenu(title: "Add Apps") { ids in
                        for id in ids where !prefs.excludedApps.contains(id) { prefs.excludedApps.append(id) }
                    }
                }
            } header: {
                Text("Ignored Apps")
            } footer: {
                Text("When an ignored app is in front, the blur steps aside. Finder is ignored by default so the desktop stays usable.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                if prefs.appGroups.isEmpty {
                    Text("No groups yet").foregroundStyle(.secondary)
                }
                ForEach(prefs.appGroups) { group in
                    GroupEditor(group: binding(group.id)) {
                        prefs.appGroups.removeAll { $0.id == group.id }
                    }
                }
                HStack {
                    Spacer()
                    Button("New Group") {
                        prefs.appGroups.append(AppGroup(name: "Group \(prefs.appGroups.count + 1)", bundleIDs: []))
                    }
                }
            } header: {
                Text("App Groups")
            } footer: {
                Text("Apps in the same group share focus — e.g. your editor and browser stay sharp together.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func binding(_ id: UUID) -> Binding<AppGroup> {
        Binding(
            get: { prefs.appGroups.first { $0.id == id } ?? AppGroup(name: "", bundleIDs: []) },
            set: { new in
                if let i = prefs.appGroups.firstIndex(where: { $0.id == id }) { prefs.appGroups[i] = new }
            }
        )
    }
}

private struct GroupEditor: View {
    @Binding var group: AppGroup
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Group name", text: $group.name)
                    .textFieldStyle(.plain)
                    .font(.headline)
                Spacer()
                AddAppMenu(title: "Add") { ids in
                    for id in ids where !group.bundleIDs.contains(id) { group.bundleIDs.append(id) }
                }
                Button(action: onDelete) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Delete group")
            }
            if group.bundleIDs.isEmpty {
                Text("Add two or more apps.").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(group.bundleIDs, id: \.self) { id in
                            HStack(spacing: 5) {
                                Image(nsImage: AppInfo.icon(id, size: 16))
                                Text(AppInfo.name(id)).font(.callout)
                                Button { group.bundleIDs.removeAll { $0 == id } } label: {
                                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(.quaternary))
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct TimersPage: View {
    @ObservedObject private var store = TimerStore.shared
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        Form {
            Section {
                LabeledContent("New timer") {
                    Text(prefs.shortcuts[ShortcutAction.newTimer.rawValue].map { "⌥-click the menu bar icon or \($0.display)" }
                         ?? "⌥-click the menu bar icon")
                        .foregroundStyle(.secondary)
                }
                Toggle(isOn: $store.hidden) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hide timers")
                        Text(prefs.shortcuts[ShortcutAction.toggleTimers.rawValue].map {
                            "Slides them off screen. Press \($0.display) or click ⏱ in the menu bar to bring them back."
                        } ?? "Slides them off screen. Click ⏱ in the menu bar to bring them back.")
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(store.timers.isEmpty && !store.hidden)
                Toggle("Play a sound when a timer finishes", isOn: $store.playSound)
                LabeledContent("Volume") {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                        Slider(value: $store.volume, in: 0...1) { editing in
                            // Let go of the slider to hear the new level.
                            if !editing { SoundPlayer.audition(store.lastSound) }
                        }
                        .frame(minWidth: 160)
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                        Button("Reset") { store.volume = 0.5 }
                            .controlSize(.small)
                            .disabled(abs(store.volume - 0.5) < 0.005)
                    }
                }
                .disabled(!store.playSound)
            } footer: {
                Text("Timers float above everything — the blur never covers them. Drag a bubble and it snaps to the nearest corner; click it to pause or cancel.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Running") {
                if store.timers.isEmpty {
                    Text("No timers").foregroundStyle(.secondary)
                }
                ForEach(store.timers) { t in
                    HStack(spacing: 10) {
                        Circle().fill(t.theme.color).frame(width: 10, height: 10)
                        Text(t.task.isEmpty ? "Timer" : t.task).lineLimit(1)
                        Spacer()
                        Text(t.finished ? "Done" : TimeFormat.clock(t.remaining(at: store.now), longForm: t.duration >= 3600))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button { store.remove(t.id) } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Cancel")
                    }
                }
                if !store.timers.isEmpty {
                    HStack {
                        Spacer()
                        Button("Cancel All") { store.removeAll() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AboutPage: View {
    private let commands: [(String, String)] = [
        ("focal://toggle", "Turn focus on or off (also on, off)"),
        ("focal://peek?seconds=3", "Reveal everything briefly"),
        ("focal://timer?minutes=25&task=Write&color=green", "Start a timer (or just focal://timer for the popup)"),
        ("focal://timer?minutes=5&sound=bamboo&repeat=times&times=3", "Sounds: bamboo, harp, kalimba, windChimes, gentleRise, breath, droplets, glass, purr, tink, bottle, blow. Repeat: once, times, untilStopped"),
        ("focal://pin", "Pin / unpin the window under the pointer"),
        ("focal://unpin-all", "Release every pinned window"),
        ("focal://mode?value=ambient", "deep or ambient"),
        ("focal://blur?radius=30", "Blur radius, 0 to disable blur"),
        ("focal://monochrome?amount=1", "0 to 1"),
        ("focal://grain?amount=0.3", "0 to 1"),
        ("focal://tint?preset=warm", "none, black, white, accent, warm, cool"),
        ("focal://tint?hex=FF8800&opacity=0.2", "Custom tint"),
        ("focal://screens?mode=global", "perScreen or global"),
        ("focal://appwide?enabled=toggle", "Highlight all app windows"),
        ("focal://exclude", "Ignore the frontmost app (or ?bundle=…)"),
        ("focal://settings", "Open this window"),
    ]

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Focal").font(.title2.weight(.semibold))
                        Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                            .foregroundStyle(.secondary)
                        Text("A quieter screen. Everything but your work, softly out of focus.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
            }

            Section {
                ForEach(commands, id: \.0) { cmd, note in
                    LabeledContent {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(cmd, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .help("Copy")
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cmd).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            Text(note).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Automation")
            } footer: {
                Text("Use from Shortcuts (Open URL), the shell (`open focal://toggle`), AppleScript (`open location`), Raycast or Alfred.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Components

private struct IconBadge: View {
    let symbol: String
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(color.gradient)
            .frame(width: 20, height: 20)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            )
    }
}

private struct Caption: View {
    let title: String
    let subtitle: String
    init(_ title: String, _ subtitle: String) { self.title = title; self.subtitle = subtitle }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let display: (Double) -> String

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, display: @escaping (Double) -> String) {
        self.title = title
        self._value = value
        self.range = range
        self.display = display
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: $value, in: range)
                    .frame(minWidth: 180)
                Text(display(value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
            }
        }
    }
}

private struct Swatch: View {
    let color: Color?
    let selected: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if let color {
                    Circle().fill(color)
                } else {
                    Circle().fill(.background)
                    Image(systemName: "line.diagonal")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.8))
                }
                Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 1)
            }
            .frame(width: 20, height: 20)
            .padding(3)
            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct AddAppMenu: View {
    let title: String
    let onAdd: ([String]) -> Void

    var body: some View {
        Menu {
            Section("Running Apps") {
                ForEach(runningApps, id: \.self) { id in
                    Button {
                        onAdd([id])
                    } label: {
                        Label { Text(AppInfo.name(id)) } icon: { Image(nsImage: AppInfo.icon(id, size: 16)) }
                    }
                }
            }
            Divider()
            Button("Choose from Applications…") { onAdd(AppInfo.pickApps()) }
        } label: {
            Label(title, systemImage: "plus")
        }
        .fixedSize()
    }

    private var runningApps: [String] {
        let ids = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleIdentifier)
            .filter { $0 != Bundle.main.bundleIdentifier }
        return Array(Set(ids)).sorted { AppInfo.name($0).localizedCaseInsensitiveCompare(AppInfo.name($1)) == .orderedAscending }
    }
}

struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? "Type shortcut…" : (shortcut?.display ?? "Record Shortcut"))
                    .foregroundStyle(shortcut == nil || recording ? .secondary : .primary)
                    .frame(minWidth: 118)
            }
            if shortcut != nil, !recording {
                Button { shortcut = nil } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Remove shortcut")
            }
        }
        .onDisappear { if recording { stop() } }
    }

    private func start() {
        recording = true
        HotKeyCenter.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let code = UInt32(event.keyCode)
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if code == 53 { stop(); return nil }                       // Esc
            if (code == 51 || code == 117), mods.isEmpty {              // Delete
                shortcut = nil
                stop()
                return nil
            }
            guard !mods.isEmpty || Shortcut.isFunctionKey(code) else {
                NSSound.beep()
                return nil
            }
            shortcut = Shortcut(keyCode: code, modifiers: Shortcut.carbonModifiers(mods))
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        HotKeyCenter.shared.resume()
    }
}

// MARK: - App lookup

enum AppInfo {
    private static var nameCache: [String: String] = [:]

    static func name(_ id: String) -> String {
        if let n = nameCache[id] { return n }
        var n = id
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            n = FileManager.default.displayName(atPath: url.path)
            if n.hasSuffix(".app") { n.removeLast(4) }
        }
        nameCache[id] = n
        return n
    }

    static func icon(_ id: String, size: CGFloat) -> NSImage {
        let base: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            base = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            base = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        }
        let copy = (base.copy() as? NSImage) ?? base
        copy.size = NSSize(width: size, height: size)
        return copy
    }

    static func pickApps() -> [String] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
    }
}
