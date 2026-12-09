import AppKit
import PromptDockCore
import SwiftUI

/// 设置窗口（spec 9.5）：通用、模型服务、提示词三页，保存时只重写 prompts.yaml 中有变化的段。
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    /// 当前窗口的模型：外部（清空历史等）直接更新其中数据。
    private(set) weak var currentModel: SettingsModel?
    /// 返回 nil 表示成功，否则为错误信息。
    var onSave: ((PromptLibrary, PromptLibrary) -> String?)?
    /// 快捷键录制开始 / 结束，用于暂停和恢复全局快捷键。
    var onHotkeyRecording: ((Bool) -> Void)?

    /// - Parameter promptID: 提示词页打开时选中的条目（截图验证与外部脚本用）；找不到时选第一条。
    func show(library: PromptLibrary, tab: SettingsTab = .general, promptID: String? = nil,
              commandCatalog: [CommandItem] = [], commandStore: CommandStoreData = CommandStoreData(),
              historyEntries: [HistoryEntry] = [],
              onCommandsSaved: ((CommandStoreData) -> Void)? = nil,
              onCopyHistory: ((String) -> Void)? = nil,
              onClearHistory: (() -> Void)? = nil,
              onConfigDirChanged: (() -> Void)? = nil) {
        let model = SettingsModel(library: library)
        model.tab = tab
        if let promptID, let row = model.prompts.first(where: { $0.form.id == promptID }) {
            model.promptSelection = row.id
        }
        model.onSave = { [weak self] base, target in self?.onSave?(base, target) }
        model.onHotkeyRecording = { [weak self] in self?.onHotkeyRecording?($0) }
        model.loadCommands(catalog: commandCatalog, store: commandStore)
        model.historyEntries = historyEntries
        model.onCommandsSaved = onCommandsSaved
        model.onCopyHistory = onCopyHistory
        model.onClearHistory = onClearHistory
        model.onConfigDirChanged = onConfigDirChanged
        currentModel = model
        let host = NSHostingController(rootView: SettingsView(model: model))
        if let window {
            window.contentViewController = host
        } else {
            let w = NSWindow(contentViewController: host)
            w.title = "PromptDock 设置"
            w.styleMask = NSWindow.StyleMask(arrayLiteral: .titled, .closable, .miniaturizable, .resizable)
            // 通用页加了「词汇收藏」分组，默认高度要能一屏放下；小屏不超过可用高度
            let available = (NSScreen.main?.visibleFrame.height ?? 900) - 60
            w.setContentSize(NSSize(width: 860, height: min(820, available)))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        // 从面板（nonactivatingPanel，应用未激活）打开时，协作式 activate() 会被系统拒绝，
        // 设置窗口压在前台应用后面；与调用历史窗口一样强制激活（2026-11-20 日志实测 appActive=false）
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

enum SettingsTab: String { case general, providers, commands, prompts, history }

struct ProviderRow: Identifiable, Equatable {
    let id = UUID()
    var form: ProviderForm
    /// 新增且未保存的服务可以改名；已有服务改名会让引用它的条目和钥匙串记录失效，不允许。
    var isNew: Bool
}

struct PromptRow: Identifiable, Equatable {
    let id = UUID()
    var form: PromptForm
    /// id 关联使用记录（frecency），已保存的条目不允许改 id。
    var isNew: Bool
}

@MainActor @Observable
final class SettingsModel {
    var general: GeneralForm
    var rows: [ProviderRow]
    var defaultProvider: String
    var tab = SettingsTab.general
    var selection: ProviderRow.ID?
    var keyStatus: [String: Bool] = [:]
    var keyInput = ""
    var message: String?
    var isError = false
    /// 快捷键录制被拒绝的原因（按提示词面板 / 动作面板分别显示）。
    var hotkeyHint: [String: String] = [:]
    var onHotkeyRecording: ((Bool) -> Void)?
    var prompts: [PromptRow]
    var promptSelection: PromptRow.ID?
    var promptQuery = ""
    private var base: PromptLibrary
    var onSave: ((PromptLibrary, PromptLibrary) -> String?)?
    /// 面板「新增分组」Tab 建的空分组 / 空分类（只读，设置页下拉用，2026-12-04）。
    private let declaredGroups = DeclaredGroupsStore(fileURL: Paths.declaredGroupsFile).groups
    private let declaredCategories = DeclaredCategoriesStore(fileURL: Paths.declaredCategoriesFile).all

    /// 以表单当前值（含未保存修改）派生分组，供下拉选择。
    private var groupingSnapshot: [Prompt] {
        prompts.map { row in
            let group = row.form.group.trimmingCharacters(in: .whitespaces)
            let category = row.form.category.trimmingCharacters(in: .whitespaces)
            return Prompt(id: row.form.id, title: "", group: group.isEmpty ? nil : group,
                          category: category.isEmpty ? nil : category, content: "")
        }
    }

    var groupOptions: [String] {
        PromptGroups.groupOptions(of: groupingSnapshot, declared: declaredGroups)
    }

    func categoryOptions(in group: String) -> [String] {
        let name = group.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return [] }
        return PromptGroups.categories(of: groupingSnapshot, group: name, declared: declaredCategories[name] ?? [])
    }

    init(library: PromptLibrary) {
        base = library
        let settings = library.settings
        let promptRows = library.prompts.map { PromptRow(form: PromptForm($0), isNew: false) }
        prompts = promptRows
        promptSelection = promptRows.first?.id
        general = GeneralForm(settings)
        rows = settings.providers.keys.sorted().compactMap { settings.providers[$0] }
            .map { ProviderRow(form: ProviderForm($0), isNew: false) }
        defaultProvider = settings.llm.provider
        selection = rows.first(where: { $0.form.name == settings.llm.provider })?.id ?? rows.first?.id
        refreshKeyStatus()
    }

    var selectedIndex: Int? { rows.firstIndex { $0.id == selection } }

    func refreshKeyStatus() {
        // 只查是否存在，不读取内容（不会触发钥匙串授权框）
        keyStatus = Dictionary(uniqueKeysWithValues: rows.map {
            ($0.form.name, KeychainStore.hasAPIKey(provider: $0.form.name))
        })
    }

    func addProvider() {
        var name = "new"
        var n = 2
        while rows.contains(where: { $0.form.name == name }) { name = "new\(n)"; n += 1 }
        let row = ProviderRow(form: ProviderForm(name: name, baseURL: "https://", model: ""), isNew: true)
        rows.append(row)
        selection = row.id
    }

    func removeSelected() {
        guard let i = selectedIndex else { return }
        rows.remove(at: i)
        selection = rows.indices.contains(i) ? rows[i].id : rows.last?.id
    }

    func saveKey() {
        guard let i = selectedIndex else { return }
        let name = rows[i].form.name
        let key = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ProviderForm.isValidName(name), !key.isEmpty else { return }
        let status = KeychainStore.saveAPIKey(key, provider: name)
        keyInput = ""
        if status == errSecSuccess {
            Log.info("已保存 \(name) 的 API Key")
            show("已保存「\(name)」的 API Key", error: false)
        } else {
            Log.error("保存 \(name) 的 API Key 失败：OSStatus \(status)")
            show("保存 API Key 失败：OSStatus \(status)", error: true)
        }
        refreshKeyStatus()
    }

    func clearKey() {
        guard let i = selectedIndex else { return }
        let name = rows[i].form.name
        KeychainStore.deleteAPIKey(provider: name)
        Log.info("已清除 \(name) 的 API Key")
        show("已清除「\(name)」的 API Key", error: false)
        refreshKeyStatus()
    }

    // MARK: 提示词

    var promptIndex: Int? { prompts.firstIndex { $0.id == promptSelection } }

    var filteredPrompts: [PromptRow] {
        let q = promptQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return prompts }
        return prompts.filter {
            [$0.form.title, $0.form.id, $0.form.keywords, $0.form.tags, $0.form.group, $0.form.category].contains { $0.lowercased().contains(q) }
        }
    }

    var providerNames: [String] { rows.map(\.form.name) }

    func addPrompt(type: PromptType) {
        let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)", timeZone: .current, calendar: .current))
        var id = "\(type == .action ? "action" : "prompt")-\(stamp)"
        var n = 2
        while prompts.contains(where: { $0.form.id == id }) { id = "\(id)-\(n)"; n += 1 }
        let content = type == .action ? "（在这里写指令）\n\n{selection}\n" : ""
        let row = PromptRow(form: PromptForm(id: id, title: type == .action ? "新动作" : "新提示词", type: type, content: content), isNew: true)
        prompts.append(row)
        promptQuery = ""
        promptSelection = row.id
    }

    func removeSelectedPrompt() {
        guard let i = promptIndex else { return }
        prompts.remove(at: i)
        let visible = filteredPrompts
        promptSelection = visible.indices.contains(i) ? visible[i].id : visible.last?.id
    }

    // MARK: 命令与看板（2026-12-09 收编）

    /// 合并目录（编辑视图用）；commandStore 是写盘数据源。
    var commandRows: [CommandItem] = []
    var commandSelection: String?
    var commandQuery = ""
    var commandShowHidden = false
    /// 编辑表单草稿（本机无 SwiftUIMacros，不能 @State，统一放模型层）。
    var cmdTitle = ""
    var cmdText = ""
    var cmdCategory = ""
    var cmdKeywords = ""
    var cmdDesc = ""
    var cmdComment = ""
    var cmdHidden = false
    var cmdSensitive = false
    var cmdSourceLabel = ""
    var cmdIsDeletable = false
    var cmdWarn = false
    private(set) var commandStore = CommandStoreData()
    var onCommandsSaved: ((CommandStoreData) -> Void)?

    func loadCommands(catalog: [CommandItem], store: CommandStoreData) {
        commandRows = catalog
        commandStore = store
        if commandSelection == nil { commandSelection = catalog.first?.id }
        syncCommandDraft()
    }

    var filteredCommands: [CommandItem] {
        commandRows.filter { cmd in
            if cmd.hidden && !commandShowHidden { return false }
            let q = commandQuery.trimmingCharacters(in: .whitespaces).lowercased()
            if q.isEmpty { return true }
            return [cmd.title, cmd.cmd, cmd.category, cmd.desc, cmd.comment]
                .contains { $0.lowercased().contains(q) }
                || cmd.keywords.contains { $0.lowercased().contains(q) }
                || cmd.quickTokens.contains { $0.value.lowercased().contains(q) }
        }
    }

    var selectedCommandIndex: Int? { commandRows.firstIndex { $0.id == commandSelection } }

    /// 随命令文本实时预演速拷胶囊（与面板同一提取通道）。
    var quickTokenPreview: [QuickCopyToken] {
        QuickTokenExtractor.extract(
            title: cmdTitle, desc: cmdDesc, comment: cmdComment,
            cmd: cmdText, sensitive: cmdSensitive)
    }

    /// 选中命令的分类 chips：全部 / 凭据 / 其余分类。
    var commandCategories: [String] {
        var seen: [String] = []
        for cmd in commandRows where !seen.contains(cmd.category) { seen.append(cmd.category) }
        return seen
    }

    func selectCommand(_ id: String) {
        commandSelection = id
        syncCommandDraft()
    }

    private func syncCommandDraft() {
        guard let i = selectedCommandIndex else {
            cmdTitle = ""; cmdText = ""; cmdCategory = ""; cmdKeywords = ""
            cmdDesc = ""; cmdComment = ""; cmdHidden = false; cmdSensitive = false
            cmdSourceLabel = ""; cmdIsDeletable = false; cmdWarn = false
            return
        }
        let cmd = commandRows[i]
        cmdTitle = cmd.title; cmdText = cmd.cmd; cmdCategory = cmd.category
        cmdKeywords = cmd.keywords.joined(separator: " ")
        cmdDesc = cmd.desc; cmdComment = cmd.comment
        cmdHidden = cmd.hidden; cmdSensitive = cmd.sensitive
        cmdSourceLabel = cmd.sourceLabel; cmdWarn = cmd.warn
        cmdIsDeletable = cmd.sourceKind == .custom || cmd.sourceKind == .aiArchived
    }

    func addCustomCommand() {
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let item = CommandItem(
            id: "cmd:custom-\(stamp)", sourceKind: .custom, sourceLabel: "自定义",
            title: "新命令", cmd: "echo <参数>", category: "个人脚本",
            keywords: [], desc: "", comment: "")
        commandStore.custom.insert(item, at: 0)
        commandRows.insert(item, at: 0)
        commandSelection = item.id
        syncCommandDraft()
    }

    /// 保存编辑：自定义/AI 沉淀条目直接改 custom 层；zshrc/脚本/看板自动项写 overrides 覆盖层（不碰源）。
    func saveCommandEdit() {
        guard let i = selectedCommandIndex else { return }
        let original = commandRows[i]
        let keywords = cmdKeywords.split(whereSeparator: { ",，、 ".contains($0) }).map(String.init)
        var updated = original
        updated.title = cmdTitle.trimmingCharacters(in: .whitespaces)
        updated.cmd = cmdText
        updated.category = cmdCategory.trimmingCharacters(in: .whitespaces)
        updated.keywords = keywords
        updated.desc = cmdDesc
        updated.comment = cmdComment
        updated.hidden = cmdHidden
        // quickTokens/params 随新文本重建（与条目初始化同一通道）
        updated.params = updated.sensitive ? [] : CommandParameterParser.extract(from: updated.cmd)
        updated.quickTokens = QuickTokenExtractor.extract(
            title: updated.title, desc: updated.desc, comment: updated.comment,
            cmd: updated.cmd, sensitive: updated.sensitive)

        if let idx = commandStore.custom.firstIndex(where: { $0.id == original.id }) {
            commandStore.custom[idx] = updated
        } else {
            var ov = commandStore.overrides[original.id] ?? CommandOverride()
            ov.title = updated.title
            ov.cmd = updated.cmd
            ov.category = updated.category
            ov.keywords = updated.keywords
            ov.desc = updated.desc
            ov.comment = updated.comment
            ov.hidden = updated.hidden
            commandStore.overrides[original.id] = ov
        }
        commandRows[i] = updated
        onCommandsSaved?(commandStore)
        show("命令已保存并生效", error: false)
    }

    func deleteSelectedCommand() {
        guard let i = selectedCommandIndex, cmdIsDeletable else { return }
        commandStore.custom.removeAll { $0.id == commandSelection }
        commandRows.remove(at: i)
        commandSelection = commandRows.first?.id
        syncCommandDraft()
        onCommandsSaved?(commandStore)
        show("已删除", error: false)
    }

    // MARK: 模型连通性测试（⚡）

    var isPinging = false
    var pingStatus: String?
    var pingIsError = false

    func pingSelectedProvider() {
        guard let i = selectedIndex, !isPinging else { return }
        let form = rows[i].form
        let provider: ProviderConfig
        do { provider = try form.validated() }
        catch {
            pingIsError = true
            pingStatus = "\(error)"
            return
        }
        isPinging = true
        pingIsError = false
        pingStatus = "正在连接 \(provider.baseURL.host ?? "")…"
        Task { @MainActor in
            let started = Date()
            do {
                // 设置窗口是可交互窗口，readAPIKey 触发的钥匙串授权框可正常输入
                let key = KeychainStore.readAPIKey(provider: form.name)
                let (ms, sample) = try await CommandAIService.pingProvider(
                    provider: provider, apiKey: key, proxy: base.settings.network.proxy)
                let total = Int(Date().timeIntervalSince(started) * 1000)
                pingStatus = "⚡ 连通成功 · 首包 \(ms)ms / 总耗时 \(total)ms · 响应「\(sample.prefix(24))」"
            } catch {
                pingIsError = true
                pingStatus = "连通失败：\(error.localizedDescription)"
            }
            isPinging = false
        }
    }

    /// 预设模板一键套用（localhost 本机模型与 GLM/DeepSeek 云端通道）。
    func applyPreset(_ preset: ProviderPreset) {
        guard let i = selectedIndex else { return }
        if rows[i].isNew, !rows.contains(where: { $0.form.name == preset.suggestedName }) {
            rows[i].form.name = preset.suggestedName
        }
        rows[i].form.protocolType = preset.protocolType
        rows[i].form.baseURL = preset.baseURL
        rows[i].form.model = preset.model
        rows[i].form.extraBody = preset.extraBody
        show("已套用「\(preset.label)」模板，按需改模型名并保存", error: false)
    }

    // MARK: 调用历史台账（2026-12-09 收编：含 ⌘K AI 生命令与命令解释）

    var historyEntries: [HistoryEntry] = []
    var historyQuery = ""
    var onCopyHistory: ((String) -> Void)?
    var onClearHistory: (() -> Void)?

    var filteredHistory: [HistoryEntry] {
        let q = historyQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return historyEntries }
        return historyEntries.filter {
            [$0.title, $0.target, $0.input, $0.output].contains { $0.lowercased().contains(q) }
        }
    }

    /// ⌘K 生命令与命令解释走 recordHistory 时以标题区分类型，这里按标题归类筛选。
    var historyKinds: [(label: String, filter: (HistoryEntry) -> Bool)] {
        [
            ("全部", { _ in true }),
            ("⌘K AI 生命令", { $0.title.contains("AI 生命令") }),
            ("📖 命令解释", { $0.title.contains("命令解释") }),
            ("⚡ 划词动作", { !$0.title.contains("AI 生命令") && !$0.title.contains("命令解释") }),
        ]
    }

    // MARK: 配置目录切换回调

    var onConfigDirChanged: (() -> Void)?

    func chooseConfigDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "选择"
        panel.message = "选择 prompts.yaml 与 commands.yaml 的存放目录"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Paths.updateCustomConfigDirectory(url)
            show("配置目录已切换，正在重新加载", error: false)
            onConfigDirChanged?()
        } catch {
            show("切换失败：\(error.localizedDescription)", error: true)
        }
    }

    func resetConfigDirectory() {
        do {
            try Paths.updateCustomConfigDirectory(nil)
            show("已恢复默认配置目录，正在重新加载", error: false)
            onConfigDirChanged?()
        } catch {
            show("恢复失败：\(error.localizedDescription)", error: true)
        }
    }

    // MARK: 保存

    func save() {
        var target = base
        do {
            try general.apply(to: &target.settings)
            try ProviderListValidator.apply(rows.map(\.form), defaultProvider: defaultProvider, to: &target.settings)
            target.prompts = try PromptListValidator.validate(prompts.map(\.form), providers: Set(target.settings.providers.keys))
        } catch {
            show("\(error)", error: true)
            return
        }
        guard target != base else {
            show("没有改动", error: false)
            return
        }
        if let failure = onSave?(base, target) {
            show(failure, error: true)
            return
        }
        base = target
        for i in rows.indices { rows[i].isNew = false }
        for i in prompts.indices { prompts[i].isNew = false }
        refreshKeyStatus()
        show("已保存并生效", error: false)
    }

    private func show(_ text: String, error: Bool) {
        message = text
        isError = error
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $model.tab) {
                GeneralTab(model: model).tabItem { Text("通用与存储") }.tag(SettingsTab.general)
                ProvidersTab(model: model).tabItem { Text("模型服务") }.tag(SettingsTab.providers)
                CommandsTab(model: model).tabItem { Text("终端命令与看板") }.tag(SettingsTab.commands)
                PromptsTab(model: model).tabItem { Text("提示词与动作") }.tag(SettingsTab.prompts)
                HistoryTab(model: model).tabItem { Text("调用历史台账") }.tag(SettingsTab.history)
            }
            .padding([.top, .horizontal], 12)

            HStack {
                if let message = model.message {
                    Text(message)
                        .foregroundStyle(model.isError ? Color.red : Color.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
                Spacer()
                Text("保存后写入 prompts.yaml（原文件备份为 prompts.yaml.bak）")
                    .font(.caption).foregroundStyle(.secondary)
                Button("保存") { model.save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
            }
            .padding(12)
        }
        .frame(minWidth: 780, minHeight: 560)
        .tint(Color.dockAccent)
    }
}

private struct GeneralTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section("快捷键") {
                hotkeyRow("智能主面板（⌥Space 分流）", key: "prompt", text: $model.general.promptPanel)
                hotkeyRow("划词动作面板", key: "action", text: $model.general.actionPanel)
                hotkeyRow("终端命令直达（默认 ⌥C）", key: "command", text: $model.general.commandPanel)
                Toggle("⌥Space 智能分流（有选区→划词动作，无选区→统一检索）", isOn: $model.general.smartDispatch)
                Text("点击后按下组合键录制，至少包含一个修饰键（⌃⌥⇧⌘）；Esc 取消。录制期间全局快捷键暂停。终端宿主（Ghostty / iTerm2 / Terminal / Warp / WezTerm）按 ↩ 只上屏不执行，防误触强制开启")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("粘贴") {
                Toggle("粘贴后恢复原剪贴板", isOn: $model.general.restoreClipboard)
                Stepper(value: $model.general.restoreDelayMs, in: 0...5000, step: 100) {
                    Text("恢复延迟：\(model.general.restoreDelayMs) 毫秒")
                }
                .disabled(!model.general.restoreClipboard)
            }
            Section("模型") {
                Picker("Anthropic 默认 effort", selection: $model.general.effort) {
                    ForEach(["low", "medium", "high", "xhigh", "max"], id: \.self) { Text($0).tag($0) }
                }
                Text("仅对 Anthropic 官方接口生效；单个服务可在「模型服务」页覆盖")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("网络") {
                TextField("HTTP 代理", text: $model.general.proxy, prompt: Text("留空跟随系统代理，例如 http://127.0.0.1:7890"))
            }
            storageSection
            clipArchiveSection
            Section("终端命令扫描源") {
                Toggle("~/.zshrc（自动跳过 export 密钥行）", isOn: $model.general.scanZshrc)
                Toggle("~/scripts 与 ~/.local/bin 脚本目录", isOn: $model.general.scanScripts)
                Toggle("Paste 收藏看板（隔离库 ~/.secrets，0600）", isOn: $model.general.scanPastePinboards)
                Text("扫描结果与覆盖层可在「终端命令与看板」页查看和校准；保存后立即重扫")
                    .font(.caption).foregroundStyle(.secondary)
            }
            vocabularySection
            scheduleSection
        }
        .formStyle(.grouped)
    }

    /// 通用与存储：纯文本配置目录可自选（UserDefaults 存偏好），SQLite 与敏感库固定位置。
    private var storageSection: some View {
        Section("存储位置") {
            LabeledContent("配置目录") {
                HStack(spacing: 8) {
                    Text(Paths.isUsingCustomConfigDir
                         ? VocabularyLocator.display(Paths.configDir)
                         : "默认：~/.config/promptdock/")
                        .foregroundStyle(Paths.isUsingCustomConfigDir ? .primary : .secondary)
                        .lineLimit(1).truncationMode(.middle)
                        .help(Paths.configDir.path)
                    Button("选择目录…") { model.chooseConfigDirectory() }
                    Button("恢复默认") { model.resetConfigDirectory() }
                        .disabled(!Paths.isUsingCustomConfigDir)
                    Button {
                        NSWorkspace.shared.open(Paths.configDir)
                    } label: { Image(systemName: "folder") }
                    .help("在 Finder 中打开")
                }
            }
            LabeledContent("使用统计") {
                HStack(spacing: 8) {
                    Text("usage.sqlite · history.sqlite").foregroundStyle(.secondary).lineLimit(1)
                    Button {
                        NSWorkspace.shared.open(Paths.usageDatabase.deletingLastPathComponent())
                    } label: { Image(systemName: "folder") }
                    .help("打开应用数据目录")
                }
            }
            LabeledContent("敏感凭据库") {
                Text("🔒 ~/.secrets/promptdock-pinboards.json · 权限 0600 · 本机独占，不进网盘与模型上下文")
                    .foregroundStyle(.secondary).lineLimit(1)
            }
            Text("提示词 prompts.yaml 与命令库 commands.yaml 为纯文本，可纳入 git；切换目录时自动把旧目录文件拷贝到新目录，零丢数")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// 划词与剪藏的笔记归档目录（默认自动关联活跃 Obsidian 库的 剪藏/划词收集/）。
    private var clipArchiveSection: some View {
        let configured = !model.general.clipArchiveDir.trimmingCharacters(in: .whitespaces).isEmpty
        let autoDir = ObsidianVaultLocator.locate().map { ClipNoteArchiver.defaultSubfolder(inVault: $0) }
        return Section("笔记归档（划词剪藏）") {
            LabeledContent("保存目录") {
                HStack(spacing: 8) {
                    if configured {
                        Text(model.general.clipArchiveDir).lineLimit(1).truncationMode(.middle)
                    } else if let autoDir {
                        Text("自动：\(VocabularyLocator.display(autoDir))").foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    } else {
                        Text("未找到 Obsidian 库，请在「选择目录…」中指定").foregroundStyle(.secondary)
                    }
                    Button("选择目录…") { chooseClipArchiveDir() }
                    Button("自动") { model.general.clipArchiveDir = "" }.disabled(!configured)
                    if let target = configured ? URL(fileURLWithPath: (model.general.clipArchiveDir as NSString).expandingTildeInPath) : autoDir {
                        Button {
                            try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(target)
                        } label: { Image(systemName: "folder") }
                        .help("在 Finder 中打开")
                    }
                }
            }
            Picker("文件拆分", selection: $model.general.clipArchiveSplit) {
                Text("按主题智能归档").tag(ClipArchiveSplit.topic)
                Text("按月（YYYY-MM.md）").tag(ClipArchiveSplit.month)
                Text("按日（YYYY-MM-DD.md）").tag(ClipArchiveSplit.day)
                Text("单条独立文件").tag(ClipArchiveSplit.single)
            }
            Text("动作结果页「📑 存入笔记」把原文与结果写入该目录；自动 = 活跃 Obsidian 库的「剪藏/划词收集/」")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func chooseClipArchiveDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "选择"
        panel.message = "选择划词剪藏的笔记归档目录"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.general.clipArchiveDir = VocabularyLocator.display(url)
    }

    /// 日程（spec 9.9）：output: schedule 动作写入的默认日历、清单、时长与提醒。
    private var scheduleSection: some View {
        Section("日程") {
            TextField("默认日历", text: $model.general.scheduleCalendar, prompt: Text("留空用系统默认日历"))
            TextField("默认提醒事项清单", text: $model.general.scheduleReminderList, prompt: Text("留空用系统默认清单"))
            Stepper(value: $model.general.scheduleDuration, in: 5...1440, step: 5) {
                Text("默认时长：\(model.general.scheduleDuration) 分钟")
            }
            Picker("日程提醒", selection: $model.general.scheduleAlert) {
                Text("不提醒").tag(ScheduleSettings.noAlert)
                Text("准时").tag(0)
                ForEach([5, 10, 15, 30, 60], id: \.self) { Text("提前 \($0) 分钟").tag($0) }
                if ![ScheduleSettings.noAlert, 0, 5, 10, 15, 30, 60].contains(model.general.scheduleAlert) {
                    Text("提前 \(model.general.scheduleAlert) 分钟").tag(model.general.scheduleAlert)
                }
            }
            Text("给动作设置「结果：日程 / 待办」后，⌥⇧Space 选中文字或直接输入，模型解析后在确认卡上按 ↩ 写入系统日历或提醒事项。日历名需与「日历」应用里的名字一致，找不到时用系统默认")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// 词汇收藏（spec 9.8）：保存位置（选择 / 自动 / 在 Finder 中显示）+ 文件拆分。
    private var vocabularySection: some View {
        let configured = !model.general.vocabularyDir.trimmingCharacters(in: .whitespaces).isEmpty
        var current = VocabularySettings()
        current.dir = configured ? model.general.vocabularyDir : nil
        let dir = VocabularyLocator.directory(for: current)
        return Section("词汇收藏") {
            LabeledContent("保存位置") {
                HStack(spacing: 8) {
                    Text(configured ? VocabularyLocator.display(dir) : "自动：\(VocabularyLocator.display(dir))")
                        .foregroundStyle(configured ? .primary : .secondary)
                        .lineLimit(1).truncationMode(.middle)
                        .help(dir.path)
                    Button("选择…") { chooseVocabularyDir() }
                    Button("自动") { model.general.vocabularyDir = "" }.disabled(!configured)
                    Button {
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(dir)
                    } label: { Image(systemName: "folder") }
                    .help("在 Finder 中显示")
                }
            }
            Picker("文件拆分", selection: $model.general.vocabularySplit) {
                Text("不拆分").tag(VocabularySplit.none)
                Text("按月").tag(VocabularySplit.month)
                Text("按天").tag(VocabularySplit.day)
            }
            Text("⭐ 收藏的词条以 Markdown 写入该目录。自动：优先 Obsidian 当前仓库下的「词汇表」，没有则用 ~/Documents/PromptDock/词汇表")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func chooseVocabularyDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择"
        panel.message = "选择词汇表保存目录"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.general.vocabularyDir = VocabularyLocator.display(url)   // 家目录内存 ~ 形式，换机器/用户名也能用
    }

    @ViewBuilder
    private func hotkeyRow(_ title: String, key: String, text: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            HotkeyRecorder(
                text: text,
                onRecordingChange: { model.onHotkeyRecording?($0) },
                onHint: { model.hotkeyHint[key] = $0 }
            )
            .frame(width: 180, height: 24)
        }
        if let hint = model.hotkeyHint[key] {
            Text(hint).font(.caption).foregroundStyle(.red)
        }
    }
}

private struct ProvidersTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $model.selection) {
                    ForEach(model.rows) { row in
                        HStack {
                            Text(row.form.name.isEmpty ? "（未命名）" : row.form.name)
                            Spacer()
                            if row.form.name == model.defaultProvider {
                                Text("默认").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .tag(row.id)
                    }
                }
                HStack(spacing: 4) {
                    Button { model.addProvider() } label: { Image(systemName: "plus") }
                    Button { model.removeSelected() } label: { Image(systemName: "minus") }
                        .disabled(model.selection == nil)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(6)
            }
            .frame(width: 170)

            Divider()

            if let i = model.selectedIndex {
                ProviderDetail(model: model, index: i)
            } else {
                Text("点击 + 添加模型服务").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct ProviderDetail: View {
    @Bindable var model: SettingsModel
    let index: Int

    private var form: Binding<ProviderForm> { $model.rows[index].form }

    var body: some View {
        let row = model.rows[index]
        Form {
            Section("快速套用模板") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ProviderPreset.builtIn) { preset in
                            Button(preset.label) { model.applyPreset(preset) }
                                .buttonStyle(.bordered)
                                .fixedSize(horizontal: true, vertical: false)
                                .help("\(preset.baseURL) · \(preset.model)")
                        }
                    }
                }
            }
            Section("服务") {
                if row.isNew {
                    TextField("名称", text: form.name, prompt: Text("字母、数字、- 和 _"))
                } else {
                    LabeledContent("名称", value: row.form.name)
                }
                Picker("协议", selection: form.protocolType) {
                    Text("OpenAI 兼容").tag(LLMProtocol.openai)
                    Text("Anthropic").tag(LLMProtocol.anthropic)
                }
                .pickerStyle(.segmented)
                TextField("地址", text: form.baseURL, prompt: Text(row.form.protocolType == .anthropic
                    ? "https://api.anthropic.com（不带 /v1）" : "https://api.deepseek.com 或 http://localhost:11434/v1"))
                TextField("模型", text: form.model)
                Toggle("设为默认服务", isOn: Binding(
                    get: { model.defaultProvider == row.form.name },
                    set: { if $0 { model.defaultProvider = row.form.name } }
                ))
                Picker("⌘K 命令生成/解释", selection: $model.general.commandProvider) {
                    Text("跟随默认服务").tag("")
                    ForEach(model.providerNames, id: \.self) { Text($0).tag($0) }
                    if !model.general.commandProvider.isEmpty,
                       !model.providerNames.contains(model.general.commandProvider) {
                        Text("\(model.general.commandProvider)（不存在）").tag(model.general.commandProvider)
                    }
                }
                HStack {
                    Button("⚡ 测试连通性") { model.pingSelectedProvider() }
                        .disabled(model.isPinging)
                    if model.isPinging { ProgressView().controlSize(.small) }
                    if let status = model.pingStatus {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(model.pingIsError ? Color.red : Color.green)
                            .lineLimit(2).textSelection(.enabled)
                    }
                }
            }
            Section("API Key") {
                let hasKey = model.keyStatus[row.form.name] ?? false
                LabeledContent("状态", value: hasKey ? "已设置（保存在系统钥匙串）"
                    : (row.form.protocolType == .openai ? "未设置（本地服务可不填）" : "未设置"))
                HStack {
                    SecureField("API Key", text: $model.keyInput, prompt: Text("粘贴新的 Key"))
                    Button("保存 Key") { model.saveKey() }
                        .disabled(model.keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("清除") { model.clearKey() }.disabled(!hasKey)
                }
            }
            Section("高级（可选）") {
                TextField("max_tokens", text: form.maxTokens, prompt: Text("留空使用默认值"))
                Picker("effort", selection: form.effort) {
                    Text("跟随通用设置").tag("")
                    ForEach(["low", "medium", "high", "xhigh", "max"], id: \.self) { Text($0).tag($0) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("附加请求参数（JSON 对象，合并进请求体）")
                    TextEditor(text: form.extraBody)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 70)
                    Text("例如 DeepSeek 关闭思考 {\"thinking\": {\"type\": \"disabled\"}}；Ollama 关闭思考 {\"reasoning_effort\": \"none\"}")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.selection) { model.keyInput = "" }
    }
}

private struct PromptsTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                TextField("搜索", text: $model.promptQuery, prompt: Text("搜索标题、id、关键词"))
                    .textFieldStyle(.roundedBorder)
                    .padding(6)
                List(selection: $model.promptSelection) {
                    ForEach(model.filteredPrompts) { row in
                        HStack {
                            Text(row.form.title.isEmpty ? "（无标题）" : row.form.title).lineLimit(1)
                            Spacer()
                            if row.form.type != .snippet {
                                Text(row.form.type == .action ? "动作" : "脚本")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .tag(row.id)
                    }
                }
                HStack(spacing: 4) {
                    Menu {
                        Button("提示词（粘贴）") { model.addPrompt(type: .snippet) }
                        Button("动作（选中文字调用模型）") { model.addPrompt(type: .action) }
                    } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    Button { model.removeSelectedPrompt() } label: { Image(systemName: "minus") }
                        .buttonStyle(.borderless)
                        .disabled(model.promptSelection == nil)
                    Spacer()
                    Text("\(model.prompts.count) 条").font(.caption).foregroundStyle(.secondary)
                }
                .padding(6)
            }
            .frame(width: 220)

            Divider()

            if let i = model.promptIndex {
                PromptDetail(model: model, index: i)
            } else {
                Text("选择左侧条目，或点击 + 新增").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct PromptDetail: View {
    @Bindable var model: SettingsModel
    let index: Int

    private var form: Binding<PromptForm> { $model.prompts[index].form }

    var body: some View {
        let row = model.prompts[index]
        Form {
            Section {
                TextField("标题", text: form.title)
                if row.isNew {
                    TextField("id", text: form.id, prompt: Text("唯一标识，保存后不可改"))
                } else {
                    LabeledContent("id", value: row.form.id)
                }
                if row.form.type == .script {
                    LabeledContent("类型", value: "脚本（暂不支持在此编辑类型）")
                } else {
                    Picker("类型", selection: form.type) {
                        Text("提示词（⌥Space 粘贴）").tag(PromptType.snippet)
                        Text("动作（⌥⇧Space 处理选中文字）").tag(PromptType.action)
                    }
                }
                // 动作的服务 / 模型 / 结果紧跟类型：放在内容编辑框下面要滚动才看得到（2026-12-07 用户反馈找不到）
                if row.form.type == .action {
                    Picker("服务", selection: form.provider) {
                        Text("默认服务（\(model.defaultProvider)）").tag("")
                        ForEach(model.providerNames, id: \.self) { Text($0).tag($0) }
                        if !row.form.provider.isEmpty, !model.providerNames.contains(row.form.provider) {
                            Text("\(row.form.provider)（不存在）").tag(row.form.provider)
                        }
                    }
                    TextField("模型", text: form.model, prompt: Text("留空使用该服务的默认模型"))
                    Picker("结果", selection: form.output) {
                        Text("默认（替换原文）").tag(OutputMode?.none)
                        Text("替换原文").tag(OutputMode?.some(.replace))
                        Text("复制到剪贴板").tag(OutputMode?.some(.copy))
                        Text("只显示").tag(OutputMode?.some(.show))
                        Text("日程 / 待办（确认后写入）").tag(OutputMode?.some(.schedule))
                    }
                }
                TextField("关键词", text: form.keywords, prompt: Text("逗号分隔，用于快速搜索，如 fy, 翻译"))
                TextField("标签", text: form.tags, prompt: Text("逗号分隔，可选"))
                // 分组/分类（spec 9.5，2026-12-04）：右侧下拉选已有项，也可直接输入新名字
                LabeledContent("分组") {
                    HStack(spacing: 4) {
                        TextField("分组", text: form.group, prompt: Text("留空归入「常用」，可直接输入新组名"))
                            .labelsHidden()
                        Menu {
                            Button("常用（不分组）") {
                                form.wrappedValue.group = ""
                                form.wrappedValue.category = ""
                            }
                            if !model.groupOptions.isEmpty { Divider() }
                            ForEach(model.groupOptions, id: \.self) { name in
                                Button(name) {
                                    // 换组时原分类不在新组里就清掉，避免带着旧分类过去
                                    if name != row.form.group,
                                       !model.categoryOptions(in: name).contains(row.form.category) {
                                        form.wrappedValue.category = ""
                                    }
                                    form.wrappedValue.group = name
                                }
                            }
                        } label: { Image(systemName: "chevron.up.chevron.down") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .help("选择已有分组")
                    }
                }
                let categories = model.categoryOptions(in: row.form.group)
                LabeledContent("分类") {
                    HStack(spacing: 4) {
                        TextField("分类", text: form.category, prompt: Text("组内二级分类，可选；分组为空时忽略"))
                            .labelsHidden()
                        Menu {
                            Button("不分类") { form.wrappedValue.category = "" }
                            if !categories.isEmpty { Divider() }
                            ForEach(categories, id: \.self) { name in
                                Button(name) { form.wrappedValue.category = name }
                            }
                        } label: { Image(systemName: "chevron.up.chevron.down") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .help("选择该分组下已有分类")
                            .disabled(row.form.group.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            Section(row.form.type == .action ? "指令（用 {selection} 表示选中的文字）"
                    : "内容（{{说明}} 是占位符：粘贴后光标停在第一个占位符并选中它）") {
                TextEditor(text: form.content)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 180)
            }
            if row.form.type == .action {
                Section("系统提示词（可选）") {
                    TextEditor(text: form.system)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 50)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 终端命令与看板（2026-12-09 收编）

private struct CommandsTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                TextField("搜索", text: $model.commandQuery,
                          prompt: Text("搜标题、命令、口语词、IP"))
                    .textFieldStyle(.roundedBorder)
                    .padding([.top, .horizontal], 6)
                List(model.filteredCommands, id: \.id, selection: Binding(
                    get: { model.commandSelection },
                    set: { if let id = $0 { model.selectCommand(id) } }
                )) { cmd in
                    HStack(spacing: 6) {
                        if cmd.sensitive { Text("🔒") } else { Image(systemName: "terminal").font(.caption2) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(cmd.title).lineLimit(1)
                            Text(cmd.sensitive ? "敏感凭据 · \(cmd.sourceLabel)"
                                 : String(cmd.cmd.prefix(64)) + (cmd.cmd.count > 64 ? "…" : ""))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if cmd.hidden { Image(systemName: "eye.slash").font(.caption2).foregroundStyle(.tertiary) }
                    }
                    .tag(cmd.id)
                }
                Toggle("显示已隐藏条目", isOn: $model.commandShowHidden)
                    .font(.caption)
                    .padding(.horizontal, 8)
                HStack(spacing: 4) {
                    Button { model.addCustomCommand() } label: { Image(systemName: "plus") }
                        .buttonStyle(.borderless)
                        .help("新增自定义命令")
                    Spacer()
                    Text("\(model.commandRows.count) 条").font(.caption).foregroundStyle(.secondary)
                }
                .padding(6)
            }
            .frame(width: 300)

            Divider()

            if model.selectedCommandIndex != nil {
                CommandDetailView(model: model)
            } else {
                Text("选择左侧命令，或点 + 新增").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct CommandDetailView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section {
                LabeledContent("来源", value: model.cmdSourceLabel)
                if model.cmdSensitive {
                    Text("🔒 敏感凭据：严禁拼入发往外部模型的上下文，⌘E 只展示本地注释")
                        .font(.caption).foregroundStyle(.orange)
                }
                TextField("中文标题", text: $model.cmdTitle)
                TextField("分类", text: $model.cmdCategory)
                TextField("命令内容", text: $model.cmdText,
                          prompt: Text("支持 <param> 与 {{param}} 填空槽"), axis: .vertical)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(2...5)
                TextField("口语同义词", text: $model.cmdKeywords,
                          prompt: Text("空格分隔；全拼/首字母可检索，AI 生命令自动追加"), axis: .vertical)
                    .lineLimit(1...3)
                TextField("用途说明", text: $model.cmdDesc, axis: .vertical)
                    .lineLimit(1...3)
                TextField("备注（# 开头，自动提取 IP/端口/SSH 生成速拷胶囊）", text: $model.cmdComment, axis: .vertical)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1...4)
                Toggle("在面板中隐藏", isOn: $model.cmdHidden)
                if !model.quickTokenPreview.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("速拷胶囊预览").font(.caption).foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(model.quickTokenPreview, id: \.self) { token in
                                    Text(token.label)
                                        .font(.caption)
                                        .padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(Capsule().fill(Color.dockAccent.opacity(0.12)))
                                        .fixedSize(horizontal: true, vertical: false)
                                        .help(token.value)
                                }
                            }
                        }
                    }
                }
            } footer: {
                EmptyView()
            }
            Section {
                HStack {
                    Button("保存修改") { model.saveCommandEdit() }
                        .buttonStyle(.borderedProminent)
                    if model.cmdIsDeletable {
                        Button("删除命令", role: .destructive) { model.deleteSelectedCommand() }
                        Text("仅自定义 / AI 沉淀条目可删除；自动扫描项只可隐藏或覆盖")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("自动扫描项：修改写入覆盖层，不碰 zshrc / 脚本 / Paste 原数据")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 调用历史台账（2026-12-09 收编：合入 ⌘K AI 生命令与命令解释）

private struct HistoryTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                statCard(label: "累计记录", value: "\(model.historyEntries.count) 笔")
                statCard(label: "涉及模型通道",
                         value: "\(Set(model.historyEntries.map(\.target)).count) 个")
                statCard(label: "最近记录",
                         value: model.historyEntries.first.map { Self.timeText($0.createdAt) } ?? "—")
                Spacer()
                TextField("搜索", text: $model.historyQuery, prompt: Text("搜标题、输入、输出"))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                Button("清空", role: .destructive) { model.onClearHistory?() }
                    .disabled(model.historyEntries.isEmpty)
            }
            .padding(12)

            List(model.filteredHistory) { entry in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        labeled("输入", entry.input)
                        labeled("输出", entry.output)
                        HStack {
                            Spacer()
                            Button("复制输出") { model.onCopyHistory?(entry.output) }
                                .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                } label: {
                    HStack(spacing: 8) {
                        Text(kindPill(entry.title))
                            .font(.caption2)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.dockAccent.opacity(0.12)))
                            .fixedSize()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(entry.input.prefix(60).replacingOccurrences(of: "\n", with: " ⏎ "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(Self.timeText(entry.createdAt)).font(.caption).foregroundStyle(.secondary)
                            Text(entry.target).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func statCard(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 15, weight: .semibold))
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    private func kindPill(_ title: String) -> String {
        if title.contains("AI 生命令") { return "⌘K 生命令" }
        if title.contains("命令解释") { return "📖 解释" }
        return "⚡ 划词"
    }

    private func labeled(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private static func timeText(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().hour().minute())
    }
}
