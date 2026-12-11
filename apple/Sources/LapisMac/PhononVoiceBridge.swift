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

/// Exact capsule center and glow tints ported from `phonon/bar/Sources/PhononBar.swift` (`PillTint`):
/// molten ember for dictation (`Fn`), warm amber for `capture.sock` `command` captures (Middle Mouse).
enum PhononPillTint {
    static func core(command: Bool) -> Color {
        command
            ? Color(red: 0.46, green: 0.30, blue: 0.05)
            : Color(red: 0.42, green: 0.12, blue: 0.035)
    }

    static func glow(command: Bool) -> Color {
        command
            ? Color(red: 0.62, green: 0.43, blue: 0.08)
            : Color(red: 0.55, green: 0.16, blue: 0.04)
    }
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
    var onLevel: (@Sendable (String, Double) -> Void)?
    var onDictationState: (@Sendable (String) -> Void)?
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

    func ensureConnected() {
        queue.async { [weak self] in
            guard let self, self.fd < 0 else { return }
            _ = self.connectSync()
        }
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

        guard sendJSONSync(["op": "hello", "v": 1, "client": "lapis.rs"]) else {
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
            case "level":
                if let level = obj["level"] as? Double {
                    onLevel?(id, level)
                }
            case "dictation.state":
                if let mode = obj["mode"] as? String {
                    onDictationState?(mode)
                }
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
    var liveLevel: Double = 0.0
    var hasLiveLevel: Bool = false
    var activeTrigger: PhononTriggerKind? = nil

    var isCommandTint: Bool {
        switch phase {
        case .listening(let trigger):
            return trigger == .middleMouse
        case .routing, .reply:
            return activeTrigger == .middleMouse
        case .idle:
            return false
        }
    }

    func visualEnergy(at date: Date, reduceMotion: Bool) -> Double {
        let t = date.timeIntervalSinceReferenceDate
        switch phase {
        case .idle, .reply:
            return 0
        case .listening:
            if hasLiveLevel {
                return min(1.0, max(0.0, liveLevel))
            }
            // Quiet breathing fallback only if Phonon isn't streaming RMS yet.
            let breath = reduceMotion ? 0.14 : (sin(t * .pi * 2 / 1.4) + 1) / 2
            return 0.06 + breath * 0.14
        case .routing:
            let breath = reduceMotion ? 0.18 : (sin(t * .pi * 2 / 1.6) + 1) / 2
            return 0.10 + breath * 0.16
        }
    }

    private let socket = PhononCaptureSocket()
    private weak var store: WorkspaceStore?
    private var activeCaptureId: String? = nil
    private var isFnDown: Bool = false
    private var isMiddleDown: Bool = false
    private var fnGeneration: UInt64 = 0
    private var monitors: [Any] = []
    private var notificationObservers: [NSObjectProtocol] = []
    private var dismissTask: Task<Void, Never>? = nil
    private var routeTask: Task<Void, Never>? = nil

    private var isAppFocused: Bool {
        NSApp.isActive && NSApp.keyWindow != nil
    }

    init() {
        socket.onPartial = { [weak self] id, text in
            Task { @MainActor [weak self] in
                guard let self, self.isAppFocused, self.activeCaptureId == id else { return }
                self.partialText = text
                // Gently pulse energy when fresh speech tokens arrive if RMS levels aren't streamed.
                self.liveLevel = max(self.liveLevel, 0.52)
            }
        }
        socket.onLevel = { [weak self] id, level in
            Task { @MainActor [weak self] in
                guard let self, self.isAppFocused else { return }
                if self.phase == .idle { return }
                if id == "dictation" || id.isEmpty || id == self.activeCaptureId {
                    self.hasLiveLevel = true
                    self.liveLevel = min(1.0, max(0.0, level))
                }
            }
        }
        socket.onDictationState = { [weak self] mode in
            Task { @MainActor [weak self] in
                guard let self, self.activeCaptureId == nil else { return }
                switch mode {
                case "listening":
                    // Only respond to Phonon's dictation broadcast while Lapis is the active key window
                    // AND Fn is currently held (prevents stale "listening" frames during rapid Fn spam).
                    guard self.isAppFocused, self.isFnDown else { return }
                    self.dismissTask?.cancel()
                    self.activeTrigger = .fnKey
                    if self.phase != .listening(trigger: .fnKey) {
                        withAnimation(.spring(response: 0.18, dampingFraction: 0.88)) {
                            self.phase = .listening(trigger: .fnKey)
                        }
                    }
                case "working":
                    // If the user already pressed Fn again in a rapid spam cycle, never clobber .listening.
                    guard self.isAppFocused, !self.isFnDown, self.phase != .idle else { return }
                    self.liveLevel = 0.0
                    let gen = self.fnGeneration
                    withAnimation(.spring(response: 0.18, dampingFraction: 0.88)) {
                        self.phase = .routing
                    }
                    self.armFnWatchdog(generation: gen, milliseconds: 1800)
                case "idle":
                    // Never kill an active new Fn press or middle-mouse capture if a prior tap's idle arrives late.
                    guard !self.isFnDown, !self.isMiddleDown else { return }
                    self.resetToIdle()
                default:
                    break
                }
            }
        }
        socket.onFinal = { [weak self] id, text in
            Task { @MainActor [weak self] in
                guard let self, self.activeCaptureId == id else { return }
                self.activeCaptureId = nil
                self.liveLevel = 0.0
                guard self.isAppFocused else {
                    self.resetToIdle()
                    return
                }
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
                guard self.isAppFocused else {
                    self.resetToIdle()
                    return
                }
                self.showTransientReply("Phonon: \(msg)", duration: 3.0)
            }
        }
    }

    func attach(store: WorkspaceStore) {
        self.store = store
        socket.ensureConnected()
        guard monitors.isEmpty else { return }

        // Local monitor ONLY: Phonon prompt-bar effects must never trigger when another window has focus.
        if let m = NSEvent.addLocalMonitorForEvents(
            matching: [.flagsChanged, .otherMouseDown, .otherMouseUp, .keyDown],
            handler: { [weak self] event in
                self?.handleEvent(event)
                return event
            }
        ) {
            monitors.append(m)
        }

        let center = NotificationCenter.default
        let resignApp = center.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleLostFocus()
            }
        }
        notificationObservers.append(resignApp)
    }

    func detach() {
        for m in monitors {
            NSEvent.removeMonitor(m)
        }
        monitors.removeAll()
        for obs in notificationObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        notificationObservers.removeAll()
        dismissTask?.cancel()
        routeTask?.cancel()
    }

    private func handleLostFocus() {
        isFnDown = false
        isMiddleDown = false
        fnGeneration &+= 1
        if let id = activeCaptureId {
            socket.cancelCapture(id: id)
            activeCaptureId = nil
        }
        dismissTask?.cancel()
        resetToIdle()
    }

    func dismiss() {
        isFnDown = false
        isMiddleDown = false
        fnGeneration &+= 1
        if let id = activeCaptureId {
            socket.cancelCapture(id: id)
            activeCaptureId = nil
        }
        routeTask?.cancel()
        resetToIdle()
    }

    private func handleEvent(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let onlyFn = flags.contains(.function)
                && !flags.contains(.command)
                && !flags.contains(.option)
                && !flags.contains(.control)
                && !flags.contains(.shift)
            if onlyFn && !isFnDown && !isMiddleDown {
                guard isAppFocused else { return }
                isFnDown = true
                beginFnCaptureVisual()
            } else if !onlyFn && isFnDown {
                isFnDown = false
                endFnCaptureVisual()
            }

        case .otherMouseDown:
            if event.buttonNumber == 2 && !isMiddleDown {
                guard isAppFocused, event.window?.isKeyWindow == true else { return }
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

    private func armFnWatchdog(generation: UInt64, milliseconds: Int) {
        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(milliseconds))
            guard !Task.isCancelled,
                  let self,
                  self.fnGeneration == generation,
                  !self.isFnDown,
                  !self.isMiddleDown
            else { return }
            self.resetToIdle()
        }
    }

    // Fn is natively bound by Phonon (`shortcut_mode: "fn"`), so lapis.rs keeps its
    // capture.sock listener open for 30 Hz mic RMS + state frames while Phonon pastes natively.
    private func beginFnCaptureVisual() {
        fnGeneration &+= 1
        dismissTask?.cancel()
        socket.ensureConnected()
        activeTrigger = .fnKey
        partialText = ""
        liveLevel = 0.0
        hasLiveLevel = false
        withAnimation(.spring(response: 0.16, dampingFraction: 0.88)) {
            phase = .listening(trigger: .fnKey)
        }
    }

    private func endFnCaptureVisual() {
        let gen = fnGeneration
        guard case .listening(.fnKey) = phase else {
            if !isMiddleDown {
                resetToIdle()
            }
            return
        }
        liveLevel = 0.0
        withAnimation(.spring(response: 0.16, dampingFraction: 0.88)) {
            phase = .routing
        }
        // Short fallback timeout so quick Fn taps / rapid Fn spam always settle cleanly even
        // if Phonon discards a sub-threshold tap without emitting a dictation.state transition.
        armFnWatchdog(generation: gen, milliseconds: 650)
    }

    // Middle Mouse button drives Phonon's `capture.sock` (`sink: "deliver"`, `pill: "command"`)
    // for zero-keyboard voice navigation, `rg` retrieval, and Codex DeepSeek Computer Use.
    private func beginMiddleMouseCapture() {
        fnGeneration &+= 1
        dismissTask?.cancel()
        routeTask?.cancel()
        activeTrigger = .middleMouse
        partialText = ""
        liveLevel = 0.28
        withAnimation(.spring(response: 0.18, dampingFraction: 0.88)) {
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
        let gen = fnGeneration
        withAnimation(.spring(response: 0.18, dampingFraction: 0.88)) {
            phase = .routing
        }
        armFnWatchdog(generation: gen, milliseconds: 3500)
    }

    private func handleDeliveredUtterance(_ raw: String) {
        let utterance = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !utterance.isEmpty else {
            resetToIdle()
            return
        }

        if tryHandleLocalReflex(utterance) {
            resetToIdle()
            return
        }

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

        let focusedId = store.selectedSessionId ?? ""
        let sessionLines = store.sessions.prefix(24).map { s -> String in
            let marker = s.id == focusedId ? "*" : " "
            let flag = s.needsMe ? " needs_me" : (s.unseen ? " unseen" : "")
            return "\(marker)\(s.id) | \(s.title) | \(s.category) | \(s.status)\(flag) | cwd=\(s.cwd) | log=\(s.conversationPath)"
        }.joined(separator: "\n")

        let prompt = """
        You are Elliot's fast voice-triggered DeepSeek assistant inside lapis.rs (latency-critical).
        User said: "\(utterance)"

        Active Lapis sessions (* = focused):
        \(sessionLines)

        Rules:
        - NEVER read whole transcripts. Use `rg -n` or `tail -n 30` directly on a session's `log=` JSONL path to retrieve only relevant facts fast.
        - To jump/focus/draft/send inside Lapis, use `lapis-peers` or `~/.lapis/runtime/workspace-control.sock` (`{"version":1,"request":"focusAgent","id":"..."}`).
        - Use Codex Computer Use if the user asked to click or control another app on macOS.
        - Reply in 1 plain concise sentence (<= 22 words, zero markdown, zero command narration).
        """

        withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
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
        withAnimation(.easeOut(duration: 0.18)) {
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
            liveLevel = 0.0
            hasLiveLevel = false
            activeTrigger = nil
        }
    }
}

// MARK: - Inline Prompt-Bar Phonon Audio Wave

struct PhononPromptBarWave: View {
    let energy: Double
    let isCommand: Bool
    let isRouting: Bool
    let time: TimeInterval

    private let barWeights: [Double] = [0.45, 0.82, 1.0, 0.78, 0.48]

    var body: some View {
        let boosted = pow(min(1.0, max(0.0, energy)), 0.85)
        let barColor = isCommand
            ? Color(red: 0.76, green: 0.54, blue: 0.14)
            : Color(red: 0.72, green: 0.26, blue: 0.10)
        HStack(spacing: 2.5) {
            ForEach(0..<barWeights.count, id: \.self) { idx in
                let phaseShift = Double(idx) * 0.9
                let ripple = (sin(time * (isRouting ? 2.8 : 9.0) + phaseShift) + 1.0) * 0.5
                let level: Double = isRouting
                    ? (0.14 + 0.22 * ripple)
                    : min(1.0, max(0.08, boosted * barWeights[idx] * (0.70 + 0.35 * ripple)))
                Capsule(style: .continuous)
                    .fill(barColor.opacity(0.45 + 0.50 * level))
                    .frame(width: 2.2, height: 3 + 11 * level)
            }
        }
        .frame(height: 15, alignment: .center)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.42))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(PhononPillTint.glow(command: isCommand).opacity(0.24 + 0.30 * boosted), lineWidth: 0.75)
        )
    }
}

// MARK: - Authentic Phonon Capsule (`PillView` ported 1:1 from `phonon/bar/Sources/PhononBar.swift`)

struct PhononListeningPill: View {
    let phase: PhononPillPhase
    let partialText: String
    var liveLevel: Double = 0.0
    var hasLiveLevel: Bool = false
    var activeTrigger: PhononTriggerKind? = nil
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isCommandTint: Bool {
        switch phase {
        case .listening(let trigger):
            return trigger == .middleMouse
        case .routing, .reply:
            return activeTrigger == .middleMouse
        case .idle:
            return false
        }
    }

    var body: some View {
        if phase != .idle {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
                let date = context.date
                let energy = visualEnergy(at: date)
                let size = shellSize(energy: energy)

                VStack(spacing: 6) {
                    if case .reply(let message) = phase {
                        Text(message)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(LapisTheme.textPrimary.opacity(0.92))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.black.opacity(0.72))
                            )
                            .onTapGesture { onDismiss() }
                    } else if case .listening = phase,
                              !partialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    {
                        Text(partialText)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(LapisTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .frame(maxWidth: 420)
                    }

                    // Exact Phonon obsidian capsule: `.black -> PillTint.core -> .black` with ember/amber glow.
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0),
                                    .init(
                                        color: PhononPillTint.core(command: isCommandTint)
                                            .opacity(warmth(energy)),
                                        location: 0.5
                                    ),
                                    .init(color: .black, location: 1),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .shadow(
                            color: PhononPillTint.glow(command: isCommandTint)
                                .opacity(glow(energy)),
                            radius: 4,
                            y: 1
                        )
                        .frame(width: size.width, height: size.height)
                        .frame(width: 80, height: 16, alignment: .bottom)
                        .animation(
                            .spring(response: 0.22, dampingFraction: 0.86),
                            value: size
                        )
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .bottom)))
        }
    }

    private func visualEnergy(at date: Date) -> Double {
        let t = date.timeIntervalSinceReferenceDate
        switch phase {
        case .idle, .reply:
            return 0
        case .listening:
            if hasLiveLevel {
                return min(1.0, max(0.08, liveLevel))
            }
            let breath = reduceMotion ? 0.45 : (sin(t * .pi * 2 / 1.1) + 1) / 2
            return 0.26 + breath * 0.42
        case .routing:
            let breath = reduceMotion ? 0.25 : (sin(t * .pi * 2 / 1.6) + 1) / 2
            return 0.18 + breath * 0.18
        }
    }

    private func warmth(_ energy: Double) -> Double {
        switch phase {
        case .idle, .reply:
            return 0.25
        case .listening, .routing:
            return 0.50 + energy * 0.38
        }
    }

    private func glow(_ energy: Double) -> Double {
        switch phase {
        case .idle, .reply:
            return 0.08
        case .listening, .routing:
            return 0.22 + energy * 0.12
        }
    }

    private func shellSize(energy: Double) -> CGSize {
        switch phase {
        case .idle, .reply:
            return CGSize(width: 40, height: 8)
        case .listening:
            return CGSize(width: 66 + 14 * energy, height: 13 + 3 * energy)
        case .routing:
            return CGSize(width: 38 + 10 * energy, height: 10 + 3 * energy)
        }
    }
}
