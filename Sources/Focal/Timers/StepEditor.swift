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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(timer.map { $0.task.isEmpty ? "Checklist" : $0.task } ?? "Checklist")
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if let t = timer, !t.checklist.isEmpty {
                    Text("\(t.stepsDone)/\(t.checklist.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            if let t = timer, !t.checklist.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(t.checklist) { step in
                        HStack(spacing: 7) {
                            Button { store.toggleStep(timerID, step.id) } label: {
                                Image(systemName: step.done ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(step.done ? t.theme.color : .secondary)
                            }
                            .buttonStyle(.plain)
                            Text(step.text)
                                .strikethrough(step.done)
                                .foregroundStyle(step.done ? .secondary : .primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 4)
                            Button { store.removeStep(timerID, step.id) } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove step")
                        }
                    }
                }
            }

            HStack(spacing: 7) {
                Image(systemName: "plus.circle").foregroundStyle(.secondary)
                TextField("Add a step", text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit(add)
            }

            HStack {
                Text("Return adds · Esc closes").font(.caption).foregroundStyle(.tertiary)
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
