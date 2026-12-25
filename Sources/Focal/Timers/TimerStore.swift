import AppKit
import Combine
import SwiftUI

// Timers are a self-contained feature: nothing here touches the blur.

/// A timer's colour: one of the presets, or any colour the user picked. Saved as a plain string
/// ("blue", "#14B8A6").
enum TimerTheme: Equatable, RawRepresentable, Codable, Identifiable {
    case blue, orange, pink, green, red, purple, grey
    case custom(String)

    static let presets: [TimerTheme] = [.blue, .orange, .pink, .green, .red, .purple, .grey]

    var rawValue: String {
        switch self {
        case .blue: return "blue"
        case .orange: return "orange"
        case .pink: return "pink"
        case .green: return "green"
        case .red: return "red"
        case .purple: return "purple"
        case .grey: return "grey"
        case .custom(let hex): return hex
        }
    }

    /// A preset's name, or a hex colour with or without the "#".
    init?(rawValue: String) {
        if let preset = Self.presets.first(where: { $0.rawValue == rawValue }) {
            self = preset
        } else if let color = NSColor(hex: rawValue) {
            self = .custom(color.hexString)
        } else {
            return nil
        }
    }

    init(from decoder: Decoder) throws {
        self = TimerTheme(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .blue
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    var id: String { rawValue }
    var title: String { self == .grey ? "Minimal" : rawValue.capitalized }

    var nsColor: NSColor {
        switch self {
        case .blue: return NSColor(srgbRed: 0.17, green: 0.47, blue: 1.00, alpha: 1)
        case .orange: return NSColor(srgbRed: 1.00, green: 0.55, blue: 0.13, alpha: 1)
        case .pink: return NSColor(srgbRed: 1.00, green: 0.33, blue: 0.62, alpha: 1)
        case .green: return NSColor(srgbRed: 0.16, green: 0.73, blue: 0.42, alpha: 1)
        case .red: return NSColor(srgbRed: 0.95, green: 0.26, blue: 0.27, alpha: 1)
        case .purple: return NSColor(srgbRed: 0.56, green: 0.33, blue: 0.96, alpha: 1)
        case .grey: return NSColor(srgbRed: 0.50, green: 0.50, blue: 0.53, alpha: 1)
        case .custom(let hex): return NSColor(hex: hex) ?? .systemTeal
        }
    }

    var color: Color { Color(nsColor: nsColor) }
    var highlight: Color { Color(nsColor: nsColor.blended(withFraction: 0.22, of: .white) ?? nsColor) }

    /// Text and icons on a control filled with this colour: white, or near-black on a light custom colour.
    var onColor: Color { isLight ? Color(white: 0.12) : .white }

    /// Text and icons on the bubble (Minimal sits on a neutral material, so it follows the system).
    var foreground: Color { self == .grey ? .primary : onColor }

    private var isLight: Bool {
        guard case .custom = self, let c = nsColor.usingColorSpace(.sRGB) else { return false }
        func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent) > 0.45
    }
}

enum ScreenCorner: String, Codable {
    case topLeft, topRight, bottomLeft, bottomRight
    var isTop: Bool { self == .topLeft || self == .topRight }
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
}

enum AlertRepeat: String, Codable, CaseIterable, Identifiable {
    case once, times, untilStopped
    var id: String { rawValue }
    var title: String {
        switch self {
        case .once: return "Once"
        case .times: return "Repeat"
        case .untilStopped: return "Until stopped"
        }
    }
}

/// How the bubble shows progress.
enum TimerStyle: String, Codable, CaseIterable, Identifiable {
    case ring, hourglass, brew, runner, tree, candle, moon, sunset, tide, bloom, summit, coffee, ice
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ring: return "Ring"
        case .hourglass: return "Hourglass"
        case .brew: return "Brew"
        case .runner: return "Runner"
        case .tree: return "Tree"
        case .candle: return "Candle"
        case .moon: return "Moon"
        case .sunset: return "Sunset"
        case .tide: return "Tide"
        case .bloom: return "Bloom"
        case .summit: return "Summit"
        case .coffee: return "Coffee"
        case .ice: return "Ice Cube"
        }
    }
}

struct ChecklistItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var done = false
    /// 0 = a top-level step, 1 = a sub-step of the step above, 2 = a sub-sub-step.
    var indent = 0

    static let maxIndent = 2

    init(id: UUID = UUID(), text: String, done: Bool = false, indent: Int = 0) {
        self.id = id
        self.text = text
        self.done = done
        self.indent = indent
    }

    // Tolerant decoding: steps saved before sub-steps existed load as top-level steps.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        indent = try c.decodeIfPresent(Int.self, forKey: .indent) ?? 0
    }
}

/// Checklists are stored flat; a step's sub-steps are the steps right after it with a deeper indent.
extension Array where Element == ChecklistItem {
    /// Index just past a step's sub-steps (so `i..<subtreeEnd(i)` is the step and everything under it).
    func subtreeEnd(_ i: Int) -> Int {
        var j = i + 1
        while j < count, self[j].indent > self[i].indent { j += 1 }
        return j
    }

    /// Keeps the nesting valid (a step can sit at most one level deeper than the one above it) and
    /// makes every parent's tick follow its sub-steps: done exactly when all of them are done.
    func normalized() -> [ChecklistItem] {
        var items = self
        var previous = -1
        for i in items.indices {
            items[i].indent = Swift.max(0, Swift.min(items[i].indent, previous + 1, ChecklistItem.maxIndent))
            previous = items[i].indent
        }
        for i in items.indices.reversed() {
            let level = items[i].indent
            var j = i + 1
            var children: [Int] = []
            while j < items.count, items[j].indent > level {
                if items[j].indent == level + 1 { children.append(j) }
                j += 1
            }
            if !children.isEmpty { items[i].done = children.allSatisfy { items[$0].done } }
        }
        return items
    }

    /// Ticking a step ticks (or unticks) everything under it; its parents then follow along.
    mutating func toggle(_ id: UUID) {
        guard let i = firstIndex(where: { $0.id == id }) else { return }
        let done = !self[i].done
        for k in i..<subtreeEnd(i) { self[k].done = done }
        self = normalized()
    }

    /// Indents (+1) or outdents (−1) a step together with its sub-steps.
    mutating func shift(_ id: UUID, by delta: Int) {
        guard let i = firstIndex(where: { $0.id == id }) else { return }
        for k in i..<subtreeEnd(i) { self[k].indent += delta }
        self = normalized()
    }

    func canIndent(_ id: UUID) -> Bool {
        guard let i = firstIndex(where: { $0.id == id }), i > 0 else { return false }
        return self[i].indent <= self[i - 1].indent && self[i].indent < ChecklistItem.maxIndent
    }

    func canOutdent(_ id: UUID) -> Bool {
        first(where: { $0.id == id }).map { $0.indent > 0 } ?? false
    }
}

struct FocusTimer: Codable, Identifiable, Equatable {
    var id = UUID()
    var task: String
    var theme: TimerTheme
    var duration: TimeInterval
    var endDate: Date
    var pausedRemaining: TimeInterval?
    var finished = false
    /// The user has seen the finished timer (clicked it / stopped the sound), so it stops pulsing.
    var acknowledged = false
    /// Tucked out of sight on its own (separately from "hide all").
    var isHidden = false
    var corner: ScreenCorner = .topRight
    var displayID: UInt32?
    /// Stacking order within a corner; refreshed whenever the bubble is dropped somewhere.
    var placedAt = Date()
    var sound: TimerSound = .glass
    var alert: AlertRepeat = .once
    var alertCount = 3
    /// Steps to tick off while the timer runs. They outlive the countdown and only go away
    /// when the timer itself is closed.
    var checklist: [ChecklistItem] = []
    var style: TimerStyle = .ring

    init(task: String, theme: TimerTheme, duration: TimeInterval, endDate: Date, corner: ScreenCorner,
         displayID: UInt32?, sound: TimerSound, alert: AlertRepeat, alertCount: Int, checklist: [ChecklistItem] = [],
         style: TimerStyle = .ring) {
        self.checklist = checklist
        self.style = style
        self.task = task
        self.theme = theme
        self.duration = duration
        self.endDate = endDate
        self.corner = corner
        self.displayID = displayID
        self.sound = sound
        self.alert = alert
        self.alertCount = alertCount
    }

    // Tolerant decoding so timers saved by older versions (without the sound fields) still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        task = try c.decode(String.self, forKey: .task)
        theme = try c.decode(TimerTheme.self, forKey: .theme)
        duration = try c.decode(TimeInterval.self, forKey: .duration)
        endDate = try c.decode(Date.self, forKey: .endDate)
        pausedRemaining = try c.decodeIfPresent(TimeInterval.self, forKey: .pausedRemaining)
        finished = try c.decodeIfPresent(Bool.self, forKey: .finished) ?? false
        acknowledged = try c.decodeIfPresent(Bool.self, forKey: .acknowledged) ?? false
        isHidden = try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        corner = try c.decodeIfPresent(ScreenCorner.self, forKey: .corner) ?? .topRight
        displayID = try c.decodeIfPresent(UInt32.self, forKey: .displayID)
        placedAt = try c.decodeIfPresent(Date.self, forKey: .placedAt) ?? Date()
        sound = (try? c.decodeIfPresent(TimerSound.self, forKey: .sound)) ?? .glass
        alert = (try? c.decodeIfPresent(AlertRepeat.self, forKey: .alert)) ?? .once
        alertCount = try c.decodeIfPresent(Int.self, forKey: .alertCount) ?? 3
        checklist = (try? c.decodeIfPresent([ChecklistItem].self, forKey: .checklist)) ?? []
        style = (try? c.decodeIfPresent(TimerStyle.self, forKey: .style)) ?? .ring
    }

    /// Progress counts top-level steps; a step with sub-steps counts once, when all of them are done.
    var stepsDone: Int { checklist.filter { $0.indent == 0 && $0.done }.count }
    var stepsTotal: Int { checklist.filter { $0.indent == 0 }.count }

    var isPaused: Bool { pausedRemaining != nil }

    func remaining(at now: Date) -> TimeInterval {
        if finished { return 0 }
        if let p = pausedRemaining { return p }
        return max(0, endDate.timeIntervalSince(now))
    }

    /// 1 → 0 as the timer runs down.
    func fractionLeft(at now: Date) -> Double {
        duration > 0 ? min(1, max(0, remaining(at: now) / duration)) : 0
    }
}

final class TimerStore: ObservableObject {
    static let shared = TimerStore()

    @Published private(set) var timers: [FocusTimer] = [] { didSet { save() } }
    @Published private(set) var now = Date()
    @Published var playSound: Bool { didSet { UserDefaults.standard.set(playSound, forKey: "timer.playSound") } }
    /// 0…1, where 0.5 is the standard level.
    @Published var volume: Double { didSet { UserDefaults.standard.set(volume, forKey: "timer.volume") } }
    @Published var lastTheme: TimerTheme {
        didSet {
            UserDefaults.standard.set(lastTheme.rawValue, forKey: "timer.lastTheme")
            if case .custom(let hex) = lastTheme {
                lastCustomHex = hex
                UserDefaults.standard.set(hex, forKey: "timer.lastCustomHex")
            }
        }
    }
    /// The colour the "any colour" swatch goes back to.
    private(set) var lastCustomHex: String
    @Published var lastMinutes: Int { didSet { UserDefaults.standard.set(lastMinutes, forKey: "timer.lastMinutes") } }
    @Published var lastSound: TimerSound { didSet { UserDefaults.standard.set(lastSound.rawValue, forKey: "timer.lastSound") } }
    @Published var lastAlert: AlertRepeat { didSet { UserDefaults.standard.set(lastAlert.rawValue, forKey: "timer.lastAlert") } }
    @Published var lastAlertCount: Int { didSet { UserDefaults.standard.set(lastAlertCount, forKey: "timer.lastAlertCount") } }
    @Published var lastStyle: TimerStyle { didSet { UserDefaults.standard.set(lastStyle.rawValue, forKey: "timer.lastStyle") } }

    /// All bubbles tucked off screen (the menu bar shows a small indicator instead).
    @Published var hidden: Bool { didSet { UserDefaults.standard.set(hidden, forKey: "timer.hidden") } }

    /// Timers whose finish sound is currently playing (or repeating).
    @Published private(set) var ringing: Set<UUID> = []

    private var ticker: Timer?
    private var alarms: [UUID: Timer] = [:]
    private var alarmSounds: [UUID: NSSound] = [:]
    /// "Until stopped" gives up after this long, in case the Mac was left unattended.
    private static let maxRingTime: TimeInterval = 15 * 60

    private init() {
        let d = UserDefaults.standard
        playSound = d.object(forKey: "timer.playSound") as? Bool ?? true
        volume = d.object(forKey: "timer.volume") as? Double ?? 0.5
        lastTheme = TimerTheme(rawValue: d.string(forKey: "timer.lastTheme") ?? "") ?? .blue
        lastCustomHex = d.string(forKey: "timer.lastCustomHex") ?? "#14B8A6"
        lastMinutes = d.object(forKey: "timer.lastMinutes") as? Int ?? 25
        lastSound = TimerSound(rawValue: d.string(forKey: "timer.lastSound") ?? "") ?? .glass
        lastAlert = AlertRepeat(rawValue: d.string(forKey: "timer.lastAlert") ?? "") ?? .once
        lastAlertCount = d.object(forKey: "timer.lastAlertCount") as? Int ?? 3
        lastStyle = TimerStyle(rawValue: d.string(forKey: "timer.lastStyle") ?? "") ?? .ring
        hidden = d.bool(forKey: "timer.hidden")
        if let data = d.data(forKey: "timer.items"), let saved = try? JSONDecoder().decode([FocusTimer].self, from: data) {
            timers = saved
        }
        tick(chime: false)
    }

    // MARK: Actions

    func start(duration: TimeInterval, task: String, theme: TimerTheme,
               sound: TimerSound? = nil, alert: AlertRepeat? = nil, alertCount: Int? = nil, steps: [ChecklistItem] = [],
               style: TimerStyle? = nil) {
        guard duration >= 1 else { return }
        let main = NSScreen.main ?? NSScreen.screens.first
        let t = FocusTimer(task: task.trimmingCharacters(in: .whitespacesAndNewlines), theme: theme,
                           duration: duration.rounded(), endDate: Date().addingTimeInterval(duration.rounded()),
                           corner: .topRight, displayID: main?.timerDisplayID,
                           sound: sound ?? lastSound, alert: alert ?? lastAlert,
                           alertCount: max(2, min(alertCount ?? lastAlertCount, 20)),
                           checklist: steps.map { ChecklistItem(text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), indent: $0.indent) }
                               .filter { !$0.text.isEmpty }.normalized(),
                           style: style ?? lastStyle)
        lastTheme = theme
        lastSound = t.sound
        lastAlert = t.alert
        lastAlertCount = t.alertCount
        hidden = false                         // a new timer always shows itself
        timers.append(t)
        tick(chime: false)
    }

    func togglePause(_ id: UUID) {
        update(id) { t in
            guard !t.finished else { return }
            if let left = t.pausedRemaining {
                t.endDate = Date().addingTimeInterval(left)
                t.pausedRemaining = nil
            } else {
                t.pausedRemaining = max(0, t.endDate.timeIntervalSinceNow)
            }
        }
        tick(chime: false)
    }

    func addTime(_ id: UUID, _ seconds: TimeInterval) {
        silence(id)
        update(id) { t in
            if t.finished {
                t.finished = false
                t.acknowledged = false
                t.duration = seconds
                t.endDate = Date().addingTimeInterval(seconds)
                t.pausedRemaining = nil
            } else if let left = t.pausedRemaining {
                t.pausedRemaining = left + seconds
                t.duration += seconds
            } else {
                t.endDate = t.endDate.addingTimeInterval(seconds)
                t.duration += seconds
            }
        }
        tick(chime: false)
    }

    func remove(_ id: UUID) {
        silence(id)
        timers.removeAll { $0.id == id }
        if timers.isEmpty { hidden = false }
        tick(chime: false)
    }

    func toggleHidden() {
        guard !timers.isEmpty || hidden else { return }
        hidden.toggle()
    }

    // MARK: Hiding individual timers

    /// Whether a timer's bubble is on screen right now.
    func isShown(_ t: FocusTimer) -> Bool { !hidden && !t.isHidden }

    var hiddenTimers: [FocusTimer] { timers.filter { !isShown($0) } }

    func setTimerHidden(_ id: UUID, _ hide: Bool) {
        if !hide, hidden {
            // Coming back out of "hide all": bring just this one back, keep the rest tucked away.
            for i in timers.indices where timers[i].id != id { timers[i].isHidden = true }
            hidden = false
        }
        update(id) { $0.isHidden = hide }
    }

    func showAllTimers() {
        for i in timers.indices where timers[i].isHidden { timers[i].isHidden = false }
        hidden = false
    }

    func removeAll() {
        timers.map(\.id).forEach(silence)
        timers.removeAll()
        hidden = false
        tick(chime: false)
    }

    func setTask(_ id: UUID, _ text: String) {
        update(id) { $0.task = text }
    }

    // MARK: Checklist

    func toggleStep(_ id: UUID, _ stepID: UUID) {
        update(id) { $0.checklist.toggle(stepID) }
    }

    func addStep(_ id: UUID, _ text: String, indent: Int = 0) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        update(id) { t in
            t.checklist.append(ChecklistItem(text: text, indent: indent))
            t.checklist = t.checklist.normalized()
        }
    }

    func removeStep(_ id: UUID, _ stepID: UUID) {
        update(id) { t in
            t.checklist.removeAll { $0.id == stepID }
            t.checklist = t.checklist.normalized()
        }
    }

    func shiftStep(_ id: UUID, _ stepID: UUID, by delta: Int) {
        update(id) { $0.checklist.shift(stepID, by: delta) }
    }

    /// Replaces the whole checklist (edits and reordering from the checklist popup).
    func setChecklist(_ id: UUID, _ items: [ChecklistItem]) {
        update(id) { $0.checklist = items.normalized() }
    }

    func moveStep(_ id: UUID, _ stepID: UUID, by offset: Int) {
        update(id) { t in
            guard let i = t.checklist.firstIndex(where: { $0.id == stepID }) else { return }
            let j = max(0, min(t.checklist.count - 1, i + offset))
            guard i != j else { return }
            let item = t.checklist.remove(at: i)
            t.checklist.insert(item, at: j)
            t.checklist = t.checklist.normalized()
        }
    }

    func move(_ id: UUID, to corner: ScreenCorner, displayID: UInt32?, order: Date = Date()) {
        update(id) { t in
            t.corner = corner
            t.displayID = displayID
            t.placedAt = order
        }
    }

    private func update(_ id: UUID, _ change: (inout FocusTimer) -> Void) {
        guard let i = timers.firstIndex(where: { $0.id == id }) else { return }
        change(&timers[i])
    }

    // MARK: Ticking — only runs while at least one timer is counting down.

    private func tick(chime: Bool) {
        now = Date()
        for i in timers.indices where !timers[i].finished && !timers[i].isPaused && timers[i].endDate <= now {
            timers[i].finished = true
            if chime, playSound { ring(timers[i]) }
            if chime {                          // never let a finished timer go unnoticed
                hidden = false
                timers[i].isHidden = false
            }
        }

        let running = timers.contains { !$0.finished && !$0.isPaused }
        if running, ticker == nil {
            let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick(chime: true) }
            t.tolerance = 0.05
            RunLoop.main.add(t, forMode: .common)
            ticker = t
        } else if !running {
            ticker?.invalidate()
            ticker = nil
        }
    }

    // MARK: Alarm

    private func ring(_ t: FocusTimer) {
        silence(t.id)
        let id = t.id
        let total = t.alert == .once ? 1 : (t.alert == .times ? t.alertCount : Int.max)
        // Repeats leave a calm pause between plays; "until stopped" breathes a little longer.
        let gap = t.alert == .untilStopped ? max(3.5, t.sound.length + 2) : t.sound.length + 0.6
        let started = Date()
        var played = 1
        alarmSounds[id] = SoundPlayer.play(t.sound)
        ringing.insert(id)

        guard total > 1 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + t.sound.length) { [weak self] in
                if self?.alarms[id] == nil { self?.ringing.remove(id) }
            }
            return
        }
        let repeater = Timer(timeInterval: gap, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard played < total, Date().timeIntervalSince(started) < Self.maxRingTime else {
                self.silence(id)
                return
            }
            played += 1
            self.alarmSounds[id] = SoundPlayer.play(t.sound)
        }
        RunLoop.main.add(repeater, forMode: .common)
        alarms[id] = repeater
    }

    /// The user has dealt with a finished timer: stop its sound and its pulsing (but keep it).
    func acknowledge(_ id: UUID) {
        silence(id)
        if timers.first(where: { $0.id == id })?.finished == true {
            update(id) { $0.acknowledged = true }
        }
    }

    /// Stops a finished timer's sound without dismissing the timer.
    func silence(_ id: UUID) {
        alarms[id]?.invalidate()
        alarms[id] = nil
        alarmSounds[id]?.stop()
        alarmSounds[id] = nil
        if ringing.contains(id) { ringing.remove(id) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(timers) { UserDefaults.standard.set(data, forKey: "timer.items") }
    }
}

extension NSScreen {
    var timerDisplayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

enum TimeFormat {
    /// "24:59", or "1:04:59" when the timer is an hour or longer.
    static func clock(_ seconds: TimeInterval, longForm: Bool) -> String {
        let s = Int(seconds.rounded(.up))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return longForm ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", h * 60 + m, sec)
    }

    /// "1h 20m", "45m", "30s".
    static func short(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        let h = s / 3600, m = (s % 3600) / 60
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        if m > 0 { return "\(m)m" }
        return "\(s)s"
    }
}
