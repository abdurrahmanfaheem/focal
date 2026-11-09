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
    @State private var sound: TimerSound
    @State private var alert: AlertRepeat
    @State private var alertCount: Int
    @State private var style: TimerStyle
    @State private var showStyles = false
    @State private var firstStyle: TimerStyle?   // leftmost tile showing in the style scroller
    @State private var steps: [ChecklistItem] = []
    @State private var newStep = ""
    @FocusState private var taskFocused: Bool
    @FocusState private var stepFocused: Bool

    private static let presets = [5, 10, 15, 25, 45, 60]

    init(onStart: @escaping () -> Void) {
        self.onStart = onStart
        let store = TimerStore.shared
        _minutes = State(initialValue: store.lastMinutes)
        _theme = State(initialValue: store.lastTheme)
        _sound = State(initialValue: store.lastSound)
        _alert = State(initialValue: store.lastAlert)
        _alertCount = State(initialValue: store.lastAlertCount)
        _style = State(initialValue: store.lastStyle)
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
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { showStyles.toggle() }
                } label: {
                    // Drawn exactly as it'll look in the bubble: white on the timer's colour.
                    ProgressIcon(style: style, color: iconColor, demo: true)
                        .frame(width: 22, height: 22)
                        .padding(5)
                        .background(swatch(Circle()))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(showStyles ? 0.35 : 0), lineWidth: 1.5))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Timer style")
            }

            if showStyles { stylePicker }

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

            stepsEditor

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

            soundRow

            Button(action: start) {
                Text("Start \(TimeFormat.short(seconds)) Timer")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(theme == .grey ? .gray : theme.color)
            .controlSize(.large)
            // Return in the step field adds a step, so it mustn't also start the timer.
            .keyboardShortcut(stepFocused ? nil : .defaultAction)
        }
        .padding(16)
        .frame(width: 330)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { DispatchQueue.main.async { taskFocused = true } }
        // Remember choices as soon as they're made, not only when a timer is started.
        .onChange(of: sound) { _, new in store.lastSound = new }
        .onChange(of: theme) { _, new in store.lastTheme = new }
        .onChange(of: alert) { _, new in store.lastAlert = new }
        .onChange(of: alertCount) { _, new in store.lastAlertCount = new }
        .onChange(of: style) { _, new in store.lastStyle = new }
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

    /// The bubble draws its icon white on the theme colour (Minimal uses the system label colour).
    private var iconColor: Color { theme == .grey ? .primary : .white }

    /// The bubble's own background, so previews match what the timer will look like.
    @ViewBuilder
    private func swatch<S: Shape>(_ shape: S) -> some View {
        if theme == .grey {
            shape.fill(.regularMaterial).overlay(shape.stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
        } else {
            shape.fill(LinearGradient(colors: [theme.highlight, theme.color], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    private static let tileWidth: CGFloat = 58
    private static let tileGap: CGFloat = 6
    private static let perPage = 4

    /// Every style animating side by side, four at a time with arrows to page through them.
    /// Picking one tucks the row away again.
    private var stylePicker: some View {
        let all = TimerStyle.allCases
        let first = all.firstIndex(of: firstStyle ?? all[0]) ?? 0
        return HStack(spacing: 4) {
            pageArrow("chevron.left", enabled: first > 0) { page(-1) }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Self.tileGap) {
                    ForEach(all) { s in
                        styleTile(s).frame(width: Self.tileWidth).id(s)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $firstStyle, anchor: .leading)
            .scrollTargetBehavior(.viewAligned)
            .frame(width: Self.tileWidth * CGFloat(Self.perPage) + Self.tileGap * CGFloat(Self.perPage - 1))
            pageArrow("chevron.right", enabled: first < all.count - Self.perPage) { page(1) }
        }
        .onAppear {
            // Open with the current style in view.
            let i = all.firstIndex(of: style) ?? 0
            firstStyle = all[min(max(0, i - 1), all.count - Self.perPage)]
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func styleTile(_ s: TimerStyle) -> some View {
        Button {
            style = s
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { showStyles = false }
        } label: {
            VStack(spacing: 5) {
                ProgressIcon(style: s, color: iconColor, demo: true)
                    .frame(width: 28, height: 28)
                    .padding(6)
                    .background(swatch(RoundedRectangle(cornerRadius: 10, style: .continuous)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(style == s ? 0.55 : 0), lineWidth: 2))
                    .opacity(style == s ? 1 : 0.8)
                Text(s.title)
                    .font(.system(size: 10, weight: style == s ? .semibold : .medium))
                    .foregroundStyle(style == s ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func page(_ direction: Int) {
        let all = TimerStyle.allCases
        let first = all.firstIndex(of: firstStyle ?? all[0]) ?? 0
        let target = min(max(0, first + direction * Self.perPage), all.count - Self.perPage)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) { firstStyle = all[target] }
    }

    private func pageArrow(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 18, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.35))
        .disabled(!enabled)
    }

    /// Optional checklist: each Return adds a step and keeps the cursor here for the next one.
    private var stepsEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(steps) { step in
                HStack(spacing: 7) {
                    Image(systemName: "circle")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(step.text).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button { steps.removeAll { $0.id == step.id } } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Remove step")
                }
            }
            HStack(spacing: 7) {
                Image(systemName: "plus.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField(steps.isEmpty ? "Add a checklist step (optional)" : "Add another step",
                          text: $newStep)
                    .textFieldStyle(.plain)
                    .focused($stepFocused)
                    .onSubmit(addStep)
            }
        }
        .font(.callout)
        .padding(.horizontal, 4)
    }

    private func addStep() {
        let text = newStep.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        steps.append(ChecklistItem(text: text))
        newStep = ""
        DispatchQueue.main.async { stepFocused = true }
    }

    private var soundRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "bell").foregroundStyle(.secondary)
                Menu {
                    Section("Calm") {
                        ForEach(TimerSound.synthesised) { soundItem($0) }
                    }
                    Section("System") {
                        ForEach(TimerSound.system) { soundItem($0) }
                    }
                } label: {
                    Text(sound.title)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Button { SoundPlayer.audition(sound) } label: {
                    Image(systemName: "play.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Preview")
                Spacer(minLength: 0)
            }

            // A compact dropdown (not a segmented control) so this row always fits the popup.
            HStack(spacing: 8) {
                Image(systemName: "repeat").foregroundStyle(.secondary)
                Menu {
                    ForEach(AlertRepeat.allCases) { a in
                        Button {
                            alert = a
                        } label: {
                            if a == alert { Label(a.title, systemImage: "checkmark") } else { Text(a.title) }
                        }
                    }
                } label: {
                    Text(alert == .once ? "Play once" : alert == .times ? "Repeat" : "Until stopped")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                if alert == .times {
                    Stepper(value: $alertCount, in: 2...20) {
                        Text("\(alertCount) times").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .fixedSize()
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// Choosing a sound also plays a short preview of it.
    private func soundItem(_ s: TimerSound) -> some View {
        Button {
            sound = s
            SoundPlayer.audition(s)
        } label: {
            if s == sound { Label(s.title, systemImage: "checkmark") } else { Text(s.title) }
        }
    }

    private func start() {
        let s = seconds
        guard s >= 1 else { return }
        if mode == .howMuch { store.lastMinutes = max(1, minutes) }
        // A step still sitting in the field counts too.
        store.start(duration: s, task: task, theme: theme, sound: sound, alert: alert, alertCount: alertCount,
                    steps: steps.map(\.text) + [newStep], style: style)
        onStart()
    }
}
