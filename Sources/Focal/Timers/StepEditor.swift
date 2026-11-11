import AppKit
import SwiftUI

/// A small popover off a timer bubble for adding (and tidying) checklist steps.
final class StepEditor: NSObject, NSPopoverDelegate {
    static let shared = StepEditor()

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
        let host = NSHostingController(rootView: StepEditorView(timerID: timerID) { [weak self] in
            self?.popover?.performClose(nil)
        })
        host.sizingOptions = [.preferredContentSize]
        p.contentViewController = host
        popover = p

        // Typing needs keyboard focus, which means briefly becoming the active app.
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

private struct StepEditorView: View {
    let timerID: UUID
    let onDone: () -> Void
    @ObservedObject private var store = TimerStore.shared
    @State private var text = ""
    @FocusState private var focused: Bool

    private var timer: FocusTimer? { store.timers.first { $0.id == timerID } }

    private var checklist: Binding<[ChecklistItem]> {
        Binding(get: { timer?.checklist ?? [] }, set: { store.setChecklist(timerID, $0) })
    }

    /// The timer's name ("What are you working on?"), editable right here.
    private var name: Binding<String> {
        Binding(get: { timer?.task ?? "" }, set: { store.setTask(timerID, $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                // Click the title to rename the timer; long names wrap rather than being cut off.
                TextField("Name this timer", text: name, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.headline)
                    .lineLimit(1...4)
                    .help("Click to rename")
                Spacer(minLength: 8)
                if let t = timer, !t.checklist.isEmpty {
                    Text("\(t.stepsDone)/\(t.checklist.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            if let t = timer, !t.checklist.isEmpty {
                ChecklistEditor(items: checklist, checkable: true, tint: t.theme == .grey ? .gray : t.theme.color)
            }

            HStack(spacing: 7) {
                Image(systemName: "plus.circle").foregroundStyle(.secondary)
                TextField("Add a step", text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit(add)
            }

            HStack {
                Text("Click to edit · drag ≡ to reorder").font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Button("Done") {
                    add()
                    onDone()
                }
            }
        }
        .font(.callout)
        .padding(14)
        .frame(width: 280)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func add() {
        store.addStep(timerID, text)
        text = ""
        DispatchQueue.main.async { focused = true }
    }
}
