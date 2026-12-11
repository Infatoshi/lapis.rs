import AppKit
import LapisKit
import SwiftUI

extension LapisMacApp {
    static func handleHeadlessSnapIfRequested() {
        let args = CommandLine.arguments
        if let sIdx = args.firstIndex(of: "--snap-session"), sIdx + 2 < args.count {
            let targetTitle = args[sIdx + 1]
            let outPath = args[sIdx + 2]
            MainActor.assumeIsolated {
                let app = NSApplication.shared
                app.setActivationPolicy(.prohibited)
                let theme = LapisThemeStore.shared
                let cfgPath = "\(NSHomeDirectory())/.lapis-next/lapis.json"
                if let data = try? Data(contentsOf: URL(fileURLWithPath: cfgPath)),
                   let cfg = try? JSONDecoder().decode(LapisConfig.self, from: data)
                {
                    theme.apply(config: cfg)
                }
                let client = DaemonClient()
                guard let snap = try? client.listSnapshot(),
                      let sess = snap.sessions.first(where: { $0.title == targetTitle }),
                      let tr = try? client.transcript(id: sess.id, maxItems: 500)
                else {
                    print("snap-session: failed to load \(targetTitle)")
                    exit(2)
                }
                let parsed = buildThreadRows(items: tr.items, isSessionWorking: sess.status == "working")
                print("snap-session loaded \(sess.title): items=\(tr.items.count) total=\(tr.totalItems) rows=\(parsed.rows.count) trailing=\(parsed.trailingActiveSteps.count)")

                let view = ThreadView(
                    session: sess,
                    items: tr.items,
                    parsedTranscriptOverride: parsed,
                    totalItems: tr.totalItems,
                    scrollToBottomToken: 0,
                    onLoadEarlier: { _ in },
                    runningTasks: tr.runningTasks,
                    terminalError: tr.terminalError,
                    liveThought: tr.liveThought,
                    workStartedAtMs: tr.workStartedAtMs,
                    activeStepCount: tr.activeStepCount,
                    queuedPrompts: [],
                    promptHistory: [],
                    slashCommands: [],
                    harnessCatalog: [],
                    onSendPrompt: { _, _ in },
                    onAcceptOffer: { _ in },
                    onJumpNextAttention: {},
                    onToggleView: {},
                    onSelectModel: { _, _ in },
                    onSwitchHarness: { _, _, _ in },
                    onStop: {},
                    onDismissError: {}
                )
                .frame(width: 1180, height: 900)
                .preferredColorScheme(.dark)

                let host = NSHostingView(rootView: view)
                host.appearance = NSAppearance(named: .darkAqua)
                host.frame = NSRect(x: 0, y: 0, width: 1180, height: 900)
                let offscreenWindow = NSWindow(
                    contentRect: NSRect(x: -10000, y: -10000, width: 1180, height: 900),
                    styleMask: [.borderless],
                    backing: .buffered,
                    defer: false
                )
                offscreenWindow.appearance = NSAppearance(named: .darkAqua)
                offscreenWindow.contentView = host
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.35))
                host.layoutSubtreeIfNeeded()

                @MainActor
                func dumpScrolls(_ v: NSView, depth: Int = 0) {
                    if let sv = v as? NSScrollView {
                        print("  scrollView depth=\(depth) frame=\(sv.frame) clipBounds=\(sv.contentView.bounds) docFrame=\(sv.documentView?.frame ?? .zero) docSubviews=\(sv.documentView?.subviews.count ?? 0)")
                    }
                    for sub in v.subviews { dumpScrolls(sub, depth: depth + 1) }
                }
                dumpScrolls(host)

                if let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: 2360,
                    pixelsHigh: 1800,
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 0
                ) {
                    rep.size = NSSize(width: 1180, height: 900)
                    host.cacheDisplay(in: host.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: outPath))
                        print("snap-session wrote \(outPath) \(png.count) bytes")
                        exit(0)
                    }
                }
                exit(1)
            }
        }
        guard let idx = args.firstIndex(of: "--snap-ui"), idx + 1 < args.count else { return }
        let outPath = args[idx + 1]
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            let theme = LapisThemeStore.shared
            let cfgPath = "\(NSHomeDirectory())/.lapis-next/lapis.json"
            if let data = try? Data(contentsOf: URL(fileURLWithPath: cfgPath)),
               let cfg = try? JSONDecoder().decode(LapisConfig.self, from: data)
            {
                theme.apply(config: cfg)
            }

            let sampleSession = SessionInfo(
                id: "snap-1",
                title: "lapis",
                category: "apps",
                categoryColor: "#b69cff",
                harness: "agy",
                program: "/usr/local/bin/agy",
                cwd: "/tmp/lapis-workspace",
                cols: 100,
                rows: 32,
                alive: true,
                pid: 0,
                model: "Neon",
                effort: "high",
                viewMode: "thread",
                status: "idle",
                needsMe: false,
                unseen: false,
                judgeReason: "",
                conversationPath: "",
                remoteHost: "",
                contextTokens: 263_517,
                contextWindow: 1_048_576,
                mirrored: true,
                offer: OfferInfo(
                    key: "snap-offer",
                    text: "Run the offscreen Retina check, verify the full multi-line Tab autocomplete wraps cleanly with the muted italic model credit inline, and deploy the signed app to /Applications/lapis-rust.app.",
                    author: "GPT-6.2 Astra · high",
                    seen: false
                ),
                attentionRequests: [],
                turnStartedAtMs: 0,
                queueMode: "immediate"
            )
            let sidebarSessions: [(String, String, String, Bool, Bool)] = [
                ("apps", "lapis", "idle", true, false),
                ("apps", "phonon", "working", false, false),
                ("apps", "lapis-studio", "idle", false, true),
                ("infinity", "brrr", "idle", false, true),
                ("infinity", "main", "idle", false, false),
                ("minecraft", "cs", "idle", false, true),
                ("minecraft", "mkw/nsmbw", "idle", false, false),
                ("quick Qs", "SI", "idle", false, true),
                ("quick Qs", "taxes", "idle", false, true),
            ]
            let samplePhonon = PhononVoiceController()
            samplePhonon.phase = .listening(trigger: .fnKey)
            samplePhonon.liveLevel = 0.55
            samplePhonon.hasLiveLevel = true
            samplePhonon.activeTrigger = .fnKey

            let preview = HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(["apps", "infinity", "minecraft", "quick Qs"], id: \.self) { cat in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cat)
                                .font(.system(size: LapisTheme.store.sidebarCategoryFontSize, weight: .semibold))
                                .foregroundStyle(LapisTheme.textTertiary)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 2)
                            ForEach(sidebarSessions.filter { $0.0 == cat }, id: \.1) { row in
                                HStack(spacing: 8) {
                                    HarnessMark(harness: "agy", size: 15.5, tint: row.3 ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                    Text(row.1)
                                        .font(.system(size: LapisTheme.store.sidebarFontSize, weight: row.3 ? .medium : .regular))
                                        .foregroundStyle(row.3 ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                                    Spacer()
                                    if row.2 == "working" {
                                        Circle().fill(LapisTheme.activity).frame(width: 5.5, height: 5.5)
                                    } else if row.4 {
                                        Circle().fill(LapisTheme.accent).frame(width: 5.5, height: 5.5)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .frame(height: LapisTheme.store.sidebarRowHeight)
                                .background(RoundedRectangle(cornerRadius: 6).fill(row.3 ? LapisTheme.selectedBg : .clear))
                                .padding(.horizontal, 8)
                            }
                        }
                    }
                    Spacer()
                }
                .padding(.top, 42)
                .frame(width: 260, alignment: .topLeading)
                .background(LapisTheme.sidebarBg)

                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 28) {
                        Text("How clean is the updated Lapis layout with hover-only context and flowing Tab?")
                            .font(.system(size: 19))
                            .lineSpacing(6)
                            .foregroundStyle(LapisTheme.textPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(LapisTheme.cardBg))
                        VStack(alignment: .leading, spacing: 20) {
                            WorkBlockFoldView(
                                group: WorkBlockGroup(
                                    id: "snap-wb-1",
                                    steps: [
                                        TranscriptItem(id: "s1", kind: .tool, title: "cargo test", text: "ok", durationMs: 14_200, toolName: "run_command"),
                                        TranscriptItem(id: "s2", kind: .tool, title: "WorkspaceStore.swift", text: "edit", durationMs: 8_400, addedLines: 42, removedLines: 11, toolName: "edit_file"),
                                    ],
                                    summary: "ran 1 command, edited 1 file",
                                    totalDurationMs: 22_600
                                ),
                                isExpanded: false,
                                expandedSteps: .constant([]),
                                onToggle: {}
                            )
                            Text("Sidebar text is larger, viewer spacing gives paragraphs and turns room to breathe, and the hollow tab keycap flows across the full predicted prompt with inline italic model credit.")
                                .font(.system(size: 19))
                                .lineSpacing(7.5)
                                .foregroundStyle(LapisTheme.textPrimary)
                            LiveWorkingSection(
                                isWorking: true,
                                workStartedAtMs: UInt64(max(0, (Date().timeIntervalSince1970 - 18) * 1000)),
                                activeStepCount: 4,
                                liveThought: "Benchmarking 60 rapid tab switches against the cached transcript endpoint and verifying zero duplicate prompt echoes.",
                                trailingSteps: [],
                                runningTasks: [],
                                isWorkExpanded: .constant(false),
                                isTasksExpanded: .constant(false),
                                expandedSteps: .constant([]),
                                expandedTaskIds: .constant([])
                            )
                        }
                    }
                    .frame(maxWidth: 740, alignment: .leading)
                    .padding(.top, 56)

                    Spacer()

                    VStack(spacing: 14) {
                        ComposerView(
                            session: sampleSession,
                            promptHistory: [],
                            slashCommands: [],
                            harnessCatalog: [],
                            onSendPrompt: { _, _ in },
                            onAcceptOffer: { _ in },
                            onJumpNextAttention: {},
                            onToggleView: {},
                            onSelectModel: { _, _ in },
                            onSwitchHarness: { _, _, _ in },
                            onStop: {}
                        )
                        .frame(maxWidth: 740)

                        ComposerView(
                            session: sampleSession,
                            promptHistory: [],
                            slashCommands: [],
                            harnessCatalog: [],
                            onSendPrompt: { _, _ in },
                            onAcceptOffer: { _ in },
                            onJumpNextAttention: {},
                            onToggleView: {},
                            onSelectModel: { _, _ in },
                            onSwitchHarness: { _, _, _ in },
                            onStop: {}
                        )
                        .environment(samplePhonon)
                        .frame(maxWidth: 740)
                    }
                    .padding(.bottom, 26)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(LapisTheme.stageBg)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(LapisTheme.hairline, lineWidth: 1))
                .padding(EdgeInsets(top: 14, leading: 0, bottom: 8, trailing: 8))
                .background(LapisTheme.sidebarBg)
            }
            .frame(width: 1440, height: 900)
            .preferredColorScheme(.dark)

            let host = NSHostingView(rootView: preview)
            host.appearance = NSAppearance(named: .darkAqua)
            host.frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
            host.layoutSubtreeIfNeeded()
            if let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 2880,
                pixelsHigh: 1800,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) {
                rep.size = NSSize(width: 1440, height: 900)
                host.cacheDisplay(in: host.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: outPath))
                    print("snap-ui \(outPath) \(rep.pixelsWide)x\(rep.pixelsHigh) \(png.count) bytes")
                    exit(0)
                }
            }
            exit(1)
        }
    }
}
