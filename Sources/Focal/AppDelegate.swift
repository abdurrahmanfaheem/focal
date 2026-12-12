import AppKit
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let prefs = Preferences.shared
    private let focus = FocusController.shared
    private var statusBar: StatusBarController?
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = buildMainMenu()
        applyDockIcon()

        statusBar = StatusBarController()
        focus.onStateChange = { [weak self] in self?.statusBar?.updateIcon() }
        focus.start()
        TimerBubbles.shared.start()

        prefs.$shortcuts
            .sink { [weak self] in self?.registerHotKeys($0) }
            .store(in: &bag)
        prefs.$showDockIcon.dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.applyDockIcon() }
            .store(in: &bag)

        if !prefs.hasOnboarded {
            prefs.hasOnboarded = true
            if !AXWatcher.isTrusted { AXWatcher.requestTrust() }
            SettingsWindowController.shared.show()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(URLCommands.handle)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show()
        return false
    }

    private func applyDockIcon() {
        NSApp.setActivationPolicy(prefs.showDockIcon ? .regular : .accessory)
        if SettingsWindowController.shared.isVisible {
            DispatchQueue.main.async { SettingsWindowController.shared.show() }
        }
    }

    private func registerHotKeys(_ shortcuts: [String: Shortcut]) {
        var bindings: [(Shortcut, (Bool) -> Void)] = []
        for action in ShortcutAction.allCases {
            guard let s = shortcuts[action.rawValue] else { continue }
            bindings.append((s, { [weak self] pressed in self?.perform(action, pressed: pressed) }))
        }
        HotKeyCenter.shared.register(bindings)
    }

    private func perform(_ action: ShortcutAction, pressed: Bool) {
        if action == .peek {
            pressed ? focus.beginPeek() : focus.endPeek()
            return
        }
        guard pressed else { return }
        switch action {
        case .toggle: focus.toggle()
        case .togglePin: focus.togglePinUnderCursor()
        case .clearPins: focus.clearPinned()
        case .newTimer: statusBar?.showTimerCreator()
        case .toggleTimers: TimerStore.shared.toggleHidden()
        case .hideTimerUnderPointer:
            if let id = TimerBubbles.shared.timer(at: NSEvent.mouseLocation) {
                TimerStore.shared.setTimerHidden(id, true)
            } else {
                NSSound.beep()
            }
        case .timersOverview: statusBar?.showTimersOverview()
        case .switchMode: focus.switchMode()
        case .toggleExclude: focus.toggleExcludeFrontApp()
        case .toggleAppWide: prefs.appWide.toggle()
        case .openSettings: SettingsWindowController.shared.show()
        case .peek: break
        }
    }

    private func buildMainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Focal", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Focal", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Focal", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = window
        main.addItem(windowItem)
        return main
    }

    @objc private func showSettings() { SettingsWindowController.shared.show() }

    func showTimerCreator() { statusBar?.showTimerCreator() }
}
