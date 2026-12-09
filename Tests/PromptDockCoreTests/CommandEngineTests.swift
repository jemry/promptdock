import Foundation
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

        # 双网切换控制：netctl [status|off]
        netctl() {
          case "${1:-status}" in
            status) # 查看当前路由状态
              echo ok ;;
            off) # 关闭分流切回单网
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
            category: "网络守护",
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

    @Test func sensitiveCredentialsAreBlockedFromExternalLLMPrompts() {
        let secretItem = CommandItem(
            id: "pinboard:1",
            sourceKind: .pinboard,
            sourceLabel: "Paste",
            title: "生产库密码",
            cmd: "NEVER_SEND_THIS_SECRET_TO_LLM",
            category: "服务器与凭据",
            desc: "数据库密码",
            sensitive: true
        )
        let safeItem = CommandItem(
            id: "cmd:1",
            sourceKind: .custom,
            sourceLabel: "备忘",
            title: "查看监听端口",
            cmd: "lsof -iTCP:8080",
            category: "排障备忘",
            sensitive: false
        )
        let prompts = CommandAIService.buildSuggestPrompts(query: "查端口", catalog: [secretItem, safeItem])
        #expect(!prompts.user.contains("NEVER_SEND_THIS_SECRET_TO_LLM"))
        #expect(prompts.user.contains("lsof -iTCP:8080"))

        let plan = CommandAIService.planExplain(commandText: "NEVER_SEND_THIS_SECRET_TO_LLM", catalog: [secretItem, safeItem])
        if case .blockedLocalSensitive(let msg) = plan {
            #expect(msg.contains("已拦截外发"))
        } else {
            Issue.record("Sensitive credential was not blocked from explain request")
        }
    }

    @Test func settingsRoundTripPreservesNewCommandAndClipArchiveFields() throws {
        var s = Settings()
        s.hotkeys.commandPanel = "option+c"
        s.hotkeys.smartDispatch = false
        s.llm.commandProvider = "anthropic"
        s.commands = CommandScanSettings(scanZshrc: true, scanScripts: false, scanPastePinboards: true)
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
}
