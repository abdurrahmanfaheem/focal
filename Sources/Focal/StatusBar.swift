import AppKit

final class StatusBarController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let prefs = Preferences.shared
    private let focus = FocusController.shared

    override init() {
        super.init()
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateIcon()
    }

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
        let wantsMenu = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
            || event?.modifierFlags.contains(.option) == true
        if wantsMenu {
            showMenu()
        } else if prefs.menuBarClick == .toggle {
            focus.toggle()
        } else {
            SettingsWindowController.shared.show()
        }
    }

    private func showMenu() {
        item.menu = buildMenu()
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

        let settings = entry("Settings…", "gearshape", #selector(openSettings))
        settings.keyEquivalent = ","
        menu.addItem(settings)
        let quit = entry("Quit Focal", "power", #selector(quit))
        quit.keyEquivalent = "q"
        menu.addItem(quit)
        return menu
    }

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
    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func quit() { NSApp.terminate(nil) }
}
