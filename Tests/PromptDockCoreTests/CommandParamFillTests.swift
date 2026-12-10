import Testing
@testable import PromptDockCore

/// 命令参数填写的按键去向（spec 16.3「参数填写」）。
@Suite struct CommandParamFillTests {

    // host 有默认值；user、port 没有
    private let params = [
        CommandParam(name: "user"),
        CommandParam(name: "host", defaultValue: "example.com"),
        CommandParam(name: "port"),
    ]

    @Test func returnFromSearchJumpsToFirstEmptyParam() {
        #expect(CommandParamFill.returnTarget(params: params, values: [:], editing: nil) == "user")
        #expect(CommandParamFill.returnTarget(params: params, values: ["user": "me"], editing: nil) == "port")
    }

    @Test func whitespaceOnlyValueCountsAsEmpty() {
        #expect(CommandParamFill.returnTarget(params: params, values: ["user": "  "], editing: nil) == "user")
    }

    @Test func returnFromSearchEntersFirstFieldWhenNothingIsEmpty() {
        // 都有值或默认值：先进第一个参数框（可改默认值），再按 ↩ 才投递
        #expect(CommandParamFill.returnTarget(params: params, values: ["user": "me", "port": "22"], editing: nil) == "user")
        #expect(CommandParamFill.returnTarget(params: [CommandParam(name: "port", defaultValue: "8080")], values: [:], editing: nil) == "port")
        #expect(CommandParamFill.returnTarget(params: [CommandParam(name: "port", defaultValue: "8080")], values: [:], editing: "port") == nil)
        // 没有参数：直接投递
        #expect(CommandParamFill.returnTarget(params: [], values: [:], editing: nil) == nil)
    }

    @Test func returnInsideFieldMovesToNextEmptyAfterCurrentOnly() {
        // 当前在 user（仍为空）：后面的 port 也空 → 跳 port
        #expect(CommandParamFill.returnTarget(params: params, values: [:], editing: "user") == "port")
        // 当前在 port（最后一个）：后面没有空参数 → 投递，不回头卡住前面的空参数
        #expect(CommandParamFill.returnTarget(params: params, values: [:], editing: "port") == nil)
        // 当前参数名已不在列表里（切换了条目）→ 按搜索框处理
        #expect(CommandParamFill.returnTarget(params: params, values: [:], editing: "gone") == "user")
    }

    @Test func tabCyclesThroughFieldsBothWays() {
        #expect(CommandParamFill.adjacent(params: params, current: "user", step: 1) == "host")
        #expect(CommandParamFill.adjacent(params: params, current: "port", step: 1) == "user")
        #expect(CommandParamFill.adjacent(params: params, current: "user", step: -1) == "port")
        #expect(CommandParamFill.adjacent(params: params, current: nil, step: 1) == "user")
        #expect(CommandParamFill.adjacent(params: [], current: nil, step: 1) == nil)
    }

    @Test func routerMapsShiftTabAndKeepsCommandDownAsMoveDown() {
        // ⌘↓ 不再单独映射（2026-12-10 用户决定去掉），与 ↓ 相同
        #expect(PanelKeyRouter.command(keyCode: 125, commandKey: true, hasMarkedText: false) == .moveDown)
        #expect(PanelKeyRouter.command(keyCode: 48, commandKey: false, shiftKey: true, hasMarkedText: false) == .cycleGroupBackward)
        #expect(PanelKeyRouter.command(keyCode: 48, commandKey: false, shiftKey: false, hasMarkedText: false) == .cycleGroup)
    }
}
