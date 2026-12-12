import AppKit
import Combine

final class StatusBarController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let prefs = Preferences.shared
    private let focus = FocusController.shared
    private let timers = TimerStore.shared

    /// Timer rows in the open menu, refreshed live so their countdowns tick while it's open.
    private var timerRows: [(id: UUID, item: NSMenuItem)] = []
    private var menuTicker: Timer?

    /// While timers are hidden, a small "⏱ 12:34" item sits in the menu bar; click it to bring them back.
    private var hiddenItem: NSStatusItem?
    private var bag = Set<AnyCancellable>()

    override init() {
        super.init()
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateIcon()

        // Keep the hidden-timers indicator in step with the timers (it ticks with them).
        Publishers.CombineLatest3(timers.$hidden, timers.$timers, timers.$now)
            .receive(on: RunLoop.main)
            .sink { [weak self] hidden, list, now in self?.updateHiddenItem(hidden: hidden, list: list, now: now) }
            .store(in: &bag)
    }

    private func updateHiddenItem(hidden: Bool, list: [FocusTimer], now: Date) {
        let hiddenOnes = hidden ? list : list.filter(\.isHidden)
        guard !hiddenOnes.isEmpty else {
            if let item = hiddenItem { NSStatusBar.system.removeStatusItem(item) }
            hiddenItem = nil
            return
        }
        if hiddenItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.target = self
            item.button?.action = #selector(showTimersOverview)
            item.button?.toolTip = "Hidden timers — click to see them all and bring them back"
            item.button?.image = NSImage(systemSymbolName: "timer", accessibilityDescription: "Hidden timers")?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
            item.button?.imagePosition = .imageLeading
            hiddenItem = item
        }
        // The soonest-ending hidden timer, or how many are hidden if none are counting down.
        let running = hiddenOnes.filter { !$0.finished && !$0.isPaused }
        let title: String
        if let next = running.min(by: { $0.remaining(at: now) < $1.remaining(at: now) }) {
            title = TimeFormat.clock(next.remaining(at: now), longForm: next.duration >= 3600)
        } else {
            title = "\(hiddenOnes.count)"
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .small) + 1, weight: .medium)
        hiddenItem?.button?.attributedTitle = NSAttributedString(string: " " + title, attributes: [.font: font])
    }

    /// Opens the timers overview from the hidden-timers indicator if it's showing, else the main icon.
    @objc func showTimersOverview() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            TimersOverview.shared.toggle(from: self.hiddenItem?.button ?? self.item.button)
        }
    }
    @objc private func toggleTimersHidden() { timers.toggleHidden() }

    func updateIcon() {
        let symbol: String
        let tip: String
        if !prefs.isActive {
            symbol = "circle.dashed"; tip = "Focal — Off"
        } else if focus.peeking {
            symbol = "eye"; tip = "Focal — Peeking"
        } else if focus.frontExcluded {
            symbol = "circle.slash"; tip = "Focal — Current app is ignored"
        } else {
            symbol = "smallcircle.filled.circle"; tip = "Focal — On"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = tip
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if event?.modifierFlags.contains(.option) == true, !wantsMenu {
            showTimerCreator()
        } else if wantsMenu {
            showMenu()
        } else if prefs.menuBarClick == .toggle {
            focus.toggle()
        } else {
            SettingsWindowController.shared.show()
        }
    }

    private func showMenu() {
        let menu = buildMenu()
        menu.delegate = self
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let toggle = entry(prefs.isActive ? "Turn Focus Off" : "Turn Focus On",
                           prefs.isActive ? "circle.dashed" : "smallcircle.filled.circle", #selector(toggleFocus))
        menu.addItem(toggle)
        menu.addItem(.separator())

        for mode in FocusMode.allCases {
            let m = entry(mode.title, mode == .deep ? "circle.fill" : "circle.lefthalf.filled", #selector(setMode(_:)))
            m.representedObject = mode.rawValue
            m.state = prefs.mode == mode ? .on : .off
            menu.addItem(m)
        }
        menu.addItem(.separator())

        if !focus.pinned.isEmpty {
            let n = focus.pinned.count
            menu.addItem(entry("Unpin \(n) Window\(n == 1 ? "" : "s")", "pin.slash", #selector(clearPins)))
        }

        let appWide = entry("Highlight All App Windows", "macwindow.on.rectangle", #selector(toggleAppWide))
        appWide.state = prefs.appWide ? .on : .off
        menu.addItem(appWide)

        if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier {
            let name = app.localizedName ?? id
            let excluded = prefs.isExcluded(id)
            let ex = entry(excluded ? "Stop Ignoring \(name)" : "Ignore \(name)",
                           excluded ? "eye" : "eye.slash", #selector(toggleExclude))
            menu.addItem(ex)
        }
        menu.addItem(.separator())

        let timer = entry("New Timer…", "timer", #selector(newTimer))
        timer.toolTip = "Tip: ⌥-click the menu bar icon"
        menu.addItem(timer)
        addTimerRows(to: menu)
        menu.addItem(.separator())

        let settings = entry("Settings…", "gearshape", #selector(openSettings))
        settings.keyEquivalent = ","
        menu.addItem(settings)
        let quit = entry("Quit Focal", "power", #selector(quit))
        quit.keyEquivalent = "q"
        menu.addItem(quit)
        return menu
    }

    // MARK: Timers

    private func addTimerRows(to menu: NSMenu) {
        timerRows.removeAll()
        let list = timers.timers
        guard !list.isEmpty else { return }
        for t in list {
            let row = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            row.image = Self.dot(t.theme.nsColor)
            let sub = NSMenu()
            let shown = timers.isShown(t)
            sub.addItem(timerEntry(shown ? "Hide Timer" : "Show Timer", shown ? "eye.slash" : "eye",
                                   #selector(toggleOneHidden(_:)), t.id))
            sub.addItem(.separator())
            if t.finished {
                if timers.ringing.contains(t.id) {
                    sub.addItem(timerEntry("Stop Sound", "speaker.slash", #selector(silenceTimer(_:)), t.id))
                }
                sub.addItem(timerEntry("Add 5 Minutes", "plus", #selector(addFive(_:)), t.id))
                sub.addItem(timerEntry("Close Timer", "xmark", #selector(cancelTimer(_:)), t.id))
            } else {
                sub.addItem(timerEntry(t.isPaused ? "Resume" : "Pause", t.isPaused ? "play.fill" : "pause.fill",
                                       #selector(pauseTimer(_:)), t.id))
                sub.addItem(timerEntry("Add 5 Minutes", "plus", #selector(addFive(_:)), t.id))
                sub.addItem(.separator())
                sub.addItem(timerEntry("Cancel Timer", "xmark", #selector(cancelTimer(_:)), t.id))
            }
            if !t.checklist.isEmpty {
                sub.addItem(.separator())
                sub.addItem(NSMenuItem.sectionHeader(title: "Checklist  \(t.stepsDone)/\(t.stepsTotal)"))
                for step in t.checklist {
                    let item = NSMenuItem(title: step.text, action: #selector(toggleStep(_:)), keyEquivalent: "")
                    item.indentationLevel = step.indent
                    item.target = self
                    item.state = step.done ? .on : .off
                    item.representedObject = [t.id, step.id]
                    sub.addItem(item)
                }
            }
            row.submenu = sub
            menu.addItem(row)
            timerRows.append((t.id, row))
        }
        let hide = entry(timers.hidden ? "Show Timers" : "Hide Timers",
                         timers.hidden ? "eye" : "eye.slash", #selector(toggleTimersHidden))
        if let s = prefs.shortcuts[ShortcutAction.toggleTimers.rawValue] {
            hide.toolTip = "Shortcut: \(s.display)"
        }
        menu.addItem(hide)
        let hiddenCount = timers.hiddenTimers.count
        if hiddenCount > 0, !timers.hidden {
            menu.addItem(entry("Show \(hiddenCount) Hidden Timer\(hiddenCount == 1 ? "" : "s")", "eye", #selector(showAllTimers)))
        }
        let overview = entry("Timers Overview…", "rectangle.stack", #selector(showTimersOverview))
        if let s = prefs.shortcuts[ShortcutAction.timersOverview.rawValue] { overview.toolTip = "Shortcut: \(s.display)" }
        menu.addItem(overview)
        if list.count > 1 {
            menu.addItem(entry("Cancel All Timers", "xmark.circle", #selector(cancelAllTimers)))
        }
        refreshTimerRows()
    }

    private func refreshTimerRows() {
        let now = Date()
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuFont(ofSize: 0).pointSize, weight: .regular)
        for (id, row) in timerRows {
            guard let t = timers.timers.first(where: { $0.id == id }) else { continue }
            let time: String
            if t.finished { time = "Done" }
            else {
                let clock = TimeFormat.clock(t.remaining(at: now), longForm: t.duration >= 3600)
                time = t.isPaused ? "\(clock)  (paused)" : clock
            }
            var title = t.task.isEmpty ? time : "\(time)   \(t.task)"
            if !timers.isShown(t) { title += "   (hidden)" }
            row.attributedTitle = NSAttributedString(string: title, attributes: [.font: font])
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard !timerRows.isEmpty else { return }
        let ticker = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.refreshTimerRows() }
        RunLoop.main.add(ticker, forMode: .common)   // keeps ticking while the menu is tracking
        menuTicker = ticker
    }

    func menuDidClose(_ menu: NSMenu) {
        menuTicker?.invalidate()
        menuTicker = nil
        timerRows.removeAll()
    }

    private func timerEntry(_ title: String, _ symbol: String, _ action: Selector, _ id: UUID) -> NSMenuItem {
        let e = entry(title, symbol, action)
        e.representedObject = id
        return e
    }

    private static func dot(_ color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 3.5, dy: 3.5)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    @objc private func pauseTimer(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { timers.togglePause(id) }
    }
    @objc private func addFive(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { timers.addTime(id, 300) }
    }
    @objc private func cancelTimer(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { timers.remove(id) }
    }
    @objc private func silenceTimer(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { timers.acknowledge(id) }
    }
    @objc private func toggleStep(_ sender: NSMenuItem) {
        if let ids = sender.representedObject as? [UUID], ids.count == 2 { timers.toggleStep(ids[0], ids[1]) }
    }
    @objc private func cancelAllTimers() { timers.removeAll() }
    @objc private func toggleOneHidden(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let t = timers.timers.first(where: { $0.id == id }) else { return }
        timers.setTimerHidden(id, timers.isShown(t))
    }
    @objc private func showAllTimers() { timers.showAllTimers() }

    private func entry(_ title: String, _ symbol: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    @objc private func toggleFocus() { focus.toggle() }
    @objc private func setMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let m = FocusMode(rawValue: raw) { prefs.mode = m }
    }
    @objc private func toggleAppWide() { prefs.appWide.toggle() }
    @objc private func clearPins() { focus.clearPinned() }
    @objc private func toggleExclude() { focus.toggleExcludeFrontApp() }
    @objc private func newTimer() {
        // Let the menu finish closing before the popover anchors to the same button.
        DispatchQueue.main.async { [weak self] in self?.showTimerCreator() }
    }

    func showTimerCreator() { TimerCreator.shared.toggle(from: item.button) }

    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func quit() { NSApp.terminate(nil) }
}
