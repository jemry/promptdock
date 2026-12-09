import Testing
@testable import PromptDockCore

/// 终端命令开关（spec 16.1）：默认全部关闭；写回只写非默认值；关闭时保存不新增任何键。
@Suite struct CommandSettingsTests {

    @Test func defaultsAreAllOff() {
        let s = Settings()
        #expect(s.commands.enabled == false)
        #expect(s.commands.scanZshrc == false)
        #expect(s.commands.scanScripts == false)
        #expect(s.commands.scanPastePinboards == false)
        #expect(s.commands.aiGenerate == false)
        #expect(s.hotkeys.smartDispatch == false)
        #expect(s.hotkeys.commandPanel == nil)
        #expect(s.llm.commandProvider == nil)
    }

    @Test func subSwitchesOnlyTakeEffectWhenEnabled() {
        var c = CommandScanSettings(enabled: false, scanZshrc: true, scanScripts: true,
                                    scanPastePinboards: true, aiGenerate: true)
        #expect(!c.zshrcActive && !c.scriptsActive && !c.pastePinboardsActive && !c.aiGenerateActive)
        c.enabled = true
        #expect(c.zshrcActive && c.scriptsActive && c.pastePinboardsActive && c.aiGenerateActive)
        c.scanZshrc = false
        #expect(!c.zshrcActive)
    }

    @Test func missingSectionParsesAsDefaults() throws {
        let parsed = try PromptLibraryParser.parse("version: 1\nsettings:\n  keep_history: true\nprompts: []\n")
        #expect(parsed.library.settings.commands == .default)
        #expect(parsed.library.settings.hotkeys.smartDispatch == false)
    }

    @Test func parsesAllSwitches() throws {
        let yaml = """
        version: 1
        settings:
          hotkeys:
            command_panel: "option+c"
            smart_dispatch: true
          commands:
            enabled: true
            scan_zshrc: true
            scan_scripts: false
            scan_paste_pinboards: true
            ai_generate: true
        prompts: []
        """
        let s = try PromptLibraryParser.parse(yaml).library.settings
        #expect(s.hotkeys.commandPanel == "option+c")
        #expect(s.hotkeys.smartDispatch == true)
        #expect(s.commands == CommandScanSettings(enabled: true, scanZshrc: true, scanScripts: false,
                                                  scanPastePinboards: true, aiGenerate: true))
    }

    /// 关闭状态下保存设置：不新增任何与本功能有关的键（验收：prompts.yaml 不新增任何键）。
    @Test func defaultSettingsWriteNoNewKeys() throws {
        let yaml = try ConfigWriter.replacingSettings(in: "version: 1\nprompts: []\n", with: Settings())
        for key in ["commands:", "smart_dispatch", "command_panel", "command_provider", "clip_archive",
                    "enabled", "scan_zshrc", "scan_scripts", "scan_paste_pinboards", "ai_generate"] {
            #expect(!yaml.contains(key), "默认设置写出了 \(key)")
        }
    }

    @Test func nonDefaultValuesRoundTrip() throws {
        var cases: [Settings] = []
        var s = Settings(); s.hotkeys.smartDispatch = true; cases.append(s)
        s = Settings(); s.hotkeys.commandPanel = "option+c"; cases.append(s)
        s = Settings(); s.commands.enabled = true; cases.append(s)
        s = Settings(); s.commands.scanZshrc = true; cases.append(s)
        s = Settings(); s.commands.scanScripts = true; cases.append(s)
        s = Settings(); s.commands.scanPastePinboards = true; cases.append(s)
        s = Settings(); s.commands.aiGenerate = true; cases.append(s)
        s = Settings(); s.commands = CommandScanSettings(enabled: true, scanZshrc: true, scanScripts: true,
                                                         scanPastePinboards: true, aiGenerate: true)
        cases.append(s)
        for expected in cases {
            let yaml = try ConfigWriter.replacingSettings(in: "version: 1\nprompts: []\n", with: expected)
            let parsed = try PromptLibraryParser.parse(yaml)
            #expect(parsed.warnings.isEmpty)
            #expect(parsed.library.settings == expected, "往返不一致：\n\(yaml)")
        }
    }

    @Test func onlyChangedCommandKeysAreWritten() throws {
        var s = Settings()
        s.commands.enabled = true
        let yaml = try ConfigWriter.replacingSettings(in: "version: 1\nprompts: []\n", with: s)
        #expect(yaml.contains("enabled: true"))
        for key in ["scan_zshrc", "scan_scripts", "scan_paste_pinboards", "ai_generate"] {
            #expect(!yaml.contains(key))
        }
    }

    @Test func generalFormRoundTripsSwitches() throws {
        var s = Settings()
        var form = GeneralForm(s)
        #expect(form.commandsEnabled == false && form.aiGenerate == false && form.smartDispatch == false)
        form.commandsEnabled = true
        form.aiGenerate = true
        form.scanZshrc = true
        try form.apply(to: &s)
        #expect(s.commands.enabled && s.commands.aiGenerate && s.commands.scanZshrc)
        #expect(s.hotkeys.commandPanel == nil)   // 留空 = 不注册
        #expect(GeneralForm(s) == form)
    }
}
