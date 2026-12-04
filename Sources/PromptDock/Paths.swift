import Foundation

/// 数据文件位置（spec 6.1）。
enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser

    static let configFile = home.appendingPathComponent(".config/promptdock/prompts.yaml")
    static let usageDatabase = home.appendingPathComponent("Library/Application Support/PromptDock/usage.sqlite")
    static let historyDatabase = home.appendingPathComponent("Library/Application Support/PromptDock/history.sqlite")
    static let favoritesFile = home.appendingPathComponent("Library/Application Support/PromptDock/favorites.json")
    /// 声明式空分组（2026-12-03）：分组通常由条目派生，这里存「新增分组」Tab 建的空组。
    static let declaredGroupsFile = home.appendingPathComponent("Library/Application Support/PromptDock/groups.json")
    /// 声明式空分类（2026-12-03）：组名 → 分类列表，存「新增分组」Tab 建的空分类。
    static let declaredCategoriesFile = home.appendingPathComponent("Library/Application Support/PromptDock/categories.json")
    static let logFile = home.appendingPathComponent("Library/Logs/PromptDock/app.log")
}
