import AppKit
import SwiftUI

extension NewAgentLauncher {
    func selectHarness(_ id: String) {
        if harness.id != id {
            modelID = ""
            effortOverride = nil
        }
        harnessID = id
    }

    func advance() {
        configuring = true
        focus(model == nil ? .directory : .model)
    }

    func back() {
        editing = false
        configuring = false
    }

    func focus(_ item: Row, edit: Bool = false) {
        row = item
        editing = edit
    }

    func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        let code = event.keyCode
        let enter = code == 36 || code == 76
        if flags == .command {
            if key == "t" {
                if !event.isARepeat { closeModal() }
                return nil
            }
            if enter {
                if !event.isARepeat { launch() }
                return nil
            }
            if key == "o", configuring, row == .directory {
                browse()
                return nil
            }
        }
        if editing, let field = event.window?.firstResponder as? NSTextView, field.hasMarkedText() {
            return event
        }
        guard flags.subtracting(.shift).isEmpty else {
            return editing || flags.contains(.command) ? event : nil
        }
        if code == 53 {
            if editing { editing = false } else { closeModal() }
            return nil
        }
        if code == 48 {
            let step = flags.contains(.shift) ? -1 : 1
            if configuring {
                focus(next(in: rows, from: row, by: step))
            } else if machines.count > 1 {
                machine = next(in: machines, from: machine, by: step)
            } else {
                stepHarness(step)
            }
            return nil
        }
        if enter {
            if event.isARepeat { return nil }
            if editing {
                editing = false
            } else if configuring {
                launch()
            } else {
                advance()
            }
            return nil
        }
        if editing { return event }

        let step = code == 126 || code == 123 ? -1 : 1
        switch code {
        case 51:
            if configuring { back() } else { closeModal() }
        case 125, 126:
            if !configuring {
                stepHarness(step)
            } else if row == .model, let model {
                modelID = next(in: harness.models.map(\.id), from: model.id, by: step)
            } else {
                focus(next(in: rows, from: row, by: step))
            }
        case 123, 124:
            if configuring {
                stepValue(step)
            } else if machines.count > 1 {
                machine = next(in: machines, from: machine, by: step)
            } else if step > 0 {
                advance()
            }
        default:
            if configuring, key == "e" || key == "/" || key == " ",
               row == .directory || row == .category || row == .title {
                editing = true
            }
        }
        // Unassigned keystrokes belong to this overlay, never the prompt below.
        return nil
    }

    private func next<T: Equatable>(in values: [T], from current: T, by step: Int) -> T {
        guard !values.isEmpty else { return current }
        let index = values.firstIndex(of: current) ?? (step > 0 ? -1 : 0)
        return values[(index + step + values.count) % values.count]
    }

    private func stepHarness(_ step: Int) {
        selectHarness(next(in: harnesses.map(\.id), from: harness.id, by: step))
    }

    private func stepValue(_ step: Int) {
        switch row {
        case .model:
            guard let levels = model?.efforts, let index = levels.firstIndex(of: effort) else { return }
            if index + step < 0 {
                back()
            } else if levels.indices.contains(index + step) {
                effortOverride = levels[index + step]
            }
        case .mode:
            mode = next(in: Self.modes.map(\.0), from: mode, by: step)
        case .directory:
            directory = next(in: folders, from: directory, by: step)
        case .category:
            category = next(in: categories, from: category, by: step)
        case .title:
            if step < 0 { back() } else { editing = true }
        }
    }
}

/// Observe only the hosting window. In particular, the folder panel owns its own keys.
struct NewChatKeys: NSViewRepresentable {
    let handler: (NSEvent) -> NSEvent?

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) {
        view.handler = handler
    }

    static func dismantleNSView(_ view: KeyView, coordinator: ()) {
        view.stop()
    }

    final class KeyView: NSView {
        var handler: ((NSEvent) -> NSEvent?)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            window.makeFirstResponder(nil)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      let handler = self.handler else { return event }
                return handler(event)
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
