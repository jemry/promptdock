import Foundation
import SQLite3
import Testing
@testable import PromptDockCore

@Suite struct CommandEngineTests {

    @Test func zshrcScannerExtractsCommentsAndNeverLeaksSecrets() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let zshrc = dir.appendingPathComponent(".zshrc")
        let content = """
        # ========== 网络工具 ==========
        export PRIVATE_TOKEN="SuperSecretTokenValue999"
        API_PASSWORD="MyTopSecretPassword888"

        # 网络切换控制：netctl [status|off]
        netctl() {
          case "${1:-status}" in
            status) # 查看当前路由状态
              echo ok ;;
            off) # 关闭代理切回直连
              echo off ;;
          esac
        }

        # 启动 Wi-Fi 状态检查
        alias wifi-check="networksetup -getairportnetwork en0"
        """
        try content.write(to: zshrc, atomically: true, encoding: .utf8)

        let items = ShellCommandScanner.scanZshrc(at: zshrc)
        let byCmd = Dictionary(uniqueKeysWithValues: items.map { ($0.cmd, $0) })

        #expect(byCmd["netctl status"] != nil)
        #expect(byCmd["netctl off"] != nil)
        #expect(byCmd["wifi-check"]?.title.contains("Wi-Fi") == true)

        let dump = String(describing: items)
        #expect(!dump.contains("SuperSecretTokenValue999"))
        #expect(!dump.contains("MyTopSecretPassword888"))
        #expect(!dump.contains("PRIVATE_TOKEN"))
    }

    @Test func quickTokenExtractorExtractsIPPortDomainAndIgnoresVersionedPaths() {
        let tokens = QuickTokenExtractor.extract(
            title: "测试日志主机 root 密码",
            desc: "位于 /opt/elk7.17 目录，Kibana 面板 192.0.2.18:5601",
            comment: "# 备用隧道 `ssh tunnel-dev` 域名 ssh.example.org 端口 19050",
            cmd: "MySecretRootPass!",
            sensitive: true
        )
        let values = tokens.map(\.value)
        #expect(values.contains("192.0.2.18"))
        #expect(values.contains("192.0.2.18:5601"))
        #expect(values.contains("19050"))
        #expect(values.contains("ssh root@192.0.2.18"))
        #expect(values.contains("ssh tunnel-dev"))
        #expect(values.contains("ssh.example.org"))
        #expect(!values.contains("elk7.17"))
        #expect(!values.contains("MySecretRootPass!"))
    }

    @Test func aiAutoArchiveDeduplicatesAndLearnsNaturalQueryKeywords() throws {
        var store = CommandStoreData(custom: [], overrides: [:])
        let autoItem = CommandItem(
            id: "auto:zshrc:net-off",
            sourceKind: .autoZshrc,
            sourceLabel: "~/.zshrc:12",
            title: "切回单网模式",
            cmd: "net-off",
            category: "网络",
            keywords: ["单网"]
        )
        let catalog1 = CommandStore.mergeCatalog(store: store, autoItems: [autoItem], pinboardItems: [])

        // 1. 全新 AI 命令 -> 自动入库为 aiArchived
        let newCandidate = CommandItem(
            id: "ai:1:0",
            sourceKind: .aiCandidate,
            sourceLabel: "AI",
            title: "统计 Swift 代码行数",
            cmd: "find . -name '*.swift' | xargs wc -l",
            category: "AI生成"
        )
        let res1 = CommandStore.archiveUsedAICommand(
            candidate: newCandidate,
            naturalQuery: "统计所有 swift 行数",
            existingCatalog: catalog1,
            store: &store
        )
        #expect(!res1.deduped)
        #expect(store.custom.count == 1)
        #expect(store.custom[0].keywords.contains("swift"))

        // 2. 已存在的自动命令 -> 不重复新建，而是将口语词追加进 overrides
        let dupCandidate = CommandItem(
            id: "ai:2:0",
            sourceKind: .aiCandidate,
            sourceLabel: "AI",
            title: "切回单网",
            cmd: "net-off",
            category: "AI生成"
        )
        let catalog2 = CommandStore.mergeCatalog(store: store, autoItems: [autoItem], pinboardItems: [])
        let res2 = CommandStore.archiveUsedAICommand(
            candidate: dupCandidate,
            naturalQuery: "拔网线回家怎么关",
            existingCatalog: catalog2,
            store: &store
        )
        #expect(res2.deduped)
        #expect(res2.archivedID == "auto:zshrc:net-off")
        let mergedAfter = CommandStore.mergeCatalog(store: store, autoItems: [autoItem], pinboardItems: [])
        let updatedNetOff = mergedAfter.first { $0.id == "auto:zshrc:net-off" }
        #expect(updatedNetOff?.keywords.contains("拔网线回家怎么关") == true)
    }

    @Test func settingsRoundTripPreservesNewCommandAndClipArchiveFields() throws {
        var s = Settings()
        s.hotkeys.commandPanel = "option+c"
        s.hotkeys.smartDispatch = true
        s.llm.commandProvider = "anthropic"
        s.commands = CommandScanSettings(enabled: true, scanZshrc: true, scanScripts: false, scanPastePinboards: true)
        s.clipArchive = ClipArchiveSettings(dir: "~/Notes/Clips", split: .month)

        let yaml = try ConfigWriter.replacingSettings(in: "version: 1\nprompts: []\n", with: s)
        let parsed = try PromptLibraryParser.parse(yaml)
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.library.settings == s)
    }

    @Test func matcherSupportsKeywordPinyinInitialsAndSkipsSensitiveContent() {
        let cmdPrompt = Prompt(
            id: "cmd:net",
            title: "切回单网自由模式",
            keywords: ["拔网线", "居家办公"],
            content: "net-off"
        )
        let sensPrompt = Prompt(
            id: "pin:pwd",
            title: "服务器口令",
            keywords: ["服务器"],
            content: "bwxSecret999"
        )
        let ranked = Matcher.rank(prompts: [cmdPrompt, sensPrompt], frecency: [:], query: "bwx", skipContentIDs: ["pin:pwd"])
        #expect(ranked.map(\.prompt.id) == ["cmd:net"])
    }

    @Test func sensitiveVirtualPromptMatchesHostIPInCommentWithoutExposingPasswordInSearch() {
        let cred = CommandItem(
            id: "pin:db-prod",
            sourceKind: .pinboard,
            sourceLabel: "Paste · DB",
            title: "核心数据库只读账号口令",
            cmd: "TopSecretVaultPass88",
            category: PromptGroups.credentialsGroupName,
            keywords: ["数据库", "只读"],
            desc: "示例环境账密",
            comment: "# 关联实例 198.51.100.42:3306 备库",
            sensitive: true
        )
        let vp = cred.toVirtualPrompt()
        #expect(vp.content.isEmpty)

        // 搜备注里的 IP 能秒搜出该凭据卡片
        let byIP = Matcher.rank(prompts: [vp], frecency: [:], query: "198.51.100.42", skipContentIDs: [cred.id])
        #expect(byIP.map(\.id) == ["pin:db-prod"])

        // 搜密码明文片段绝对 0 命中
        let byPwd = Matcher.rank(prompts: [vp], frecency: [:], query: "VaultPass88", skipContentIDs: [cred.id])
        #expect(byPwd.isEmpty)
    }

    @Test func loopbackURLForcesDirectConnectionBypassingProxy() {
        let proxy = ProxySetting(host: "127.0.0.1", port: 7890)
        let ollamaURL = URL(string: "http://localhost:11434/v1/chat/completions")!
        let litellmURL = URL(string: "http://127.0.0.1:4000/v1/chat/completions")!
        let cloudURL = URL(string: "https://open.bigmodel.cn/api/paas/v4/chat/completions")!

        #expect(LLMClient.isLoopback(ollamaURL))
        #expect(LLMClient.isLoopback(litellmURL))
        #expect(!LLMClient.isLoopback(cloudURL))

        let localCfg = LLMClient.sessionConfiguration(proxy: proxy, targetURL: ollamaURL)
        #expect(localCfg.connectionProxyDictionary?.isEmpty == true)

        let cloudCfg = LLMClient.sessionConfiguration(proxy: proxy, targetURL: cloudURL)
        #expect(cloudCfg.connectionProxyDictionary?["HTTPPort"] as? Int == 7890)
    }

    @Test func clipNoteArchiverWritesFormattedMarkdownBySplitMode() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fixedDate = Date(timeIntervalSince1970: 1_796_800_000)
        let outTopic = try ClipNoteArchiver.archive(
            text: "Selected snippet",
            result: "Translated output",
            actionLabel: "英文精译",
            sourceApp: "Safari",
            targetDirectory: dir,
            split: .topic,
            now: fixedDate
        )
        #expect(outTopic.lastPathComponent.hasSuffix("Selected snippet.md"))
        let body = try String(contentsOf: outTopic, encoding: .utf8)
        #expect(body.contains("Selected snippet"))
        #expect(body.contains("Translated output"))
        #expect(body.contains("Safari"))

        let outMonth = try ClipNoteArchiver.archive(
            text: "Another note",
            result: "Summary",
            actionLabel: "提炼要点",
            sourceApp: "Arc",
            targetDirectory: dir,
            split: .month,
            now: fixedDate
        )
        #expect(outMonth.lastPathComponent == "2026-12.md")
    }

    @Test func localActionOutputModesParseAndRoundTrip() throws {
        let yaml = """
        version: 1
        prompts:
          - id: copy-raw
            title: 复制原文
            type: action
            keywords: [复制, copy]
            content: "{selection}"
            output: copy_raw
          - id: collect-raw
            title: 直接收藏到笔记
            type: action
            keywords: [收藏, clip]
            content: "{selection}"
            output: obsidian_clip
        """
        let result = try PromptLibraryParser.parse(yaml)
        #expect(result.warnings.isEmpty)
        #expect(result.library.prompts.count == 2)
        #expect(result.library.prompts[0].output == .copyRaw)
        #expect(result.library.prompts[0].output?.isLocalAction == true)
        #expect(result.library.prompts[1].output == .obsidianClip)
        #expect(result.library.prompts[1].output?.isLocalAction == true)
        #expect(OutputMode.show.isLocalAction == false)

        var modified = result.library
        modified.prompts[0].title = "复制选中原文"
        let written = try ConfigWriter.update(yaml, from: result.library, to: modified)
        let reparsed = try PromptLibraryParser.parse(written)
        #expect(reparsed.warnings.isEmpty)
        let expectedOutputs: [OutputMode?] = [.copyRaw, .obsidianClip]
        #expect(reparsed.library.prompts.map { $0.output } == expectedOutputs)
    }


    /// 额外 Shell 文件与 ~/.zshrc 定义同名 alias：按命令文本去重，先扫描的 ~/.zshrc 优先（spec 16.1）。
    @Test func extraShellFileDuplicateAliasKeepsZshrcEntry() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let zshrc = dir.appendingPathComponent(".zshrc")
        let extra = dir.appendingPathComponent("aliases.zsh")
        try "alias gs=\"git status\"\n".write(to: zshrc, atomically: true, encoding: .utf8)
        try "alias gs=\"git status -sb\"\nalias gl=\"git log\"\n".write(to: extra, atomically: true, encoding: .utf8)

        let auto = ShellCommandScanner.scanZshrc(at: zshrc)
            + ShellCommandScanner.scanZshrc(at: extra, displayPrefix: "~/.zsh/aliases.zsh")
        let merged = CommandStore.mergeCatalog(store: CommandStoreData(), autoItems: auto, pinboardItems: [])
        let gs = merged.filter { $0.cmd == "gs" }
        #expect(gs.count == 1)
        #expect(gs.first?.sourceLabel.hasPrefix("~/.zshrc") == true)
        #expect(merged.contains { $0.cmd == "gl" && $0.sourceLabel.hasPrefix("~/.zsh/aliases.zsh") })
    }

    @Test func customCommandScanPathsParseAndSerializeCleanly() throws {
        let yaml = """
        version: 1
        settings:
          commands:
            scan_zshrc: true
            scan_scripts: true
            scan_paste_pinboards: false
            extra_shell_files: ["~/.zsh/aliases.zsh", "~/.bashrc"]
            extra_script_dirs: ["~/bin", "~/dev/tools"]
        prompts: []
        """
        let loaded = try PromptLibraryParser.parse(yaml)
        #expect(loaded.library.settings.commands.extraShellFiles == ["~/.zsh/aliases.zsh", "~/.bashrc"])
        #expect(loaded.library.settings.commands.extraScriptDirs == ["~/bin", "~/dev/tools"])
        #expect(!loaded.library.settings.commands.scanPastePinboards)

        let rewritten = try ConfigWriter.update("version: 1\nprompts: []\n", from: PromptLibrary(), to: loaded.library)
        let reloaded = try PromptLibraryParser.parse(rewritten)
        #expect(reloaded.library.settings.commands.extraShellFiles == ["~/.zsh/aliases.zsh", "~/.bashrc"])
        #expect(reloaded.library.settings.commands.extraScriptDirs == ["~/bin", "~/dev/tools"])
    }
}
