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
                resetCursorBlink()
                recomputeFindMatches(notify: true)
                needsDisplay = true
            }
        }
    }
    public var fontFamily: String = "SF Mono" {
        didSet {
            applyFontIfNeeded()
        }
    }
    public var fontSize: CGFloat = 14.0 {
        didSet {
            applyFontIfNeeded()
        }
    }
    public var findQuery: String = "" {
        didSet {
            if findQuery != oldValue {
                recomputeFindMatches(notify: true)
                needsDisplay = true
            }
        }
    }
    public var activeMatchIndex: Int = 0 {
        didSet {
            if activeMatchIndex != oldValue {
                needsDisplay = true
            }
        }
    }
    public var onMatchCountChange: ((Int) -> Void)?
    public var onActivate: (() -> Void)?
    public var onSendInput: ((String) -> Void)?
    public var onResizeGrid: ((UInt16, UInt16) -> Void)?
    public var onScrollWheel: ((Int32) -> Void)?

    private struct CellPos: Equatable, Comparable {
        var col: Int
        var row: Int

        static func < (lhs: CellPos, rhs: CellPos) -> Bool {
            if lhs.row != rhs.row { return lhs.row < rhs.row }
            return lhs.col < rhs.col
        }
    }

    private struct FindMatch: Equatable {
        let row: Int
        let startCol: Int
        let length: Int
    }

    private struct StyleKey: Hashable {
        let fg: UInt32
        let flags: UInt8
    }

    private struct LineCacheKey: Hashable {
        let text: String
        let fg: UInt32
        let flags: UInt8
    }

    private var appliedFontFamily: String = "SF Mono"
    private var appliedFontSize: CGFloat = 14.0
    private let defaultCanvasBgRGB: UInt32 = 0x0B0E14
    private var regularFont: NSFont
    private var boldFont: NSFont
    private var italicFont: NSFont
    private var boldItalicFont: NSFont
    private var cellWidth: CGFloat = 8.0
    private var cellHeight: CGFloat = 17.0
    private let paddingX: CGFloat = 10.0
    private let paddingY: CGFloat = 8.0
    private var lastGrid: (UInt16, UInt16) = (0, 0)

    // Scrollback accumulation
    private var scrollAccumulator: CGFloat = 0
    private var scrollbackPillRect: CGRect = .zero

    // Selection state
    private var selectionAnchor: CellPos?
    private var selectionHead: CellPos?
    private var isDraggingSelection = false
    private var hasCommittedSelection = false

    // Find highlights state
    private var findMatches: [FindMatch] = []
    private var lastNotifiedMatchCount: Int = -1

    // Cursor blink state
    private var cursorBlinkOn = true
    private var isFocused = false
    private var blinkTimer: Timer?

    // Rendering caches
    private var styleCache: [StyleKey: [NSAttributedString.Key: Any]] = [:]
    private var ctLineCache: [LineCacheKey: CTLine] = [:]
    private var nsColorCache: [UInt32: NSColor] = [:]
    private var cgColorCache: [UInt32: CGColor] = [:]
    private var pillAttrCache: [NSAttributedString.Key: Any]?

    private static let selectionFillColor = NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.28).cgColor
    private static let findMatchFillColor = NSColor(srgbRed: 235.0 / 255.0, green: 179.0 / 255.0, blue: 8.0 / 255.0, alpha: 0.25).cgColor
    private static let findActiveMatchFillColor = NSColor(srgbRed: 217.0 / 255.0, green: 119.0 / 255.0, blue: 87.0 / 255.0, alpha: 0.55).cgColor

    public override init(frame frameRect: NSRect) {
        let fonts = Self.resolveFonts(family: "SF Mono", size: 14.0)
        self.regularFont = fonts.regular
        self.boldFont = fonts.bold
        self.italicFont = fonts.italic
        self.boldItalicFont = fonts.boldItalic
        super.init(frame: frameRect)
        wantsLayer = true
        clipsToBounds = true
        registerForDraggedTypes([.fileURL])
        measureCell()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            stopBlinkTimer()
        }
    }

    public override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            isFocused = true
            cursorBlinkOn = true
            startBlinkTimer()
            needsDisplay = true
        }
        return accepted
    }

    public override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            isFocused = false
            stopBlinkTimer()
            cursorBlinkOn = true
            needsDisplay = true
        }
        return resigned
    }

    private static func makeItalicVariant(of base: NSFont) -> NSFont {
        let desc = base.fontDescriptor.withSymbolicTraits(base.fontDescriptor.symbolicTraits.union(.italic))
        return NSFont(descriptor: desc, size: base.pointSize) ?? base
    }

    private static func resolveFonts(
        family: String,
        size: CGFloat
    ) -> (regular: NSFont, bold: NSFont, italic: NSFont, boldItalic: NSFont) {
        let clampedSize = min(32.0, max(10.0, size))
        let trimmed = family.trimmingCharacters(in: .whitespacesAndNewlines)
        let regular: NSFont
        let bold: NSFont

        if trimmed.isEmpty || trimmed.caseInsensitiveCompare("SF Mono") == .orderedSame {
            regular = NSFont.monospacedSystemFont(ofSize: clampedSize, weight: .regular)
            bold = NSFont.monospacedSystemFont(ofSize: clampedSize, weight: .semibold)
        } else if let customRegular = NSFontManager.shared.font(withFamily: trimmed, traits: [], weight: 5, size: clampedSize)
            ?? NSFont(name: trimmed, size: clampedSize)
        {
            regular = customRegular
            let convertedBold = NSFontManager.shared.convert(customRegular, toHaveTrait: .boldFontMask)
            if convertedBold.fontDescriptor.symbolicTraits.contains(.bold) {
                bold = convertedBold
            } else if let familyBold = NSFontManager.shared.font(withFamily: trimmed, traits: .boldFontMask, weight: 9, size: clampedSize) {
                bold = familyBold
            } else {
                bold = customRegular
            }
        } else {
            regular = NSFont.monospacedSystemFont(ofSize: clampedSize, weight: .regular)
            bold = NSFont.monospacedSystemFont(ofSize: clampedSize, weight: .semibold)
        }

        let italic = makeItalicVariant(of: regular)
        let boldItalic = makeItalicVariant(of: bold)
        return (regular, bold, italic, boldItalic)
    }

    private func applyFontIfNeeded() {
        let clampedSize = min(32.0, max(10.0, fontSize))
        let trimmed = fontFamily.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedFamily = trimmed.isEmpty ? "SF Mono" : trimmed
        guard normalizedFamily != appliedFontFamily || abs(clampedSize - appliedFontSize) > 0.01 else {
            return
        }
        appliedFontFamily = normalizedFamily
        appliedFontSize = clampedSize
        let fonts = Self.resolveFonts(family: normalizedFamily, size: clampedSize)
        regularFont = fonts.regular
        boldFont = fonts.bold
        italicFont = fonts.italic
        boldItalicFont = fonts.boldItalic
        ctLineCache.removeAll(keepingCapacity: true)
        styleCache.removeAll(keepingCapacity: true)
        measureCell()
        needsLayout = true
        layout()
        needsDisplay = true
    }

    private func measureCell() {
        let attr: [NSAttributedString.Key: Any] = [.font: regularFont]
        let sample = NSAttributedString(string: "M", attributes: attr)
        let size = sample.size()
        cellWidth = max(6.0, ceil(size.width * 10.0) / 10.0)
        cellHeight = max(14.0, ceil(regularFont.ascender - regularFont.descender + regularFont.leading + 2.0))
    }

    public override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let usableW = max(0, bounds.width - paddingX * 2)
        let usableH = max(0, bounds.height - paddingY * 2)
        let cols = UInt16(max(20, min(300, Int(floor(usableW / cellWidth)))))
        let rows = UInt16(max(6, min(120, Int(floor(usableH / cellHeight)))))
        if (cols, rows) != lastGrid {
            lastGrid = (cols, rows)
            clearSelection()
            DispatchQueue.main.async { [weak self] in
                self?.onResizeGrid?(cols, rows)
            }
        }
    }

    // MARK: - Find Highlights

    private func recomputeFindMatches(notify: Bool) {
        let query = findQuery
        guard !query.isEmpty, let frame = frameModel else {
            findMatches = []
            if notify && lastNotifiedMatchCount != 0 {
                lastNotifiedMatchCount = 0
                DispatchQueue.main.async { [weak self] in
                    self?.onMatchCountChange?(0)
                }
            }
            return
        }

        var matches: [FindMatch] = []
        for (rowIdx, runs) in frame.lines.enumerated() {
            let rowText = runs.map(\.text).joined()
            guard !rowText.isEmpty else { continue }
            var searchStart = rowText.startIndex
            while searchStart < rowText.endIndex,
                  let range = rowText.range(of: query, options: .caseInsensitive, range: searchStart ..< rowText.endIndex)
            {
                let startCol = rowText.distance(from: rowText.startIndex, to: range.lowerBound)
                let length = rowText.distance(from: range.lowerBound, to: range.upperBound)
                if length > 0 {
                    matches.append(FindMatch(row: rowIdx, startCol: startCol, length: length))
                }
                searchStart = range.upperBound > searchStart ? range.upperBound : rowText.index(after: searchStart)
            }
        }

        findMatches = matches
        let count = matches.count
        if notify && count != lastNotifiedMatchCount {
            lastNotifiedMatchCount = count
            DispatchQueue.main.async { [weak self] in
                self?.onMatchCountChange?(count)
            }
        }
    }

    // MARK: - Cursor Blink

    private func startBlinkTimer() {
        stopBlinkTimer()
        let timer = Timer(timeInterval: 0.55, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isFocused else { return }
                self.cursorBlinkOn.toggle()
                self.needsDisplay = true
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        blinkTimer = timer
    }

    private func stopBlinkTimer() {
        blinkTimer?.invalidate()
        blinkTimer = nil
    }

    private func resetCursorBlink() {
        cursorBlinkOn = true
        if isFocused {
            startBlinkTimer()
        }
    }

    // MARK: - Mouse Selection, Cmd+Click Links & Scrollback

    public override func scrollWheel(with event: NSEvent) {
        let deltaY = event.hasPreciseScrollingDeltas
            ? event.scrollingDeltaY
            : event.scrollingDeltaY * cellHeight

        // On macOS, positive scrollingDeltaY scrolls up into history;
        // onScrollWheel expects negative line deltas to scroll up and positive to scroll down.
        scrollAccumulator -= deltaY

        let step = max(12.0, cellHeight)
        let lines = Int32(scrollAccumulator / step)
        if lines != 0 {
            scrollAccumulator -= CGFloat(lines) * step
            onScrollWheel?(lines)
        }

        if event.phase == .ended || event.phase == .cancelled {
            scrollAccumulator = 0
        }
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onActivate?()
        let point = convert(event.locationInWindow, from: nil)

        if !scrollbackPillRect.isEmpty, scrollbackPillRect.contains(point), let frame = frameModel {
            let delta = Int32(clamping: frame.scrollTotal &- frame.scrollOffset)
            onScrollWheel?(max(delta, 100_000))
            return
        }

        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.contains(.command), event.clickCount == 1 {
            if let pos = cellPos(for: point), openTokenIfLinkOrPath(at: pos) {
                return
            }
        }

        guard let pos = cellPos(for: point), let frame = frameModel else {
            clearSelection()
            return
        }

        if event.clickCount == 3 {
            let maxCol = max(0, Int(frame.cols) - 1)
            selectionAnchor = CellPos(col: 0, row: pos.row)
            selectionHead = CellPos(col: maxCol, row: pos.row)
            isDraggingSelection = false
            hasCommittedSelection = true
            needsDisplay = true
        } else if event.clickCount == 2 {
            selectWord(at: pos, in: frame)
            isDraggingSelection = false
            hasCommittedSelection = true
            needsDisplay = true
        } else {
            selectionAnchor = pos
            selectionHead = pos
            isDraggingSelection = false
            hasCommittedSelection = false
            needsDisplay = true
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let pos = cellPos(for: point) else { return }
        if selectionAnchor == nil {
            selectionAnchor = pos
        }
        if pos != selectionHead || isDraggingSelection {
            isDraggingSelection = true
            hasCommittedSelection = true
            selectionHead = pos
            needsDisplay = true
        }
    }

    public override func mouseUp(with event: NSEvent) {
        if !hasCommittedSelection {
            clearSelection()
        }
        isDraggingSelection = false
    }

    private func cellPos(for point: NSPoint) -> CellPos? {
        guard let frame = frameModel else { return nil }
        let maxRow = max(0, min(Int(frame.rows), frame.lines.count) - 1)
        let maxCol = max(0, Int(frame.cols) - 1)
        let row = max(0, min(maxRow, Int(floor((point.y - paddingY) / cellHeight))))
        let col = max(0, min(maxCol, Int(floor((point.x - paddingX) / cellWidth))))
        return CellPos(col: col, row: row)
    }

    private func normalizedSelection() -> (start: CellPos, end: CellPos)? {
        guard hasCommittedSelection, let a = selectionAnchor, let b = selectionHead else { return nil }
        return a <= b ? (a, b) : (b, a)
    }

    private var hasActiveSelection: Bool {
        hasCommittedSelection && selectionAnchor != nil && selectionHead != nil
    }

    private func clearSelection() {
        if selectionAnchor != nil || selectionHead != nil || hasCommittedSelection {
            selectionAnchor = nil
            selectionHead = nil
            isDraggingSelection = false
            hasCommittedSelection = false
            needsDisplay = true
        }
    }

    private func rowCharacters(at rowIdx: Int, in frame: RenderFrame) -> [Character] {
        guard rowIdx >= 0 && rowIdx < frame.lines.count else { return [] }
        var chars: [Character] = []
        chars.reserveCapacity(Int(frame.cols))
        for run in frame.lines[rowIdx] {
            chars.append(contentsOf: run.text)
        }
        return chars
    }

    private func selectWord(at pos: CellPos, in frame: RenderFrame) {
        let chars = rowCharacters(at: pos.row, in: frame)
        guard !chars.isEmpty else {
            selectionAnchor = pos
            selectionHead = pos
            return
        }
        let clampedCol = min(pos.col, chars.count - 1)
        let targetChar = chars[clampedCol]
        let matchWord = Self.isWordChar(targetChar)

        var left = clampedCol
        while left > 0 {
            let prev = chars[left - 1]
            if Self.isWordChar(prev) != matchWord { break }
            if !matchWord && prev.isWhitespace != targetChar.isWhitespace { break }
            left -= 1
        }
        var right = clampedCol
        while right + 1 < chars.count {
            let next = chars[right + 1]
            if Self.isWordChar(next) != matchWord { break }
            if !matchWord && next.isWhitespace != targetChar.isWhitespace { break }
            right += 1
        }
        selectionAnchor = CellPos(col: left, row: pos.row)
        selectionHead = CellPos(col: right, row: pos.row)
    }

    private static func isWordChar(_ ch: Character) -> Bool {
        ch.isLetter || ch.isNumber || ch == "_" || ch == "-"
    }

    private func selectedText() -> String? {
        guard hasActiveSelection,
              let frame = frameModel,
              let (start, end) = normalizedSelection()
        else {
            return nil
        }
        var linesOut: [String] = []
        linesOut.reserveCapacity(end.row - start.row + 1)
        for rowIdx in start.row ... end.row {
            let chars = rowCharacters(at: rowIdx, in: frame)
            let cStart = (rowIdx == start.row) ? start.col : 0
            let cEnd = (rowIdx == end.row) ? end.col : max(0, Int(frame.cols) - 1)
            if chars.isEmpty || cStart >= chars.count || cEnd < cStart {
                linesOut.append("")
                continue
            }
            let hi = min(cEnd, chars.count - 1)
            var slice = String(chars[cStart ... hi])
            while slice.last == " " {
                slice.removeLast()
            }
            linesOut.append(slice)
        }
        return linesOut.joined(separator: "\n")
    }

    private func openTokenIfLinkOrPath(at pos: CellPos) -> Bool {
        guard let frame = frameModel else { return false }
        let chars = rowCharacters(at: pos.row, in: frame)
        guard pos.col >= 0 && pos.col < chars.count else { return false }
        let delimiters: Set<Character> = ["\"", "'", "`", "<", ">", "(", ")", "[", "]", "{", "}"]

        func isTokenChar(_ ch: Character) -> Bool {
            !ch.isWhitespace && !delimiters.contains(ch)
        }

        guard isTokenChar(chars[pos.col]) else { return false }
        var left = pos.col
        while left > 0 && isTokenChar(chars[left - 1]) {
            left -= 1
        }
        var right = pos.col
        while right + 1 < chars.count && isTokenChar(chars[right + 1]) {
            right += 1
        }

        var token = String(chars[left ... right])
        let trailingPunct: Set<Character> = [".", ",", ";", "!", "?"]
        while let last = token.last, trailingPunct.contains(last) {
            token.removeLast()
        }
        if token.hasSuffix(":") {
            token.removeLast()
        }

        if token.hasPrefix("https://") || token.hasPrefix("http://"),
           let url = URL(string: token)
        {
            return NSWorkspace.shared.open(url)
        }

        if token.hasPrefix("/") || token.hasPrefix("~/") {
            let expanded = (token as NSString).expandingTildeInPath
            let fm = FileManager.default
            if fm.fileExists(atPath: expanded) {
                return NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
            }
            // Strip optional :line or :line:col suffix from compiler/grep paths.
            if let stripped = Self.stripLineColSuffix(expanded), fm.fileExists(atPath: stripped) {
                return NSWorkspace.shared.open(URL(fileURLWithPath: stripped))
            }
        }
        return false
    }

    private static func stripLineColSuffix(_ path: String) -> String? {
        let parts = path.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        if parts.count >= 3,
           Int(parts[parts.count - 1]) != nil,
           Int(parts[parts.count - 2]) != nil
        {
            return parts.dropLast(2).joined(separator: ":")
        }
        if Int(parts[parts.count - 1]) != nil {
            return parts.dropLast(1).joined(separator: ":")
        }
        return nil
    }

    // MARK: - Copy / Paste & Keyboard

    @objc public func copy(_ sender: Any?) {
        guard let text = selectedText(), !text.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    @objc public func paste(_ sender: Any?) {
        guard let pasted = NSPasteboard.general.string(forType: .string), !pasted.isEmpty else { return }
        sendPastedText(pasted)
    }

    private func sendPastedText(_ pasted: String) {
        resetCursorBlink()
        if frameModel?.bracketedPaste == true {
            onSendInput?("\u{1b}[200~\(pasted)\u{1b}[201~")
        } else {
            onSendInput?(pasted)
        }
    }

    private func emitInput(_ sequence: String) {
        resetCursorBlink()
        onSendInput?(sequence)
    }

    public override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let appCursor = frameModel?.appCursorKeys == true

        if mods.contains(.command) {
            let key = event.charactersIgnoringModifiers?.lowercased()
            if key == "c", hasActiveSelection {
                copy(self)
                return
            }
            if key == "v", let pasted = NSPasteboard.general.string(forType: .string) {
                sendPastedText(pasted)
                return
            }
            // macOS line editing, matching the C++ app: Command-Left/Right go to
            // line start/end (Ctrl-A/E), Command-Backspace/Delete kill to line
            // start/end (Ctrl-U/K). Other Command chords stay with the window.
            let bareCommand = mods.subtracting([.numericPad, .function]) == .command
            if bareCommand {
                switch event.keyCode {
                case 123: emitInput("\u{01}"); return
                case 124: emitInput("\u{05}"); return
                case 51: emitInput("\u{15}"); return
                case 117: emitInput("\u{0b}"); return
                default: break
                }
            }
            super.keyDown(with: event)
            return
        }

        if mods.contains(.control) {
            if event.keyCode == 49 {
                emitInput("\u{00}")
                return
            }
            if let scalar = event.charactersIgnoringModifiers?.lowercased().unicodeScalars.first {
                let v = scalar.value
                if v >= 97 && v <= 122 {
                    emitInput(String(UnicodeScalar(UInt8(v - 96))))
                    return
                }
                switch scalar {
                case "[": emitInput("\u{1b}"); return
                case "\\": emitInput("\u{1c}"); return
                case "]": emitInput("\u{1d}"); return
                case "^": emitInput("\u{1e}"); return
                case "_": emitInput("\u{1f}"); return
                default: break
                }
            }
        }

        switch event.keyCode {
        case 36, 76: // Return / Enter
            emitInput("\r")
        case 51: // Backspace
            emitInput(mods.contains(.option) ? "\u{1b}\u{7f}" : "\u{7f}")
        case 117: // Forward Delete
            emitInput("\u{1b}[3~")
        case 48: // Tab / Shift+Tab
            emitInput(mods.contains(.shift) ? "\u{1b}[Z" : "\t")
        case 53: // Escape
            emitInput("\u{1b}")
        case 115: // Home
            emitInput(appCursor ? "\u{1b}OH" : "\u{1b}[H")
        case 119: // End
            emitInput(appCursor ? "\u{1b}OF" : "\u{1b}[F")
        case 116: // PageUp
            emitInput("\u{1b}[5~")
        case 121: // PageDown
            emitInput("\u{1b}[6~")
        case 123: // Left
            if mods.contains(.option) {
                emitInput("\u{1b}b")
            } else {
                emitInput(appCursor ? "\u{1b}OD" : "\u{1b}[D")
            }
        case 124: // Right
            if mods.contains(.option) {
                emitInput("\u{1b}f")
            } else {
                emitInput(appCursor ? "\u{1b}OC" : "\u{1b}[C")
            }
        case 125: // Down
            emitInput(appCursor ? "\u{1b}OB" : "\u{1b}[B")
        case 126: // Up
            emitInput(appCursor ? "\u{1b}OA" : "\u{1b}[A")
        default:
            // Option as Meta, matching the C++ app: Option+B sends Esc b rather
            // than the composed "∫", so word motions work in shells and agents.
            if mods.contains(.option),
               let base = event.charactersIgnoringModifiers, base.count == 1,
               let scalar = base.unicodeScalars.first, scalar.value >= 0x20, scalar.value <= 0x7e {
                emitInput("\u{1b}" + base)
                return
            }
            if let chars = event.characters, !chars.isEmpty {
                emitInput(chars)
            }
        }
    }

    // MARK: - Finder File Drag & Drop

    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: options) {
            return .copy
        }
        return []
    }

    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty
        else {
            return false
        }
        let escaped = urls.map { Self.shellSingleQuote($0.path) }.joined(separator: " ")
        window?.makeFirstResponder(self)
        onActivate?()
        emitInput(escaped)
        return true
    }

    private static func shellSingleQuote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let frameDefaultBg = frameModel?.defaultBg ?? defaultCanvasBgRGB
        let canvasBgRGB: UInt32 = (frameDefaultBg == 0 || frameDefaultBg == 0x111214)
            ? defaultCanvasBgRGB
            : frameDefaultBg
        ctx.setFillColor(cgColor(canvasBgRGB))
        ctx.fill(dirtyRect.intersection(bounds))

        guard let frame = frameModel else {
            scrollbackPillRect = .zero
            return
        }

        let baselineOffset = ceil(regularFont.ascender)
        let selection = hasActiveSelection ? normalizedSelection() : nil

        // Pass 1: Cell backgrounds & selection highlights
        for (rowIdx, runs) in frame.lines.enumerated() {
            let y = paddingY + CGFloat(rowIdx) * cellHeight
            if y > dirtyRect.maxY || (y + cellHeight) < dirtyRect.minY {
                continue
            }

            let lastNonBlank = lastVisibleRunIndex(in: runs, defaultBg: frame.defaultBg)
            var col = 0
            if lastNonBlank >= 0 {
                for idx in 0 ... lastNonBlank {
                    let run = runs[idx]
                    let charCount = run.text.count
                    if run.bg != frame.defaultBg {
                        let runX = paddingX + CGFloat(col) * cellWidth
                        let runW = CGFloat(charCount) * cellWidth
                        ctx.setFillColor(cgColor(run.bg))
                        ctx.fill(CGRect(x: runX, y: y, width: runW, height: cellHeight))
                    }
                    col += charCount
                }
            }

            if let sel = selection, rowIdx >= sel.start.row && rowIdx <= sel.end.row {
                let sCol = (rowIdx == sel.start.row) ? sel.start.col : 0
                let eCol = (rowIdx == sel.end.row) ? sel.end.col : max(0, Int(frame.cols) - 1)
                if eCol >= sCol {
                    let sx = paddingX + CGFloat(sCol) * cellWidth
                    let sw = CGFloat(eCol - sCol + 1) * cellWidth
                    ctx.setFillColor(Self.selectionFillColor)
                    ctx.fill(CGRect(x: sx, y: y, width: sw, height: cellHeight))
                }
            }
        }

        // Pass 1b: In-terminal Find highlights
        if !findMatches.isEmpty {
            let normalizedActive = ((activeMatchIndex % findMatches.count) + findMatches.count) % findMatches.count
            for (matchIdx, match) in findMatches.enumerated() {
                let my = paddingY + CGFloat(match.row) * cellHeight
                if my > dirtyRect.maxY || (my + cellHeight) < dirtyRect.minY {
                    continue
                }
                let mx = paddingX + CGFloat(match.startCol) * cellWidth
                let mw = CGFloat(match.length) * cellWidth
                ctx.setFillColor(matchIdx == normalizedActive ? Self.findActiveMatchFillColor : Self.findMatchFillColor)
                ctx.fill(CGRect(x: mx, y: my, width: mw, height: cellHeight))
            }
        }

        // Pass 2: CoreText runs (cached CTLine + skipped trailing blanks)
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (rowIdx, runs) in frame.lines.enumerated() {
            let y = paddingY + CGFloat(rowIdx) * cellHeight
            if y > dirtyRect.maxY || (y + cellHeight) < dirtyRect.minY {
                continue
            }

            let lastNonBlank = lastVisibleRunIndex(in: runs, defaultBg: frame.defaultBg)
            guard lastNonBlank >= 0 else { continue }

            var col = 0
            let textY = y + baselineOffset
            for idx in 0 ... lastNonBlank {
                let run = runs[idx]
                let charCount = run.text.count
                if run.isUnderline || !run.text.allSatisfy({ $0 == " " }) {
                    let runX = paddingX + CGFloat(col) * cellWidth
                    let line = cachedCTLine(for: run)
                    ctx.textPosition = CGPoint(x: runX, y: textY)
                    CTLineDraw(line, ctx)
                }
                col += charCount
            }
        }
        ctx.restoreGState()

        // Pass 3: Cursor
        let isScrolledBack = frame.scrollTotal > frame.scrollLen
            && (frame.scrollOffset + frame.scrollLen) < frame.scrollTotal

        if frame.cursorVisible && !isScrolledBack && (!isFocused || cursorBlinkOn) {
            drawCursor(in: ctx, frame: frame)
        }

        // Pass 4: Scrollback floating pill
        if isScrolledBack {
            drawScrollbackPill(in: ctx)
        } else {
            scrollbackPillRect = .zero
        }
    }

    private func lastVisibleRunIndex(in runs: [StyledRun], defaultBg: UInt32) -> Int {
        var idx = runs.count - 1
        while idx >= 0 {
            let run = runs[idx]
            if run.bg != defaultBg || run.isUnderline || !run.text.allSatisfy({ $0 == " " }) {
                return idx
            }
            idx -= 1
        }
        return -1
    }

    private func drawCursor(in ctx: CGContext, frame: RenderFrame) {
        let cx = paddingX + CGFloat(frame.cursorCol) * cellWidth
        let cy = paddingY + CGFloat(frame.cursorRow) * cellHeight
        let cursorColor = NSColor(srgbRed: 0.92, green: 0.95, blue: 1.0, alpha: isFocused ? 0.85 : 0.35).cgColor

        switch frame.cursorShape {
        case 1: // Solid translucent block
            let blockColor = NSColor(srgbRed: 0.92, green: 0.95, blue: 1.0, alpha: isFocused ? 0.42 : 0.22).cgColor
            ctx.setFillColor(blockColor)
            ctx.fill(CGRect(x: cx, y: cy, width: cellWidth, height: cellHeight))
            if !isFocused {
                ctx.setStrokeColor(cursorColor)
                ctx.setLineWidth(1.0)
                ctx.stroke(CGRect(x: cx + 0.5, y: cy + 0.5, width: cellWidth - 1.0, height: cellHeight - 1.0))
            }
        case 2: // 2pt underline
            ctx.setFillColor(cursorColor)
            ctx.fill(CGRect(x: cx, y: cy + cellHeight - 2.0, width: cellWidth, height: 2.0))
        default: // 0: 2pt crisp vertical bar
            ctx.setFillColor(cursorColor)
            ctx.fill(CGRect(x: cx, y: cy, width: 2.0, height: cellHeight))
        }
    }

    private func drawScrollbackPill(in ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any]
        if let cached = pillAttrCache {
            attrs = cached
        } else {
            let created: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor(srgbRed: 0.96, green: 0.72, blue: 0.30, alpha: 1.0),
            ]
            pillAttrCache = created
            attrs = created
        }

        let attributed = NSAttributedString(string: "↑ Scrollback", attributes: attrs)
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))

        let hPad: CGFloat = 10
        let vPad: CGFloat = 5
        let pillW = ceil(textWidth) + hPad * 2
        let pillH = ceil(ascent + descent) + vPad * 2
        let margin: CGFloat = 12
        let pillRect = CGRect(
            x: max(margin, bounds.width - pillW - margin),
            y: margin,
            width: pillW,
            height: pillH
        )
        scrollbackPillRect = pillRect

        let path = CGPath(roundedRect: pillRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(NSColor(srgbRed: 0.09, green: 0.11, blue: 0.15, alpha: 0.92).cgColor)
        ctx.fillPath()

        ctx.addPath(path)
        ctx.setStrokeColor(NSColor(srgbRed: 0.96, green: 0.72, blue: 0.30, alpha: 0.45).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokePath()

        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let textX = pillRect.minX + hPad
        let textY = pillRect.minY + vPad + ascent
        ctx.textPosition = CGPoint(x: textX, y: textY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    // MARK: - Style & Color Caching

    private func styleAttributes(for key: StyleKey) -> [NSAttributedString.Key: Any] {
        if let cached = styleCache[key] {
            return cached
        }
        let isBold = (key.flags & 1) != 0
        let isItalic = (key.flags & 2) != 0
        let isUnderline = (key.flags & 4) != 0
        let isFaint = (key.flags & 16) != 0

        let font: NSFont
        switch (isBold, isItalic) {
        case (true, true): font = boldItalicFont
        case (true, false): font = boldFont
        case (false, true): font = italicFont
        case (false, false): font = regularFont
        }

        var fgColor = nsColor(key.fg)
        if isFaint {
            fgColor = fgColor.withAlphaComponent(0.55)
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: fgColor,
        ]
        if isUnderline {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        if styleCache.count > 512 {
            styleCache.removeAll(keepingCapacity: true)
        }
        styleCache[key] = attrs
        return attrs
    }

    private func cachedCTLine(for run: StyledRun) -> CTLine {
        let key = LineCacheKey(text: run.text, fg: run.fg, flags: run.flags)
        if let cached = ctLineCache[key] {
            return cached
        }
        let attrs = styleAttributes(for: StyleKey(fg: run.fg, flags: run.flags))
        let attributed = NSAttributedString(string: run.text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attributed)
        if ctLineCache.count > 2048 {
            ctLineCache.removeAll(keepingCapacity: true)
        }
        ctLineCache[key] = line
        return line
    }

    private func nsColor(_ rgb: UInt32) -> NSColor {
        if let cached = nsColorCache[rgb] {
            return cached
        }
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        let color = NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        if nsColorCache.count > 512 {
            nsColorCache.removeAll(keepingCapacity: true)
        }
        nsColorCache[rgb] = color
        return color
    }

    private func cgColor(_ rgb: UInt32) -> CGColor {
        if let cached = cgColorCache[rgb] {
            return cached
        }
        let cg = nsColor(rgb).cgColor
        if cgColorCache.count > 512 {
            cgColorCache.removeAll(keepingCapacity: true)
        }
        cgColorCache[rgb] = cg
        return cg
    }
}

struct TerminalCanvasView: NSViewRepresentable {
    let frameModel: RenderFrame?
    let onSendInput: (String) -> Void
    let onResizeGrid: (UInt16, UInt16) -> Void
    let onScrollWheel: (Int32) -> Void
    var fontFamily: String
    var fontSize: CGFloat
    var findQuery: String
    var activeMatchIndex: Int
    var onMatchCountChange: ((Int) -> Void)?
    var onActivate: (() -> Void)?

    init(
        frameModel: RenderFrame?,
        onSendInput: @escaping (String) -> Void,
        onResizeGrid: @escaping (UInt16, UInt16) -> Void,
        onScrollWheel: @escaping (Int32) -> Void,
        fontFamily: String = "SF Mono",
        fontSize: CGFloat = 14,
        findQuery: String = "",
        activeMatchIndex: Int = 0,
        onMatchCountChange: ((Int) -> Void)? = nil,
        onActivate: (() -> Void)? = nil
    ) {
        self.frameModel = frameModel
        self.onSendInput = onSendInput
        self.onResizeGrid = onResizeGrid
        self.onScrollWheel = onScrollWheel
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.findQuery = findQuery
        self.activeMatchIndex = activeMatchIndex
        self.onMatchCountChange = onMatchCountChange
        self.onActivate = onActivate
    }

    func makeNSView(context: Context) -> TerminalNSView {
        let view = TerminalNSView(frame: .zero)
        applyConfiguration(to: view)
        return view
    }

    func updateNSView(_ nsView: TerminalNSView, context: Context) {
        applyConfiguration(to: nsView)
    }

    private func applyConfiguration(to view: TerminalNSView) {
        view.onSendInput = onSendInput
        view.onResizeGrid = onResizeGrid
        view.onScrollWheel = onScrollWheel
        view.onMatchCountChange = onMatchCountChange
        view.onActivate = onActivate
        view.fontFamily = fontFamily
        view.fontSize = fontSize
        view.findQuery = findQuery
        view.activeMatchIndex = activeMatchIndex
        view.frameModel = frameModel
    }
}
