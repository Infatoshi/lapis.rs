import AppKit
import LapisKit
import SwiftUI

// MARK: - Frameless Window Chrome Configurator

struct WindowChromeConfigurator: NSViewRepresentable {
    let isLight: Bool
    let panelColor: Color

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            configure(view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            configure(nsView.window)
        }
    }

    @MainActor
    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isOpaque = true
        window.backgroundColor = NSColor(panelColor)
        window.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
        window.isMovableByWindowBackground = false
        window.toolbar = nil
        QuietScrollbarsStyler.apply(in: window, isLight: isLight)
    }
}

struct WindowDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> DragNSView {
        DragNSView(frame: .zero)
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}

    final class DragNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}


// MARK: - Subtle Real-Lapis Resize Barrier (8px hit target, 2px hover accent, double-click auto reset)

struct DraggableBarrier: View {
    let onDragStart: () -> Void
    let onDragDelta: (CGFloat) -> Void
    let onDragEnd: () -> Void
    let onDoubleClickReset: () -> Void

    @State private var hovered = false
    @State private var dragging = false

    var body: some View {
        ZStack {
            Color.clear
                .frame(width: 8)
                .contentShape(Rectangle())
            if hovered || dragging {
                RoundedRectangle(cornerRadius: 1)
                    .fill(LapisTheme.accent.opacity(dragging ? 0.78 : 0.52))
                    .frame(width: 2)
                    .padding(.vertical, 14)
            }
        }
        .frame(width: 8)
        .zIndex(10)
        .onHover { isOver in
            hovered = isOver
            if isOver {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .onTapGesture(count: 2) {
            onDoubleClickReset()
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if !dragging {
                        dragging = true
                        onDragStart()
                    }
                    onDragDelta(value.translation.width)
                }
                .onEnded { _ in
                    dragging = false
                    onDragEnd()
                }
        )
    }
}
