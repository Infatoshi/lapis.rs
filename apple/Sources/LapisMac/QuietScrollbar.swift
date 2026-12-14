import AppKit
import SwiftUI

/// Minimal floating overlay scroller with a transparent track and thin capsule thumb.
/// Forces overlay presentation even when macOS switches to legacy scrollbars for a connected mouse.
@MainActor
final class QuietScroller: NSScroller {
    var isLightTheme: Bool = false {
        didSet {
            if oldValue != isLightTheme {
                needsDisplay = true
            }
        }
    }

    private var isHovered = false
    private var isDragging = false
    private var isScrolling = false

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        let notifications = NotificationCenter.default
        notifications.removeObserver(self, name: NSScrollView.willStartLiveScrollNotification, object: nil)
        notifications.removeObserver(self, name: NSScrollView.didEndLiveScrollNotification, object: nil)
        isScrolling = false
        guard let scroll = enclosingScrollView else { return }
        for name in [NSScrollView.willStartLiveScrollNotification, NSScrollView.didEndLiveScrollNotification] {
            notifications.addObserver(self, selector: #selector(liveScrollChanged(_:)), name: name, object: scroll)
        }
    }

    @objc private func liveScrollChanged(_ notification: Notification) {
        isScrolling = notification.name == NSScrollView.willStartLiveScrollNotification
        needsDisplay = true
    }

    private var hoverArea: NSTrackingArea?

    override class var isCompatibleWithOverlayScrollers: Bool {
        true
    }

    override class func scrollerWidth(
        for controlSize: NSControl.ControlSize,
        scrollerStyle: NSScroller.Style
    ) -> CGFloat {
        10
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea {
            removeTrackingArea(hoverArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        needsDisplay = true
        super.mouseDown(with: event)
        isDragging = false
        needsDisplay = true
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        // Transparent track: never paint a legacy gutter or slot border.
    }

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard knob.width > 0, knob.height > 0 else { return }

        let active = isHovered || isDragging
        let thickness: CGFloat = active ? 5 : (isScrolling ? 3.5 : 2.5)
        let isVertical = bounds.height >= bounds.width

        let pill: NSRect
        if isVertical {
            let padY: CGFloat = knob.height > 24 ? 2 : 0
            let h = max(min(18, knob.height), knob.height - padY * 2)
            let x = knob.maxX - thickness - 2
            pill = NSRect(x: x, y: knob.minY + padY, width: thickness, height: h)
        } else {
            let padX: CGFloat = knob.width > 24 ? 2 : 0
            let w = max(min(18, knob.width), knob.width - padX * 2)
            let y = knob.maxY - thickness - 2
            pill = NSRect(x: knob.minX + padX, y: y, width: w, height: thickness)
        }

        let alpha: CGFloat = active ? 0.55 : (isScrolling ? 0.34 : 0.085)
        NSColor(LapisTheme.textSecondary).withAlphaComponent(alpha).setFill()
        NSBezierPath(
            roundedRect: pill,
            xRadius: thickness / 2,
            yRadius: thickness / 2
        ).fill()
    }
}

@MainActor
enum QuietScrollbarsStyler {
    private static var styleObserver: NSObjectProtocol?

    static func installPreferredStyleObserver() {
        guard styleObserver == nil else { return }
        styleObserver = NotificationCenter.default.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                let isLight = LapisTheme.isLight
                for window in NSApp.windows {
                    apply(in: window, isLight: isLight)
                }
            }
        }
    }

    static func apply(in window: NSWindow, isLight: Bool) {
        installPreferredStyleObserver()
        guard let root = window.contentView else { return }
        applyRecursive(in: root, isLight: isLight)
    }

    static func apply(to scrollView: NSScrollView, isLight: Bool) {
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        if !scrollView.autohidesScrollers {
            scrollView.autohidesScrollers = true
        }
        scrollView.scrollerKnobStyle = isLight ? .dark : .light

        if scrollView.hasVerticalScroller {
            if let existing = scrollView.verticalScroller as? QuietScroller {
                existing.isLightTheme = isLight
            } else {
                let scroller = QuietScroller(frame: scrollView.verticalScroller?.frame ?? .zero)
                scroller.isLightTheme = isLight
                scrollView.verticalScroller = scroller
            }
        }

        if scrollView.hasHorizontalScroller {
            if let existing = scrollView.horizontalScroller as? QuietScroller {
                existing.isLightTheme = isLight
            } else {
                let scroller = QuietScroller(frame: scrollView.horizontalScroller?.frame ?? .zero)
                scroller.isLightTheme = isLight
                scrollView.horizontalScroller = scroller
            }
        }
    }

    private static func applyRecursive(in view: NSView, isLight: Bool) {
        if let scrollView = view as? NSScrollView {
            apply(to: scrollView, isLight: isLight)
        }
        for subview in view.subviews {
            applyRecursive(in: subview, isLight: isLight)
        }
    }
}

private struct EnclosingScrollViewStyler: NSViewRepresentable {
    let isLight: Bool

    final class Coordinator {
        var lastAppliedLight: Bool?
        weak var lastStyledScrollView: NSScrollView?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        let coord = context.coordinator
        let light = isLight
        DispatchQueue.main.async {
            style(from: view, isLight: light, coordinator: coord)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let coord = context.coordinator
        if coord.lastAppliedLight == isLight && coord.lastStyledScrollView != nil {
            return
        }
        let light = isLight
        DispatchQueue.main.async {
            style(from: nsView, isLight: light, coordinator: coord)
        }
    }

    @MainActor
    private func style(from view: NSView, isLight: Bool, coordinator: Coordinator) {
        QuietScrollbarsStyler.installPreferredStyleObserver()
        if let scrollView = view.enclosingScrollView {
            QuietScrollbarsStyler.apply(to: scrollView, isLight: isLight)
            coordinator.lastStyledScrollView = scrollView
            coordinator.lastAppliedLight = isLight
        } else if let window = view.window {
            QuietScrollbarsStyler.apply(in: window, isLight: isLight)
            coordinator.lastAppliedLight = isLight
        }
    }
}

extension View {
    /// Scroll just enough to keep the keyboard selection visible, including the initial item.
    func revealSelection<ID: Hashable>(_ selection: ID) -> some View {
        ScrollViewReader { proxy in
            self.onChange(of: selection, initial: true) { _, id in
                proxy.scrollTo(id)
            }
        }
    }

    /// Forces the enclosing SwiftUI ScrollView to use Lapis's ultra-thin transparent-track overlay scrollbar.
    func quietScrollbars() -> some View {
        background(EnclosingScrollViewStyler(isLight: LapisTheme.isLight))
    }
}
