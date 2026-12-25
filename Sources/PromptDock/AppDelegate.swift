import AppKit
import PromptDockCore
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let promptPanelHotkeyID: UInt32 = 1
    private static let actionPanelHotkeyID: UInt32 = 2
    /// ⌥C 终端命令直达。
    private static let commandPanelHotkeyID: UInt32 = 3
    /// commands.yaml 纯文本库（自定义命令 + AI 沉淀 + 自动项覆盖层）。
    private var commandStoreData = CommandStoreData()
    /// 装配好的命令目录（spec 16.4）；总开关关闭时为空。
    private var commandCatalogData = CommandCatalog.empty
    /// 面板检索用（不含隐藏条目）。
    private var commandCatalog: [CommandItem] { commandCatalogData.visible }
    /// 设置页用（含隐藏条目）。
    private var fullCommandCatalog: [CommandItem] { commandCatalogData.all }
    /// 最近一次 Paste 看板读取状态（Schema 变更或无权限时告警）。
    private var lastPasteSyncStatus: PasteSyncStatus? { commandCatalogData.pasteStatus }
    /// 命令目录装配序号：后台装配完成时只采用最新一次的结果。
    private var commandCatalogGeneration = 0
    private var commandSettings: CommandScanSettings { state.library.settings.commands }
    /// 版本号以应用包 Info.plist 为准（构建时由 git tag 写入）。
    private static let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? PromptDockCore.version

    private var statusItem: NSStatusItem?
    private var state = LibraryState()
    private var usage: UsageStore?
    /// 收藏条目存储（spec 8.1，2026-12-03）：打开失败只记日志，收藏退化为不可用但不影响检索粘贴。
    private var favoritesStore: FavoritesStore?
    /// 最近导入条目存储（spec 9.11，2026-12-25）：用于在设置页列表标注「新导入」、筛选与批量删除。
    private var recentImportsStore: RecentImportsStore?
    /// 声明式空分组（spec 8.1，2026-12-03）：「新增分组」Tab 创建的分组存这里。
    private var declaredGroupsStore: DeclaredGroupsStore?
    /// 声明式空分类（spec 8.1，2026-12-03）：组名 → 分类列表。
    private var declaredCategoriesStore: DeclaredCategoriesStore?
    private let hotkeys = HotkeyManager()
    private let panel = PromptPanelController()
    private let settingsWindow = SettingsWindowController()
    private let historyWindow = HistoryWindowController()
    /// 系统日历 / 提醒事项（spec 9.9）。
    private let calendarService = CalendarService()
    /// 调用历史存储（懒加载，打开失败只记日志不影响主流程）。
    private var historyStore: HistoryStore?
    private var watcher: FileWatcher?
    private var commandWatchers: [FileWatcher] = []
    private var watchedCommandKey = ""
    private var hotkeyErrors: [UInt32: String] = [:]
    private var registeredHotkeys: [UInt32: String] = [:]
    /// 设置窗口录制快捷键期间暂停全局快捷键（spec 9.5），否则录不到已注册的组合。
    private var hotkeysPaused = false
    /// 进行中的模型调用；面板关闭时取消。
    private var actionTask: Task<Void, Never>?
    /// ⌥Space 后台 ⌘C 选区探测任务；面板关闭或再次打开面板时取消，避免覆写剪贴板或劫持新面板。
    private var smartDispatchTask: Task<Void, Never>?
    /// 执行动作时的目标应用（替换原文时粘贴回去）。
    private var actionTarget: NSRunningApplication?
    /// 最近一个处于前台的「其他」应用，粘贴目标。
    private var lastExternalApp: NSRunningApplication?

    // MARK: - 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.info("启动 PromptDock \(Self.appVersion)")
        MainMenu.install()
        trackFrontmostApp()
        ensureConfigExists()
        openUsageStore()
        openFavoritesStore()
        openRecentImportsStore()
        openDeclaredGroupsStore()
        setupStatusItem()

        panel.onCommand = { [weak self] command in self?.handlePanelCommand(command) }
        panel.onClose = { [weak self] in
            self?.cancelSmartDispatch()
            self?.cancelAction()
        }
        panel.onOpenSettings = { [weak self] in self?.menuSettings() }
        panel.onToggleFavorite = { [weak self] id in self?.toggleFavorite(id) }
        panel.onConfirmCapture = { [weak self] capture in
            self?.captureFromExternal(text: capture.text, context: capture.context,
                                      pageURL: capture.pageURL, title: capture.title)
        }
        panel.onArchiveToNote = { [weak self] in self?.archiveResultToNote() }
        panel.onSaveAICandidate = { [weak self] cmd in self?.saveAICandidate(cmd) }
        // 动作页的 ⊕：动作字段多（服务、模型、输出方式），在设置页新建
        panel.onAddAction = { [weak self] in
            guard let self else { return }
            self.panel.hide()
            self.presentSettings(tab: .prompts, promptID: nil)
            self.settingsWindow.currentModel?.addPrompt(type: .action)
        }
        panel.onQuickAddCommand = { [weak self] title, cmd, kw in
            guard let self else { return "保存失败" }
            return self.quickAddCommandFromPanel(title: title, cmd: cmd, keywordsRaw: kw)
        }
        // 注意：不能用 `self?.f(...) ?? "错误"`——可选链把 String? 包成 String??，成功(nil) 会被 ?? 翻成错误文案
        panel.onBatchEdit = { [weak self] edit in
            guard let self else { return "配置不可用" }
            return self.applyBatchEdit(edit)
        }
        panel.onCreateGroup = { [weak self] name in
            guard let self else { return "配置不可用" }
            return self.createGroupFromPanel(name)
        }
        panel.onCreateCategory = { [weak self] name, group in
            guard let self else { return "配置不可用" }
            return self.createCategoryFromPanel(name, group: group)
        }
        panel.onAddPrompt = { [weak self] title, keywords, content, group, category in
            guard let self else { return "保存失败" }
            return self.addPromptFromPanel(title: title, keywords: keywords, content: content,
                                           group: group, category: category)
        }
        panel.onUpdatePrompt = { [weak self] original, title, keywords, content, group, category in
            guard let self else { return "保存失败" }
            return self.updatePromptFromPanel(original: original, title: title, keywords: keywords,
                                              content: content, group: group, category: category)
        }
        panel.onDeletePrompt = { [weak self] id in
            guard let self else { return "删除失败" }
            return self.deletePromptFromPanel(id: id)
        }
        panel.onBackFromResult = { [weak self] in self?.cancelAction() }
        panel.onToggleScheduleKind = { [weak self] in self?.toggleScheduleKind() }
        panel.onUndoSchedule = { [weak self] in self?.undoSchedule() }
        panel.onRunPrompt = { [weak self] prompt in self?.runPromptFromPanel(prompt) }
        panel.onGenerateKeywords = { [weak self] content, completion in
            self?.generateKeywords(content: content, completion: completion)
        }
        panel.onLookupPhonetic = { [weak self] text, completion in
            self?.lookupPhonetic(text, completion: completion)
        }
        panel.onFavorite = { [weak self] source, explanation, phonetic, completion in
            guard let self else { completion(.failed("收藏失败")); return }
            self.favoriteToVault(source: source, explanation: explanation, phonetic: phonetic, completion: completion)
        }
        settingsWindow.onSave = { [weak self] base, target in self?.saveLibrary(from: base, to: target) }
        settingsWindow.onHotkeyRecording = { [weak self] in self?.setHotkeysPaused($0) }

        reload()
        seedDefaultSavePromptActionIfNeeded()
        watcher = FileWatcher(file: Paths.configFile) { [weak self] in
            Log.info("检测到配置文件变化，重新加载")
            self?.reload()
        }

        if !PasteService.isTrusted {
            Log.info("未获得辅助功能权限，弹出系统授权提示")
            PasteService.requestTrust()
        }
    }

    /// promptdock://panel、promptdock://actions —— 便于脚本或其他工具调起面板（也用于截图验证）。
    /// actions 和 ⌥⇧Space 一样会先读取前台应用的选区。
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "promptdock" {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String {
                query.first { $0.name == name }?.value ?? ""
            }
            Log.info("外部唤起 \(url.host ?? "-")：文字 \(value("text").count) 字")
            if url.host == "panel" {
                showPanel()
                let q = value("q")
                if !q.isEmpty { panel.model.query = q }
                // panel?form=add|groups 直接打开对应表单 Tab（截图验证与外部脚本用）
                switch value("form") {
                case "add": panel.model.addingPrompt = true
                case "groups":
                    panel.model.addingPrompt = true
                    panel.model.formTab = .manageGroups
                default: break
                }
            }
            if url.host == "commands", commandSettings.enabled {
                toggleCommandPanel(forceOpen: true)
                let q = value("q")
                if !q.isEmpty { panel.model.query = q }
            }
            if url.host == "actions" { Task { await showActionPanel() } }
            // 自然语言日程（spec 9.9）：带文字打开动作面板并预选日程动作，不自动执行
            if url.host == "schedule" {
                let text = value("text").trimmingCharacters(in: .whitespacesAndNewlines)
                Task { @MainActor in await showScheduleEntry(text: text) }
            }
            if url.host == "settings" {
                let tab = query.first { $0.name == "tab" }?.value.flatMap(SettingsTab.init) ?? .general
                let openImporter = value("import") == "1" || value("import") == "true"
                presentSettings(tab: tab, promptID: value("id").isEmpty ? nil : value("id"), openImporter: openImporter)
            }
            // 浏览器插件等外部入口：带着选区文字打开动作面板，不依赖辅助功能读选区
            if url.host == "action" {
                let text = value("text")
                guard !text.isEmpty else { return }
                Task { @MainActor in
                    await showActionPanel(with: text, run: value("run"))
                }
            }
            // 一键收藏：外部传入选中内容与上下文。任何网页都能拼出这个链接，
            // 所以只打开面板显示确认条，用户确认后才调模型、写 Obsidian 词汇表（2026-12-04）
            if url.host == "capture" {
                let text = value("text").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                showPanel()
                panel.model.pendingCapture = ExternalCapture(
                    text: text, context: value("context"), pageURL: value("url"), title: value("title"))
            }
        }
    }

    // MARK: - 配置

    private func ensureConfigExists() {
        let url = Paths.configFile
        let fm = FileManager.default
        let isSymlink = (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil
        guard !fm.fileExists(atPath: url.path), !isSymlink else { return }
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let example = Bundle.main.url(forResource: "prompts.example", withExtension: "yaml") {
                try fm.copyItem(at: example, to: url)
            } else {
                try "version: 1\nprompts: []\n".write(to: url, atomically: true, encoding: .utf8)
            }
            Log.info("已生成示例配置：\(url.path)")
        } catch {
            Log.error("生成示例配置失败：\(error)")
        }
    }

    private func reload() {
        let result: Result<LoadResult, PromptLibraryError>
        do {
            let text = try String(contentsOf: Paths.configFile, encoding: .utf8)
            result = .success(try PromptLibraryParser.parse(text))
        } catch let error as PromptLibraryError {
            result = .failure(error)
        } catch {
            result = .failure(.unreadable(error.localizedDescription))
        }
        state.apply(result)

        if let summary = state.errorSummary {
            Log.error("配置加载失败，沿用上次结果：\(summary)")
        } else {
            Log.info("配置已加载：\(state.library.prompts.count) 条，警告 \(state.warnings.count) 条")
            state.warnings.forEach { Log.info("配置警告：\($0.message)") }
        }

        registerHotkeysIfChanged()
        panel.emptyQueryOrder = state.library.settings.panel.emptyQueryOrder
        reloadCommandCatalog()
        panel.update(prompts: state.library.prompts)
        updateStatusIcon()
    }

    /// 把设置窗口或菜单的修改写回 prompts.yaml（spec 9.5）。成功返回 nil，失败返回给用户看的错误信息。
    @discardableResult
    private func saveLibrary(from base: PromptLibrary, to target: PromptLibrary) -> String? {
        // 配置文件是符号链接时写入链接指向的真实文件，不破坏链接
        let url = Paths.configFile.resolvingSymlinksInPath()
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let updated: String
            do {
                updated = try ConfigWriter.update(text, from: base, to: target)
            } catch let error as PromptLibraryError {
                return "配置文件当前有错误，请先修复后再保存：\(error)"
            }
            if updated != text {
                try text.write(to: url.appendingPathExtension("bak"), atomically: true, encoding: .utf8)
                try updated.write(to: url, atomically: true, encoding: .utf8)
                Log.info("已写入配置：默认服务 \(target.settings.llm.provider)，服务 \(target.settings.providers.count) 个，提示词 \(target.prompts.count) 条")
            }
        } catch let error as SettingsWriterError {
            Log.error("写入配置被拒绝：\(error.message)")
            return error.message
        } catch {
            Log.error("写入配置失败：\(error)")
            return "写入失败：\(error)"
        }
        for name in Set(base.settings.providers.keys).subtracting(target.settings.providers.keys).sorted() {
            KeychainStore.deleteAPIKey(provider: name)
            Log.info("服务 \(name) 已删除，同时清除其 API Key")
        }
        reload()
        return nil
    }

    /// 面板内新增提示词（spec 8.1）：追加一条 snippet 后走 saveLibrary 写回，热加载后列表自动刷新。
    /// 成功返回 nil，失败返回给表单显示的错误信息。group/category 为表单选择（nil = 常用/不分类）。
    private func addPromptFromPanel(title: String, keywords: [String], content: String,
                                    group: String?, category: String?) -> String? {
        modifyLibraryFromPanel { current in
            var target = current
            let id = Prompt.uniqueID(title: title, existing: Set(current.prompts.map(\.id)))
            let now = PromptTimestamp.now()
            target.prompts.append(Prompt(
                id: id, title: title, keywords: keywords,
                group: normalizeFormGroup(group), category: normalizeFormCategory(category),
                content: content, createdAt: now, updatedAt: now
            ))
            Log.info("面板新增提示词：\(id)（分组：\(target.prompts.last?.group ?? "常用")）")
            return .success(target)
        }
    }

    /// 编辑条目（spec 8.1）：只改 title/keywords/content/group/category，id 与其余字段不动，改名不影响使用统计。
    /// 磁盘上该条与表单打开时不一致（外部修改过）则拒绝，避免静默覆盖。
    private func updatePromptFromPanel(original: Prompt, title: String, keywords: [String],
                                       content: String, group: String?, category: String?) -> String? {
        modifyLibraryFromPanel { current in
            guard let index = current.prompts.firstIndex(where: { $0.id == original.id }) else {
                return .failure("该条目已被外部删除，请取消后重试")
            }
            let onDisk = current.prompts[index]
            guard onDisk.title == original.title, onDisk.keywords == original.keywords,
                  onDisk.content == original.content, onDisk.group == original.group,
                  onDisk.category == original.category else {
                return .failure("该条目在编辑期间被外部修改，请取消后重新打开编辑")
            }
            var target = current
            target.prompts[index].title = title
            target.prompts[index].keywords = keywords
            target.prompts[index].content = content
            // 表单是组+分类的整体选择：组为常用时分类强制清空，避免孤儿分类
            let newGroup = normalizeFormGroup(group)
            target.prompts[index].group = newGroup
            target.prompts[index].category = newGroup == nil ? nil : normalizeFormCategory(category)
            target.prompts[index].updatedAt = PromptTimestamp.now()
            return .success(target)
        }
    }

    /// 表单里的分组选择归一化：「常用」与保留名「收藏」落盘为默认组（无 group 字段）。
    private func normalizeFormGroup(_ group: String?) -> String? {
        guard let group, !group.isEmpty,
              group != PromptGroups.defaultName, group != PromptGroups.favoritesName else { return nil }
        return group
    }

    /// 表单里的分类选择归一化：空白视为不分类。
    private func normalizeFormCategory(_ category: String?) -> String? {
        guard let category else { return nil }
        let trimmed = category.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 删除条目（spec 8.1）：界面上已二次确认，写盘前备份 .bak。
    private func deletePromptFromPanel(id: String) -> String? {
        let error = modifyLibraryFromPanel { current in
            guard current.prompts.contains(where: { $0.id == id }) else {
                return .failure("该条目已被外部删除")
            }
            var target = current
            target.prompts.removeAll { $0.id == id }
            Log.info("面板删除提示词：\(id)")
            return .success(target)
        }
        if error == nil { _ = try? recentImportsStore?.remove([id]) }
        return error
    }

    /// 智能导入直接落盘（spec 9.11）：避让磁盘最新 id，经 ConfigWriter 原子写盘并记录「新导入」标记。
    private func appendImportedPrompts(_ incoming: [Prompt]) -> Result<[Prompt], SettingsWriterError> {
        guard !incoming.isEmpty else { return .failure(SettingsWriterError("没有可导入的提示词")) }
        var finalPrompts: [Prompt] = []
        let error = modifyLibraryFromPanel { current in
            var target = current
            var existingIDs = Set(current.prompts.map(\.id))
            var assigned: [Prompt] = []
            for var prompt in incoming {
                if existingIDs.contains(prompt.id) {
                    prompt.id = Prompt.uniqueID(title: prompt.title, existing: existingIDs)
                }
                existingIDs.insert(prompt.id)
                assigned.append(prompt)
            }
            target.prompts.append(contentsOf: assigned)
            finalPrompts = assigned
            return .success(target)
        }
        if let error { return .failure(SettingsWriterError(error)) }
        do {
            try recentImportsStore?.add(finalPrompts.map(\.id))
        } catch {
            Log.error("记录新导入标记失败：\(error)")
        }
        Log.info("智能导入已写入提示词：\(finalPrompts.count) 条")
        return .success(finalPrompts)
    }

    /// 批量删除提示词并立即生效（spec 9.11）：用于「新导入」筛选视图的批量清理。
    private func deletePromptsImmediately(ids: [String]) -> String? {
        let idSet = Set(ids)
        guard !idSet.isEmpty else { return nil }
        let error = modifyLibraryFromPanel { current in
            var target = current
            target.prompts.removeAll { idSet.contains($0.id) }
            if target.prompts.count == current.prompts.count {
                return .failure("选中条目已不存在或已被外部删除")
            }
            return .success(target)
        }
        if error == nil {
            _ = try? recentImportsStore?.remove(ids)
            Log.info("设置页批量删除提示词：\(ids.count) 条")
        }
        return error
    }

    /// 清除新导入标记（不删除条目本身）。
    private func clearRecentImportMarks(ids: [String]?) {
        do {
            if let ids {
                try recentImportsStore?.remove(ids)
            } else {
                try recentImportsStore?.clear()
            }
        } catch {
            Log.error("清除新导入标记失败：\(error)")
        }
    }

    /// 设置页多选批量归组（spec 9.11）：立即写入 prompts.yaml 并刷新修改时间。
    private func batchMovePromptsImmediately(ids: [String], group: String?, category: String?) -> Result<Date, SettingsWriterError> {
        let idSet = Set(ids)
        guard !idSet.isEmpty else { return .success(PromptTimestamp.now()) }
        let normalizedGroup = normalizeFormGroup(group)
        let normalizedCategory = normalizedGroup == nil ? nil : normalizeFormCategory(category)
        let now = PromptTimestamp.now()
        let error = modifyLibraryFromPanel { current in
            var target = current
            var changed = false
            for idx in target.prompts.indices where idSet.contains(target.prompts[idx].id) {
                if target.prompts[idx].group != normalizedGroup || target.prompts[idx].category != normalizedCategory {
                    target.prompts[idx].group = normalizedGroup
                    target.prompts[idx].category = normalizedCategory
                    target.prompts[idx].updatedAt = now
                    changed = true
                }
            }
            return .success(changed ? target : current)
        }
        if let error { return .failure(SettingsWriterError(error)) }
        Log.info("设置页批量归组：\(ids.count) 条 → \(normalizedGroup ?? "常用")")
        return .success(now)
    }

    /// 分组/分类批量管理（spec 8.1，2026-12-03）：纯变换在 Core（PromptBatchEdit.apply），
    /// 以磁盘当前内容为 base 走统一写盘通道（备份、冲突拒绝、热加载刷新）。
    /// 顺序（2026-12-04 复查修复）：先校验参数，再写 yaml，yaml 成功或无需改动后才同步声明文件。
    /// yaml 被拒（外部修改冲突等）时声明不动，避免两边错位却提示成功。
    private func applyBatchEdit(_ edit: PromptBatchEdit) -> String? {
        if let reason = edit.invalidReason { return reason }

        var promptsChanged = false
        let saveError = modifyLibraryFromPanel { current in
            var target = current
            target.prompts = edit.apply(to: target.prompts)
            if target.prompts == current.prompts { return .success(current) }
            promptsChanged = true
            return .success(target)
        }
        if let saveError { return saveError }

        let (declaredChanged, declaredError) = syncDeclared(for: edit)
        if declaredChanged { refreshDeclared() }
        if let declaredError { return declaredError }
        guard promptsChanged || declaredChanged else { return "没有条目需要调整" }
        Log.info("面板批量调整分组/分类：\(edit)")
        return nil
    }

    /// 空组/空分类没有条目，改的是声明本身；在 yaml 写成功后调用。返回（是否有改动，错误信息）。
    private func syncDeclared(for edit: PromptBatchEdit) -> (Bool, String?) {
        var changed = false
        do {
            switch edit {
            case .renameGroup(let from, let to):
                if let store = declaredGroupsStore, store.groups.contains(from) {
                    try store.rename(from, to: to); changed = true
                }
                if let categories = declaredCategoriesStore, !categories.categories(of: from).isEmpty {
                    try categories.renameGroup(from: from, to: to); changed = true
                }
            case .deleteGroup(let group):
                if let store = declaredGroupsStore, store.groups.contains(group) {
                    try store.remove(group); changed = true
                }
                if let categories = declaredCategoriesStore, !categories.categories(of: group).isEmpty {
                    try categories.removeGroup(group); changed = true
                }
            case .renameCategory(let group, let from, let to):
                if let categories = declaredCategoriesStore, categories.categories(of: group).contains(from) {
                    try categories.rename(in: group, from: from, to: to); changed = true
                }
            case .deleteCategory(let group, let category):
                if let categories = declaredCategoriesStore, categories.categories(of: group).contains(category) {
                    try categories.remove(category, from: group); changed = true
                }
            default:
                break
            }
        } catch {
            Log.error("声明分组/分类写入失败：\(error)")
            return (changed, "分组声明保存失败：\(error.localizedDescription)")
        }
        return (changed, nil)
    }

    /// 「新增分组」Tab 新建空分组（2026-12-03）：写入声明列表，tab 栏立即出现（0 条）。
    private func createGroupFromPanel(_ name: String) -> String? {
        guard let store = declaredGroupsStore else { return "分组存储不可用" }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if panel.model.groupTabs.contains(trimmed) { return "分组「\(trimmed)」已存在" }
        do {
            try store.add(trimmed)
        } catch DeclaredGroupsStore.StoreError.emptyName {
            return "分组名不能为空"
        } catch DeclaredGroupsStore.StoreError.reservedName {
            return "「\(trimmed)」是保留名，换个名字"
        } catch DeclaredGroupsStore.StoreError.duplicate {
            return "分组「\(trimmed)」已存在"
        } catch {
            return "分组保存失败：\(error.localizedDescription)"
        }
        panel.model.updateDeclaredGroups(currentDeclaredGroups())
        Log.info("新建分组：\(trimmed)")
        return nil
    }

    /// 「新增分组」Tab 在指定分组下新建空分类（2026-12-03）：写入声明表，chips 立即出现（0 条）。
    private func createCategoryFromPanel(_ name: String, group: String) -> String? {
        guard let store = declaredCategoriesStore else { return "分类存储不可用" }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if panel.model.categories(inGroup: group).contains(trimmed) {
            return "分类「\(trimmed)」已存在"
        }
        do {
            try store.add(trimmed, to: group)
        } catch DeclaredCategoriesStore.StoreError.emptyName {
            return "分类名不能为空"
        } catch DeclaredCategoriesStore.StoreError.duplicate {
            return "分类「\(trimmed)」已存在"
        } catch {
            return "分类保存失败：\(error.localizedDescription)"
        }
        refreshDeclared()
        Log.info("新建分类：\(group) · \(trimmed)")
        return nil
    }

    private enum PanelChange {
        case success(PromptLibrary)
        case failure(String)
    }

    /// 面板表单写盘的公共路径：以磁盘当前解析结果为 base（避免热加载窗口期内存态落后于磁盘被误判冲突），
    /// 修改后交给 saveLibrary 写回（备份、保注释、reload）。
    private func modifyLibraryFromPanel(_ change: (PromptLibrary) -> PanelChange) -> String? {
        let current: PromptLibrary
        do {
            let text = try String(contentsOf: Paths.configFile.resolvingSymlinksInPath(), encoding: .utf8)
            current = try PromptLibraryParser.parse(text).library
        } catch {
            return "配置文件当前有错误，请先修复后再保存：\(error)"
        }
        switch change(current) {
        case .failure(let message): return message
        case .success(let target): return saveLibrary(from: current, to: target)
        }
    }

    /// 表单内「生成关键词」（spec 8.1）：内容文本发给默认模型提炼，风格对齐示例配置（中文短词 + 英文缩写混排）。
    private func generateKeywords(content: String, completion: @escaping ([String]) -> Void) {
        let settings = state.library.settings
        let instruction = """
            从下面的提示词内容中提炼 3-5 个用于搜索的关键词。要求：
            - 每个词 1-5 个字符，中文短词为主，有通用英文缩写就加英文（如 审查 review、性能 perf、周报 weekly）
            - 覆盖核心动作与对象，不重复
            - 只输出关键词本身，用空格分隔；不要编号、不要解释、不要任何标点

            提示词内容：
            \(content)
            """
        Task {
            var words: [String] = []
            do {
                let target = try LLMTargetResolver.resolve(
                    prompt: Prompt(id: "_kw", title: "_kw", content: content), settings: settings)
                let rendered = RenderedAction(system: "", userMessage: instruction, output: .show)
                let request = try LLMRequestBuilder.build(
                    rendered, target: target,
                    apiKey: KeychainStore.readAPIKey(provider: target.provider.name),
                    defaultEffort: settings.llm.effort)
                var text = ""
                let stream = LLMClient.stream(request, protocol: target.provider.protocolType) {
                    LLMClient.sessionConfiguration(proxy: settings.network.proxy)
                }
                for try await event in stream {
                    if case .text(let chunk) = event { text += chunk }
                }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                words = trimmed
                    .split(whereSeparator: { ",，、;；\n\r\t ".contains($0) })
                    .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "。.#*-")) }
                    .filter { (1...12).contains($0.count) }
                words = Array(words.prefix(6))
                Log.info("关键词已生成：\(words.count) 个")
            } catch {
                Log.error("关键词生成失败：\(error.localizedDescription)")
            }
            completion(words)
        }
    }

    /// 🔊 朗读时的音标查询（spec 9.4）：短英文文本发给默认模型要美式 IPA + 简要中文释义，
    /// 返回经 SpeechPhonetics.normalize 清洗，无效或失败一律回调 nil（不打扰朗读）。
    private func lookupPhonetic(_ text: String, completion: @escaping (PhoneticInfo?) -> Void) {
        guard SpeechPhonetics.shouldLookup(text) else {
            completion(nil)
            return
        }
        let settings = state.library.settings
        let instruction = """
            给出下面英文单词或短语的：1）美式音标；2）简要中文意思（不超过 12 个字）。
            格式：只输出一行，先是 / 包住的音标，空一格接中文意思。缩写词按字母读音标，中文意思给全称。
            示例：GPU → /ˌdʒiː piː ˈjuː/ 图形处理器
            不要编号、不要解释、不要其他任何文字。

            文本：
            \(text)
            """
        Task {
            var info: PhoneticInfo?
            do {
                let target = try LLMTargetResolver.resolve(
                    prompt: Prompt(id: "_ipa", title: "_ipa", content: text), settings: settings)
                let rendered = RenderedAction(system: "", userMessage: instruction, output: .show)
                let request = try LLMRequestBuilder.build(
                    rendered, target: target,
                    apiKey: KeychainStore.readAPIKey(provider: target.provider.name),
                    defaultEffort: settings.llm.effort)
                var output = ""
                let stream = LLMClient.stream(request, protocol: target.provider.protocolType) {
                    LLMClient.sessionConfiguration(proxy: settings.network.proxy)
                }
                for try await event in stream {
                    if case .text(let chunk) = event { output += chunk }
                }
                info = SpeechPhonetics.normalize(output)
                Log.info("音标查询完成：\(info == nil ? "无有效结果" : "已获取")")
            } catch {
                Log.error("音标查询失败：\(error.localizedDescription)")
            }
            completion(info)
        }
    }

    /// ⭐ 收藏到词汇表（spec 9.4、9.8）：先用默认模型把解释提炼成精简要点（失败回退原文解释），
    /// 再写入 VocabularyLocator 解析出的目录，按 settings.vocabulary.split 拆分文件、文件内同标题去重。
    /// 全流程异步，结果经 completion 回报。
    private func favoriteToVault(
        source: String, explanation: String, phonetic: PhoneticInfo?,
        skipCondense: Bool = false,
        completion: @escaping (FavoriteResult) -> Void
    ) {
        let trimmedSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedExplanation = explanation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSource.isEmpty, !trimmedExplanation.isEmpty else {
            completion(.failed("原文或解释为空：等生成完成再收藏"))
            return
        }
        let settings = state.library.settings
        let split = settings.vocabulary.split
        let dir = VocabularyLocator.directory(for: settings.vocabulary)
        let title = VocabularyNotebook.title(for: trimmedSource)
        Task { @MainActor in
            // 提炼：解释压缩成「首行核心释义 + 1-4 条要点」；模型不可用则回退原文解释，收藏不中断
            // 外部入口已经生成精简解释，跳过这一步，避免同一词条跑两次模型
            var summary: String?
            if !skipCondense {
                do {
                    let instruction = """
                        把下面的「原文」和「解释」提炼成一张精简词汇卡。要求：
                        - 第一行：一句话核心释义，不超过 25 个字，不要重复原词本身
                        - 然后 1-4 个要点，每条一行（以「- 」开头），保留最值得记的信息：常见用法、辨析、易混点
                        - 中文为主，保留必要的英文术语；不要标题、不要编号、不要客套话，直接输出内容

                        原文：
                        \(trimmedSource)

                        解释：
                        \(trimmedExplanation)
                        """
                    let target = try LLMTargetResolver.resolve(
                        prompt: Prompt(id: "_fav", title: "_fav", content: trimmedSource), settings: settings)
                    let rendered = RenderedAction(system: "", userMessage: instruction, output: .show)
                    let request = try LLMRequestBuilder.build(
                        rendered, target: target,
                        apiKey: KeychainStore.readAPIKey(provider: target.provider.name),
                        defaultEffort: settings.llm.effort)
                    var text = ""
                    let stream = LLMClient.stream(request, protocol: target.provider.protocolType) {
                        LLMClient.sessionConfiguration(proxy: settings.network.proxy)
                    }
                    for try await event in stream {
                        if case .text(let chunk) = event { text += chunk }
                    }
                    summary = Self.condenseSummary(text)
                } catch {
                    Log.error("收藏提炼失败（回退原文解释）：\(error.localizedDescription)")
                }
            }
            do {
                let now = Date()   // 文件名与当天节用同一时刻，跨零点不错位
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let fileName = VocabularyNotebook.fileName(for: now, split: split)
                let file = dir.appendingPathComponent(fileName)
                let existing = try? String(contentsOf: file, encoding: .utf8)
                let content = existing ?? VocabularyNotebook.template(for: now, split: split)
                let entry = VocabularyNotebook.entry(
                    title: title, phonetic: phonetic,
                    summary: summary ?? trimmedExplanation)
                guard let updated = VocabularyNotebook.insert(
                    entry: entry, title: title, into: content, date: now, split: split) else {
                    Log.info("词汇表 \(fileName) 已有同标题词条（\(title.count) 字），跳过重复收藏")   // 标题取自选区，日志不记原文
                    completion(.failed("\(fileName) 里已有「\(title)」，未重复收藏"))
                    return
                }
                try updated.write(to: file, atomically: true, encoding: .utf8)
                let shown = VocabularyLocator.display(file)
                Log.info("已收藏到 \(shown)" + (summary == nil ? "（未提炼）" : ""))
                completion(.saved("已收藏到 \(shown)"))
            } catch {
                Log.error("收藏失败：\(error.localizedDescription)")
                completion(.failed("收藏失败：\(error.localizedDescription)"))
            }
        }
    }

    /// 提炼文本清洗：去空白、去掉模型可能带上的 Markdown 标题行、限制行数（防跑飞）。
    private static func condenseSummary(_ text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                guard !line.isEmpty else { return false }
                return !line.hasPrefix("#")    // 标题行剔除
            }
        guard !lines.isEmpty else { return nil }
        return Array(lines.prefix(8)).joined(separator: "\n")
    }

    private func setHotkeysPaused(_ paused: Bool) {
        guard paused != hotkeysPaused else { return }
        hotkeysPaused = paused
        if paused {
            hotkeys.unregister(id: Self.promptPanelHotkeyID)
            hotkeys.unregister(id: Self.actionPanelHotkeyID)
            hotkeys.unregister(id: Self.commandPanelHotkeyID)
            registeredHotkeys = [:]
            Log.info("录制快捷键，全局快捷键已暂停")
        } else {
            registerHotkeysIfChanged()
        }
    }

    private func registerHotkeysIfChanged() {
        guard !hotkeysPaused else { return }
        let config = state.library.settings.hotkeys
        var entries: [(UInt32, String, () -> Void)] = [
            (Self.promptPanelHotkeyID, config.promptPanel, { [weak self] in self?.togglePanel() }),
            (Self.actionPanelHotkeyID, config.actionPanel, { [weak self] in self?.toggleActionPanel() }),
        ]
        // 命令页直达（spec 16.1）：总开关开启且填写了快捷键才注册
        if commandSettings.enabled, let commandSpec = config.commandPanel, !commandSpec.isEmpty {
            entries.append((Self.commandPanelHotkeyID, commandSpec, { [weak self] in self?.toggleCommandPanel() }))
        } else if registeredHotkeys[Self.commandPanelHotkeyID] != nil {
            hotkeys.unregister(id: Self.commandPanelHotkeyID)
            registeredHotkeys[Self.commandPanelHotkeyID] = nil
            hotkeyErrors[Self.commandPanelHotkeyID] = nil
            Log.info("命令页快捷键已注销")
        }
        for (id, text, action) in entries where registeredHotkeys[id] != text {
            do {
                let spec = try HotkeySpec.parse(text)
                hotkeyErrors[id] = hotkeys.register(id: id, spec: spec, action: action)
            } catch {
                hotkeys.unregister(id: id)
                hotkeyErrors[id] = "快捷键「\(text)」无效：\(error)"
            }
            registeredHotkeys[id] = text
            if let message = hotkeyErrors[id] { Log.error(message) } else { Log.info("已注册快捷键 \(text)") }
        }
    }

    private func openUsageStore() {
        do {
            let store = try UsageStore(path: Paths.usageDatabase.path)
            let removed = try store.purgeExpired()
            if removed > 0 { Log.info("清理过期使用记录 \(removed) 条") }
            usage = store
        } catch {
            Log.error("打开使用统计失败，排序将不考虑使用频率：\(error)")
        }
    }

    private func openFavoritesStore() {
        favoritesStore = FavoritesStore(fileURL: Paths.favoritesFile)
        if favoritesStore?.ids.isEmpty == false {
            Log.info("已加载收藏 \(favoritesStore?.ids.count ?? 0) 条")
        }
    }

    private func openRecentImportsStore() {
        recentImportsStore = RecentImportsStore(fileURL: Paths.recentImportsFile)
        if recentImportsStore?.ids.isEmpty == false {
            Log.info("已加载新导入标记 \(recentImportsStore?.ids.count ?? 0) 条")
        }
    }

    /// 声明式分组（2026-12-03）：「新增分组」Tab 创建的空分组存这里，与派生分组合并成 tab。
    private func openDeclaredGroupsStore() {
        declaredGroupsStore = DeclaredGroupsStore(fileURL: Paths.declaredGroupsFile)
        if declaredGroupsStore?.groups.isEmpty == false {
            Log.info("已加载声明分组 \(declaredGroupsStore?.groups.count ?? 0) 个")
        }
        declaredCategoriesStore = DeclaredCategoriesStore(fileURL: Paths.declaredCategoriesFile)
        if declaredCategoriesStore?.all.isEmpty == false {
            Log.info("已加载声明分类 \(declaredCategoriesStore?.all.values.reduce(0) { $0 + $1.count } ?? 0) 个")
        }
    }

    private func currentDeclaredGroups() -> [String] {
        declaredGroupsStore?.groups ?? []
    }

    private func currentDeclaredCategories() -> [String: [String]] {
        declaredCategoriesStore?.all ?? [:]
    }

    /// 声明数据变动后一次性刷到面板模型。
    private func refreshDeclared() {
        panel.model.updateDeclared(groups: currentDeclaredGroups(), categories: currentDeclaredCategories())
    }

    /// 面板 show 用的收藏快照。
    private func currentFavorites() -> Set<String> {
        favoritesStore?.ids ?? []
    }

    /// ⭐/⌘D 切换收藏：落盘后回写面板模型，收藏 tab 与行尾星标即时刷新。
    private func toggleFavorite(_ id: String) {
        guard let store = favoritesStore else { return }
        do {
            panel.model.favorites = try store.toggle(id)
        } catch {
            Log.error("收藏写入失败：\(error)")
        }
    }

    // MARK: - 面板

    private func cancelSmartDispatch() {
        smartDispatchTask?.cancel()
        smartDispatchTask = nil
    }

    /// ⌥Space 智能分流：有选区 → 划词动作；无选区 → 统一检索（提示词 + 命令 + 凭据）。
    /// 面板先上屏，不等探测结果（spec 16.1，2026-12-21）：AX 选区同步读，读到直接进动作面板；
    /// 读不到就先开提示词面板，⌘C 降级探测在后台收尾——无选区时它要轮询满 126ms 才能确定，
    /// 以前这段时间面板一直不出现。探测到选区且用户还没操作面板，才切到动作面板。
    /// 终端宿主 AX 读不到选区时不发模拟 ⌘C（避免蜂鸣与延迟），直接进统一检索。
    private func togglePanel() {
        cancelSmartDispatch()
        if panel.isVisible { panel.hide(); return }
        guard state.library.settings.hotkeys.smartDispatch else { showPanel(); return }
        let front = NSWorkspace.shared.frontmostApplication
        actionTarget = lastExternalApp
        let dispatch = SelectionService.beginSmartDispatch(frontmostApp: front)
        if let selection = dispatch.selection {
            Log.info("⌥Space 分流：选区 \(selection.count) 字 → 划词动作")
            presentActionPanel(selection: selection, sourceApp: front?.localizedName)
            return
        }
        showPanel()
        guard let probe = dispatch.probe else { return }
        let generation = panel.showGeneration
        let probedAt = DispatchTime.now()
        smartDispatchTask = Task { @MainActor [weak self] in
            let raw = await probe.result()
            guard let self, !Task.isCancelled else { return }
            self.smartDispatchTask = nil
            let ms = (DispatchTime.now().uptimeNanoseconds - probedAt.uptimeNanoseconds) / 1_000_000
            guard let raw, let selection = SelectionFilter.accept(raw) else {
                Log.info("⌥Space 选区探测：⌘C 降级无选区，\(ms)ms")
                return
            }
            guard self.panel.showGeneration == generation,
                  self.panel.isVisible,
                  !self.panel.interactedSinceShow else {
                Log.info("⌥Space 选区探测：⌘C 降级读到 \(selection.count) 字，但面板已关闭/切换或用户已在操作，不切换")
                return
            }
            Log.info("⌥Space 分流：⌘C 降级读到选区 \(selection.count) 字（\(ms)ms）→ 划词动作")
            self.presentActionPanel(selection: selection, sourceApp: front?.localizedName)
        }
    }

    /// ⌥C 终端命令直达：统一检索面板并定位「终端命令」组（⇥ 可切到「服务器与凭据」）。
    private func toggleCommandPanel(forceOpen: Bool = false) {
        guard commandSettings.enabled else { return }
        cancelSmartDispatch()
        if panel.isVisible && !forceOpen { panel.hide(); return }
        var notices: [String] = []
        if state.error != nil { notices.append("配置文件有错误，当前使用上次加载成功的版本（详见菜单栏）") }
        panel.show(mode: .prompts, prompts: state.library.prompts, frecency: currentFrecency(),
                   notice: notices.isEmpty ? nil : notices.joined(separator: "\n"),
                   favorites: currentFavorites(), declaredGroups: currentDeclaredGroups(),
                   declaredCategories: currentDeclaredCategories(),
                   commandItems: commandCatalog,
                   initialGroup: commandCatalog.isEmpty ? nil : PromptGroups.commandsGroupName)
    }

    private func currentFrecency() -> [String: Double] {
        let now = Date()
        let since = now.addingTimeInterval(-Double(UsageStore.defaultRetentionDays) * 86_400)
        let events = (try? usage?.events(since: since)) ?? []
        return Frecency.scores(events: events, now: now)
    }

    private func showPanel() {
        var notices: [String] = []
        if state.error != nil { notices.append("配置文件有错误，当前使用上次加载成功的版本（详见菜单栏）") }
        if !PasteService.isTrusted { notices.append("未授予辅助功能权限：回车只会复制到剪贴板") }

        panel.defaultPage = state.library.settings.panel.defaultPage
        panel.show(mode: .prompts, prompts: state.library.prompts, frecency: currentFrecency(),
                   notice: notices.isEmpty ? nil : notices.joined(separator: "\n"),
                   favorites: currentFavorites(), declaredGroups: currentDeclaredGroups(),
                   declaredCategories: currentDeclaredCategories(),
                   commandItems: commandCatalog)
    }

    private func toggleActionPanel() {
        cancelSmartDispatch()
        if panel.isVisible { panel.hide(); return }
        Task { await showActionPanel() }
    }

    /// 先读取选区（此时焦点仍在原应用），再显示动作面板。
    private func showActionPanel() async {
        cancelSmartDispatch()
        actionTarget = lastExternalApp
        var notices: [String] = []
        var selection = ""

        if PasteService.isTrusted {
            if let result = await SelectionService.read() {
                selection = result.text
                Log.info("读取选区：\(result.text.count) 字，来源 \(result.source.rawValue)，应用 \(actionTarget?.bundleIdentifier ?? "-")")
            } else {
                // 读不到选区直接进输入回退模式（placeholder 已说明用法），不再提示「去选中文字」
                Log.info("未读取到选区（输入回退模式），应用 \(actionTarget?.bundleIdentifier ?? "-")")
            }
        } else {
            notices.append("需要辅助功能权限才能读取选中文字（菜单栏 → 辅助功能权限）")
        }
        presentActionPanel(selection: selection, sourceApp: selection.isEmpty ? nil : actionTarget?.localizedName,
                           extraNotices: notices)
    }

    /// 动作面板装配（智能分流 / ⌥⇧Space / 外部入口共用）：选区、来源应用与提示已备好。
    private func presentActionPanel(selection: String, sourceApp: String?, extraNotices: [String] = []) {
        var notices = extraNotices
        let settings = state.library.settings
        if let provider = settings.providers[settings.llm.provider],
           provider.protocolType == .anthropic, !KeychainStore.hasAPIKey(provider: provider.name) {
            notices.append("默认服务「\(provider.name)」未设置 API Key：菜单栏 → API Key")
        }
        if state.error != nil { notices.append("配置文件有错误，当前使用上次加载成功的版本") }

        panel.show(mode: .actions(selection: selection), prompts: state.library.prompts,
                   frecency: currentFrecency(), notice: notices.isEmpty ? nil : notices.joined(separator: "\n"),
                   selectionSourceApp: sourceApp,
                   favorites: currentFavorites(), declaredGroups: currentDeclaredGroups(),
                   declaredCategories: currentDeclaredCategories(),
                   commandItems: commandCatalog)
    }

    /// 外部入口（浏览器插件）带文字打开动作面板：不读辅助功能选区。
    /// `run` 指定的动作只预选、不自动执行：任何网页都能拼出这个链接，执行必须由用户按 ↩（2026-12-04）。
    private func showActionPanel(with text: String, run promptID: String) async {
        cancelSmartDispatch()
        actionTarget = lastExternalApp
        var notices: [String] = []
        let settings = state.library.settings
        if let provider = settings.providers[settings.llm.provider],
           provider.protocolType == .anthropic, !KeychainStore.hasAPIKey(provider: provider.name) {
            notices.append("默认服务「\(provider.name)」未设置 API Key：菜单栏 → API Key")
        }
        if state.error != nil { notices.append("配置文件有错误，当前使用上次加载成功的版本") }
        panel.show(mode: .actions(selection: text), prompts: state.library.prompts,
                   frecency: currentFrecency(), notice: notices.isEmpty ? nil : notices.joined(separator: "\n"),
                   favorites: currentFavorites(), declaredGroups: currentDeclaredGroups(),
                   declaredCategories: currentDeclaredCategories(),
                   commandItems: commandCatalog)
        guard !promptID.isEmpty,
              let prompt = state.library.prompts.first(where: { $0.id == promptID && $0.type == .action })
        else { return }
        panel.model.preselect(promptID: prompt.id)
        // 追加在已有提示（缺 Key、配置错误）之后，不覆盖
        panel.model.notice = [panel.model.notice, "已选中「\(prompt.title)」，↩ 执行"]
            .compactMap { $0 }.joined(separator: "\n")
    }

    /// 浏览器插件「收藏」按钮：一次模型调用出中文解释，直接写入 Obsidian 词汇表。
    private func captureFromExternal(text: String, context: String, pageURL: String, title: String) {
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            var explanation = ""
            do {
                let instruction = """
                    你是词汇学习助手。把网页里选中的词或短语解释成中文，第一行一句话核心释义（不超过 25 个字），其后最多 3 条要点，每条以「- 」开头：常见用法、辨析、易混点。直接输出内容，不要标题、编号和客套话。

                    选中内容：\(source)
                    上下文：\(context.isEmpty ? "（无）" : context)
                    来源：\(title) \(pageURL)
                    """
                let settings = state.library.settings
                let target = try LLMTargetResolver.resolve(
                    prompt: Prompt(id: "_capture", title: "_capture", content: source), settings: settings)
                let rendered = RenderedAction(system: "", userMessage: instruction, output: .show)
                let request = try LLMRequestBuilder.build(
                    rendered, target: target,
                    apiKey: KeychainStore.readAPIKey(provider: target.provider.name),
                    defaultEffort: settings.llm.effort)
                let stream = LLMClient.stream(request, protocol: target.provider.protocolType) {
                    LLMClient.sessionConfiguration(proxy: settings.network.proxy)
                }
                for try await event in stream {
                    if case .text(let chunk) = event { explanation += chunk }
                }
            } catch {
                Log.error("浏览器收藏生成解释失败：\(error.localizedDescription)")
            }
            guard !explanation.isEmpty else {
                showExternalNotice("解释生成失败，未收藏。可检查默认模型服务后重试")
                return
            }
            favoriteToVault(source: source, explanation: explanation, phonetic: nil, skipCondense: true) { [weak self] result in
                let message: String
                switch result {
                case .saved(let text): message = text
                case .failed(let error): message = error
                }
                DispatchQueue.main.async { self?.showExternalNotice(message) }
            }
        }
    }

    /// 结果页「📑 存入笔记」：原文 + 结果按 clipArchive 配置写入笔记目录（默认活跃 Obsidian 库的 剪藏/划词收集/）。
    private func archiveResultToNote() {
        let model = panel.model
        archiveTextToNote(
            input: model.activeInput,
            output: model.output,
            actionLabel: model.activePrompt?.title ?? "划词剪藏")
    }

    @discardableResult
    private func archiveTextToNote(input: String, output: String, actionLabel: String) -> Bool {
        let model = panel.model
        guard !input.isEmpty || !output.isEmpty else { return false }
        let settings = state.library.settings
        let directory: URL
        if let dir = settings.clipArchive.dir {
            directory = URL(fileURLWithPath: (dir as NSString).expandingTildeInPath, isDirectory: true)
        } else if let vault = ObsidianVaultLocator.locate() {
            directory = ClipNoteArchiver.defaultSubfolder(inVault: vault)
        } else {
            model.notice = "没有找到 Obsidian 库：请在设置 → 通用与存储 → 笔记归档里指定目录"
            return false
        }
        do {
            let fileURL = try ClipNoteArchiver.archive(
                text: input, result: output,
                actionLabel: actionLabel,
                sourceApp: model.selectionSourceApp,
                targetDirectory: directory,
                split: settings.clipArchive.split)
            model.notice = "已存入笔记：\(VocabularyLocator.display(fileURL))"
            // 按主题拆分时文件名含选区前 16 字：日志只记目录和字数（spec 16.8）
            Log.info("存入笔记：\(VocabularyLocator.display(directory))，原文 \(input.count) 字，结果 \(output.count) 字")
            return true
        } catch {
            model.notice = "存入笔记失败：\(error.localizedDescription)"
            Log.error("剪藏归档失败：\(error.localizedDescription)")
            return false
        }
    }

    private func showExternalNotice(_ message: String) {
        panel.show(mode: .prompts, prompts: state.library.prompts,
                   frecency: currentFrecency(), notice: message,
                   favorites: currentFavorites(), declaredGroups: currentDeclaredGroups(),
                   declaredCategories: currentDeclaredCategories(),
                   commandItems: commandCatalog)
    }

    // MARK: - 终端命令引擎

    private func quickAddCommandFromPanel(title: String, cmd: String, keywordsRaw: String) -> String? {
        let trimmedCmd = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCmd.isEmpty else { return "命令不能为空" }
        let kws = keywordsRaw.split(whereSeparator: { ",，、 ".contains($0) }).map(String.init)
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let item = CommandItem(
            id: "cmd:custom-\(stamp)",
            sourceKind: .custom,
            sourceLabel: "自定义",
            title: title.isEmpty ? trimmedCmd : title,
            cmd: trimmedCmd,
            category: "个人脚本",
            keywords: kws,
            desc: title
        )
        return applyCommandEdits([.upsertCustom(item)])
    }

    /// commands.yaml 唯一写入口（spec 16.5）：基于磁盘当前内容应用增量修改，成功后重新装配目录。
    /// 成功返回 nil，失败返回给用户看的错误信息。
    @discardableResult
    private func applyCommandEdits(_ edits: [CommandStoreEdit], completion: (() -> Void)? = nil) -> String? {
        do {
            try CommandStoreFile.apply(edits, to: Paths.commandsFile)
        } catch {
            Log.error("commands.yaml 写入被拒绝：\(error)")
            return "写入 commands.yaml 失败：\(error)"
        }
        reloadCommandCatalog(completion: completion)
        return nil
    }

    /// 装配命令目录（spec 16.4、16.9）：总开关关闭时不读取任何来源；开启时在后台读取，完成后回主线程更新。
    private func reloadCommandCatalog(completion: (() -> Void)? = nil) {
        let settings = commandSettings
        panel.commandsEnabled = settings.enabled
        panel.aiGenerateEnabled = settings.aiGenerateActive
        commandCatalogGeneration += 1
        let generation = commandCatalogGeneration
        guard settings.enabled else {
            applyCommandCatalog(.empty)
            armCommandWatchersIfNeeded()
            completion?()
            return
        }
        let commandsFile = Paths.commandsFile
        let extraShellTargets: [(URL, String)] = settings.extraShellFiles.map { raw in
            let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
            return (url, VocabularyLocator.display(url))
        }
        let extraScriptTargets: [(URL, String)] = settings.extraScriptDirs.map { raw in
            let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
            return (url, VocabularyLocator.display(url))
        }
        let sources = CommandCatalogSources(
            zshrc: {
                var items = ShellCommandScanner.scanZshrc(at: Paths.zshrcFile)
                for (url, label) in extraShellTargets {
                    items += ShellCommandScanner.scanZshrc(at: url, displayPrefix: label)
                }
                return items
            },
            scripts: {
                var items = ShellCommandScanner.scanScriptsDirectory(at: Paths.scriptsDir, displayPrefix: "~/scripts")
                    + ShellCommandScanner.scanScriptsDirectory(at: Paths.localBinDir, displayPrefix: "~/.local/bin")
                for (url, label) in extraScriptTargets {
                    items += ShellCommandScanner.scanScriptsDirectory(at: url, displayPrefix: label)
                }
                return items
            },
            // 只在内存中读取，不落盘（spec 16.5）
            pinboards: { PastePinboardReader.read() },
            store: { CommandStoreFile.load(commandsFile) }
        )
        Task { @MainActor [weak self] in
            let catalog = await Task.detached(priority: .userInitiated) {
                CommandCatalogAssembler.assemble(settings, sources: sources)
            }.value
            guard let self, generation == self.commandCatalogGeneration else { return }
            self.applyCommandCatalog(catalog)
            self.armCommandWatchersIfNeeded()
            completion?()
        }
    }

    private func applyCommandCatalog(_ catalog: CommandCatalog) {
        commandCatalogData = catalog
        commandStoreData = catalog.store
        panel.model.setCommandItems(commandSettings.enabled ? catalog.visible : [])
        if let err = catalog.pasteStatus?.error { Log.error("Paste 看板读取告警：\(err)") }
        if let err = catalog.storeError { Log.error(err) }
        if commandSettings.enabled {
            let sensitive = catalog.visible.filter(\.sensitive).count
            Log.info("命令目录装配完成：可见 \(catalog.visible.count) 条（凭据 \(sensitive) 条）/ 全量 \(catalog.all.count) 条")
        }
    }

    /// 自动热重扫监听：~/.zshrc、脚本目录及用户自定义扫描路径发生变化时 0.3s 防抖重扫。
    /// commands.yaml 在配置目录里，已由配置文件监听（watcher）触发 reload 时一并重扫，这里不重复监听，
    /// 否则保存 prompts.yaml、写 .bak 都会触发命令重扫并刷新设置页。
    /// 只监听当前存在的路径；每次装配完成都重新检查，之后新建的文件或目录在下次重扫（配置变化、手动重扫）时补上监听。
    /// 脚本目录只感知文件增删改名，脚本内容（头注释标题）变化需要手动「立即重扫」。
    private func armCommandWatchersIfNeeded() {
        let s = commandSettings
        guard s.enabled else {
            if !watchedCommandKey.isEmpty {
                watchedCommandKey = ""
                commandWatchers.forEach { $0.cancel() }
                commandWatchers = []
            }
            return
        }
        var singleTargets: [URL] = []
        if s.scanZshrc {
            singleTargets.append(Paths.zshrcFile)
            for raw in s.extraShellFiles {
                singleTargets.append(URL(fileURLWithPath: (raw as NSString).expandingTildeInPath))
            }
        }
        if s.scanScripts {
            singleTargets.append(Paths.scriptsDir)
            singleTargets.append(Paths.localBinDir)
            for raw in s.extraScriptDirs {
                singleTargets.append(URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true))
            }
        }
        let existing = singleTargets.filter { FileManager.default.fileExists(atPath: $0.path) }
        let key = existing.map(\.path).joined(separator: "|")
        guard key != watchedCommandKey else { return }
        watchedCommandKey = key
        commandWatchers.forEach { $0.cancel() }
        commandWatchers = existing.map { target in
            // 不监听父目录：~/.zshrc 的父目录是家目录，任何文件变化都会触发重扫
            FileWatcher(file: target, watchParentDir: false) { [weak self] in
                guard let self else { return }
                Log.info("检测到命令源变更（\(target.lastPathComponent)），自动热重扫")
                self.reloadCommandCatalog { [weak self] in
                    guard let self else { return }
                    self.settingsWindow.currentModel?.loadCommands(
                        catalog: self.fullCommandCatalog, store: self.commandStoreData, keepDirtyDraft: true)
                }
            }
        }
    }

    /// 命令条目投递：终端宿主 ↩ 粘贴上屏（剥离换行绝不执行）、非终端 ↩ 复制、⇧↩ 强制送终端、⌘↩ 仅复制。
    /// AI 候选使用后不自动入库，只能在右栏手动「存入命令库」（spec 16.3、D6）。
    private func commitCommand(_ cmd: CommandItem, sendToTerminal: Bool?) {
        let model = panel.model
        let resolved = model.resolveCommandForDelivery(cmd)
        // 多行命令粘贴进终端时前面的行可能被直接执行：只复制，面板保持打开并提示（spec 16.3）
        if sendToTerminal != nil, resolved.trimmingCharacters(in: .newlines).contains("\n") {
            PasteService.copy(resolved.trimmingCharacters(in: .newlines))
            model.notice = "多行命令已复制到剪贴板，请确认后自行粘贴"
            Log.info("多行命令只复制：\(cmd.id)")
            recordUsage(commandID: cmd.id, kind: .copy)
            return
        }
        panel.hide()

        switch sendToTerminal {
        case .some(true):
            let delivered = PasteService.deliverCommand(resolved, into: lastExternalApp,
                                                        forceSendToTerminal: true,
                                                        settings: state.library.settings.paste)
            Log.info("命令强制送终端：\(cmd.id)，上屏=\(delivered)")
            recordUsage(commandID: cmd.id, kind: .paste)
        case .some(false):
            let delivered = PasteService.deliverCommand(resolved, into: lastExternalApp,
                                                        forceSendToTerminal: false,
                                                        settings: state.library.settings.paste)
            Log.info("命令投递：\(cmd.id)，上屏=\(delivered)")
            recordUsage(commandID: cmd.id, kind: delivered ? .paste : .copy)
        case .none:
            PasteService.copy(resolved)
            Log.info("命令复制：\(cmd.id)")
            recordUsage(commandID: cmd.id, kind: .copy)
        }
    }

    private func recordUsage(commandID: String, kind: UsageKind) {
        do { try usage?.record(promptID: commandID, kind: kind) }
        catch { Log.error("记录命令使用失败：\(error)") }
    }

    /// ⌘K AI 生命令：把搜索框的自然语言描述交给 command_provider（缺省用默认服务），候选上屏。
    private func askAIForCommand() {
        let model = panel.model
        let query = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            model.notice = "先在搜索框用自然语言描述想要做什么（如「查看 8080 端口被谁占了」），再按 ⌘K 生成命令"
            return
        }
        guard !model.isGeneratingAI else { return }
        let settings = state.library.settings
        do {
            let target = try CommandAIService.resolveCommandTarget(settings: settings)
            let (system, user) = CommandAIService.buildSuggestPrompts(query: query)
            let rendered = RenderedAction(system: system, userMessage: user, output: .show)
            let request = try LLMRequestBuilder.build(
                rendered, target: target,
                apiKey: KeychainStore.readAPIKey(provider: target.provider.name),
                defaultEffort: settings.llm.effort)
            model.isGeneratingAI = true
            model.explainCard = nil
            Log.info("AI 生命令：\(query.count) 字，服务 \(target.provider.name) · \(target.model)")
            actionTask = Task { [weak self] in
                var output = ""
                do {
                    let proto = target.provider.protocolType
                    let stream = LLMClient.stream(request, protocol: proto) {
                        LLMClient.sessionConfiguration(proxy: settings.network.proxy)
                    }
                    for try await event in stream {
                        guard let self, !Task.isCancelled else { return }
                        if case .text(let chunk) = event { self.panel.model.isThinking = true; output += chunk }
                    }
                    guard let self, !Task.isCancelled else { return }
                    let candidates = try CommandAIService.parseSuggestedCandidates(rawOutput: output, query: query)
                    self.panel.model.showAICandidates(candidates)
                    self.recordHistory(title: "⌘K AI 生命令", target: "\(target.provider.name) · \(target.model)",
                                       input: query, output: candidates.map { $0.cmd }.joined(separator: "\n"))
                    Log.info("AI 生命令完成：\(candidates.count) 条候选")
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.panel.model.isGeneratingAI = false
                    self.panel.model.isThinking = false
                    self.panel.model.notice = "AI 生成失败：\(error.localizedDescription)"
                    Log.error("AI 生命令失败：\(error.localizedDescription)")
                }
            }
        } catch {
            model.notice = "AI 生命令不可用：\(error.localizedDescription)"
        }
    }

    /// ⌘E 解释：sensitive 命令被硬拦截只展示本地注释（绝不外发）；其余走模型拆解，本地 explain 直接展示零请求。
    private func toggleExplainCommand(_ cmd: CommandItem) {
        let model = panel.model
        if model.explainCard != nil {
            model.explainCard = nil
            return
        }
        let resolved = model.resolveCommandForExplain(cmd)
        switch CommandAIService.planExplain(item: cmd, resolvedText: resolved) {
        case .local(let note):
            model.explainCard = note
            Log.info("命令解释：\(cmd.id) 只在本地显示，未发请求")
        case .request(let system, let user):
            guard !model.isExplaining else { return }
            let settings = state.library.settings
            do {
                let target = try CommandAIService.resolveCommandTarget(settings: settings)
                let rendered = RenderedAction(system: system, userMessage: user, output: .show)
                let request = try LLMRequestBuilder.build(
                    rendered, target: target,
                    apiKey: KeychainStore.readAPIKey(provider: target.provider.name),
                    defaultEffort: settings.llm.effort)
                model.isExplaining = true
                Log.info("命令解释：\(cmd.id) 请求 \(target.provider.name)，发送 \(user.count) 字")
                actionTask = Task { [weak self] in
                    var output = ""
                    do {
                        let proto = target.provider.protocolType
                        let stream = LLMClient.stream(request, protocol: proto) {
                            LLMClient.sessionConfiguration(proxy: settings.network.proxy)
                        }
                        for try await event in stream {
                            guard self != nil, !Task.isCancelled else { return }
                            if case .text(let chunk) = event { output += chunk }
                        }
                        guard let self, !Task.isCancelled else { return }
                        self.panel.model.isExplaining = false
                        self.panel.model.explainCard = output.trimmingCharacters(in: .whitespacesAndNewlines)
                        self.recordHistory(title: "📖 命令解释", target: "\(target.provider.name) · \(target.model)",
                                           input: resolved, output: output)
                    } catch {
                        guard let self, !Task.isCancelled else { return }
                        self.panel.model.isExplaining = false
                        self.panel.model.notice = "解释生成失败：\(error.localizedDescription)"
                    }
                }
            } catch {
                model.notice = "解释不可用：\(error.localizedDescription)"
            }
        }
    }

    /// 候选行「存入命令库」：按命令文本在全量目录（含 zshrc/脚本/看板）去重；已有同款命令则把本次问法并入其搜索词。
    /// 带危险标记的候选不提供入库（spec 16.3）。
    private func saveAICandidate(_ candidate: CommandItem) {
        let model = panel.model
        guard candidate.sourceKind == .aiCandidate, !candidate.warn,
              !model.savedAICandidateIDs.contains(candidate.id) else { return }
        let catalog = fullCommandCatalog
        let naturalQuery = model.query
        var outcome: (archivedID: String, deduped: Bool)?
        do {
            try CommandStoreFile.update(Paths.commandsFile) { store in
                outcome = CommandStore.archiveUsedAICommand(
                    candidate: candidate, naturalQuery: naturalQuery, existingCatalog: catalog, store: &store)
            }
            model.savedAICandidateIDs.insert(candidate.id)
            reloadCommandCatalog()
            if let outcome {
                model.notice = outcome.deduped ? "命令库已有同款命令，已把这次的问法加进它的搜索词" : "已存入命令库"
                Log.info("AI 候选入库：\(outcome.archivedID)（\(outcome.deduped ? "并入已有命令搜索词" : "新入库")）")
            }
        } catch {
            model.notice = "存入命令库失败：\(error.localizedDescription)"
            Log.error("AI 候选入库被拒绝：\(error)")
        }
    }

    private func handlePanelCommand(_ command: PanelCommand) {
        let model = panel.model
        // 命令条目（统一检索 / ⌥C / AI 候选中选中命令时）：↩/⇧↩ 投递、⌘C 复制并沉淀、⌘E 解释、⌘K 生成
        if model.phase == .choosing, !model.isFormActive, model.pendingCapture == nil,
           let cmd = model.selectedCommand {
            switch command {
            case .paste:
                commitCommand(cmd, sendToTerminal: false)
            case .shiftPaste:
                commitCommand(cmd, sendToTerminal: true)
            case .copy:
                commitCommand(cmd, sendToTerminal: nil)
            case .explainCommand:
                toggleExplainCommand(cmd)
            case .askAICommand:
                if commandSettings.aiGenerateActive { askAIForCommand() }
            default:
                break
            }
            return
        }
        // ⌘K 只在命令页生效（控制器已按开关和所在页放行，spec 16.3）
        if command == .askAICommand, commandSettings.aiGenerateActive, model.domain == .commands,
           model.phase == .choosing, !model.isFormActive {
            askAIForCommand()
            return
        }
        switch (model.mode, model.phase) {
        case (.prompts, .choosing):
            guard let prompt = model.selected?.prompt else { return }
            panel.hide()
            performSnippet(command, prompt)
        case (.prompts, .running):
            break
        case (.prompts, .failed):
            // ✨ 跑模型失败：↩ 重试（重新读取剪贴板）
            if command == .paste, let prompt = model.activePrompt { runPromptFromPanel(prompt) }
        case (.prompts, .done):
            // ✨ 跑模型完成：↩/⌘↩ 复制结果（show 语义）
            applyActionResult(command)
        case (.actions, .choosing):
            guard let prompt = model.selected?.prompt else { return }
            runAction(prompt)
        case (.actions, .running):
            break
        case (.actions, .failed):
            if command == .paste, let prompt = model.activePrompt { runAction(prompt) }
        case (.actions, .done) where model.activeOutputMode == .schedule:
            // 确认卡 ↩ 写入；已写入后 ↩ 关闭
            if model.scheduleSaved != nil { panel.hide() } else { confirmSchedule() }
        case (.actions, .done):
            applyActionResult(command)
        }
    }

    private func performSnippet(_ command: PanelCommand, _ prompt: Prompt) {
        let rendered = SnippetTemplate.render(prompt.content, context: panel.model.variableContextForPrompt(prompt))
        if command == .paste && PasteService.isTrusted {
            PasteService.paste(rendered.text, into: lastExternalApp, settings: state.library.settings.paste,
                               cursor: rendered.cursor)
            record(prompt, .paste)
        } else {
            PasteService.copy(rendered.text)
            Log.info("copy：\(prompt.id)")
            record(prompt, .copy)
        }
    }

    private func runAction(_ prompt: Prompt) {
        runAction(prompt, selection: panel.model.selectionText, panelRun: false)
    }

    /// ✨ 面板内直接跑模型（spec 8.1）：输入为剪贴板文本，结果只显示（show），↩ 复制。
    private func runPromptFromPanel(_ prompt: Prompt) {
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            panel.model.notice = "剪贴板没有文本：先复制要处理的内容（⌘C），再点 ✨"
            return
        }
        runAction(prompt, selection: text, panelRun: true)
    }

    private func runAction(_ prompt: Prompt, selection: String, panelRun: Bool) {
        let model = panel.model
        guard !selection.isEmpty else {
            model.notice = "没有可处理的内容：选中文字后再按快捷键，或在上方输入内容"
            return
        }

        // 免大模型本地直出动作：直接复制原文或原文直落 Obsidian 笔记
        if !panelRun, prompt.output == .copyRaw {
            PasteService.copy(selection)
            record(prompt, .copy)
            Log.info("copyRaw：\(prompt.id)（\(selection.count) 字）")
            panel.hide()
            return
        }
        if !panelRun, prompt.output == .obsidianClip {
            if archiveTextToNote(input: selection, output: "", actionLabel: prompt.title) {
                record(prompt, .copy)
            }
            return
        }
        // 存为提示词（spec 9.11）：默认 0ms 原样进确认页不强制调模型；多条或需要分类时可一键点「✨ AI 整理 / 拆分」
        if !panelRun, prompt.output == .savePrompt {
            record(prompt, .action)
            panel.hide()
            Log.info("划词动作「存为提示词」：\(prompt.id)，输入 \(selection.count) 字")
            presentSettings(
                tab: .prompts,
                promptID: nil,
                openImporter: true,
                importPrefillText: selection,
                importPrefillProvider: prompt.provider,
                autoStartImport: false
            )
            return
        }
        // 脚本动作（spec 9.10）：本地 JavaScriptCore 执行，不调模型
        if !panelRun, prompt.isScriptAction, let script = prompt.script {
            runScript(prompt, script: script, selection: selection)
            return
        }

        let settings = state.library.settings
        let now = Date()
        let varCtx = panel.model.variableContextForPrompt(prompt, now: now)
        let rendered: RenderedAction
        if panelRun {
            rendered = PromptRenderer.renderSnippetRun(prompt, input: selection, context: varCtx)
        } else if prompt.output == .schedule {
            rendered = SchedulePrompt.render(prompt, selection: selection, now: now, calendar: .current, context: varCtx)
        } else {
            rendered = PromptRenderer.render(prompt, selection: selection, context: varCtx)
        }
        let target: LLMTarget
        let request: URLRequest
        do {
            target = try LLMTargetResolver.resolve(prompt: prompt, settings: settings)
            request = try LLMRequestBuilder.build(
                rendered, target: target,
                apiKey: KeychainStore.readAPIKey(provider: target.provider.name),
                defaultEffort: settings.llm.effort)
        } catch {
            // 请求发出前就失败（缺 Key、服务未定义）：切到结果区显示，避免只有一行小字像「没反应」
            let label = prompt.provider ?? settings.llm.provider
            if panelRun {
                model.beginPromptRun(prompt, input: selection, targetLabel: label)
            } else {
                model.beginAction(prompt, input: selection, output: rendered.output, targetLabel: label)
            }
            model.phase = .failed(error.localizedDescription
                + "\n\n可以在菜单栏 → API Key 中设置，或修改 prompts.yaml 中的 settings.llm.provider。")
            Log.error("动作未执行 \(prompt.id)：\(error.localizedDescription)")
            return
        }

        cancelAction()
        model.notice = nil
        let targetLabel = "\(target.provider.name) · \(target.model)"
        if panelRun {
            model.beginPromptRun(prompt, input: selection, targetLabel: targetLabel)
            // 剪贴板预览（spec 8.1）：✨ 是盲发，执行时在提示条亮出剪贴板前 40 字供核对，
            // 复制失败/残留旧内容一眼可辨；notice 保持到返回列表，结果阶段随时可回看当时发的是什么
            let head = selection.prefix(40).replacingOccurrences(of: "\n", with: " ⏎ ")
            model.notice = "剪贴板 \(selection.count) 字：\(head)\(selection.count > 40 ? "…" : "")"
        } else {
            model.beginAction(prompt, input: selection, output: rendered.output, targetLabel: targetLabel)
        }
        record(prompt, .action)

        let started = Date()
        Log.info("执行动作 \(prompt.id)：服务 \(target.provider.name)（\(target.provider.protocolType.rawValue)），模型 \(target.model)，输入 \(selection.count) 字\(panelRun ? "（剪贴板）" : "")")

        let proxy = settings.network.proxy
        let proto = target.provider.protocolType
        actionTask = Task { [weak self] in
            var stopReason: String?
            var firstTokenAt: Date?
            do {
                let stream = LLMClient.stream(request, protocol: proto) { LLMClient.sessionConfiguration(proxy: proxy) }
                for try await event in stream {
                    guard let self, !Task.isCancelled else { return }
                    switch event {
                    case .text(let text):
                        if firstTokenAt == nil { firstTokenAt = Date() }
                        self.panel.model.output += text
                    case .thinking:
                        if !self.panel.model.isThinking { self.panel.model.isThinking = true }
                    case .stop(let reason):
                        stopReason = reason
                    case .error(let type, let message):
                        throw LLMError("模型返回错误：\(message.isEmpty ? type : message)")
                    }
                }
                guard let self, !Task.isCancelled else { return }
                let elapsed = Date().timeIntervalSince(started)
                let ttft = firstTokenAt.map { String(format: "%.1fs", $0.timeIntervalSince(started)) } ?? "-"
                Log.info("动作完成 \(prompt.id)：stop_reason \(stopReason ?? "-")，首字 \(ttft)，总耗时 \(String(format: "%.1fs", elapsed))，输出 \(self.panel.model.output.count) 字")

                if stopReason == "refusal" {
                    self.panel.model.phase = .failed("模型拒绝处理该内容（refusal），结果不可用")
                } else if rendered.output == .schedule, !self.panel.model.output.isEmpty {
                    self.finishSchedule(prompt: prompt)
                } else if self.panel.model.output.isEmpty {
                    self.panel.model.phase = .failed("模型没有返回内容（stop_reason: \(stopReason ?? "-")）")
                } else {
                    if stopReason == "max_tokens" { self.panel.model.notice = "输出达到长度上限，结果可能不完整" }
                    self.panel.model.phase = .done
                    if rendered.output == .copy { PasteService.copy(self.cleanedOutput()) }
                    self.recordHistory(title: prompt.title, target: targetLabel, input: selection,
                                       output: self.panel.model.output)
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                Log.error("动作失败 \(prompt.id)：\(error.localizedDescription)")
                self.panel.model.phase = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - 脚本动作（spec 9.10）

    static let scriptTargetLabel = "本地脚本"

    private func runScript(_ prompt: Prompt, script: String, selection: String) {
        cancelAction()
        let model = panel.model
        model.notice = nil
        let mode = prompt.output ?? .replace
        model.beginAction(prompt, input: selection, output: mode, targetLabel: Self.scriptTargetLabel)
        record(prompt, .action)
        let started = Date()
        actionTask = Task { [weak self] in
            // JavaScriptCore 同步执行，放到后台线程，超时由运行器自己中断
            let result = await Task.detached(priority: .userInitiated) { () -> Result<String, ScriptError> in
                Result { () throws(ScriptError) -> String in try ScriptRunner.run(script: script, input: selection) }
            }.value
            guard let self, !Task.isCancelled else { return }
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            switch result {
            case .success(let text) where text.isEmpty:
                Log.info("脚本动作 \(prompt.id)：输出为空，耗时 \(ms)ms")
                self.panel.model.phase = .failed("脚本返回了空文本")
            case .success(let text):
                Log.info("脚本动作完成 \(prompt.id)：输入 \(selection.count) 字，输出 \(text.count) 字，耗时 \(ms)ms")
                self.panel.model.output = text
                self.panel.model.phase = .done
                if mode == .copy { PasteService.copy(text) }
                self.recordHistory(title: prompt.title, target: Self.scriptTargetLabel, input: selection, output: text)
            case .failure(let error):
                Log.error("脚本动作失败 \(prompt.id)：\(error.category)，耗时 \(ms)ms")
                self.panel.model.phase = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - 日程（spec 9.9）

    /// 模型输出解析成草稿，进入确认卡。
    private func finishSchedule(prompt: Prompt) {
        let model = panel.model
        let settings = state.library.settings.schedule
        do {
            let draft = try ScheduleDraftParser.parse(
                model.output, calendar: .current, defaultDurationMinutes: settings.defaultDurationMinutes)
            model.scheduleDurationMinutes = settings.defaultDurationMinutes
            model.scheduleAlert = settings.alertMinutes
            model.scheduleDraft = draft
            loadScheduleCalendars(for: draft.kind)
            model.phase = .done
            Log.info("日程解析完成 \(prompt.id)：类型 \(draft.kind.rawValue)")
        } catch {
            Log.error("日程解析失败 \(prompt.id)：\(error.message)")
            model.phase = .failed(error.message)
        }
    }

    /// 刷新确认卡的日历 / 清单下拉，默认选中配置里的那个（不存在则系统默认）。
    private func loadScheduleCalendars(for kind: ScheduleKind) {
        let model = panel.model
        let settings = state.library.settings.schedule
        model.scheduleOptions = calendarService.options(for: kind)
        model.scheduleDefaultTitle = calendarService.defaultCalendarTitle(for: kind)
        model.scheduleCalendarID = calendarService.calendarID(
            named: kind == .event ? settings.calendar : settings.reminderList, for: kind) ?? ""
    }

    private func toggleScheduleKind() {
        let model = panel.model
        guard let draft = model.scheduleDraft, model.scheduleSaved == nil else { return }
        let toggled = draft.toggled(calendar: .current, now: Date(),
                                    defaultDurationMinutes: model.scheduleDurationMinutes)
        model.scheduleDraft = toggled
        loadScheduleCalendars(for: toggled.kind)
    }

    private func confirmSchedule() {
        let model = panel.model
        guard let draft = model.scheduleDraft, model.scheduleSaved == nil, !model.scheduleBusy else { return }
        guard !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            model.notice = "标题不能为空"
            return
        }
        model.scheduleBusy = true
        let kind = draft.kind
        let name = kind == .event ? "日历" : "提醒事项"
        Task { @MainActor in
            defer { model.scheduleBusy = false }
            var access = calendarService.access(for: kind)
            if access == .notDetermined {
                // 系统授权框会抢焦点：申请期间面板不因失焦关闭，结束后拿回焦点
                model.notice = "请在系统弹窗中允许 PromptDock 访问\(name)"
                panel.suspendAutoHide = true
                let granted = await calendarService.requestAccess(for: kind)
                panel.suspendAutoHide = false
                panel.refocus()
                access = granted ? .granted : .denied
                if granted { loadScheduleCalendars(for: kind) }
            }
            guard access == .granted else {
                model.notice = "没有\(name)权限：系统设置 → 隐私与安全性 → \(name)，允许 PromptDock 后重试"
                CalendarService.openPrivacySettings(for: kind)
                return
            }
            do {
                let calendarID = model.scheduleCalendarID.isEmpty ? nil : model.scheduleCalendarID
                let saved = try calendarService.save(draft, calendarID: calendarID, alertMinutes: model.scheduleAlert)
                model.scheduleSaved = saved
                model.notice = nil
                Log.info("日程已写入：类型 \(kind.rawValue)，原文 \(model.activeInput.count) 字")
            } catch {
                model.notice = "写入失败：\(error.localizedDescription)"
                Log.error("日程写入失败：\(error.localizedDescription)")
            }
        }
    }

    private func undoSchedule() {
        let model = panel.model
        guard let saved = model.scheduleSaved else { return }
        do {
            try calendarService.remove(saved)
            model.scheduleSaved = nil
            model.notice = "已撤销，可以修改后重新写入"
            Log.info("日程已撤销：类型 \(saved.kind.rawValue)")
        } catch {
            model.notice = "撤销失败：\(error.localizedDescription)"
            Log.error("日程撤销失败：\(error.localizedDescription)")
        }
    }

    /// 菜单「新建日程…」与 promptdock://schedule：打开动作面板并预选第一个日程动作。
    /// 没有文字时进入输入模式，用户输入后 ↩ 执行。
    private func showScheduleEntry(text: String) async {
        if let prompt = state.library.prompts.first(where: { $0.type == .action && $0.output == .schedule }) {
            await showActionPanel(with: text, run: prompt.id)
            return
        }
        // 老配置没有日程动作（示例配置只在首次启动复制）：确认后一键添加，不自动迁移（spec 9.9）
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "还没有日程动作"
        alert.informativeText = "日程功能需要一个「加入日程」动作。要把它添加到配置里吗？写入前原文件会备份为 prompts.yaml.bak。"
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var addedID: String?
        let failure = modifyLibraryFromPanel { current in
            guard let (library, id) = current.addingDefaultScheduleAction() else {
                return .failure("配置里已经有日程动作，请重新打开「新建日程…」")
            }
            addedID = id
            return .success(library)
        }
        guard failure == nil, let addedID else {
            showExternalNotice(failure ?? "添加日程动作失败")
            return
        }
        Log.info("已添加日程动作：\(addedID)")
        await showActionPanel(with: text, run: addedID)
    }

    @objc private func menuNewSchedule() {
        Task { @MainActor in await showScheduleEntry(text: "") }
    }

    private func applyActionResult(_ command: PanelCommand) {
        let text = cleanedOutput()
        guard !text.isEmpty else { return }
        let mode = panel.model.activeOutputMode
        if command == .paste && mode == .replace && PasteService.isTrusted {
            panel.hide()
            PasteService.paste(text, into: actionTarget, settings: state.library.settings.paste)
            Log.info("已替换原文：\(text.count) 字")
        } else {
            PasteService.copy(text)
            panel.hide()
            Log.info("已复制结果：\(text.count) 字")
        }
    }

    /// 去掉模型输出首尾的空白与换行；脚本动作的结果原样使用（spec 9.10）。
    private func cleanedOutput() -> String {
        if panel.model.activePrompt?.isScriptAction == true { return panel.model.output }
        return panel.model.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func cancelAction() {
        actionTask?.cancel()
        actionTask = nil
    }

    private func record(_ prompt: Prompt, _ kind: UsageKind) {
        do { try usage?.record(promptID: prompt.id, kind: kind) }
        catch { Log.error("记录使用失败：\(error)") }
    }

    private func trackFrontmostApp() {
        let ownID = Bundle.main.bundleIdentifier
        if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier != ownID {
            lastExternalApp = app
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                if let app, app.bundleIdentifier != ownID { self?.lastExternalApp = app }
            }
        }
    }

    // MARK: - 菜单栏

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        let symbol = state.error == nil && hotkeyErrors.isEmpty ? "text.quote" : "exclamationmark.triangle"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "PromptDock")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }

    /// 每次打开菜单时重建，保证权限、开机自启等状态是最新的。
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let hotkeys = state.library.settings.hotkeys
        let promptKey = (try? HotkeySpec.parse(hotkeys.promptPanel))?.displayString ?? ""
        let cmdKey = hotkeys.commandPanel.flatMap { try? HotkeySpec.parse($0) }?.displayString ?? ""
        let actionKey = (try? HotkeySpec.parse(hotkeys.actionPanel))?.displayString ?? ""
        if commandSettings.enabled {
            menu.addItem(item("打开统一检索面板    \(promptKey)", #selector(menuShowPanel)))
            menu.addItem(item("打开终端命令面板    \(cmdKey)", #selector(menuShowCommandPanel)))
        } else {
            menu.addItem(item("打开 Prompt 面板    \(promptKey)", #selector(menuShowPanel)))
        }
        menu.addItem(disabled("选中文字动作    \(actionKey)"))
        menu.addItem(item("新建日程…", #selector(menuNewSchedule)))
        menu.addItem(.separator())

        if let summary = state.errorSummary {
            menu.addItem(disabled("⚠️ 配置错误：\(summary)"))
        }
        for message in hotkeyErrors.values.sorted() {
            menu.addItem(disabled("⚠️ \(message)"))
        }
        if commandSettings.enabled, let storeErr = commandCatalogData.storeError {
            menu.addItem(disabled("⚠️ \(storeErr)（已停止写入）"))
        }
        if commandSettings.enabled, let pasteErr = lastPasteSyncStatus?.error, lastPasteSyncStatus?.schemaMismatch == true {
            menu.addItem(disabled("⚠️ \(pasteErr)"))
        }
        if !state.warnings.isEmpty {
            let warningsItem = NSMenuItem(title: "配置警告 \(state.warnings.count) 条", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            state.warnings.forEach { sub.addItem(disabled($0.message)) }
            warningsItem.submenu = sub
            menu.addItem(warningsItem)
        }
        if commandSettings.enabled {
            let sensitiveCount = commandCatalog.filter(\.sensitive).count
            menu.addItem(disabled("已加载 \(state.library.prompts.count) 条提示词 · \(commandCatalog.count - sensitiveCount) 条命令 · \(sensitiveCount) 条凭据"))
        } else {
            menu.addItem(disabled("已加载 \(state.library.prompts.count) 条提示词"))
        }
        menu.addItem(.separator())

        menu.addItem(item("设置…", #selector(menuSettings)))
        if commandSettings.enabled {
            menu.addItem(item("终端命令与看板…", #selector(menuCommandSettings)))
        }
        menu.addItem(item("调用历史…", #selector(menuHistory)))
        menu.addItem(item("编辑提示词…", #selector(menuEdit)))
        menu.addItem(item("重新加载", #selector(menuReload)))
        menu.addItem(item("打开数据目录", #selector(menuReveal)))
        menu.addItem(.separator())

        menu.addItem(item(
            PasteService.isTrusted ? "辅助功能权限：已授权" : "辅助功能权限：未授权（点击设置）",
            #selector(menuAccessibility)
        ))
        let settings = state.library.settings
        let defaultItem = NSMenuItem(title: "默认服务：\(settings.llm.provider)", action: nil, keyEquivalent: "")
        let defaultMenu = NSMenu()
        for name in settings.providers.keys.sorted() {
            guard let provider = settings.providers[name] else { continue }
            let entry = item("\(name)（\(provider.model)）", #selector(menuSetDefaultProvider(_:)))
            entry.representedObject = name
            entry.state = name == settings.llm.provider ? .on : .off
            defaultMenu.addItem(entry)
        }
        defaultItem.submenu = defaultMenu
        menu.addItem(defaultItem)
        let keysItem = NSMenuItem(title: "API Key", action: nil, keyEquivalent: "")
        let keysMenu = NSMenu()
        for name in settings.providers.keys.sorted() {
            guard let provider = settings.providers[name] else { continue }
            let hasKey = KeychainStore.hasAPIKey(provider: name)
            let status = hasKey ? "已设置" : (provider.protocolType == .openai ? "未设置（本地服务可不填）" : "未设置")
            let isDefault = name == settings.llm.provider ? " · 默认" : ""
            let entry = item("\(name)（\(provider.protocolType.rawValue) · \(provider.model)\(isDefault)）：\(status)", #selector(menuAPIKey(_:)))
            entry.representedObject = name
            keysMenu.addItem(entry)
        }
        keysItem.submenu = keysMenu
        menu.addItem(keysItem)
        let login = item("开机自启", #selector(menuToggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())

        menu.addItem(disabled("PromptDock \(Self.appVersion)"))
        menu.addItem(NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    @objc private func menuShowPanel() { showPanel() }

    @objc private func menuShowCommandPanel() { toggleCommandPanel(forceOpen: true) }

    @objc private func menuSettings() { presentSettings(tab: .general, promptID: nil) }

    @objc private func menuCommandSettings() { presentSettings(tab: .commands, promptID: nil) }

    /// 升级首次启动时为老配置自动补齐一次默认「存为提示词」动作（spec 9.11）；写前自动备份 .bak，用户删掉后不再重新注入。
    private func seedDefaultSavePromptActionIfNeeded() {
        let key = "PromptDock.didSeedSavePromptAction"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        guard state.error == nil else { return }
        if state.library.prompts.contains(where: { $0.type == .action && $0.output == .savePrompt }) {
            UserDefaults.standard.set(true, forKey: key)
            return
        }
        let error = modifyLibraryFromPanel { current in
            guard let (updated, id) = current.addingDefaultSavePromptAction() else {
                return .success(current)
            }
            Log.info("已为现有配置补充默认动作「存为提示词」：\(id)")
            return .success(updated)
        }
        if error == nil {
            UserDefaults.standard.set(true, forKey: key)
        } else if let error {
            Log.error("补充默认动作「存为提示词」失败：\(error)")
        }
    }

    /// 设置窗口装配：注入含隐藏项全量命令目录、Paste 同步状态、重扫回调与调用历史台账。
    private func presentSettings(
        tab: SettingsTab,
        promptID: String?,
        openImporter: Bool = false,
        importPrefillText: String? = nil,
        importPrefillProvider: String? = nil,
        autoStartImport: Bool = false
    ) {
        settingsWindow.show(
            library: state.library, tab: tab, promptID: promptID,
            commandCatalog: fullCommandCatalog, commandStore: commandStoreData,
            pasteSyncStatus: lastPasteSyncStatus,
            historyEntries: historyStoreIfEnabled()?.recent() ?? [],
            recentImportIDs: recentImportsStore?.ids ?? [],
            openImporter: openImporter,
            importPrefillText: importPrefillText,
            importPrefillProvider: importPrefillProvider,
            autoStartImport: autoStartImport,
            onCommandEdits: { [weak self] edits in
                guard let self else { return "应用已退出" }
                return self.applyCommandEdits(edits) { [weak self] in
                    guard let self else { return }
                    self.settingsWindow.currentModel?.loadCommands(catalog: self.fullCommandCatalog, store: self.commandStoreData)
                }
            },
            onRescanCommands: { [weak self] done in
                guard let self else { return }
                self.reloadCommandCatalog { [weak self] in
                    guard let self else { return }
                    done(self.commandCatalogData)
                }
            },
            onCopyHistory: { PasteService.copy($0) },
            onClearHistory: { [weak self] in
                self?.historyStoreIfEnabled()?.clear()
                self?.settingsWindow.currentModel?.historyEntries = []
            },
            onConfigDirChanged: { [weak self] in
                guard let self else { return }
                self.reload()
                self.rebuildWatcher()
                // 设置窗口里的数据还是旧目录的：按新目录重新打开，避免之后保存被冲突检测拒绝
                self.presentSettings(tab: .general, promptID: nil)
            },
            onImportPrompts: { [weak self] prompts in
                guard let self else { return .failure(SettingsWriterError("应用已退出")) }
                return self.appendImportedPrompts(prompts)
            },
            onDeletePromptsImmediately: { [weak self] ids in
                guard let self else { return "应用已退出" }
                return self.deletePromptsImmediately(ids: ids)
            },
            onBatchMovePromptsImmediately: { [weak self] ids, group, category in
                guard let self else { return .failure(SettingsWriterError("应用已退出")) }
                return self.batchMovePromptsImmediately(ids: ids, group: group, category: category)
            },
            onClearRecentImports: { [weak self] ids in
                self?.clearRecentImportMarks(ids: ids)
            })
    }

    /// 配置目录切换后重建文件监听：watcher 固定指向创建时的路径，不重建就收不到新目录的变化。
    private func rebuildWatcher() {
        watcher = FileWatcher(file: Paths.configFile) { [weak self] in
            Log.info("检测到配置文件变化，重新加载")
            self?.reload()
        }
    }

    @objc private func menuHistory() {
        historyWindow.show(
            entries: historyStoreIfEnabled()?.recent() ?? [],
            onCopy: { PasteService.copy($0) },
            onClear: { [weak self] in
                self?.historyStoreIfEnabled()?.clear()
                self?.historyWindow.host.rootView = HistoryView(entries: [], onCopy: { _ in }, onClear: {})
            })
    }

    /// 调用历史：settings.keep_history 开启时才有存储；首次调用时打开数据库。
    private func historyStoreIfEnabled() -> HistoryStore? {
        guard state.library.settings.keepHistory else { return nil }
        if let historyStore { return historyStore }
        do {
            historyStore = try HistoryStore(path: Paths.historyDatabase.path)
            Log.info("调用历史已开启：\(Paths.historyDatabase.path)")
            return historyStore
        } catch {
            Log.error("调用历史数据库打开失败：\(error.localizedDescription)")
            return nil   // 失败只影响历史，不影响主流程
        }
    }

    private func recordHistory(title: String, target: String, input: String, output: String) {
        historyStoreIfEnabled()?.add(title: title, target: target, input: input, output: output)
    }

    @objc private func menuSetDefaultProvider(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, name != state.library.settings.llm.provider else { return }
        var target = state.library
        target.settings.llm.provider = name
        if let failure = saveLibrary(from: state.library, to: target) {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = "切换默认服务失败"
            alert.informativeText = failure
            alert.runModal()
        }
    }

    @objc private func menuEdit() { NSWorkspace.shared.open(Paths.configFile) }

    @objc private func menuReload() { reload() }

    @objc private func menuReveal() {
        NSWorkspace.shared.activateFileViewerSelecting([Paths.configFile])
    }

    @objc private func menuAccessibility() {
        PasteService.requestTrust()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func menuAPIKey(_ sender: NSMenuItem) {
        guard let provider = sender.representedObject as? String else { return }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "设置「\(provider)」的 API Key"
        alert.informativeText = "Key 保存在系统钥匙串中，不会写入配置文件或日志。留空并保存表示清除。"
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        field.placeholderString = "粘贴 API Key"
        alert.accessoryView = field
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            KeychainStore.deleteAPIKey(provider: provider)
            Log.info("已清除 \(provider) 的 API Key")
        } else {
            let status = KeychainStore.saveAPIKey(key, provider: provider)
            if status == errSecSuccess { Log.info("已保存 \(provider) 的 API Key") }
            else { Log.error("保存 \(provider) 的 API Key 失败：OSStatus \(status)") }
        }
    }

    @objc private func menuToggleLogin() {
        let targetEnabled = !LaunchAtLoginController.isEnabled
        do {
            try LaunchAtLoginController.setEnabled(targetEnabled)
            settingsWindow.currentModel?.refreshLaunchAtLoginStatus()
            if targetEnabled, LaunchAtLoginController.requiresApproval {
                NSApp.activate()
                let alert = NSAlert()
                alert.messageText = "需要在系统设置中允许开机自启"
                alert.informativeText = "请在「系统设置 → 通用 → 登录项」中打开 PromptDock 的开关。"
                alert.addButton(withTitle: "打开登录项设置")
                alert.addButton(withTitle: "稍后")
                if alert.runModal() == .alertFirstButtonReturn {
                    LaunchAtLoginController.openSystemLoginItemsSettings()
                }
            }
        } catch {
            settingsWindow.currentModel?.refreshLaunchAtLoginStatus()
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = "切换开机自启失败"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}

/// 统一封装 `SMAppService.mainApp` 开机自启状态读取与切换，供菜单栏与设置窗口共享。
enum LaunchAtLoginController {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static var requiresApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func setEnabled(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            if service.status != .enabled {
                try service.register()
            }
            Log.info("已开启开机自启（status=\(service.status.rawValue)）")
        } else {
            if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
            Log.info("已关闭开机自启")
        }
    }

    @MainActor
    static func openSystemLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
