import Foundation
import LapisKit
import Testing

@Test func effortTonePaletteCoversAllLevels() {
    #expect(EffortTone.from("low")?.hexRGB == "#9CA3AF")
    #expect(EffortTone.from("MEDIUM")?.hexRGB == "#38BDF8")
    #expect(EffortTone.from("high")?.hexRGB == "#EAB308")
    #expect(EffortTone.from("xhigh")?.hexRGB == "#F97316")
    #expect(EffortTone.from("max")?.hexRGB == "#A855F7")
    #expect(EffortTone.from("unknown") == nil)
}

@Test func defaultSocketPathStaysIsolatedUnderLapisNext() {
    let path = DaemonClient.defaultSocketPath()
    #expect(path.contains(".lapis-next/runtime/lapisd.sock"))
}

@Test func renderFrameDecodesStyledRuns() throws {
    let json = """
    {
      "cols": 80,
      "rows": 24,
      "cursorCol": 4,
      "cursorRow": 1,
      "cursorVisible": true,
      "defaultFg": 15066597,
      "defaultBg": 1118740,
      "lines": [
        [{"text": "sky", "fg": 3718648, "bg": 1118740, "flags": 1}]
      ]
    }
    """
    let frame = try JSONDecoder().decode(RenderFrame.self, from: Data(json.utf8))
    #expect(frame.cols == 80 && frame.rows == 24)
    #expect(frame.cursorCol == 4 && frame.cursorRow == 1 && frame.cursorVisible)
    #expect(frame.lines.first?.first?.text == "sky")
    #expect(frame.lines.first?.first?.isBold == true)
}

@Test func threadGroupingBuildsWorkBlocksAndActiveTrailingSteps() {
    let items: [TranscriptItem] = [
        TranscriptItem(id: "p1", kind: .prompt, title: "You", text: "Fix tab switching"),
        TranscriptItem(id: "t1", kind: .tool, title: "cargo test", text: "ok", durationMs: 2500, toolName: "run_command"),
        TranscriptItem(id: "t2", kind: .tool, title: "WorkspaceStore.swift", text: "diff", durationMs: 1200, addedLines: 18, removedLines: 4, toolName: "edit_file"),
        TranscriptItem(id: "r1", kind: .reply, title: "Assistant", text: "Done."),
        TranscriptItem(id: "t3", kind: .thinking, title: "Thought", text: "Checking next step", status: "running"),
    ]
    let parsed = buildThreadRows(items: items, isSessionWorking: true)
    #expect(parsed.rows.count == 3)
    #expect(parsed.trailingActiveSteps.count == 1)
    if case .workBlock(let group) = parsed.rows[1] {
        #expect(group.totalDurationMs == 3700)
        #expect(group.summary == "ran 1 command, edited 1 file")
    } else {
        Issue.record("Expected workBlock at row 1")
    }
}

@Test func promptNormalizationDeduplicatesWhitespaceDifferences() {
    let a = WorkspaceStore.normalizePromptText("  fix   this\n  bug  ")
    let b = WorkspaceStore.normalizePromptText("fix this bug")
    #expect(a == b)
}

@Test func buildThreadRowsHandlesThousandItemsFast() {
    var items: [TranscriptItem] = []
    items.reserveCapacity(1000)
    for i in 0..<200 {
        items.append(TranscriptItem(id: "p\(i)", kind: .prompt, title: "You", text: "Prompt \(i)"))
        items.append(TranscriptItem(id: "th\(i)", kind: .thinking, title: "Thought", text: "Thinking \(i)", durationMs: 400))
        items.append(TranscriptItem(id: "c\(i)", kind: .tool, title: "cmd", text: "run", durationMs: 900, toolName: "run_command"))
        items.append(TranscriptItem(id: "e\(i)", kind: .tool, title: "file.swift", text: "edit", durationMs: 500, addedLines: 5, removedLines: 2, toolName: "edit_file"))
        items.append(TranscriptItem(id: "r\(i)", kind: .reply, title: "Assistant", text: "Reply \(i)"))
    }
    let t0 = ContinuousClock.now
    let parsed = buildThreadRows(items: items, isSessionWorking: false)
    let elapsed = ContinuousClock.now - t0
    #expect(parsed.rows.count == 600)
    #expect(parsed.trailingActiveSteps.isEmpty)
    #expect(elapsed < .milliseconds(500))
}
