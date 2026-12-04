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
