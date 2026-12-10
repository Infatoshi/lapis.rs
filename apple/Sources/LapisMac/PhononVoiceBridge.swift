import AppKit
import Darwin
import Foundation
import LapisKit
import SwiftUI

// MARK: - Phonon Voice State & Trigger

enum PhononTriggerKind: String, Sendable, Equatable {
    case fnKey
    case middleMouse
}

enum PhononPillPhase: Equatable, Sendable {
    case idle
    case listening(trigger: PhononTriggerKind)
    case routing
    case reply(String)
}

// MARK: - Native Unix Domain Socket Client (`~/Library/Application Support/Phonon/capture.sock`)

final class PhononCaptureSocket: @unchecked Sendable {
    private let socketPath: String
    private let queue = DispatchQueue(label: "dev.lapis.phonon-capture", qos: .userInteractive)
    private var fd: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var lineBuffer = Data()
    private var seq: UInt64 = 0

    var onPartial: (@Sendable (String, String) -> Void)?
    var onFinal: (@Sendable (String, String) -> Void)?
    var onCancelled: (@Sendable (String) -> Void)?
    var onError: (@Sendable (String) -> Void)?

    init(socketPath: String = PhononCaptureSocket.defaultSocketPath) {
        self.socketPath = socketPath
    }

    static var defaultSocketPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/Application Support/Phonon/capture.sock"
    }

    deinit {
        disconnectSync()
    }

    func beginCapture(pill: String = "command") -> String? {
        queue.sync {
            if fd < 0 {
                guard connectSync() else { return nil }
            }
            seq &+= 1
            let captureId = "lapis-\(ProcessInfo.processInfo.processIdentifier)-\(seq)"
            let req: [String: Any] = [
                "op": "capture.begin",
                "id": captureId,
                "sink": "deliver",
                "pill": pill,
                "context": ["app", "window", "selection", "url"],
            ]
            guard sendJSONSync(req) else {
                disconnectSync()
                return nil
            }
            return captureId
        }
    }

    func endCapture(id: String) {
        queue.async { [weak self] in
            guard let self, self.fd >= 0 else { return }
            _ = self.sendJSONSync(["op": "capture.end", "id": id])
        }
    }

    func cancelCapture(id: String) {
        queue.async { [weak self] in
            guard let self, self.fd >= 0 else { return }
            _ = self.sendJSONSync(["op": "capture.cancel", "id": id])
        }
    }

    private func connectSync() -> Bool {
        let sock = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else { return false }

        var noSigPipe: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = socketPath.utf8CString
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            Darwin.close(sock)
            return false
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for i in 0..<pathBytes.count {
                raw[i] = UInt8(bitPattern: pathBytes[i])
            }
        }

        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(sock, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard res == 0 else {
            Darwin.close(sock)
            return false
        }

        let flags = fcntl(sock, F_GETFL)
        _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)
        fd = sock
        lineBuffer.removeAll(keepingCapacity: true)

        guard sendJSONSync(["op": "hello", "v": 1, "client": "lapis-mac"]) else {
            disconnectSync()
            return false
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: sock, queue: queue)
        source.setEventHandler { [weak self] in
            self?.drainReadSync()
        }
        source.setCancelHandler { [weak self] in
            guard let self else { return }
            if self.fd == sock {
                Darwin.close(sock)
                self.fd = -1
            }
        }
        readSource = source
        source.resume()
        return true
    }

    private func disconnectSync() {
        if let src = readSource {
            readSource = nil
            src.cancel()
        } else if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
        lineBuffer.removeAll(keepingCapacity: false)
    }

    private func sendJSONSync(_ obj: [String: Any]) -> Bool {
        guard fd >= 0,
              var data = try? JSONSerialization.data(withJSONObject: obj)
        else { return false }
        data.append(0x0A)
        return data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return false }
            var written = 0
            while written < data.count {
                let n = Darwin.write(fd, base.advanced(by: written), data.count - written)
                if n > 0 {
                    written += n
                } else if errno == EAGAIN || errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }

    private func drainReadSync() {
        guard fd >= 0 else { return }
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(fd, &buf, buf.count)
            if n > 0 {
                lineBuffer.append(contentsOf: buf[0..<n])
                processBufferedLinesSync()
            } else if n == 0 {
                disconnectSync()
                return
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                return
            } else {
                disconnectSync()
                return
            }
        }
    }

    private func processBufferedLinesSync() {
        while let nl = lineBuffer.firstIndex(of: 0x0A) {
            let line = Data(lineBuffer[..<nl])
            lineBuffer.removeSubrange(...nl)
            guard !line.isEmpty,
                  let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let op = obj["op"] as? String
            else { continue }

            let id = obj["id"] as? String ?? ""
            switch op {
            case "partial":
                let text = obj["text"] as? String ?? ""
                onPartial?(id, text)
            case "final":
                let text = obj["text"] as? String ?? ""
                onFinal?(id, text)
            case "cancelled":
                onCancelled?(id)
            case "error":
                let code = obj["code"] as? String ?? "error"
                let msg = obj["message"] as? String ?? code
                onError?(msg)
            default:
                break
            }
        }
    }
}

// MARK: - Fn & Middle-Mouse Phonon Controller + Zero-Prefill DeepSeek Runner

@MainActor
@Observable
final class PhononVoiceController {
    var phase: PhononPillPhase = .idle
    var partialText: String = ""
    var activeTrigger: PhononTriggerKind? = nil

    private let socket = PhononCaptureSocket()
    private weak var store: WorkspaceStore?
    private var activeCaptureId: String? = nil
    private var isFnDown: Bool = false
    private var isMiddleDown: Bool = false
    private var monitors: [Any] = []
    private var dismissTask: Task<Void, Never>? = nil
    private var routeTask: Task<Void, Never>? = nil

    private static let fnKeyCode: UInt16 = 63

    init() {
        socket.onPartial = { [weak self] id, text in
            Task { @MainActor [weak self] in
                guard let self, self.activeCaptureId == id else { return }
                self.partialText = text
            }
        }
        socket.onFinal = { [weak self] id, text in
            Task { @MainActor [weak self] in
                guard let self, self.activeCaptureId == id else { return }
                self.activeCaptureId = nil
                self.handleDeliveredUtterance(text)
            }
        }
        socket.onCancelled = { [weak self] id in
            Task { @MainActor [weak self] in
                guard let self, self.activeCaptureId == id else { return }
                self.activeCaptureId = nil
                self.resetToIdle()
            }
        }
        socket.onError = { [weak self] msg in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.activeCaptureId = nil
                self.showTransientReply("Phonon: \(msg)", duration: 3.0)
            }
        }
    }

    func attach(store: WorkspaceStore) {
        self.store = store
        guard monitors.isEmpty else { return }

        // Local + global monitors for Fn key (synchronized with Phonon's native `fn` shortcut)
        // and Middle Mouse button (buttonNumber == 2, driving Phonon `capture.sock` deliver mode).
        if let m = NSEvent.addLocalMonitorForEvents(
            matching: [.flagsChanged, .otherMouseDown, .otherMouseUp, .keyDown],
            handler: { [weak self] event in
                self?.handleEvent(event, isGlobal: false)
                return event
            }
        ) {
            monitors.append(m)
        }
        if let m = NSEvent.addGlobalMonitorForEvents(
            matching: [.flagsChanged, .otherMouseDown, .otherMouseUp],
            handler: { [weak self] event in
                self?.handleEvent(event, isGlobal: true)
            }
        ) {
            monitors.append(m)
        }
    }

    func detach() {
        for m in monitors {
            NSEvent.removeMonitor(m)
        }
        monitors.removeAll()
        dismissTask?.cancel()
        routeTask?.cancel()
    }

    func dismiss() {
        if let id = activeCaptureId {
            socket.cancelCapture(id: id)
            activeCaptureId = nil
        }
        routeTask?.cancel()
        resetToIdle()
    }

    private func handleEvent(_ event: NSEvent, isGlobal: Bool) {
        switch event.type {
        case .flagsChanged:
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let onlyFn = flags.contains(.function)
                && !flags.contains(.command)
                && !flags.contains(.option)
                && !flags.contains(.control)
                && !flags.contains(.shift)
            if onlyFn && !isFnDown && !isMiddleDown {
                // Only illuminate Lapis's Fn pill when Lapis is frontmost (or local event).
                if !isGlobal || NSApp.isActive {
                    isFnDown = true
                    beginFnVisualFeedback()
                }
            } else if !onlyFn && isFnDown {
                isFnDown = false
                endFnVisualFeedback()
            }

        case .otherMouseDown:
            if event.buttonNumber == 2 && !isMiddleDown {
                isMiddleDown = true
                beginMiddleMouseCapture()
            }

        case .otherMouseUp:
            if event.buttonNumber == 2 && isMiddleDown {
                isMiddleDown = false
                endMiddleMouseCapture()
            }

        case .keyDown:
            if event.keyCode == 53, phase != .idle { // Esc
                dismiss()
            }

        default:
            break
        }
    }

    // Fn is natively bound by Phonon (`shortcut_mode: "fn"`), so Lapis mirrors the live listening
    // pill cleanly without racing Phonon over `capture.sock`.
    private func beginFnVisualFeedback() {
        dismissTask?.cancel()
        activeTrigger = .fnKey
        partialText = ""
        withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
            phase = .listening(trigger: .fnKey)
        }
    }

    private func endFnVisualFeedback() {
        guard case .listening(.fnKey) = phase else { return }
        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled, let self, !self.isFnDown, !self.isMiddleDown else { return }
            self.resetToIdle()
        }
    }

    // Middle Mouse button drives Phonon's `capture.sock` (`sink: "deliver"`) for zero-keyboard
    // voice navigation, retrieval, and Codex DeepSeek Computer Use across Lapis & macOS.
    private func beginMiddleMouseCapture() {
        dismissTask?.cancel()
        routeTask?.cancel()
        activeTrigger = .middleMouse
        partialText = ""
        withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
            phase = .listening(trigger: .middleMouse)
        }
        if let id = socket.beginCapture(pill: "command") {
            activeCaptureId = id
        } else {
            showTransientReply("Phonon unavailable", duration: 2.5)
        }
    }

    private func endMiddleMouseCapture() {
        guard let id = activeCaptureId else {
            resetToIdle()
            return
        }
        socket.endCapture(id: id)
        withAnimation(.easeOut(duration: 0.16)) {
            phase = .routing
        }
    }

    private func handleDeliveredUtterance(_ raw: String) {
        let utterance = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !utterance.isEmpty else {
            resetToIdle()
            return
        }

        // Fast < 5 ms local reflexes (session jump, thread/terminal toggle, Tab offer accept).
        if tryHandleLocalReflex(utterance) {
            resetToIdle()
            return
        }

        // Zero-prefill DeepSeek command & Computer Use via `codex -p ds41flash`.
        runZeroPrefillDeepSeek(utterance: utterance)
    }

    private func tryHandleLocalReflex(_ utterance: String) -> Bool {
        guard let store else { return false }
        let lower = utterance.lowercased()
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))

        if lower == "terminal" || lower == "show terminal" || lower == "thread" || lower == "show thread" {
            let wantThread = lower.contains("thread")
            if let sel = store.selectedSession, (sel.viewMode == "thread") != wantThread {
                store.toggleViewMode()
            }
            return true
        }
        if lower == "accept" || lower == "use tab" || lower == "send tab" {
            store.acceptOffer(send: lower.contains("send"))
            return true
        }
        if lower == "next attention" || lower == "next ping" || lower == "next" {
            store.jumpToNextAttention()
            return true
        }

        let jumpPrefixes = ["jump to ", "switch to ", "go to ", "open ", "focus "]
        for prefix in jumpPrefixes where lower.hasPrefix(prefix) {
            let target = String(lower.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if target.isEmpty || target.contains(" and ") || target.split(separator: " ").count > 3 {
                return false
            }
            if let match = findSession(matching: target, in: store.sessions) {
                store.selectedAgentIds = [match.id]
                store.selectedSessionId = match.id
                NSApp.activate(ignoringOtherApps: true)
                return true
            }
        }
        return false
    }

    private func findSession(matching query: String, in sessions: [SessionInfo]) -> SessionInfo? {
        let q = query.lowercased()
        if let exact = sessions.first(where: { $0.title.lowercased() == q }) {
            return exact
        }
        return sessions.first(where: {
            $0.title.lowercased().contains(q) || $0.category.lowercased() == q
        })
    }

    private func runZeroPrefillDeepSeek(utterance: String) {
        guard let store else {
            resetToIdle()
            return
        }

        // Build a compact < 400-token live manifest (ZERO conversation transcript prefill).
        let focusedId = store.selectedSessionId ?? ""
        let sessionLines = store.sessions.prefix(24).map { s -> String in
            let marker = s.id == focusedId ? "*" : " "
            let flag = s.needsMe ? " needs_me" : (s.unseen ? " unseen" : "")
            return "\(marker)\(s.id) | \(s.title) | \(s.category) | \(s.status)\(flag) | cwd=\(s.cwd) | log=\(s.conversationPath)"
        }.joined(separator: "\n")

        let prompt = """
        You are Elliot's fast voice-triggered DeepSeek assistant inside Lapis (latency-critical).
        User said: "\(utterance)"

        Active Lapis sessions (* = focused):
        \(sessionLines)

        Rules:
        - NEVER read whole transcripts. Use `rg -n` or `tail -n 30` directly on a session's `log=` JSONL path to retrieve only relevant facts fast.
        - To jump/focus/draft/send inside Lapis, use `lapis-peers` or `~/.lapis/runtime/workspace-control.sock` (`{"version":1,"request":"focusAgent","id":"..."}`).
        - Use Codex Computer Use if the user asked to click or control another app on macOS.
        - Reply in 1 plain concise sentence (<= 22 words, zero markdown, zero command narration).
        """

        withAnimation(.easeOut(duration: 0.16)) {
            phase = .routing
        }

        routeTask?.cancel()
        routeTask = Task.detached(priority: .userInitiated) { [weak self] in
            let reply = Self.execCodexDeepSeek(prompt: prompt)
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                if let reply, !reply.isEmpty {
                    self.showTransientReply(reply, duration: 5.5)
                } else {
                    self.resetToIdle()
                }
            }
        }
    }

    private nonisolated static func execCodexDeepSeek(prompt: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let codexPath = "\(home)/.local/bin/codex"
        guard FileManager.default.isExecutableFile(atPath: codexPath) else {
            return "codex binary not found at ~/.local/bin/codex"
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: codexPath)
        proc.arguments = [
            "exec",
            "-p", "ds41flash",
            "--dangerously-bypass-approvals-and-sandbox",
            prompt,
        ]
        var env = ProcessInfo.processInfo.environment
        let extraPath = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = extraPath + ":" + (env["PATH"] ?? "")
        proc.environment = env
        proc.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()

        do {
            try proc.run()
            proc.waitUntilExit()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let lastLine = raw.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            return lastLine.isEmpty ? nil : lastLine
        } catch {
            return nil
        }
    }

    private func showTransientReply(_ text: String, duration: Double) {
        dismissTask?.cancel()
        withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
            phase = .reply(text)
        }
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            self.resetToIdle()
        }
    }

    private func resetToIdle() {
        dismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            phase = .idle
            partialText = ""
            activeTrigger = nil
        }
    }
}

// MARK: - Animated Phonon Pill Overlay (Native to Lapis)

struct PhononListeningPill: View {
    let phase: PhononPillPhase
    let partialText: String
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if phase != .idle {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                pillContent(time: t)
            }
            .transition(.asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.88, anchor: .bottom)).combined(with: .offset(y: 8)),
                removal: .opacity.combined(with: .scale(scale: 0.92, anchor: .bottom))
            ))
            .onTapGesture {
                if case .reply = phase {
                    onDismiss()
                }
            }
        }
    }

    @ViewBuilder
    private func pillContent(time t: TimeInterval) -> some View {
        let pulse = reduceMotion ? 0.5 : (0.5 + 0.5 * sin(t * 5.2))

        HStack(spacing: 10) {
            switch phase {
            case .idle:
                EmptyView()

            case .listening(let trigger):
                animatedWaveform(time: t, active: true)

                if !partialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(partialText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LapisTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(maxWidth: 420)
                } else {
                    Text(trigger == .fnKey ? "Phonon · Fn" : "Phonon")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(LapisTheme.textPrimary.opacity(0.90))
                        .lineLimit(1)
                }

            case .routing:
                animatedWaveform(time: t, active: false)
                Text("DeepSeek")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(LapisTheme.textSecondary)
                    .lineLimit(1)

            case .reply(let message):
                Circle()
                    .fill(LapisTheme.accent)
                    .frame(width: 6, height: 6)
                Text(message)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: 480, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule(style: .continuous)
                .fill(LapisTheme.cardElevated.opacity(0.96))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            LapisTheme.accent.opacity(0.35 + 0.45 * pulse),
                            LapisTheme.hairlineBright.opacity(0.65),
                            LapisTheme.accent.opacity(0.25 + 0.35 * (1.0 - pulse)),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    lineWidth: 1.1
                )
        )
        .shadow(color: LapisTheme.accent.opacity(0.14 + 0.12 * pulse), radius: 14, y: 4)
        .shadow(color: Color.black.opacity(0.38), radius: 12, y: 6)
    }

    private func animatedWaveform(time t: TimeInterval, active: Bool) -> some View {
        let phases: [Double] = [0.0, 1.1, 2.3, 3.5, 4.7]
        let weights: [Double] = [0.55, 0.85, 1.0, 0.80, 0.50]

        return HStack(spacing: 2.5) {
            ForEach(0..<phases.count, id: \.self) { idx in
                let wave = reduceMotion ? 0.55 : (0.28 + 0.72 * abs(sin(t * (active ? 7.4 : 3.2) + phases[idx])))
                let h = active ? CGFloat(4.0 + 11.0 * wave * weights[idx]) : CGFloat(4.0 + 4.5 * wave)
                Capsule(style: .continuous)
                    .fill(active ? LapisTheme.accent : LapisTheme.textSecondary.opacity(0.75))
                    .frame(width: 2.6, height: h)
            }
        }
        .frame(height: 16)
    }
}
