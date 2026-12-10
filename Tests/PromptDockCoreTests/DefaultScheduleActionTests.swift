import Foundation
import Testing
@testable import PromptDockCore

/// 老配置没有日程动作时的一键添加（spec 9.9）。
@Suite struct DefaultScheduleActionTests {

    @Test func addsScheduleActionMatchingExampleConfig() throws {
        let library = PromptLibrary(prompts: [Prompt(id: "translate", title: "翻译", type: .action, content: "{selection}")])
        let (updated, id) = try #require(library.addingDefaultScheduleAction())
        #expect(id == "add-schedule")
        let added = try #require(updated.prompts.last)
        #expect(added.type == .action && added.output == .schedule && added.title == "加入日程")
        #expect(updated.prompts.count == 2)

        // 与示例配置中的条目一致，避免两处各写一份后走样
        let exampleURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/prompts.example.yaml")
        let example = try PromptLibraryParser.parse(String(contentsOf: exampleURL, encoding: .utf8)).library
        let fromExample = try #require(example.prompts.first { $0.id == "add-schedule" })
        #expect(added == fromExample)
    }

    @Test func doesNothingWhenAScheduleActionExists() {
        let library = PromptLibrary(prompts: [
            Prompt(id: "my-cal", title: "记日程", type: .action, content: "x", output: .schedule),
        ])
        #expect(library.addingDefaultScheduleAction() == nil)
    }

    @Test func suffixesIDWhenTaken() throws {
        let library = PromptLibrary(prompts: [Prompt(id: "add-schedule", title: "别的东西", content: "x")])
        let (_, id) = try #require(library.addingDefaultScheduleAction())
        #expect(id == "add-schedule-2")
    }
}
