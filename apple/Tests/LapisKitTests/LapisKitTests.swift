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
