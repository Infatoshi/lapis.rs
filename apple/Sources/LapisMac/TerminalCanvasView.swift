import AppKit
import CoreText
import LapisKit
import SwiftUI

/// Native AppKit + CoreText GPU-backed terminal canvas consuming `libghostty-vt`
/// styled `RenderFrame`s directly from `lapisd`.
public final class TerminalNSView: NSView {
    public var frameModel: RenderFrame? {
        didSet {
            if frameModel != oldValue {
                needsDisplay = true
            }
        }
    }
    public var onSendInput: ((String) -> Void)?
    public var onResizeGrid: ((UInt16, UInt16) -> Void)?

    private let fontSize: CGFloat = 13.5
    private var regularFont: NSFont
    private var boldFont: NSFont
    private var cellWidth: CGFloat = 8.0
    private var cellHeight: CGFloat = 17.0
    private let paddingX: CGFloat = 10.0
    private let paddingY: CGFloat = 8.0
    private var lastGrid: (UInt16, UInt16) = (0, 0)

    public override init(frame frameRect: NSRect) {
        self.regularFont = NSFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)
        self.boldFont = NSFont.monospacedSystemFont(ofSize: 13.5, weight: .semibold)
        super.init(frame: frameRect)
        wantsLayer = true
        measureCell()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    private func measureCell() {
        let attr: [NSAttributedString.Key: Any] = [.font: regularFont]
        let sample = NSAttributedString(string: "M", attributes: attr)
        let size = sample.size()
        cellWidth = max(6.0, ceil(size.width * 10.0) / 10.0)
        cellHeight = max(14.0, ceil(regularFont.ascender - regularFont.descender + regularFont.leading + 2.0))
    }

    public override func layout() {
        super.layout()
        let usableW = max(0, bounds.width - paddingX * 2)
        let usableH = max(0, bounds.height - paddingY * 2)
        let cols = UInt16(max(20, min(300, Int(floor(usableW / cellWidth)))))
        let rows = UInt16(max(6, min(120, Int(floor(usableH / cellHeight)))))
        if (cols, rows) != lastGrid {
            lastGrid = (cols, rows)
            onResizeGrid?(cols, rows)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.contains(.command) {
            if event.charactersIgnoringModifiers?.lowercased() == "v",
               let pasted = NSPasteboard.general.string(forType: .string)
            {
                onSendInput?(pasted)
                return
            }
            super.keyDown(with: event)
            return
        }

        if mods.contains(.control),
           let ch = event.charactersIgnoringModifiers?.lowercased().utf8.first,
           ch >= 97 && ch <= 122
        {
            let ctrlByte = UInt8(ch - 96)
            onSendInput?(String(UnicodeScalar(ctrlByte)))
            return
        }

        switch event.keyCode {
        case 36, 76: onSendInput?("\r") // Return / Enter
        case 51: onSendInput?("\u{7f}") // Backspace
        case 48: onSendInput?("\t")     // Tab
        case 53: onSendInput?("\u{1b}") // Escape
        case 123: onSendInput?("\u{1b}[D") // Left
        case 124: onSendInput?("\u{1b}[C") // Right
        case 125: onSendInput?("\u{1b}[B") // Down
        case 126: onSendInput?("\u{1b}[A") // Up
        default:
            if let chars = event.characters, !chars.isEmpty {
                onSendInput?(chars)
            }
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let bgRGB = frameModel?.defaultBg ?? 0x111214
        ctx.setFillColor(cgColor(bgRGB))
        ctx.fill(bounds)

        guard let frame = frameModel else { return }
        let baselineOffset = ceil(regularFont.ascender)

        for (rowIdx, runs) in frame.lines.enumerated() {
            let y = paddingY + CGFloat(rowIdx) * cellHeight
            if y > dirtyRect.maxY || (y + cellHeight) < dirtyRect.minY {
                continue
            }
            var col = 0
            for run in runs {
                let charCount = run.text.count
                let runX = paddingX + CGFloat(col) * cellWidth
                let runW = CGFloat(charCount) * cellWidth

                if run.bg != bgRGB {
                    ctx.setFillColor(cgColor(run.bg))
                    ctx.fill(CGRect(x: runX, y: y, width: runW, height: cellHeight))
                }

                let trimmed = run.text.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    let font = run.isBold ? boldFont : regularFont
                    var fgColor = nsColor(run.fg)
                    if run.isFaint {
                        fgColor = fgColor.withAlphaComponent(0.55)
                    }
                    var attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: fgColor,
                    ]
                    if run.isUnderline {
                        attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    }
                    let attributed = NSAttributedString(string: run.text, attributes: attrs)
                    let line = CTLineCreateWithAttributedString(attributed)
                    ctx.saveGState()
                    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                    ctx.textPosition = CGPoint(x: runX, y: y + baselineOffset)
                    CTLineDraw(line, ctx)
                    ctx.restoreGState()
                }
                col += charCount
            }
        }

        if frame.cursorVisible {
            let cx = paddingX + CGFloat(frame.cursorCol) * cellWidth
            let cy = paddingY + CGFloat(frame.cursorRow) * cellHeight
            ctx.setFillColor(NSColor(calibratedWhite: 0.9, alpha: 0.75).cgColor)
            ctx.fill(CGRect(x: cx, y: cy, width: max(2.0, cellWidth * 0.22), height: cellHeight))
        }
    }

    private func nsColor(_ rgb: UInt32) -> NSColor {
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    private func cgColor(_ rgb: UInt32) -> CGColor {
        nsColor(rgb).cgColor
    }
}

struct TerminalCanvasView: NSViewRepresentable {
    let frameModel: RenderFrame?
    let onSendInput: (String) -> Void
    let onResizeGrid: (UInt16, UInt16) -> Void

    func makeNSView(context: Context) -> TerminalNSView {
        let view = TerminalNSView(frame: .zero)
        view.onSendInput = onSendInput
        view.onResizeGrid = onResizeGrid
        view.frameModel = frameModel
        return view
    }

    func updateNSView(_ nsView: TerminalNSView, context: Context) {
        nsView.onSendInput = onSendInput
        nsView.onResizeGrid = onResizeGrid
        nsView.frameModel = frameModel
    }
}
