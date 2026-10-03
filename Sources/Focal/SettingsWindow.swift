import AppKit
import Combine
import SwiftUI

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var previousApp: NSRunningApplication?
    private var bag = Set<AnyCancellable>()

    var isVisible: Bool { window?.isVisible == true }

    private init() {
        let host = NSHostingController(rootView: SettingsView().environmentObject(Preferences.shared))
        host.sizingOptions = []
        let w = NSWindow(contentViewController: host)
        w.title = "Focal"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.toolbar = NSToolbar(identifier: "FocalSettings")
        w.toolbarStyle = .unified
        w.isReleasedWhenClosed = false
        w.setContentSize(NSSize(width: 780, height: 580))
        w.contentMinSize = NSSize(width: 700, height: 480)
        w.center()
        w.setFrameAutosaveName("FocalSettings")
        super.init(window: w)
        w.delegate = self

        Preferences.shared.$theme
            .sink { [weak w] theme in w?.appearance = theme.appearance }
            .store(in: &bag)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != getpid() { previousApp = front }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Hand focus back to whatever the user was doing so the blur has a window to follow.
        if let app = previousApp, !app.isTerminated {
            app.activate()
        }
        previousApp = nil
    }
}
