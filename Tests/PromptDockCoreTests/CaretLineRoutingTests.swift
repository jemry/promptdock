import Testing
@testable import PromptDockCore

@Suite struct CaretLineRoutingTests {
    // 2026-12-15 面板实测：340 字、6 个视觉行（含自动折行）
    let starts = [0, 22, 96, 142, 218, 265]
    let text340 = String(repeating: "a", count: 340)

    @Test func singleLineAlwaysGoesToList() {
        #expect(!CaretLineRouting.movesCaret(up: true, lineStarts: [0], text: "git", selection: 3..<3, upstream: true))
        #expect(!CaretLineRouting.movesCaret(up: false, lineStarts: [0], text: "git", selection: 0..<0, upstream: false))
        #expect(!CaretLineRouting.movesCaret(up: false, lineStarts: [0], text: "", selection: 0..<0, upstream: false))
    }

    @Test func middleLinesMoveCaret() {
        #expect(CaretLineRouting.movesCaret(up: true, lineStarts: starts, text: text340, selection: 125..<125, upstream: false))
        #expect(CaretLineRouting.movesCaret(up: false, lineStarts: starts, text: text340, selection: 125..<125, upstream: false))
    }

    @Test func firstLineUpGoesToList() {
        #expect(!CaretLineRouting.movesCaret(up: true, lineStarts: starts, text: text340, selection: 10..<10, upstream: false))
        #expect(CaretLineRouting.movesCaret(up: false, lineStarts: starts, text: text340, selection: 10..<10, upstream: false))
    }

    @Test func lastLineDownGoesToList() {
        #expect(!CaretLineRouting.movesCaret(up: false, lineStarts: starts, text: text340, selection: 340..<340, upstream: true))
        #expect(CaretLineRouting.movesCaret(up: true, lineStarts: starts, text: text340, selection: 340..<340, upstream: true))
    }

    @Test func softWrapBoundaryFollowsAffinity() {
        // 光标在 142：下游亲和 = 第 4 行行首；上游亲和 = 第 3 行行尾（自动折行处）
        #expect(CaretLineRouting.lineIndex(of: 142, lineStarts: starts, text: text340, upstream: false) == 3)
        #expect(CaretLineRouting.lineIndex(of: 142, lineStarts: starts, text: text340, upstream: true) == 2)
        #expect(CaretLineRouting.lineIndex(of: 141, lineStarts: starts, text: text340, upstream: true) == 2)
    }

    @Test func hardNewlineIgnoresUpstreamAffinity() {
        // "abc\ndef"：位置 4 前面是换行符，只能是第 2 行行首
        #expect(CaretLineRouting.lineIndex(of: 4, lineStarts: [0, 4], text: "abc\ndef", upstream: true) == 1)
    }

    @Test func trailingNewlineExtraLineIsLastLine() {
        // "abc\n" 排版出额外空行 [0, 4]，光标在 4 即最后一行
        #expect(!CaretLineRouting.movesCaret(up: false, lineStarts: [0, 4], text: "abc\n", selection: 4..<4, upstream: true))
        #expect(CaretLineRouting.movesCaret(up: true, lineStarts: [0, 4], text: "abc\n", selection: 4..<4, upstream: true))
    }

    @Test func selectionUsesHeadForUpAndTailForDown() {
        // 选中 10..<150：头在第 1 行、尾在第 4 行
        #expect(!CaretLineRouting.movesCaret(up: true, lineStarts: starts, text: text340, selection: 10..<150, upstream: false))
        #expect(CaretLineRouting.movesCaret(up: false, lineStarts: starts, text: text340, selection: 10..<150, upstream: false))
        // 选中 150..<340：尾在最后一行
        #expect(CaretLineRouting.movesCaret(up: true, lineStarts: starts, text: text340, selection: 150..<340, upstream: false))
        #expect(!CaretLineRouting.movesCaret(up: false, lineStarts: starts, text: text340, selection: 150..<340, upstream: false))
    }
}
