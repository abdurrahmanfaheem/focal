import AppKit
import SwiftUI

// Building blocks shared by the New Timer popup, the checklist popup and the "more time" popup.

// MARK: - How much? / What time?

struct DurationChoice: Equatable {
    enum Mode: Hashable { case howMuch, whatTime }

    var mode: Mode = .howMuch
    var minutes: Int
    var endTime: Date = DurationChoice.nextQuarterHour()

    /// Seconds the timer will run for, whichever way it was specified.
    var seconds: TimeInterval {
        switch mode {
        case .howMuch:
            return TimeInterval(max(1, minutes) * 60)
        case .whatTime:
            var target = endTime
            // A time that's already passed today means tomorrow.
            while target <= Date() {
                target = Calendar.current.date(byAdding: .day, value: 1, to: target) ?? target.addingTimeInterval(86400)
            }
            return target.timeIntervalSinceNow.rounded()
        }
    }

    /// The next quarter hour that's at least 10 minutes away.
    static func nextQuarterHour() -> Date {
        let cal = Calendar.current
        let soon = Date().addingTimeInterval(10 * 60)
        let m = cal.component(.minute, from: soon)
        let rounded = cal.date(byAdding: .minute, value: (15 - m % 15) % 15, to: soon) ?? soon
        return cal.date(bySetting: .second, value: 0, of: rounded) ?? rounded
    }
}

struct DurationPicker: View {
    @Binding var choice: DurationChoice
    let tint: Color

    private static let presets = [5, 10, 15, 25, 45, 60]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("", selection: $choice.mode) {
                Text("How much?").tag(DurationChoice.Mode.howMuch)
                Text("What time?").tag(DurationChoice.Mode.whatTime)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                if choice.mode == .howMuch { howMuch } else { whatTime }
            }
            .frame(minHeight: 64, alignment: .top)
        }
    }

    private var howMuch: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(Self.presets, id: \.self) { m in
                    Button { choice.minutes = m } label: {
                        Text(m == 60 ? "1h" : "\(m)m")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(choice.minutes == m ? tint.opacity(0.9) : Color.primary.opacity(0.07)))
                            .foregroundStyle(choice.minutes == m ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 6) {
                TextField("", value: $choice.minutes, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 54)
                Stepper("", value: $choice.minutes, in: 1...1440, step: 5).labelsHidden()
                Text("min").foregroundStyle(.secondary)
                Spacer()
                Text("Ends at \(Date().addingTimeInterval(choice.seconds).formatted(date: .omitted, time: .shortened))")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var whatTime: some View {
        HStack {
            DatePicker("", selection: $choice.endTime, displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.stepperField)
            Spacer()
            Text("\(TimeFormat.short(choice.seconds)) from now")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Editable, reorderable checklist

/// Click a step's text to edit it, drag the ≡ handle to reorder, ✕ to remove.
///
/// Reordering is a custom drag: the grabbed step follows the cursor, the others slide aside live,
/// and on release it snaps to the nearest slot — dragging past either end lands it first or last.
struct ChecklistEditor: View {
    @Binding var items: [ChecklistItem]
    /// Show tickable checkboxes (a running timer) or plain bullets (a timer being set up).
    var checkable = true
    var tint: Color = .accentColor

    private static let rowHeight: CGFloat = 26
    @State private var dragging: UUID?
    @State private var dragOffset: CGFloat = 0
    @State private var hoveringHandle: UUID?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let lifted = dragging == item.id
                row(item)
                    .frame(height: Self.rowHeight)
                    .padding(.horizontal, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(lifted ? 0.09 : 0))
                            .shadow(color: .black.opacity(lifted ? 0.18 : 0), radius: 4, y: 2)
                    )
                    .scaleEffect(lifted ? 1.02 : 1)
                    .offset(y: offset(for: index, item: item))
                    .zIndex(lifted ? 1 : 0)
                    // The grabbed row tracks the cursor exactly; the others glide out of its way.
                    .animation(lifted ? nil : .spring(response: 0.28, dampingFraction: 0.85), value: targetIndex)
            }
        }
        .padding(.horizontal, -4)
    }

    // MARK: Drag to reorder

    private var draggedIndex: Int? { dragging.flatMap { id in items.firstIndex { $0.id == id } } }

    /// The slot the dragged step would land in if released now.
    private var targetIndex: Int? {
        guard let from = draggedIndex else { return nil }
        let moved = Int((dragOffset / Self.rowHeight).rounded())
        return max(0, min(items.count - 1, from + moved))
    }

    private func offset(for index: Int, item: ChecklistItem) -> CGFloat {
        guard let from = draggedIndex, let to = targetIndex else { return 0 }
        if item.id == dragging { return dragOffset }
        if from < to, index > from, index <= to { return -Self.rowHeight }
        if from > to, index >= to, index < from { return Self.rowHeight }
        return 0
    }

    private func handleDrag(_ item: ChecklistItem) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if dragging == nil { dragging = item.id }
                // Keep the row within the list (plus a little give), so the ends are easy to hit.
                let index = items.firstIndex { $0.id == item.id } ?? 0
                let minY = -CGFloat(index) * Self.rowHeight - Self.rowHeight * 0.4
                let maxY = CGFloat(items.count - 1 - index) * Self.rowHeight + Self.rowHeight * 0.4
                dragOffset = min(maxY, max(minY, value.translation.height))
            }
            .onEnded { _ in
                guard let from = draggedIndex, let to = targetIndex else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    if from != to {
                        items.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
                    }
                    dragging = nil
                    dragOffset = 0
                }
            }
    }

    // MARK: Row

    private func row(_ item: ChecklistItem) -> some View {
        HStack(spacing: 7) {
            if checkable {
                Button { update(item.id) { $0.done.toggle() } } label: {
                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(item.done ? tint : .secondary)
                }
                .buttonStyle(.plain)
            } else {
                Image(systemName: "circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            TextField("Step", text: textBinding(item.id))
                .onSubmit { dropIfEmpty(item.id) }
                .textFieldStyle(.plain)
                .strikethrough(item.done)
                .foregroundStyle(item.done ? .secondary : .primary)
                .lineLimit(1)
            Button { items.removeAll { $0.id == item.id } } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Remove step")
            // A generous grab area for the handle, with an open-hand cursor.
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(hoveringHandle == item.id || dragging == item.id ? .secondary : .tertiary)
                .frame(width: 24, height: Self.rowHeight)
                .contentShape(Rectangle())
                .onHover { inside in
                    hoveringHandle = inside ? item.id : (hoveringHandle == item.id ? nil : hoveringHandle)
                    if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
                }
                .gesture(handleDrag(item))
                .help("Drag to reorder")
        }
    }

    private func textBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { items.first { $0.id == id }?.text ?? "" },
            set: { new in update(id) { $0.text = new } }
        )
    }

    private func update(_ id: UUID, _ change: (inout ChecklistItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
    }

    private func dropIfEmpty(_ id: UUID) {
        if items.first(where: { $0.id == id })?.text.trimmingCharacters(in: .whitespaces).isEmpty == true {
            items.removeAll { $0.id == id }
        }
    }
}

// MARK: - More time for a finished timer

/// The "+" on a finished bubble: pick how much longer (or until when), then go again.
final class MoreTimeEditor: NSObject, NSPopoverDelegate {
    static let shared = MoreTimeEditor()

    private var popover: NSPopover?
    private var previousApp: NSRunningApplication?

    func show(for timerID: UUID, from anchor: NSView, edge: NSRectEdge) {
        popover?.performClose(nil)
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != getpid() { previousApp = front }

        let p = NSPopover()
        p.behavior = .transient
        p.animates = true
        p.delegate = self
        let host = NSHostingController(rootView: MoreTimeView(timerID: timerID) { [weak self] in
            self?.popover?.performClose(nil)
        })
        host.sizingOptions = [.preferredContentSize]
        p.contentViewController = host
        popover = p

        NSApp.activate()
        p.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: edge)
        p.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        if NSApp.isActive, let app = previousApp, !app.isTerminated { app.activate() }
        previousApp = nil
    }
}

private struct MoreTimeView: View {
    let timerID: UUID
    let onDone: () -> Void
    @ObservedObject private var store = TimerStore.shared
    @State private var choice = DurationChoice(minutes: 5)

    private var timer: FocusTimer? { store.timers.first { $0.id == timerID } }
    private var tint: Color { timer.map { $0.theme == .grey ? .gray : $0.theme.color } ?? .accentColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("More time").font(.headline)
                Spacer()
                if let t = timer, !t.task.isEmpty {
                    Text(t.task).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            DurationPicker(choice: $choice, tint: tint)
            Button {
                store.addTime(timerID, choice.seconds)
                onDone()
            } label: {
                Text("Continue for \(TimeFormat.short(choice.seconds))").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(tint)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .padding(16)
        .frame(width: 330)
        .fixedSize(horizontal: false, vertical: true)
    }
}
