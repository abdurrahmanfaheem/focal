import AppKit
import SwiftUI

/// The "New Timer" popover that hangs off the menu bar icon.
final class TimerCreator: NSObject, NSPopoverDelegate {
    static let shared = TimerCreator()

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
        let host = NSHostingController(rootView: TimerCreatorView { [weak self] in self?.popover?.performClose(nil) })
        host.sizingOptions = [.preferredContentSize]
        p.contentViewController = host
        popover = p

        NSApp.activate()
        p.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        p.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        // Hand focus back to what the user was doing — unless they already clicked into another app.
        if NSApp.isActive, let app = previousApp, !app.isTerminated { app.activate() }
        previousApp = nil
    }
}

private struct TimerCreatorView: View {
    enum Mode: Hashable { case howMuch, whatTime }

    let onStart: () -> Void
    @ObservedObject private var store = TimerStore.shared
    @State private var mode: Mode = .howMuch
    @State private var minutes: Int
    @State private var endTime: Date
    @State private var task = ""
    @State private var theme: TimerTheme
    @FocusState private var taskFocused: Bool

    private static let presets = [5, 10, 15, 25, 45, 60]

    init(onStart: @escaping () -> Void) {
        self.onStart = onStart
        let store = TimerStore.shared
        _minutes = State(initialValue: store.lastMinutes)
        _theme = State(initialValue: store.lastTheme)
        // Default end time: the next quarter hour that's at least 10 minutes away.
        let cal = Calendar.current
        let soon = Date().addingTimeInterval(10 * 60)
        let m = cal.component(.minute, from: soon)
        let rounded = cal.date(byAdding: .minute, value: (15 - m % 15) % 15, to: soon) ?? soon
        _endTime = State(initialValue: cal.date(bySetting: .second, value: 0, of: rounded) ?? rounded)
    }

    /// Seconds the timer will run for, whichever way it was specified.
    private var seconds: TimeInterval {
        switch mode {
        case .howMuch:
            return TimeInterval(max(1, minutes) * 60)
        case .whatTime:
            var target = endTime
            // A time that's already passed today means tomorrow.
            while target <= Date() { target = Calendar.current.date(byAdding: .day, value: 1, to: target) ?? target.addingTimeInterval(86400) }
            return target.timeIntervalSinceNow.rounded()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("New Timer").font(.headline)
                Spacer()
                Image(systemName: "timer").foregroundStyle(theme.color)
            }

            Picker("", selection: $mode) {
                Text("How much?").tag(Mode.howMuch)
                Text("What time?").tag(Mode.whatTime)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                if mode == .howMuch { howMuch } else { whatTime }
            }
            .frame(minHeight: 64, alignment: .top)

            TextField("What are you working on? (optional)", text: $task)
                .textFieldStyle(.roundedBorder)
                .focused($taskFocused)
                .onSubmit(start)

            HStack(spacing: 9) {
                ForEach(TimerTheme.allCases) { t in
                    Button { theme = t } label: {
                        Circle()
                            .fill(t == .grey ? AnyShapeStyle(.gray.opacity(0.35)) : AnyShapeStyle(t.color.gradient))
                            .overlay(Circle().strokeBorder(.primary.opacity(0.12)))
                            .frame(width: 20, height: 20)
                            .padding(3)
                            .overlay(Circle().strokeBorder(t.color, lineWidth: theme == t ? 2 : 0))
                    }
                    .buttonStyle(.plain)
                    .help(t.title)
                }
                Spacer()
            }

            Button(action: start) {
                Text("Start \(TimeFormat.short(seconds)) Timer")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(theme == .grey ? .gray : theme.color)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .padding(16)
        .frame(width: 310)
        .onAppear { DispatchQueue.main.async { taskFocused = true } }
    }

    private var howMuch: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(Self.presets, id: \.self) { m in
                    Button { minutes = m } label: {
                        Text(m == 60 ? "1h" : "\(m)m")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(minutes == m ? theme.color.opacity(0.9) : Color.primary.opacity(0.07)))
                            .foregroundStyle(minutes == m ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 6) {
                TextField("", value: $minutes, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 54)
                Stepper("", value: $minutes, in: 1...1440, step: 5).labelsHidden()
                Text("min").foregroundStyle(.secondary)
                Spacer()
                Text("Ends at \(Date().addingTimeInterval(seconds).formatted(date: .omitted, time: .shortened))")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var whatTime: some View {
        HStack {
            DatePicker("", selection: $endTime, displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.stepperField)
            Spacer()
            Text("\(TimeFormat.short(seconds)) from now")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func start() {
        let s = seconds
        guard s >= 1 else { return }
        if mode == .howMuch { store.lastMinutes = max(1, minutes) }
        store.start(duration: s, task: task, theme: theme)
        onStart()
    }
}
