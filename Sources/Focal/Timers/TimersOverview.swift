import AppKit
import SwiftUI

/// A small popup listing every timer as a live mini bubble. Hidden ones are dimmed; click one to
/// bring it back, or use its eye button to hide / show it.
final class TimersOverview: NSObject, NSPopoverDelegate {
    static let shared = TimersOverview()

    private var popover: NSPopover?
    private var previousApp: NSRunningApplication?

    func toggle(from anchor: NSView?) {
        if let p = popover, p.isShown {
            p.performClose(nil)
            return
        }
        guard let anchor else { return }
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != getpid() { previousApp = front }

        let p = NSPopover()
        p.behavior = .transient
        p.animates = true
        p.delegate = self
        let host = NSHostingController(rootView: TimersOverviewView { [weak self] in self?.popover?.performClose(nil) })
        host.sizingOptions = [.preferredContentSize]
        p.contentViewController = host
        popover = p

        NSApp.activate()
        p.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        p.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        if NSApp.isActive, let app = previousApp, !app.isTerminated { app.activate() }
        previousApp = nil
    }
}

private struct TimersOverviewView: View {
    let onClose: () -> Void
    @ObservedObject private var store = TimerStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Timers").font(.headline)
                Spacer()
                if !store.hiddenTimers.isEmpty {
                    Button("Show All") { store.showAllTimers() }
                        .controlSize(.small)
                }
            }

            if store.timers.isEmpty {
                Text("No timers running").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(store.timers) { t in MiniBubble(timer: t) }
                }
            }

            Text("Click a hidden timer to bring it back")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One timer, drawn like its bubble: icon, live countdown and task, in its own colour.
private struct MiniBubble: View {
    let timer: FocusTimer
    @ObservedObject private var store = TimerStore.shared
    @State private var hovering = false

    private var shown: Bool { store.isShown(timer) }

    var body: some View {
        let minimal = timer.theme == .grey
        let fg: Color = minimal ? .primary : .white
        HStack(spacing: 8) {
            ProgressIcon(style: timer.style, fraction: timer.fractionLeft(at: store.now), color: fg,
                         paused: timer.isPaused, done: timer.finished,
                         ends: timer.endDate, total: timer.duration)
                .frame(width: 20, height: 20)
            Text(timer.finished ? "Done" : TimeFormat.clock(timer.remaining(at: store.now), longForm: timer.duration >= 3600))
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
            if !timer.task.isEmpty {
                Text(timer.task)
                    .font(.system(size: 11, weight: .medium))
                    .opacity(0.85)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            Button {
                store.setTimerHidden(timer.id, shown)
            } label: {
                Image(systemName: shown ? "eye" : "eye.slash")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(fg.opacity(hovering ? 0.28 : 0.18)))
            }
            .buttonStyle(.plain)
            .help(shown ? "Hide this timer" : "Show this timer")
        }
        .foregroundStyle(fg)
        .padding(.leading, 8)
        .padding(.trailing, 5)
        .frame(height: 34)
        .background(background(minimal: minimal))
        .opacity(shown ? 1 : 0.55)
        .overlay(alignment: .topLeading) {
            if !shown {
                Text("Hidden")
                    .font(.system(size: 8, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(.black.opacity(0.45)))
                    .foregroundStyle(.white)
                    .offset(x: 6, y: -6)
            }
        }
        .contentShape(Capsule())
        .onTapGesture { if !shown { store.setTimerHidden(timer.id, false) } }
        .onHover { hovering = $0 }
        .help(shown ? timer.task : "Click to bring this timer back")
    }

    @ViewBuilder
    private func background(minimal: Bool) -> some View {
        if minimal {
            Capsule().fill(.regularMaterial)
        } else {
            Capsule().fill(LinearGradient(colors: [timer.theme.highlight, timer.theme.color],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }
}
