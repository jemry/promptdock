import Foundation

/// 数据文件位置（支持用户在「设置 -> 通用与存储」自定义纯文本配置目录；敏感凭据库固定隔离在 ~/.secrets）。
enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let customConfigDirKey = "PromptDock.customConfigDir"
    static let defaultConfigDir = home.appendingPathComponent(".config/promptdock", isDirectory: true)

    static var configDir: URL {
        if let raw = UserDefaults.standard.string(forKey: customConfigDirKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let expanded = (raw as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        return defaultConfigDir
    }

    static var isUsingCustomConfigDir: Bool {
        guard let raw = UserDefaults.standard.string(forKey: customConfigDirKey) else { return false }
        return !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static var configFile: URL { configDir.appendingPathComponent("prompts.yaml") }
    static var commandsFile: URL { configDir.appendingPathComponent("commands.yaml") }

    /// 敏感凭据隔离库（0600 权限，固定锁死在本机 ~/.secrets，绝不随自定义网盘目录同步外发）。
    static let pinboardsSecretFile = home.appendingPathComponent(".secrets/promptdock-pinboards.json")
    static let zshrcFile = home.appendingPathComponent(".zshrc")
    static let scriptsDir = home.appendingPathComponent("scripts", isDirectory: true)
    static let localBinDir = home.appendingPathComponent(".local/bin", isDirectory: true)

    static let usageDatabase = home.appendingPathComponent("Library/Application Support/PromptDock/usage.sqlite")
    static let historyDatabase = home.appendingPathComponent("Library/Application Support/PromptDock/history.sqlite")
    static let favoritesFile = home.appendingPathComponent("Library/Application Support/PromptDock/favorites.json")
    static let declaredGroupsFile = home.appendingPathComponent("Library/Application Support/PromptDock/groups.json")
    static let declaredCategoriesFile = home.appendingPathComponent("Library/Application Support/PromptDock/categories.json")
    static let logFile = home.appendingPathComponent("Library/Logs/PromptDock/app.log")

    /// 切换配置目录时，若新目录尚无配置文件，自动将旧目录的 `prompts.yaml` 与 `commands.yaml` 拷过去，确保零丢数。
    static func updateCustomConfigDirectory(_ newDir: URL?) throws {
        let oldPrompts = configFile
        let oldCommands = commandsFile
        let fm = FileManager.default

        if let newDir {
            try fm.createDirectory(at: newDir, withIntermediateDirectories: true)
            let nextPrompts = newDir.appendingPathComponent("prompts.yaml")
            let nextCommands = newDir.appendingPathComponent("commands.yaml")
            if oldPrompts.standardizedFileURL != nextPrompts.standardizedFileURL,
               fm.fileExists(atPath: oldPrompts.path),
               !fm.fileExists(atPath: nextPrompts.path) {
                try fm.copyItem(at: oldPrompts, to: nextPrompts)
            }
            if oldCommands.standardizedFileURL != nextCommands.standardizedFileURL,
               fm.fileExists(atPath: oldCommands.path),
               !fm.fileExists(atPath: nextCommands.path) {
                try fm.copyItem(at: oldCommands, to: nextCommands)
            }
            UserDefaults.standard.set(newDir.path, forKey: customConfigDirKey)
        } else {
            UserDefaults.standard.removeObject(forKey: customConfigDirKey)
        }
    }
}
