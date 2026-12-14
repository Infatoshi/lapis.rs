import AppKit
import LapisKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - AppKit NSTextView Wrapper

struct ComposerTextEditor: NSViewRepresentable {
    @Environment(\.workspaceModalPresented) private var modalPresented
    @Binding var text: String
    @Binding var isFocused: Bool
    @Binding var measuredHeight: CGFloat
    let focusRequestToken: Int
    let fontSize: CGFloat
    let textColor: NSColor
    let insertionColor: NSColor
    let onSubmit: (Bool) -> Void // sendNow
    let onTabKey: () -> Bool
    let onEscapeKey: () -> Bool
    let onUpArrow: () -> Bool
    let onDownArrow: () -> Bool
    let onBackspaceEmpty: () -> Bool
    let onDropFilePaths: ([String]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true

        let textView = ComposerNSTextView()
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesRuler = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.allowsUndo = true
        textView.font = NSFont.systemFont(ofSize: fontSize)
        textView.textColor = textColor
        textView.insertionPointColor = insertionColor
        textView.textContainerInset = NSSize(width: 2, height: 4)
        textView.textContainer?.lineFragmentPadding = 3
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        var draggedTypes: [NSPasteboard.PasteboardType] = [
            .fileURL,
            .png,
            .tiff,
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("public.heic"),
            NSPasteboard.PasteboardType("public.image"),
        ]
        draggedTypes.append(contentsOf: NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        textView.registerForDraggedTypes(draggedTypes)

        scrollView.documentView = textView
        context.coordinator.bind(textView: textView, scrollView: scrollView)
        context.coordinator.syncCallbacks(from: self)
        context.coordinator.lastFocusToken = focusRequestToken

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.syncCallbacks(from: self)

        guard let textView = scrollView.documentView as? ComposerNSTextView else { return }
        if textView.font?.pointSize != fontSize {
            textView.font = NSFont.systemFont(ofSize: fontSize)
            context.coordinator.recalculateHeight()
        }
        if textView.textColor != textColor {
            textView.textColor = textColor
        }
        if textView.insertionPointColor != insertionColor {
            textView.insertionPointColor = insertionColor
        }

        if textView.string != text && !textView.hasMarkedText() {
            textView.string = text
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            context.coordinator.recalculateHeight()
        }

        if context.coordinator.lastFocusToken != focusRequestToken {
            context.coordinator.lastFocusToken = focusRequestToken
            Task { @MainActor [weak coordinator = context.coordinator] in
                guard let coordinator, !coordinator.parent.modalPresented,
                      coordinator.lastFocusToken == focusRequestToken else { return }
                if textView.window?.firstResponder !== textView {
                    textView.window?.makeFirstResponder(textView)
                }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextEditor
        weak var textView: ComposerNSTextView?
        weak var scrollView: NSScrollView?
        var lastFocusToken: Int = 0

        init(_ parent: ComposerTextEditor) {
            self.parent = parent
        }

        func bind(textView: ComposerNSTextView, scrollView: NSScrollView) {
            self.textView = textView
            self.scrollView = scrollView
            recalculateHeight()
        }

        func syncCallbacks(from editor: ComposerTextEditor) {
            guard let textView else { return }
            textView.onSubmit = editor.onSubmit
            textView.onTabKey = editor.onTabKey
            textView.onEscapeKey = editor.onEscapeKey
            textView.onUpArrow = editor.onUpArrow
            textView.onDownArrow = editor.onDownArrow
            textView.onBackspaceEmpty = editor.onBackspaceEmpty
            textView.onDropFilePaths = editor.onDropFilePaths
            textView.onFocusChange = { [weak self] focused in
                Task { @MainActor [weak self] in
                    self?.parent.isFocused = focused
                }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            let current = textView.string
            if parent.text != current {
                parent.text = current
            }
            recalculateHeight()
        }

        func textDidBeginEditing(_ notification: Notification) {
            if !parent.isFocused {
                parent.isFocused = true
            }
        }

        func textDidEndEditing(_ notification: Notification) {
            if parent.isFocused {
                parent.isFocused = false
            }
        }

        func recalculateHeight() {
            guard let textView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer
            else { return }

            let contentWidth = max(scrollView?.contentSize.width ?? textView.bounds.width, 120)
            let containerWidth = max(contentWidth - textView.textContainerInset.width * 2, 100)
            if abs(textContainer.containerSize.width - containerWidth) > 0.5 {
                textContainer.containerSize = NSSize(width: containerWidth, height: .greatestFiniteMagnitude)
            }
            layoutManager.ensureLayout(for: textContainer)

            let font = textView.font ?? NSFont.systemFont(ofSize: 13.5)
            let lineHeight = layoutManager.defaultLineHeight(for: font)
            let insetY = textView.textContainerInset.height * 2
            let minHeight = ceil(lineHeight * 2 + insetY)
            let maxHeight = ceil(lineHeight * 8 + insetY)

            let usedHeight = ceil(layoutManager.usedRect(for: textContainer).height + insetY)
            let clamped = min(max(usedHeight, minHeight), maxHeight)

            scrollView?.hasVerticalScroller = usedHeight > maxHeight + 1

            if abs(parent.measuredHeight - clamped) > 0.5 {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if abs(self.parent.measuredHeight - clamped) > 0.5 {
                        self.parent.measuredHeight = clamped
                    }
                }
            }
        }
    }
}

final class ComposerNSTextView: NSTextView {
    var onSubmit: ((Bool) -> Void)?
    var onTabKey: (() -> Bool)?
    var onEscapeKey: (() -> Bool)?
    var onUpArrow: (() -> Bool)?
    var onDownArrow: (() -> Bool)?
    var onBackspaceEmpty: (() -> Bool)?
    var onFocusChange: ((Bool) -> Void)?
    var onDropFilePaths: (([String]) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            onFocusChange?(false)
        }
        return resigned
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        var types = super.readablePasteboardTypes
        let extras: [NSPasteboard.PasteboardType] = [
            .fileURL,
            .png,
            .tiff,
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("public.heic"),
            NSPasteboard.PasteboardType("public.image"),
        ]
        for t in extras where !types.contains(t) {
            types.append(t)
        }
        return types
    }

    override func paste(_ sender: Any?) {
        if handleAttachmentPaste(from: .general) {
            return
        }
        super.paste(sender)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        if handleAttachmentPaste(from: .general) {
            return
        }
        super.pasteAsPlainText(sender)
    }

    private func handleAttachmentPaste(from pb: NSPasteboard) -> Bool {
        let fileOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: fileOptions) as? [URL] {
            let paths = urls.filter(\.isFileURL).map(\.path)
            if !paths.isEmpty {
                onDropFilePaths?(paths)
                return true
            }
        }
        if let saved = Self.savePasteboardImage(from: pb) {
            onDropFilePaths?([saved])
            return true
        }
        return false
    }

    nonisolated static func uploadsDirectoryURL() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = home.appendingPathComponent(".lapis-next/runtime/uploads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func savePasteboardImage(from pb: NSPasteboard) -> String? {
        let jpegType = NSPasteboard.PasteboardType("public.jpeg")
        let heicType = NSPasteboard.PasteboardType("public.heic")

        if let pngData = pb.data(forType: .png) {
            let outURL = uploadsDirectoryURL().appendingPathComponent("paste-\(UUID().uuidString).png")
            if (try? pngData.write(to: outURL, options: .atomic)) != nil {
                return outURL.path
            }
        }
        if let jpegData = pb.data(forType: jpegType) {
            let outURL = uploadsDirectoryURL().appendingPathComponent("paste-\(UUID().uuidString).jpg")
            if (try? jpegData.write(to: outURL, options: .atomic)) != nil {
                return outURL.path
            }
        }
        if let heicData = pb.data(forType: heicType),
           let image = NSImage(data: heicData),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:])
        {
            let outURL = uploadsDirectoryURL().appendingPathComponent("paste-\(UUID().uuidString).png")
            if (try? pngData.write(to: outURL, options: .atomic)) != nil {
                return outURL.path
            }
        }
        if let tiffData = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiffData),
           let pngData = rep.representation(using: .png, properties: [:])
        {
            let outURL = uploadsDirectoryURL().appendingPathComponent("paste-\(UUID().uuidString).png")
            if (try? pngData.write(to: outURL, options: .atomic)) != nil {
                return outURL.path
            }
        }
        if let images = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let image = images.first,
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:])
        {
            let outURL = uploadsDirectoryURL().appendingPathComponent("paste-\(UUID().uuidString).png")
            if (try? pngData.write(to: outURL, options: .atomic)) != nil {
                return outURL.path
            }
        }
        return nil
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            let modifiers = event.modifierFlags.intersection([.shift, .command, .option, .control])
            switch event.keyCode {
            case 36, 76: // Return / Keypad Enter
                if modifiers == .shift {
                    insertNewline(nil)
                    return
                }
                if modifiers == .command {
                    onSubmit?(true)
                    return
                }
                if modifiers.isEmpty {
                    onSubmit?(false)
                    return
                }
            case 48: // Tab
                if modifiers.isEmpty, onTabKey?() == true {
                    return
                }
            case 51: // Backspace
                if modifiers.isEmpty, string.isEmpty, onBackspaceEmpty?() == true {
                    return
                }
            case 53: // Escape
                if modifiers.isEmpty, onEscapeKey?() == true {
                    return
                }
            case 126: // Up arrow
                if modifiers.isEmpty, isCursorOnFirstVisualLine(), onUpArrow?() == true {
                    return
                }
            case 125: // Down arrow
                if modifiers.isEmpty, isCursorOnLastVisualLine(), onDownArrow?() == true {
                    return
                }
            default:
                break
            }
        }
        super.keyDown(with: event)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if canAcceptDraggedAttachments(from: sender) {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if canAcceptDraggedAttachments(from: sender) {
            return true
        }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let paths = extractDroppedFilePaths(from: sender)
        if !paths.isEmpty {
            onDropFilePaths?(paths)
            return true
        }
        let pb = sender.draggingPasteboard
        if let promiseReceivers = pb.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           !promiseReceivers.isEmpty
        {
            let destDir = Self.uploadsDirectoryURL()
            let queue = OperationQueue()
            queue.qualityOfService = .userInitiated
            for receiver in promiseReceivers {
                receiver.receivePromisedFiles(atDestination: destDir, options: [:], operationQueue: queue) { [weak self] url, error in
                    guard error == nil else { return }
                    let path = url.path
                    Task { @MainActor [weak self] in
                        self?.onDropFilePaths?([path])
                    }
                }
            }
            return true
        }
        if let saved = Self.savePasteboardImage(from: pb) {
            onDropFilePaths?([saved])
            return true
        }
        return super.performDragOperation(sender)
    }

    private func canAcceptDraggedAttachments(from sender: any NSDraggingInfo) -> Bool {
        if !extractDroppedFilePaths(from: sender).isEmpty {
            return true
        }
        let pb = sender.draggingPasteboard
        if pb.canReadObject(forClasses: [NSFilePromiseReceiver.self, NSImage.self], options: nil) {
            return true
        }
        let imageTypes: [NSPasteboard.PasteboardType] = [
            .png,
            .tiff,
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("public.heic"),
            NSPasteboard.PasteboardType("public.image"),
        ]
        return pb.availableType(from: imageTypes) != nil
    }

    private func isCursorOnFirstVisualLine() -> Bool {
        let sel = selectedRange()
        guard sel.length == 0 else { return false }
        let len = (string as NSString).length
        if len == 0 || sel.location == 0 { return true }
        if sel.location == len && string.hasSuffix("\n") { return false }
        guard let layoutManager, let textContainer else {
            return !(string as NSString).substring(to: sel.location).contains("\n")
        }
        layoutManager.ensureLayout(for: textContainer)
        let glyphCount = layoutManager.numberOfGlyphs
        guard glyphCount > 0 else { return true }
        let firstRect = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        let glyphIdx = layoutManager.glyphIndexForCharacter(at: min(sel.location, len - 1))
        let curRect = layoutManager.lineFragmentRect(forGlyphAt: min(glyphIdx, glyphCount - 1), effectiveRange: nil)
        return abs(curRect.minY - firstRect.minY) < 1.0
    }

    private func isCursorOnLastVisualLine() -> Bool {
        let sel = selectedRange()
        guard sel.length == 0 else { return false }
        let len = (string as NSString).length
        if len == 0 || sel.location >= len { return true }
        if string.hasSuffix("\n") { return false }
        guard let layoutManager, let textContainer else {
            return !(string as NSString).substring(from: sel.location).contains("\n")
        }
        layoutManager.ensureLayout(for: textContainer)
        let glyphCount = layoutManager.numberOfGlyphs
        guard glyphCount > 0 else { return true }
        let lastRect = layoutManager.lineFragmentRect(forGlyphAt: glyphCount - 1, effectiveRange: nil)
        let glyphIdx = layoutManager.glyphIndexForCharacter(at: min(sel.location, len - 1))
        let curRect = layoutManager.lineFragmentRect(forGlyphAt: min(glyphIdx, glyphCount - 1), effectiveRange: nil)
        return abs(curRect.minY - lastRect.minY) < 1.0
    }

    private func extractDroppedFilePaths(from sender: any NSDraggingInfo) -> [String] {
        let pasteboard = sender.draggingPasteboard
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] else {
            return []
        }
        return urls.filter(\.isFileURL).map(\.path)
    }
}
