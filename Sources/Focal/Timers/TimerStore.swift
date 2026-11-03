import AppKit
import Combine
import SwiftUI

// Timers are a self-contained feature: nothing here touches the blur.

enum TimerTheme: String, CaseIterable, Codable, Identifiable {
    case blue, orange, pink, green, red, grey
    var id: String { rawValue }
    var title: String { self == .grey ? "Minimal" : rawValue.capitalized }

    var nsColor: NSColor {
        switch self {
        case .blue: return NSColor(srgbRed: 0.17, green: 0.47, blue: 1.00, alpha: 1)
        case .orange: return NSColor(srgbRed: 1.00, green: 0.55, blue: 0.13, alpha: 1)
        case .pink: return NSColor(srgbRed: 1.00, green: 0.33, blue: 0.62, alpha: 1)
        case .green: return NSColor(srgbRed: 0.16, green: 0.73, blue: 0.42, alpha: 1)
        case .red: return NSColor(srgbRed: 0.95, green: 0.26, blue: 0.27, alpha: 1)
        case .grey: return NSColor(srgbRed: 0.50, green: 0.50, blue: 0.53, alpha: 1)
        }
    }

    var color: Color { Color(nsColor: nsColor) }
    var highlight: Color { Color(nsColor: nsColor.blended(withFraction: 0.22, of: .white) ?? nsColor) }
}

enum ScreenCorner: String, Codable {
    case topLeft, topRight, bottomLeft, bottomRight
    var isTop: Bool { self == .topLeft || self == .topRight }
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
}

struct FocusTimer: Codable, Identifiable, Equatable {
    var id = UUID()
    var task: String
    var theme: TimerTheme
    var duration: TimeInterval
    var endDate: Date
    var pausedRemaining: TimeInterval?
    var finished = false
    var corner: ScreenCorner = .topRight
    var displayID: UInt32?
    /// Stacking order within a corner; refreshed whenever the bubble is dropped somewhere.
    var placedAt = Date()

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
    @Published var lastTheme: TimerTheme { didSet { UserDefaults.standard.set(lastTheme.rawValue, forKey: "timer.lastTheme") } }
    @Published var lastMinutes: Int { didSet { UserDefaults.standard.set(lastMinutes, forKey: "timer.lastMinutes") } }

    private var ticker: Timer?

    private init() {
        let d = UserDefaults.standard
        playSound = d.object(forKey: "timer.playSound") as? Bool ?? true
        lastTheme = TimerTheme(rawValue: d.string(forKey: "timer.lastTheme") ?? "") ?? .blue
        lastMinutes = d.object(forKey: "timer.lastMinutes") as? Int ?? 25
        if let data = d.data(forKey: "timer.items"), let saved = try? JSONDecoder().decode([FocusTimer].self, from: data) {
            timers = saved
        }
        tick(chime: false)
    }

    // MARK: Actions

    func start(duration: TimeInterval, task: String, theme: TimerTheme) {
        guard duration >= 1 else { return }
        let main = NSScreen.main ?? NSScreen.screens.first
        let t = FocusTimer(task: task.trimmingCharacters(in: .whitespacesAndNewlines), theme: theme,
                           duration: duration.rounded(), endDate: Date().addingTimeInterval(duration.rounded()),
                           corner: .topRight, displayID: main?.timerDisplayID)
        lastTheme = theme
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
        update(id) { t in
            if t.finished {
                t.finished = false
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
        timers.removeAll { $0.id == id }
        tick(chime: false)
    }

    func removeAll() {
        timers.removeAll()
        tick(chime: false)
    }

    func move(_ id: UUID, to corner: ScreenCorner, displayID: UInt32?) {
        update(id) { t in
            t.corner = corner
            t.displayID = displayID
            t.placedAt = Date()
        }
    }

    private func update(_ id: UUID, _ change: (inout FocusTimer) -> Void) {
        guard let i = timers.firstIndex(where: { $0.id == id }) else { return }
        change(&timers[i])
    }

    // MARK: Ticking — only runs while at least one timer is counting down.

    private func tick(chime: Bool) {
        now = Date()
        var finishedNow = false
        for i in timers.indices where !timers[i].finished && !timers[i].isPaused && timers[i].endDate <= now {
            timers[i].finished = true
            finishedNow = true
        }
        if finishedNow, chime, playSound { Self.chime() }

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

    private static func chime() {
        let sound = NSSound(named: NSSound.Name("Glass"))
        sound?.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { NSSound(named: NSSound.Name("Glass"))?.play() }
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
