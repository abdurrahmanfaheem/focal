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
    /// Text on a control filled with the tint.
    var onTint: Color = .white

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
                            .foregroundStyle(choice.minutes == m ? onTint : Color.primary)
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
/// Sub-steps: Tab / Shift-Tab while editing a step indents / outdents it (with its own sub-steps),
/// or drag the ≡ handle right / left. Dragging a step up or down carries its sub-steps along; the
/// rest slide aside live and it snaps to the nearest slot on release.
struct ChecklistEditor: View {
    @Binding var items: [ChecklistItem]
    /// Show tickable checkboxes (a running timer) or plain bullets (a timer being set up).
    var checkable = true
    var tint: Color = .accentColor

    static let rowHeight: CGFloat = 26
    static let indentWidth: CGFloat = 18
    @State private var dragging: UUID?
    @State private var dragOffset: CGSize = .zero
    @State private var hoveringHandle: UUID?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let lifted = block?.contains(index) == true
                row(item)
                    .padding(.leading, CGFloat(item.indent) * Self.indentWidth)
                    .frame(height: Self.rowHeight)
                    .padding(.horizontal, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(lifted ? 0.09 : 0))
                            .shadow(color: .black.opacity(lifted ? 0.18 : 0), radius: 4, y: 2)
                    )
                    .offset(x: lifted ? CGFloat(indentDelta) * Self.indentWidth : 0,
                            y: offset(for: index))
                    .zIndex(lifted ? 1 : 0)
                    // The grabbed step tracks the cursor exactly; the others glide out of its way.
                    .animation(lifted ? .spring(response: 0.2, dampingFraction: 0.9) : .spring(response: 0.28, dampingFraction: 0.85),
                               value: lifted ? indentDelta : (insertion ?? -1))
            }
        }
        .padding(.horizontal, -4)
    }

    // MARK: Drag to reorder / re-nest

    /// The rows being dragged: the grabbed step plus its sub-steps.
    private var block: Range<Int>? {
        guard let id = dragging, let i = items.firstIndex(where: { $0.id == id }) else { return nil }
        return i..<items.subtreeEnd(i)
    }

    /// Where the block would be inserted among the remaining rows if released now.
    private var insertion: Int? {
        guard let block else { return nil }
        let others = items.count - block.count
        return max(0, min(others, block.lowerBound + Int((dragOffset.height / Self.rowHeight).rounded())))
    }

    /// Dragging the handle sideways indents (→) or outdents (←), a level per notch.
    private var indentDelta: Int {
        guard dragging != nil else { return 0 }
        return max(-ChecklistItem.maxIndent, min(ChecklistItem.maxIndent, Int((dragOffset.width / 26).rounded())))
    }

    private func offset(for index: Int) -> CGFloat {
        guard let block, let insertion else { return 0 }
        if block.contains(index) { return dragOffset.height }
        // Position among the rows that aren't moving, then where it sits with the gap opened up.
        let other = index < block.lowerBound ? index : index - block.count
        let shown = other < insertion ? other : other + block.count
        return CGFloat(shown - index) * Self.rowHeight
    }

    private func handleDrag(_ item: ChecklistItem) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if dragging == nil { dragging = item.id }
                guard let block else { return }
                // Keep it within the list (plus a little give) so both ends are easy to reach.
                let minY = -CGFloat(block.lowerBound) * Self.rowHeight - Self.rowHeight * 0.4
                let maxY = CGFloat(items.count - block.upperBound) * Self.rowHeight + Self.rowHeight * 0.4
                dragOffset = CGSize(width: value.translation.width,
                                    height: min(maxY, max(minY, value.translation.height)))
            }
            .onEnded { _ in
                guard let block, let insertion else { return }
                let delta = indentDelta
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    var moved = Array(items[block])
                    var rest = items
                    rest.removeSubrange(block)
                    for k in moved.indices { moved[k].indent += delta }
                    rest.insert(contentsOf: moved, at: insertion)
                    items = rest.normalized()
                    dragging = nil
                    dragOffset = .zero
                }
            }
    }

    // MARK: Row

    private func row(_ item: ChecklistItem) -> some View {
        HStack(spacing: 7) {
            if checkable {
                Button { items.toggle(item.id) } label: {
                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(item.done ? tint : .secondary)
                }
                .buttonStyle(.plain)
            } else {
                Image(systemName: item.indent > 0 ? "circle.fill" : "circle")
                    .font(.system(size: item.indent > 0 ? 6 : 11))
                    .frame(width: 11)
                    .foregroundStyle(.secondary)
            }
            TextField("Step", text: textBinding(item.id))
                .onSubmit { dropIfEmpty(item.id) }
                // Tab / Shift-Tab: make this a sub-step of the one above, or move it back out.
                .onKeyPress(phases: .down) { press in
                    if press.key == .tab {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) {
                            items.shift(item.id, by: press.modifiers.contains(.shift) ? -1 : 1)
                        }
                        return .handled
                    }
                    if press.characters == "\u{19}" {          // Shift-Tab arrives as "back-tab"
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) { items.shift(item.id, by: -1) }
                        return .handled
                    }
                    return .ignored
                }
                .textFieldStyle(.plain)
                .strikethrough(item.done)
                .foregroundStyle(item.done ? .secondary : .primary)
                .lineLimit(1)
            Button { items.removeAll { $0.id == item.id }; items = items.normalized() } label: {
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
                .help("Drag up/down to reorder · right/left to make it a sub-step")
        }
    }

    private func textBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { items.first { $0.id == id }?.text ?? "" },
            set: { new in
                guard let i = items.firstIndex(where: { $0.id == id }) else { return }
                items[i].text = new
            }
        )
    }

    private func dropIfEmpty(_ id: UUID) {
        if items.first(where: { $0.id == id })?.text.trimmingCharacters(in: .whitespaces).isEmpty == true {
            items.removeAll { $0.id == id }
            items = items.normalized()
        }
    }
}

/// The "Add a step" field. Return adds the step; Tab / Shift-Tab set how deep the new step will sit.
struct NewStepField: View {
    @Binding var text: String
    @Binding var indent: Int
    /// The step it would follow (limits how deep it can go).
    let previous: ChecklistItem?
    var placeholder = "Add a step"
    var focus: FocusState<Bool>.Binding
    let onAdd: () -> Void

    private var maxIndent: Int { previous.map { min(ChecklistItem.maxIndent, $0.indent + 1) } ?? 0 }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: indent > 0 ? "arrow.turn.down.right" : "plus.circle")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 13)
            TextField(indent > 0 ? "Add a sub-step" : placeholder, text: $text)
                .textFieldStyle(.plain)
                .focused(focus)
                .onSubmit(onAdd)
                .onKeyPress(phases: .down) { press in
                    if press.key == .tab {
                        let next = indent + (press.modifiers.contains(.shift) ? -1 : 1)
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) { indent = max(0, min(maxIndent, next)) }
                        return .handled
                    }
                    if press.characters == "\u{19}" {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) { indent = max(0, indent - 1) }
                        return .handled
                    }
                    return .ignored
                }
        }
        .padding(.leading, CGFloat(min(indent, maxIndent)) * ChecklistEditor.indentWidth)
        .onChange(of: previous?.indent) { _, _ in indent = min(indent, maxIndent) }
        .help("Tab: make it a sub-step · Shift-Tab: move it back out")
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
            DurationPicker(choice: $choice, tint: tint, onTint: timer?.theme.onColor ?? .white)
            Button {
                store.addTime(timerID, choice.seconds)
                onDone()
            } label: {
                Text("Continue for \(TimeFormat.short(choice.seconds))")
                    .foregroundStyle(timer?.theme.onColor ?? .white)
                    .frame(maxWidth: .infinity)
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
