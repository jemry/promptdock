import AppKit
import PromptDockCore
import SwiftUI
import UniformTypeIdentifiers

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
              pasteSyncStatus: PasteSyncStatus? = nil,
              historyEntries: [HistoryEntry] = [],
              recentImportIDs: Set<String> = [],
              openImporter: Bool = false,
              importPrefillText: String? = nil,
              importPrefillProvider: String? = nil,
              autoStartImport: Bool = false,
              onCommandEdits: (([CommandStoreEdit]) -> String?)? = nil,
              onRescanCommands: ((@escaping @MainActor (CommandCatalog) -> Void) -> Void)? = nil,
              onCopyHistory: ((String) -> Void)? = nil,
              onClearHistory: (() -> Void)? = nil,
              onConfigDirChanged: (() -> Void)? = nil,
              onImportPrompts: (([Prompt]) -> Result<[Prompt], SettingsWriterError>)? = nil,
              onDeletePromptsImmediately: (([String]) -> String?)? = nil,
              onBatchMovePromptsImmediately: (([String], String?, String?) -> Result<Date, SettingsWriterError>)? = nil,
              onClearRecentImports: (([String]?) -> Void)? = nil) {
        let model = SettingsModel(library: library)
        model.tab = tab
        model.recentImportIDs = recentImportIDs
        if let promptID, let row = model.prompts.first(where: { $0.form.id == promptID }) {
            model.promptSelection = row.id
        }
        model.onSave = { [weak self] base, target in self?.onSave?(base, target) }
        model.onHotkeyRecording = { [weak self] in self?.onHotkeyRecording?($0) }
        model.pasteSyncStatus = pasteSyncStatus
        model.loadCommands(catalog: commandCatalog, store: commandStore)
        model.historyEntries = historyEntries
        model.onCommandEdits = onCommandEdits
        model.onRescanCommands = onRescanCommands
        model.onCopyHistory = onCopyHistory
        model.onClearHistory = onClearHistory
        model.onConfigDirChanged = onConfigDirChanged
        model.onImportPrompts = onImportPrompts
        model.onDeletePromptsImmediately = onDeletePromptsImmediately
        model.onBatchMovePromptsImmediately = onBatchMovePromptsImmediately
        model.onClearRecentImports = onClearRecentImports
        model.refreshAutoLocations()
        if openImporter {
            model.tab = .prompts
            model.openImportWorkbench(
                prefillText: importPrefillText,
                provider: importPrefillProvider,
                autoStart: autoStartImport
            )
        }
        currentModel = model
        let host = NSHostingController(rootView: SettingsView(model: model))
        if let window {
            window.contentViewController = host
        } else {
            let w = NSWindow(contentViewController: host)
            w.title = "PromptDock 管理中心"
            w.contentMinSize = NSSize(width: 880, height: 580)
            w.styleMask = NSWindow.StyleMask(arrayLiteral: .titled, .closable, .miniaturizable, .resizable)
            // 通用页加了「词汇收藏」分组，默认高度要能一屏放下；小屏不超过可用高度
            let available = (NSScreen.main?.visibleFrame.height ?? 900) - 60
            w.setContentSize(NSSize(width: 940, height: min(650, available)))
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
    /// 自动定位的目录：打开窗口时查找一次，避免每次刷新界面都读 Obsidian 配置。
    var autoClipArchiveDir: URL?
    var autoVocabularyDir: URL = VocabularyLocator.directory(for: VocabularySettings())
    var launchAtLogin = LaunchAtLoginController.isEnabled
    var launchAtLoginRequiresApproval = LaunchAtLoginController.requiresApproval

    func refreshLaunchAtLoginStatus() {
        launchAtLogin = LaunchAtLoginController.isEnabled
        launchAtLoginRequiresApproval = LaunchAtLoginController.requiresApproval
    }

    func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLoginController.setEnabled(enabled)
            refreshLaunchAtLoginStatus()
            if enabled, launchAtLoginRequiresApproval {
                show("已提交登录项，请在「系统设置 → 通用 → 登录项」中允许 PromptDock", error: true)
            } else {
                show(enabled ? "✓ 已开启开机自启" : "✓ 已关闭开机自启", error: false)
            }
        } catch {
            refreshLaunchAtLoginStatus()
            show("切换开机自启失败：\(error.localizedDescription)", error: true)
        }
    }

    func refreshAutoLocations() {
        refreshLaunchAtLoginStatus()
        autoClipArchiveDir = ObsidianVaultLocator.locate().map { ClipNoteArchiver.defaultSubfolder(inVault: $0) }
        autoVocabularyDir = VocabularyLocator.directory(for: VocabularySettings())
    }

    /// 已保存的终端命令总开关（spec 16.2）：关闭时隐藏「终端命令与看板」页签与命令专用服务。
    var savedCommandsEnabled: Bool { base.settings.commands.enabled }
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

    /// 折叠的分节（键为 `type:group`）；只在本次打开设置期间保留。
    var collapsedPromptSections: Set<String> = []

    /// 管理视图控制（spec 9.11）：类型筛选、分组/不分组、排序、单一分组筛选、仅看新导入、通用多选。
    var promptTypeFilter: PromptTypeFilter = .all
    var promptLayoutMode: PromptLayoutMode = .grouped
    var promptSortOrder: PromptSortOrder = .manual
    /// nil = 全部分组；"常用" = 默认组；其余为具名分组。
    var promptGroupFilter: String? = nil
    var promptRecentOnly = false

    var recentImportIDs: Set<String> = []
    var isMultiSelectingPrompts = false
    var multiSelectedRows: Set<UUID> = []
    var confirmBatchDelete = false
    var confirmSingleDeleteID: UUID? = nil

    var showImportSheet = false
    var importModel: PromptImportModel?
    var onImportPrompts: (([Prompt]) -> Result<[Prompt], SettingsWriterError>)?
    var onDeletePromptsImmediately: (([String]) -> String?)?
    var onBatchMovePromptsImmediately: (([String], String?, String?) -> Result<Date, SettingsWriterError>)?
    var onClearRecentImports: (([String]?) -> Void)?

    /// 仍存在于当前列表中的新导入条目 id 集合。
    var activeRecentImportIDs: Set<String> {
        recentImportIDs.intersection(Set(prompts.map(\.form.id)))
    }

    var hasActivePromptFilters: Bool {
        promptTypeFilter != .all
            || promptGroupFilter != nil
            || promptRecentOnly
            || !promptQuery.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func resetPromptFilters() {
        promptTypeFilter = .all
        promptGroupFilter = nil
        promptRecentOnly = false
        promptQuery = ""
    }

    private func rowAsPrompt(_ row: PromptRow) -> Prompt {
        Prompt(
            id: row.form.id,
            title: row.form.title,
            type: row.form.type,
            keywords: PromptForm.splitList(row.form.keywords),
            tags: PromptForm.splitList(row.form.tags),
            group: Self.nonEmpty(row.form.group),
            category: Self.nonEmpty(row.form.category),
            content: row.form.content,
            createdAt: row.form.createdAt,
            updatedAt: row.form.updatedAt
        )
    }

    /// 经筛选与排序后的可见条目（平铺视图直接渲染，分组视图再按组/分类分节）。
    var visiblePromptRows: [PromptRow] {
        let activeRecent = activeRecentImportIDs
        let recentFlag = promptRecentOnly && !activeRecent.isEmpty
        let filtered = PromptManagementEngine.filter(
            prompts,
            type: promptTypeFilter,
            group: promptGroupFilter,
            recentOnly: recentFlag,
            recentIDs: activeRecent,
            query: promptQuery,
            asPrompt: rowAsPrompt
        )
        return PromptManagementEngine.sort(filtered, by: promptSortOrder, asPrompt: rowAsPrompt)
    }

    /// 供分组筛选下拉菜单使用的分组与数量（按当前类型筛选统计）。
    var availableGroupFilters: [(name: String, count: Int)] {
        let typed = PromptManagementEngine.filter(
            prompts,
            type: promptTypeFilter,
            group: nil,
            recentOnly: false,
            recentIDs: [],
            query: "",
            asPrompt: rowAsPrompt
        )
        var counts: [String: Int] = [:]
        var order: [String] = []
        for row in typed {
            let g = Self.nonEmpty(row.form.group) ?? PromptGroups.defaultName
            if counts[g] == nil { order.append(g) }
            counts[g, default: 0] += 1
        }
        // 默认组「常用」排最前，其余保持首现序
        var ordered: [String] = []
        if counts[PromptGroups.defaultName] != nil { ordered.append(PromptGroups.defaultName) }
        for g in order where g != PromptGroups.defaultName { ordered.append(g) }
        return ordered.map { ($0, counts[$0] ?? 0) }
    }

    /// 分组视图下的分节（保留 `visiblePromptRows` 的排序顺序）。
    var visiblePromptSections: [(section: PromptSection, rows: [UUID: PromptRow])] {
        sections(of: visiblePromptRows)
    }

    var visibleMultiSelectedRows: [PromptRow] {
        let visibleSet = Set(visiblePromptRows.map(\.id))
        let chosen = multiSelectedRows.intersection(visibleSet)
        return prompts.filter { chosen.contains($0.id) }
    }

    var allVisibleMultiSelected: Bool {
        let visible = visiblePromptRows
        return !visible.isEmpty && visible.allSatisfy { multiSelectedRows.contains($0.id) }
    }

    var selectedRowsContainRecentImport: Bool {
        visibleMultiSelectedRows.contains { recentImportIDs.contains($0.form.id) }
    }

    func openImportWorkbench(prefillText: String? = nil, provider: String? = nil, autoStart: Bool = false) {
        var categoriesByGroup: [String: [String]] = [:]
        for g in groupOptions {
            categoriesByGroup[g] = categoryOptions(in: g)
        }
        let importer = PromptImportModel(
            settings: base.settings,
            existingPrompts: base.prompts,
            existingGroups: groupOptions,
            existingCategories: categoriesByGroup,
            onImport: { [weak self] incoming in
                guard let self else { return "设置窗口已关闭" }
                return self.handleImportedPrompts(incoming)
            }
        )
        if let provider, !provider.trimmingCharacters(in: .whitespaces).isEmpty {
            importer.selectedProvider = provider
        }
        if let prefillText, !prefillText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            importer.rawText = prefillText
        }
        importModel = importer
        showImportSheet = true
        if !importer.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if autoStart {
                importer.startAnalyze()
            } else {
                // 默认不强制调模型：0ms 直接进原样确认页，需要拆分/自动分类时再按需点「✨ AI 整理 / 拆分」
                importer.proceedDirectlyAsSingle()
            }
        }
    }

    private func handleImportedPrompts(_ incoming: [Prompt]) -> String? {
        guard let onImportPrompts else { return "无法保存导入结果" }
        switch onImportPrompts(incoming) {
        case .failure(let error):
            return error.message
        case .success(let saved):
            base.prompts.append(contentsOf: saved)
            let newRows = saved.map { PromptRow(form: PromptForm($0), isNew: false) }
            prompts.append(contentsOf: newRows)
            recentImportIDs.formUnion(saved.map(\.id))
            multiSelectedRows.removeAll()
            confirmBatchDelete = false
            // 导入完成后自动切到「平铺 + 最新添加 + 新导入」，一眼看到刚进来的内容
            promptQuery = ""
            promptTypeFilter = .all
            promptGroupFilter = nil
            promptLayoutMode = .flat
            promptSortOrder = .createdDesc
            promptRecentOnly = true
            promptSelection = newRows.first?.id
            show("✓ 已导入 \(saved.count) 条提示词并立即生效", error: false)
            return nil
        }
    }

    func toggleMultiSelectMode() {
        isMultiSelectingPrompts.toggle()
        if !isMultiSelectingPrompts {
            multiSelectedRows.removeAll()
            confirmBatchDelete = false
        }
    }

    func toggleRowMultiSelection(_ id: UUID) {
        if multiSelectedRows.contains(id) {
            multiSelectedRows.remove(id)
        } else {
            multiSelectedRows.insert(id)
        }
        confirmBatchDelete = false
    }

    func toggleSelectAllVisible() {
        let visibleIDs = Set(visiblePromptRows.map(\.id))
        if visibleIDs.isSubset(of: multiSelectedRows) {
            multiSelectedRows.subtract(visibleIDs)
        } else {
            multiSelectedRows.formUnion(visibleIDs)
        }
        confirmBatchDelete = false
    }

    func batchMoveSelectedPrompts(group: String?, category: String? = nil) {
        let selected = visibleMultiSelectedRows
        guard !selected.isEmpty else { return }
        let savedIDs = selected.filter { !$0.isNew }.map(\.form.id)
        let targetGroup = Self.nonEmpty(group ?? "")
        let resolvedGroup = (targetGroup == PromptGroups.defaultName) ? nil : targetGroup
        let resolvedCategory = resolvedGroup == nil ? nil : Self.nonEmpty(category ?? "")

        var stampedTime = PromptTimestamp.now()
        if !savedIDs.isEmpty {
            guard let onBatchMovePromptsImmediately else {
                show("无法保存批量归组", error: true)
                return
            }
            switch onBatchMovePromptsImmediately(savedIDs, resolvedGroup, resolvedCategory) {
            case .failure(let err):
                show(err.message, error: true)
                return
            case .success(let now):
                stampedTime = now
            }
            let savedSet = Set(savedIDs)
            for idx in base.prompts.indices where savedSet.contains(base.prompts[idx].id) {
                base.prompts[idx].group = resolvedGroup
                base.prompts[idx].category = resolvedCategory
                base.prompts[idx].updatedAt = stampedTime
            }
        }

        let selectedUUIDs = Set(selected.map(\.id))
        for idx in prompts.indices where selectedUUIDs.contains(prompts[idx].id) {
            prompts[idx].form.group = resolvedGroup ?? ""
            prompts[idx].form.category = resolvedCategory ?? ""
            prompts[idx].form.updatedAt = stampedTime
        }
        confirmBatchDelete = false
        let dest = resolvedGroup ?? PromptGroups.defaultName
        show("✓ 已将 \(selected.count) 条移入「\(dest)」并立即生效", error: false)
    }

    func deleteSelectedMultiPrompts() {
        let selected = visibleMultiSelectedRows
        guard !selected.isEmpty else { return }
        let savedIDs = selected.filter { !$0.isNew }.map(\.form.id)
        if !savedIDs.isEmpty, let err = onDeletePromptsImmediately?(savedIDs) {
            show(err, error: true)
            return
        }
        let savedSet = Set(savedIDs)
        let uuidSet = Set(selected.map(\.id))
        base.prompts.removeAll { savedSet.contains($0.id) }
        prompts.removeAll { uuidSet.contains($0.id) }
        recentImportIDs.subtract(savedSet)
        multiSelectedRows.subtract(uuidSet)
        confirmBatchDelete = false
        if activeRecentImportIDs.isEmpty { promptRecentOnly = false }
        if let sel = promptSelection, !prompts.contains(where: { $0.id == sel }) {
            promptSelection = visiblePromptRows.first?.id ?? prompts.first?.id
        }
        if visiblePromptRows.isEmpty { isMultiSelectingPrompts = false }
        show("✓ 已删除 \(selected.count) 条提示词并立即生效", error: false)
    }

    func deleteSinglePrompt(rowID: UUID) {
        guard let i = prompts.firstIndex(where: { $0.id == rowID }) else { return }
        let row = prompts[i]
        if !row.isNew {
            if let err = onDeletePromptsImmediately?([row.form.id]) {
                show(err, error: true)
                return
            }
            base.prompts.removeAll { $0.id == row.form.id }
            recentImportIDs.remove(row.form.id)
        }
        prompts.remove(at: i)
        multiSelectedRows.remove(rowID)
        confirmSingleDeleteID = nil
        if activeRecentImportIDs.isEmpty { promptRecentOnly = false }
        if promptSelection == rowID {
            promptSelection = visiblePromptRows.first?.id ?? prompts.first?.id
        }
        show(row.isNew ? "已移除未保存的草稿" : "✓ 已删除「\(row.form.title)」并立即生效", error: false)
    }

    func clearRecentImportMarks(ids: [String]? = nil) {
        onClearRecentImports?(ids)
        if let ids {
            recentImportIDs.subtract(ids)
        } else {
            recentImportIDs.removeAll()
        }
        confirmBatchDelete = false
        if activeRecentImportIDs.isEmpty { promptRecentOnly = false }
        show("已清除新导入标记（条目已保留）", error: false)
    }

    static func sectionKey(type: PromptType, group: String) -> String { "\(type.rawValue):\(group)" }

    private func sections(of visible: [PromptRow]) -> [(section: PromptSection, rows: [UUID: PromptRow])] {
        let byID = Dictionary(uniqueKeysWithValues: visible.map { ($0.id.uuidString, $0) })
        let asPrompts = visible.map { row in
            Prompt(id: row.id.uuidString, title: row.form.title, type: row.form.type,
                   group: Self.nonEmpty(row.form.group), category: Self.nonEmpty(row.form.category), content: "")
        }
        return PromptGroups.sections(of: asPrompts, declared: declaredGroups).map { section in
            var rows: [UUID: PromptRow] = [:]
            for id in section.blocks.flatMap(\.ids) { if let row = byID[id] { rows[row.id] = row } }
            return (section, rows)
        }
    }

    private static func nonEmpty(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    var providerNames: [String] { rows.map(\.form.name) }

    func addPrompt(type: PromptType) {
        let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)", timeZone: .current, calendar: .current))
        var id = "\(type == .action ? "action" : "prompt")-\(stamp)"
        var n = 2
        while prompts.contains(where: { $0.form.id == id }) { id = "\(id)-\(n)"; n += 1 }
        let content = type == .action ? "（在这里写指令）\n\n{selection}\n" : ""
        let group = promptGroupFilter ?? PromptGroups.defaultName
        let now = PromptTimestamp.now()
        var form = PromptForm(
            id: id, title: type == .action ? "新动作" : "新提示词",
            type: type, content: content, createdAt: now, updatedAt: now
        )
        if group != PromptGroups.defaultName { form.group = group }
        let row = PromptRow(form: form, isNew: true)
        prompts.append(row)
        promptQuery = ""
        promptRecentOnly = false
        if (type == .snippet && promptTypeFilter == .action) || (type == .action && promptTypeFilter == .snippet) {
            promptTypeFilter = .all
        }
        promptSelection = row.id
        collapsedPromptSections.remove(Self.sectionKey(type: type, group: group))
    }

    /// 配置里是否已有日程动作（含未保存的新增行）。
    var hasScheduleAction: Bool {
        prompts.contains { $0.form.type == .action && $0.form.output == .schedule }
    }

    /// 老配置没有日程动作时，加入示例中的「加入日程」（spec 9.9）；与其他修改一样按「保存全局配置」后写入。
    func addDefaultScheduleAction() {
        guard !hasScheduleAction else { return }
        var id = "add-schedule"
        var n = 2
        while prompts.contains(where: { $0.form.id == id }) { id = "add-schedule-\(n)"; n += 1 }
        prompts.append(PromptRow(form: PromptForm(PromptLibrary.defaultScheduleAction(id: id)), isNew: true))
        show("已添加「加入日程」动作，点右下角「保存全局配置」后生效", error: false)
    }

    /// 配置里是否已有「存为提示词」动作（含未保存的新增行，spec 9.11）。
    var hasSavePromptAction: Bool {
        prompts.contains { $0.form.type == .action && $0.form.output == .savePrompt }
    }

    /// 误删或切换旧配置目录后，从 `＋` 菜单一键加回「存为提示词」动作（spec 9.11）。
    func addDefaultSavePromptAction() {
        guard !hasSavePromptAction else { return }
        var id = "save-as-prompt"
        var n = 2
        while prompts.contains(where: { $0.form.id == id }) { id = "save-as-prompt-\(n)"; n += 1 }
        var prompt = PromptLibrary.defaultSavePromptAction(id: id)
        let now = PromptTimestamp.now()
        prompt.createdAt = now
        prompt.updatedAt = now
        let row = PromptRow(form: PromptForm(prompt), isNew: true)
        prompts.append(row)
        promptQuery = ""
        promptRecentOnly = false
        if promptTypeFilter == .snippet { promptTypeFilter = .all }
        promptGroupFilter = nil
        promptSelection = row.id
        collapsedPromptSections.remove(Self.sectionKey(type: .action, group: PromptGroups.defaultName))
        show("已添加「存为提示词」动作，点右下角「保存全局配置」后生效", error: false)
    }

    func removeSelectedPrompt() {
        guard let i = promptIndex else { return }
        prompts.remove(at: i)
        let visible = visiblePromptRows
        promptSelection = visible.indices.contains(i) ? visible[i].id : visible.last?.id
    }

    var draggingPromptID: UUID?

    var canReorderPrompts: Bool {
        promptSortOrder == .manual
            && promptLayoutMode == .grouped
            && promptQuery.trimmingCharacters(in: .whitespaces).isEmpty
            && !isMultiSelectingPrompts
            && !promptRecentOnly
    }

    private func alignPromptsToVisualSections() {
        prompts = PromptGroups.alignedBySectionOrder(prompts, declared: declaredGroups) { _, row in
            Prompt(
                id: row.id.uuidString,
                title: row.form.title,
                type: row.form.type,
                group: Self.nonEmpty(row.form.group),
                category: Self.nonEmpty(row.form.category),
                content: ""
            )
        }
    }

    private func normalizedBlockKey(of row: PromptRow) -> (PromptType, String, String?) {
        let rawGroup = Self.nonEmpty(row.form.group) ?? PromptGroups.defaultName
        let cat = rawGroup == PromptGroups.defaultName ? nil : Self.nonEmpty(row.form.category)
        return (row.form.type, rawGroup, cat)
    }

    func movePromptDuringDrag(to targetID: UUID) {
        guard canReorderPrompts,
              let srcID = draggingPromptID,
              srcID != targetID,
              let srcRow = prompts.first(where: { $0.id == srcID }),
              let dstRow = prompts.first(where: { $0.id == targetID }),
              normalizedBlockKey(of: srcRow) == normalizedBlockKey(of: dstRow) else {
            return
        }
        alignPromptsToVisualSections()
        if ItemReorder.move(
            in: &prompts,
            id: { $0.id.uuidString },
            movingID: srcID.uuidString,
            toTargetID: targetID.uuidString
        ) {
            show("顺序已调整，点右下角「保存全局配置 ⌘S」写入 prompts.yaml", error: false)
        }
    }

    func finishPromptDrag() {
        draggingPromptID = nil
    }

    private var dragEndTimer: Timer?

    /// SwiftUI 没有拖拽结束回调：在列表外（编辑区、窗口外）松手时 performDrop 不会触发，
    /// 界面顺序已变而 commands.yaml 未写。拖拽开始后轮询鼠标左键，松开即收尾；
    /// finish 系列幂等，与 performDrop 重复调用无副作用。
    func watchDragEnd() {
        dragEndTimer?.invalidate()
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, NSEvent.pressedMouseButtons & 1 == 0 else { return }
                self.dragEndTimer?.invalidate()
                self.dragEndTimer = nil
                self.finishCommandDrag()
                self.finishPromptDrag()
            }
        }
        // 拖拽期间主线程跑在 eventTracking 模式，必须加到 common 模式
        RunLoop.main.add(timer, forMode: .common)
        dragEndTimer = timer
    }

    func stepPrompt(_ rowID: UUID, within blockUUIDStrings: [String], direction: ItemReorder.Direction) {
        guard canReorderPrompts else { return }
        alignPromptsToVisualSections()
        if ItemReorder.step(
            in: &prompts,
            id: { $0.id.uuidString },
            targetID: rowID.uuidString,
            withinVisibleIDs: blockUUIDStrings,
            direction: direction
        ) {
            show("顺序已调整，点右下角「保存全局配置 ⌘S」写入 prompts.yaml", error: false)
        }
    }

    // MARK: 命令与看板

    /// 合并目录（编辑视图用）；commandStore 是写盘数据源。
    var commandRows: [CommandItem] = []
    var commandSelection: String?
    var commandQuery = ""
    var commandSourceFilter = "all"
    var commandShowHidden = false
    var showCustomScanPaths = false
    var cmdRevealSensitive = false
    var pasteSyncStatus: PasteSyncStatus?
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
    /// Paste 条目：命令内容只读，以 Paste 为准（spec 16.7）。
    var cmdIsPinboard = false
    var cmdWarn = false
    /// 内置变量光标插入用的选区状态（macOS 15 `TextEditor(text:selection:)` 原生绑定）。
    var cmdTextSelection: TextSelection? = nil
    var promptSystemSelection: TextSelection? = nil
    var promptContentSelection: TextSelection? = nil
    private(set) var commandStore = CommandStoreData()
    /// 提交对 commands.yaml 的增量修改（spec 16.5）：成功返回 nil，失败返回错误信息。
    var onCommandEdits: (([CommandStoreEdit]) -> String?)?
    /// 重新扫描（后台执行，完成后回调，spec 16.7）。
    var onRescanCommands: ((@escaping @MainActor (CommandCatalog) -> Void) -> Void)?
    var isRescanning = false
    var draggingCommandID: String?
    var commandOrderDirtyDuringDrag = false

    var canReorderCommands: Bool {
        commandQuery.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// keepDirtyDraft：后台热重扫刷新列表时传 true，正在编辑且未保存的草稿（含刚新增未保存的条目）原样保留，
    /// 不被重扫冲掉；保存/手动重扫后的刷新仍按磁盘结果重置草稿。
    func loadCommands(catalog: [CommandItem], store: CommandStoreData, keepDirtyDraft: Bool = false) {
        let pendingRow: CommandItem? = keepDirtyDraft && commandDraftIsDirty
            ? selectedCommandIndex.map { commandRows[$0] } : nil
        let unsavedNewRow: CommandItem? = keepDirtyDraft
            ? selectedCommandIndex.map { commandRows[$0] }.flatMap { row in
                row.sourceKind == .custom && !store.custom.contains { $0.id == row.id }
                    && !catalog.contains { $0.id == row.id } ? row : nil }
            : nil
        commandRows = catalog
        commandStore = store
        if let row = unsavedNewRow { commandRows.insert(row, at: 0) }
        if let row = pendingRow, commandRows.contains(where: { $0.id == row.id }) { return }
        if unsavedNewRow != nil { return }
        if commandSelection == nil || !commandRows.contains(where: { $0.id == commandSelection }) {
            commandSelection = commandRows.first(where: { !$0.hidden })?.id ?? commandRows.first?.id
        }
        syncCommandDraft()
    }

    func moveCommandDuringDrag(to targetID: String) {
        guard canReorderCommands,
              let srcID = draggingCommandID,
              srcID != targetID else { return }
        if ItemReorder.move(in: &commandRows, id: \.id, movingID: srcID, toTargetID: targetID) {
            commandOrderDirtyDuringDrag = true
        }
    }

    func finishCommandDrag() {
        draggingCommandID = nil
        guard commandOrderDirtyDuringDrag else { return }
        commandOrderDirtyDuringDrag = false
        persistCommandOrder()
    }

    func stepCommand(_ targetID: String, direction: ItemReorder.Direction) {
        guard canReorderCommands else { return }
        let visibleIDs = filteredCommands.map(\.id)
        guard ItemReorder.step(
            in: &commandRows,
            id: \.id,
            targetID: targetID,
            withinVisibleIDs: visibleIDs,
            direction: direction
        ) else { return }
        persistCommandOrder()
    }

    private func persistCommandOrder() {
        let orderedIDs = commandRows.map(\.id)
        if let error = onCommandEdits?([.setOrder(orderedIDs)]) {
            show(error, error: true)
            return
        }
        commandStore.order = CommandStore.sanitizeOrder(orderedIDs)
        show("✓ 命令排序已保存（面板与 ⌘1~⌘0 立即生效）", error: false)
    }

    func resetCommandOrder() {
        if let error = onCommandEdits?([.setOrder([])]) {
            show(error, error: true)
            return
        }
        commandStore.order = []
        show("✓ 已恢复默认命令排序", error: false)
    }

    func rescanAndSyncCommands() {
        guard let rescan = onRescanCommands, !isRescanning else { return }
        isRescanning = true
        rescan { [weak self] result in
            guard let self else { return }
            self.isRescanning = false
            self.pasteSyncStatus = result.pasteStatus
            self.loadCommands(catalog: result.all, store: result.store)
            if let status = result.pasteStatus, !status.ok, let err = status.error {
                self.show(err, error: true)
            } else {
                self.show("已重新扫描：共 \(result.visible.count) 条可用条目", error: false)
            }
        }
    }

    var commandSourceStats: (zshrcAndScript: Int, pinboard: Int, customAndAI: Int) {
        var zs = 0, pb = 0, cu = 0
        for c in commandRows where !c.hidden || commandShowHidden {
            switch c.sourceKind {
            case .autoZshrc, .autoScript: zs += 1
            case .pinboard: pb += 1
            case .custom, .aiArchived, .aiCandidate: cu += 1
            }
        }
        return (zs, pb, cu)
    }

    var filteredCommands: [CommandItem] {
        commandRows.filter { cmd in
            if cmd.hidden && !commandShowHidden { return false }
            switch commandSourceFilter {
            case "shell":
                if cmd.sourceKind != .autoZshrc && cmd.sourceKind != .autoScript { return false }
            case "cred":
                if !cmd.sensitive && cmd.category != PromptGroups.credentialsGroupName { return false }
            case "pinboard":
                if cmd.sourceKind != .pinboard { return false }
            case "custom":
                if cmd.sourceKind != .custom && cmd.sourceKind != .aiArchived { return false }
            default:
                break
            }
            let q = commandQuery.trimmingCharacters(in: .whitespaces).lowercased()
            if q.isEmpty { return true }
            let fields = cmd.sensitive
                ? [cmd.title, cmd.category, cmd.desc, cmd.comment]
                : [cmd.title, cmd.cmd, cmd.category, cmd.desc, cmd.comment]
            return fields.contains { $0.lowercased().contains(q) }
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

    /// 当前命令的编辑草稿与条目不一致（spec 16.7）。
    var commandDraftIsDirty: Bool {
        guard let i = selectedCommandIndex else { return false }
        let c = commandRows[i]
        return cmdTitle != c.title || (!cmdIsPinboard && cmdText != c.cmd) || cmdCategory != c.category
            || cmdKeywords != c.keywords.joined(separator: " ") || cmdDesc != c.desc
            || cmdComment != c.comment || cmdHidden != c.hidden || cmdSensitive != c.sensitive
    }

    /// 切换条目前自动保存当前草稿（spec 16.7）；保存失败则停留在当前条目。
    func selectCommand(_ id: String) {
        guard id != commandSelection else { return }
        if commandDraftIsDirty {
            saveCommandEdit()
            if isError { return }
        }
        commandSelection = id
        syncCommandDraft()
    }

    private func syncCommandDraft() {
        cmdRevealSensitive = false
        cmdTextSelection = nil
        guard let i = selectedCommandIndex else {
            cmdTitle = ""; cmdText = ""; cmdCategory = ""; cmdKeywords = ""
            cmdDesc = ""; cmdComment = ""; cmdHidden = false; cmdSensitive = false
            cmdSourceLabel = ""; cmdIsDeletable = false; cmdWarn = false; cmdIsPinboard = false
            return
        }
        let cmd = commandRows[i]
        cmdTitle = cmd.title; cmdText = cmd.cmd; cmdCategory = cmd.category
        cmdKeywords = cmd.keywords.joined(separator: " ")
        cmdDesc = cmd.desc; cmdComment = cmd.comment
        cmdHidden = cmd.hidden; cmdSensitive = cmd.sensitive
        cmdSourceLabel = cmd.sourceLabel; cmdWarn = cmd.warn
        cmdIsPinboard = cmd.sourceKind == .pinboard
        // 只有写在 commands.yaml 里的条目可删除；内置示例只能隐藏
        cmdIsDeletable = commandStore.custom.contains { $0.id == cmd.id }
    }

    func addCustomCommand() {
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let item = CommandItem(
            id: "cmd:custom-\(stamp)", sourceKind: .custom, sourceLabel: "自定义",
            title: "新命令", cmd: "echo <参数>", category: "个人脚本",
            keywords: [], desc: "", comment: "")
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
        if !cmdIsPinboard { updated.cmd = cmdText }
        updated.category = cmdCategory.trimmingCharacters(in: .whitespaces)
        updated.keywords = keywords
        updated.desc = cmdDesc
        updated.comment = cmdComment
        updated.hidden = cmdHidden
        updated.sensitive = cmdSensitive
        // quickTokens/params 随新文本重建（与条目初始化同一通道）
        updated.params = updated.sensitive ? [] : CommandParameterParser.extract(from: updated.cmd)
        updated.quickTokens = QuickTokenExtractor.extract(
            title: updated.title, desc: updated.desc, comment: updated.comment,
            cmd: updated.cmd, sensitive: updated.sensitive)

        let edit: CommandStoreEdit
        let isBuiltIn = CommandStore.defaultCheatsheet().contains { $0.id == original.id }
        if (original.sourceKind == .custom || original.sourceKind == .aiArchived) && !isBuiltIn {
            // 自定义命令（含刚新增未保存的）直接写 custom 层
            edit = .upsertCustom(updated)
        } else {
            // 只写本次改动的字段；Paste 条目不写命令原文（spec 16.5）
            edit = .setOverride(key: original.id,
                                CommandOverride.updated(commandStore.overrides[original.id], from: original, to: updated))
        }
        if let error = onCommandEdits?([edit]) {
            show(error, error: true)
            return
        }
        commandRows[i] = updated
        show("已保存「\(updated.title)」", error: false)
    }

    func deleteSelectedCommand() {
        guard let i = selectedCommandIndex, cmdIsDeletable else { return }
        guard let id = commandSelection else { return }
        if let error = onCommandEdits?([.deleteCustom(id: id)]) {
            show(error, error: true)
            return
        }
        commandRows.remove(at: i)
        commandSelection = commandRows.first?.id
        syncCommandDraft()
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
                // 用表单里当前填写的代理（可能还没保存）；表单有误时退回已保存的设置
                var draft = base.settings
                let proxy = (try? general.apply(to: &draft)) != nil ? draft.network.proxy : base.settings.network.proxy
                let (ms, sample) = try await CommandAIService.pingProvider(
                    provider: provider, apiKey: key, proxy: proxy)
                let total = Int(Date().timeIntervalSince(started) * 1000)
                pingStatus = "⚡ 连通成功 · 首包 \(ms)ms / 总耗时 \(total)ms · 响应「\(sample.prefix(24))」"
            } catch {
                pingIsError = true
                pingStatus = "连通失败：\(error.localizedDescription)"
            }
            isPinging = false
        }
    }

    // MARK: 脚本动作（spec 9.10）：生成与试运行，状态按条目隔离

    struct ScriptLab: Equatable {
        var generating = false
        var status: String?
        var isError = false
        var sample = ""
        var result: String?
        var resultIsError = false
    }
    var scriptLabs: [UUID: ScriptLab] = [:]
    private var scriptTasks: [UUID: Task<Void, Never>] = [:]

    /// 把需求描述发给默认服务（已保存的配置），生成的脚本覆盖脚本框。只发描述，不发示例输入。
    func generateScript(rowID: UUID) {
        guard let i = prompts.firstIndex(where: { $0.id == rowID }), scriptLabs[rowID]?.generating != true else { return }
        let description = prompts[i].form.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !description.isEmpty else {
            scriptLabs[rowID, default: ScriptLab()].status = "先在「需求描述」里写清楚要怎么处理文本"
            scriptLabs[rowID, default: ScriptLab()].isError = true
            return
        }
        let settings = base.settings
        let (system, user) = ScriptGenerator.buildPrompts(description: description)
        let target: LLMTarget
        let request: URLRequest
        do {
            target = try ScriptGenerator.resolveTarget(settings: settings)
            // 设置窗口是可交互窗口，readAPIKey 触发的钥匙串授权框可正常输入
            request = try LLMRequestBuilder.build(
                RenderedAction(system: system, userMessage: user, output: .show), target: target,
                apiKey: KeychainStore.readAPIKey(provider: target.provider.name), defaultEffort: settings.llm.effort)
        } catch {
            scriptLabs[rowID, default: ScriptLab()].status = "无法生成：\(error.localizedDescription)"
            scriptLabs[rowID, default: ScriptLab()].isError = true
            return
        }
        var lab = scriptLabs[rowID] ?? ScriptLab()
        lab.generating = true
        lab.isError = false
        let provider = target.provider
        lab.status = "正在请 \(provider.name) · \(target.model) 生成脚本…"
        scriptLabs[rowID] = lab
        let started = Date()
        Log.info("生成脚本：描述 \(description.count) 字，服务 \(provider.name) · \(target.model)")
        scriptTasks[rowID] = Task { @MainActor [weak self] in
            var output = ""
            var failure: String?
            do {
                let stream = LLMClient.stream(request, protocol: provider.protocolType) {
                    LLMClient.sessionConfiguration(proxy: settings.network.proxy)
                }
                for try await event in stream {
                    switch event {
                    case .text(let chunk): output += chunk
                    case .error(let type, let message): throw LLMError("模型返回错误：\(message.isEmpty ? type : message)")
                    default: break
                    }
                }
            } catch {
                failure = error.localizedDescription
            }
            guard let self, !Task.isCancelled else { return }
            self.scriptTasks[rowID] = nil
            self.scriptLabs[rowID, default: ScriptLab()].generating = false
            let seconds = String(format: "%.1fs", Date().timeIntervalSince(started))
            if failure == nil {
                do {
                    let script = try ScriptGenerator.parse(output)
                    if let j = self.prompts.firstIndex(where: { $0.id == rowID }) {
                        self.prompts[j].form.script = script
                    }
                    self.scriptLabs[rowID, default: ScriptLab()].status = "已生成（\(seconds)），先试运行确认，再保存"
                    self.scriptLabs[rowID, default: ScriptLab()].isError = false
                    Log.info("生成脚本完成：\(script.count) 字，耗时 \(seconds)")
                    return
                } catch {
                    failure = "模型没有返回 transform 函数，可以把需求写得更具体后重试"
                }
            }
            self.scriptLabs[rowID, default: ScriptLab()].status = "生成失败：\(failure ?? "")"
            self.scriptLabs[rowID, default: ScriptLab()].isError = true
            Log.error("生成脚本失败，耗时 \(seconds)")
        }
    }

    /// 用示例输入在本地试运行当前脚本框里的代码（未保存也可以）。
    func testScript(rowID: UUID) {
        guard let i = prompts.firstIndex(where: { $0.id == rowID }) else { return }
        let script = prompts[i].form.script
        let sample = scriptLabs[rowID]?.sample ?? ""
        Task { @MainActor [weak self] in
            let started = Date()
            let result = await Task.detached(priority: .userInitiated) {
                Result { () throws(ScriptError) -> String in try ScriptRunner.run(script: script, input: sample) }
            }.value
            guard let self else { return }
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            switch result {
            case .success(let text):
                self.scriptLabs[rowID, default: ScriptLab()].result = text
                self.scriptLabs[rowID, default: ScriptLab()].resultIsError = false
                self.scriptLabs[rowID, default: ScriptLab()].status = "试运行成功 · \(ms)ms · 输出 \(text.count) 字"
                self.scriptLabs[rowID, default: ScriptLab()].isError = false
            case .failure(let error):
                self.scriptLabs[rowID, default: ScriptLab()].result = error.localizedDescription
                self.scriptLabs[rowID, default: ScriptLab()].resultIsError = true
                self.scriptLabs[rowID, default: ScriptLab()].status = nil
            }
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

    // MARK: 调用历史台账（含 ⌘K AI 生命令与命令解释）

    var historyEntries: [HistoryEntry] = []
    var historyQuery = ""
    var historyKindFilter = "all"
    var expandedHistoryID: Int64?
    var customConfigDirTick = 0
    var onCopyHistory: ((String) -> Void)?
    var onClearHistory: (() -> Void)?

    var filteredHistory: [HistoryEntry] {
        let q = historyQuery.trimmingCharacters(in: .whitespaces).lowercased()
        return historyEntries.filter { entry in
            switch historyKindFilter {
            case "cmd_gen":
                if !entry.title.contains("AI 生命令") { return false }
            case "cmd_exp":
                if !entry.title.contains("命令解释") { return false }
            case "action":
                if entry.title.contains("AI 生命令") || entry.title.contains("命令解释") { return false }
            default:
                break
            }
            guard !q.isEmpty else { return true }
            return [entry.title, entry.target, entry.input, entry.output].contains { $0.lowercased().contains(q) }
        }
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
        // 命令页的 ⌘S 先保存当前命令（spec 16.7）
        var savedCommand = false
        if tab == .commands, commandDraftIsDirty {
            saveCommandEdit()
            if isError { return }
            savedCommand = true
        }
        var target = base
        do {
            try general.apply(to: &target.settings)
            try ProviderListValidator.apply(rows.map(\.form), defaultProvider: defaultProvider, to: &target.settings)
            let validated = try PromptListValidator.validate(prompts.map(\.form), providers: Set(target.settings.providers.keys))
            target.prompts = PromptManagementEngine.stampTimestampsOnSave(base: base.prompts, target: validated)
        } catch {
            show("\(error)", error: true)
            return
        }
        guard target != base else {
            if !savedCommand { show("没有改动", error: false) }
            return
        }
        if let failure = onSave?(base, target) {
            show(failure, error: true)
            return
        }
        base = target
        let stampedByID = Dictionary(uniqueKeysWithValues: target.prompts.map { ($0.id, $0) })
        for i in rows.indices { rows[i].isNew = false }
        for i in prompts.indices {
            prompts[i].isNew = false
            if let saved = stampedByID[prompts[i].form.id] {
                prompts[i].form.createdAt = saved.createdAt
                prompts[i].form.updatedAt = saved.updatedAt
            }
        }
        let liveIDs = Set(target.prompts.map(\.id))
        let staleImports = Array(recentImportIDs.subtracting(liveIDs))
        if !staleImports.isEmpty {
            recentImportIDs.subtract(staleImports)
            onClearRecentImports?(staleImports)
        }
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
            // 顶部原生胶囊分段页签栏
            HStack(spacing: 12) {
                HStack(spacing: 3) {
                    topTabButton(.general, label: "⚙️ 通用与存储")
                    topTabButton(.providers, label: "🔌 模型服务")
                    if model.savedCommandsEnabled {
                        topTabButton(.commands, label: "⌨️ 终端命令与看板")
                    }
                    topTabButton(.prompts, label: "✦ 提示词与动作")
                    topTabButton(.history, label: "📊 调用历史台账")
                }
                .padding(3.5)
                .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(GlassTheme.cardBg)

            Rectangle().fill(GlassTheme.divider).frame(height: 1)

            // 主体内容区
            Group {
                switch model.tab {
                case .general:
                    GeneralTab(model: model)
                case .providers:
                    ProvidersTab(model: model)
                case .commands:
                    if model.savedCommandsEnabled {
                        CommandsTab(model: model)
                    } else {
                        GeneralTab(model: model)
                    }
                case .prompts:
                    PromptsTab(model: model)
                case .history:
                    HistoryTab(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(GlassTheme.canvas)

            Rectangle().fill(GlassTheme.divider).frame(height: 1)

            // 底部保存状态栏
            HStack(spacing: 10) {
                if let message = model.message, !message.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: model.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        Text(message)
                            .lineLimit(1)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.isError ? Color.red : GlassTheme.emeraldDark)
                } else {
                    Text("修改后点「保存全局配置」写入 prompts.yaml，原文件备份为 prompts.yaml.bak")
                        .font(.system(size: 11.5))
                        .foregroundStyle(GlassTheme.inkSub)
                }
                Spacer()
                GlassActionButton(title: "保存全局配置  ⌘S", primary: true) {
                    model.save()
                }
                .keyboardShortcut("s", modifiers: .command)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(GlassTheme.cardBg)
        }
        .frame(minWidth: 880, minHeight: 580)
        .tint(GlassTheme.emerald)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshLaunchAtLoginStatus()
        }
    }

    private func topTabButton(_ tab: SettingsTab, label: String) -> some View {
        let active = model.tab == tab
        return Button {
            model.tab = tab
        } label: {
            Text(label)
                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(active ? GlassTheme.ink : Color.primary.opacity(0.62))
                .padding(.horizontal, 13)
                .padding(.vertical, 5.5)
                .background {
                    if active {
                        Capsule()
                            .fill(GlassTheme.cardBg)
                            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tab 1: ⚙️ 通用与存储（分组白卡表单，1:1 对齐 HTML 原型）

private struct GeneralTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // 1. 启动、全局快捷键与上屏安全
                sectionHeader("启动、全局快捷键与上屏安全")
                SettingsWhiteCard {
                    cardRow(
                        title: "开机自启",
                        subtitle: model.launchAtLoginRequiresApproval
                            ? "需在系统设置中批准，请点右侧按钮在「登录项」中打开 PromptDock"
                            : "登录 macOS 时自动在菜单栏后台启动（与菜单栏开关同步，切换立即生效）"
                    ) {
                        HStack(spacing: 8) {
                            if model.launchAtLoginRequiresApproval {
                                GlassActionButton(title: "打开登录项设置") {
                                    LaunchAtLoginController.openSystemLoginItemsSettings()
                                }
                            }
                            Toggle("开启", isOn: Binding(
                                get: { model.launchAtLogin },
                                set: { model.toggleLaunchAtLogin($0) }
                            ))
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                        }
                    }
                    cardDivider
                    cardRow(
                        title: "提示词面板",
                        subtitle: "按下组合键直接录制，Esc 取消"
                    ) {
                        hotkeyControl(key: "prompt", text: $model.general.promptPanel)
                    }
                    cardDivider
                    if model.general.commandsEnabled {
                        cardRow(
                            title: "终端命令页直达",
                            subtitle: "留空表示不注册快捷键"
                        ) {
                            hotkeyControl(key: "command", text: $model.general.commandPanel)
                        }
                        cardDivider
                    }
                    cardRow(
                        title: "选中文字动作专用热键",
                        subtitle: "强制进入划词动作列表；若无选区则进入手动输入模式"
                    ) {
                        hotkeyControl(key: "action", text: $model.general.actionPanel)
                    }
                    cardDivider
                    cardRow(
                        title: "智能分流",
                        subtitle: "按提示词面板快捷键时，有选中文字则进入动作面板。VS Code 等编辑器在无选区时 ⌘C 会复制整行，可能被当作选区"
                    ) {
                        Toggle("开启", isOn: $model.general.smartDispatch)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                    }
                    cardDivider
                    // 顶层页只在终端命令开启时存在（spec 16.2/16.3），关闭时不显示也不生效
                    if model.general.commandsEnabled {
                        cardRow(
                            title: "打开时默认页",
                            subtitle: "⌥Space 普通打开时所在的顶层页；⌥C 与划词动作等显式入口不受影响"
                        ) {
                            Picker("", selection: $model.general.panelDefaultPage) {
                                Text("终端命令").tag(PanelPage.commands)
                                Text("划词动作").tag(PanelPage.actions)
                                Text("提示词库").tag(PanelPage.prompts)
                            }
                            .labelsHidden()
                            .frame(width: 120)
                        }
                        cardDivider
                    }
                    cardRow(
                        title: "无搜索词时排序",
                        subtitle: "设置页顺序：位置固定，⌘1~⌘0 不漂移，可在列表里拖拽调序；使用频率：常用的自动排前。输入搜索词后都按匹配度排序"
                    ) {
                        Picker("", selection: $model.general.emptyQueryOrder) {
                            Text("设置页顺序").tag(EmptyQueryOrder.manual)
                            Text("使用频率").tag(EmptyQueryOrder.frecency)
                        }
                        .labelsHidden()
                        .frame(width: 120)
                    }
                    cardDivider
                    cardRow(
                        title: "粘贴后恢复原剪贴板",
                        subtitle: "粘贴完成后按设定的延迟恢复原剪贴板内容"
                    ) {
                        HStack(spacing: 10) {
                            Toggle("开启", isOn: $model.general.restoreClipboard)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 12))
                            Stepper(value: $model.general.restoreDelayMs, in: 0...5000, step: 100) {
                                Text("延迟 \(model.general.restoreDelayMs) 毫秒").font(.system(size: 12))
                            }
                            .disabled(!model.general.restoreClipboard)
                        }
                    }
                    cardDivider
                    cardRow(
                        title: "HTTP 代理",
                        subtitle: "留空跟随系统代理；localhost / 127.0.0.1 的请求始终直连"
                    ) {
                        TextField("例如 http://127.0.0.1:7890", text: $model.general.proxy)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 240)
                    }
                    cardDivider
                    cardRow(
                        title: "Anthropic 默认 effort",
                        subtitle: "仅对 Anthropic 官方接口生效；单个服务可在「模型服务」页覆盖"
                    ) {
                        Picker("", selection: $model.general.effort) {
                            ForEach(["low", "medium", "high", "xhigh", "max"], id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 120)
                    }
                }

                // 终端命令（可选功能，spec 16.1）
                sectionHeader("终端命令（可选功能，默认关闭）")
                SettingsWhiteCard {
                    cardRow(
                        title: "启用终端命令",
                        subtitle: "开启后面板顶部出现「终端命令」页，可检索、填参、投递命令；保存后生效"
                    ) {
                        Toggle("开启", isOn: $model.general.commandsEnabled)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                    }
                    cardDivider
                    cardRow(
                        title: "扫描 ~/.zshrc",
                        subtitle: "只读取 alias 与函数，不修改文件；export 与变量赋值行不读取"
                    ) {
                        Toggle("开启", isOn: $model.general.scanZshrc)
                            .toggleStyle(.checkbox).font(.system(size: 12))
                            .disabled(!model.general.commandsEnabled)
                    }
                    cardDivider
                    cardRow(
                        title: "扫描 ~/scripts 与 ~/.local/bin",
                        subtitle: "只读取脚本文件头注释与目录下 README.md"
                    ) {
                        Toggle("开启", isOn: $model.general.scanScripts)
                            .toggleStyle(.checkbox).font(.system(size: 12))
                            .disabled(!model.general.commandsEnabled)
                    }
                    cardDivider
                    cardRow(
                        title: "读取 Paste 收藏看板",
                        subtitle: "只读、只在内存中；需要在系统设置中给 PromptDock 完全磁盘访问权限"
                    ) {
                        Toggle("开启", isOn: $model.general.scanPastePinboards)
                            .toggleStyle(.checkbox).font(.system(size: 12))
                            .disabled(!model.general.commandsEnabled)
                    }
                    cardDivider
                    cardRow(
                        title: "⌘K 让模型生成命令",
                        subtitle: "按 ⌘K 时，把搜索框中的文字发送给所选模型服务；本机命令不发送"
                    ) {
                        Toggle("开启", isOn: $model.general.aiGenerate)
                            .toggleStyle(.checkbox).font(.system(size: 12))
                            .disabled(!model.general.commandsEnabled)
                    }
                }

                // 2. 四层本机数据存储位置
                sectionHeader("本机数据存储位置")
                SettingsWhiteCard {
                    let _ = model.customConfigDirTick
                    let cfgDir = Paths.configDir
                    cardRow(
                        title: "配置与自定义命令目录（prompts.yaml + commands.yaml）",
                        subtitle: "当前目录：\(VocabularyLocator.display(cfgDir))\(Paths.isUsingCustomConfigDir ? "（自定义同步目录）" : "（默认目录，可指到 ~/Docs 纳入自动快照）")"
                    ) {
                        HStack(spacing: 6) {
                            GlassActionButton(title: "选择目录…") { chooseCustomConfigDir() }
                            if Paths.isUsingCustomConfigDir {
                                GlassActionButton(title: "恢复默认") { resetCustomConfigDir() }
                            }
                            GlassActionButton(title: "📁") {
                                try? FileManager.default.createDirectory(at: cfgDir, withIntermediateDirectories: true)
                                NSWorkspace.shared.open(cfgDir)
                            }
                        }
                    }
                    cardDivider
                    let supportDir = Paths.usageDatabase.deletingLastPathComponent()
                    cardRow(
                        title: "频次排序与历史台账数据库（SQLite）",
                        subtitle: "~/Library/Application Support/PromptDock/usage.sqlite & history.sqlite"
                    ) {
                        HStack(spacing: 8) {
                            Toggle("记录调用历史台账", isOn: $model.general.keepHistory)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 12))
                            GlassActionButton(title: "📁 打开目录") {
                                try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
                                NSWorkspace.shared.open(supportDir)
                            }
                        }
                    }
                }

                // 3. 笔记归档、词汇表与日程
                sectionHeader("笔记归档")
                SettingsWhiteCard {
                    let configuredClip = !model.general.clipArchiveDir.trimmingCharacters(in: .whitespaces).isEmpty
                    let effectiveClipDir = configuredClip
                        ? URL(fileURLWithPath: (model.general.clipArchiveDir as NSString).expandingTildeInPath)
                        : model.autoClipArchiveDir
                    cardRow(
                        title: "归档目录",
                        subtitle: configuredClip
                            ? "手动指定：\(model.general.clipArchiveDir)"
                            : (model.autoClipArchiveDir.map { "自动：\(VocabularyLocator.display($0))" } ?? "未找到 Obsidian 库，请指定目录")
                    ) {
                        HStack(spacing: 6) {
                            GlassActionButton(title: "选择…") { chooseClipArchiveDir() }
                            if configuredClip {
                                GlassActionButton(title: "自动") { model.general.clipArchiveDir = "" }
                            }
                            if let target = effectiveClipDir {
                                GlassActionButton(title: "📁") {
                                    try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                                    NSWorkspace.shared.open(target)
                                }
                                .help("在 Finder 中显示")
                            }
                        }
                    }
                    cardDivider
                    cardRow(
                        title: "文件拆分",
                        subtitle: "「存入笔记」与 obsidian_clip 动作写入的 Markdown 如何分文件"
                    ) {
                        Picker("", selection: $model.general.clipArchiveSplit) {
                            Text("按主题（同月同主题追加）").tag(ClipArchiveSplit.topic)
                            Text("按月").tag(ClipArchiveSplit.month)
                            Text("按天").tag(ClipArchiveSplit.day)
                            Text("每条一个文件").tag(ClipArchiveSplit.single)
                        }
                        .labelsHidden()
                        .frame(width: 220)
                    }
                }

                sectionHeader("词汇收藏")
                SettingsWhiteCard {
                    let configuredVocab = !model.general.vocabularyDir.trimmingCharacters(in: .whitespaces).isEmpty
                    let vocabDir = configuredVocab
                        ? VocabularyLocator.directory(for: { var v = VocabularySettings(); v.dir = model.general.vocabularyDir; return v }())
                        : model.autoVocabularyDir
                    cardRow(
                        title: "保存位置",
                        subtitle: configuredVocab ? VocabularyLocator.display(vocabDir)
                            : "自动：\(VocabularyLocator.display(vocabDir))（优先 Obsidian 当前仓库下的「词汇表」，没有则用 ~/Documents/PromptDock/词汇表）"
                    ) {
                        HStack(spacing: 6) {
                            GlassActionButton(title: "选择…") { chooseVocabularyDir() }
                            GlassActionButton(title: "自动") { model.general.vocabularyDir = "" }
                                .disabled(!configuredVocab)
                            GlassActionButton(title: "📁") {
                                try? FileManager.default.createDirectory(at: vocabDir, withIntermediateDirectories: true)
                                NSWorkspace.shared.open(vocabDir)
                            }
                            .help("在 Finder 中显示")
                        }
                    }
                    cardDivider
                    cardRow(title: "文件拆分", subtitle: "⭐ 收藏的词条以 Markdown 写入该目录") {
                        Picker("", selection: $model.general.vocabularySplit) {
                            Text("不拆分").tag(VocabularySplit.none)
                            Text("按月").tag(VocabularySplit.month)
                            Text("按天").tag(VocabularySplit.day)
                        }
                        .labelsHidden()
                        .frame(width: 120)
                    }
                }

                sectionHeader("日程")
                SettingsWhiteCard {
                    if !model.hasScheduleAction {
                        // v0.6.0 之前的老配置没有日程动作（示例配置只在首次启动复制），spec 9.9
                        cardRow(title: "还没有日程动作", subtitle: "日程功能需要一个「加入日程」动作；添加后点「保存全局配置」生效") {
                            GlassActionButton(title: "＋ 添加日程动作", primary: true) {
                                model.addDefaultScheduleAction()
                            }
                        }
                        cardDivider
                    }
                    cardRow(title: "默认日历", subtitle: "需与「日历」应用里的名字一致，找不到时用系统默认") {
                        TextField("留空用系统默认日历", text: $model.general.scheduleCalendar)
                            .textFieldStyle(.roundedBorder).font(.system(size: 12)).frame(width: 200)
                    }
                    cardDivider
                    cardRow(title: "默认提醒事项清单", subtitle: "待办写入的清单") {
                        TextField("留空用系统默认清单", text: $model.general.scheduleReminderList)
                            .textFieldStyle(.roundedBorder).font(.system(size: 12)).frame(width: 200)
                    }
                    cardDivider
                    cardRow(title: "默认时长", subtitle: "模型没有给出结束时间时使用") {
                        Stepper(value: $model.general.scheduleDuration, in: 5...1440, step: 5) {
                            Text("\(model.general.scheduleDuration) 分钟").font(.system(size: 12))
                        }
                    }
                    cardDivider
                    cardRow(title: "日程提醒", subtitle: "给动作设置「结果：日程 / 待办」后，确认卡上按 ↩ 写入系统日历或提醒事项") {
                        Picker("", selection: $model.general.scheduleAlert) {
                            Text("不提醒").tag(ScheduleSettings.noAlert)
                            Text("准时").tag(0)
                            ForEach([5, 10, 15, 30, 60], id: \.self) { Text("提前 \($0) 分钟").tag($0) }
                            if ![ScheduleSettings.noAlert, 0, 5, 10, 15, 30, 60].contains(model.general.scheduleAlert) {
                                Text("提前 \(model.general.scheduleAlert) 分钟").tag(model.general.scheduleAlert)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    }
                }
            }
            .padding(20)
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(0.62))
            .padding(.leading, 4)
    }

    private var cardDivider: some View {
        Rectangle().fill(GlassTheme.divider).frame(height: 1)
    }

    private func cardRow<Trailing: View>(title: String, subtitle: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(GlassTheme.ink)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(GlassTheme.inkSub)
                    .lineLimit(2)
            }
            Spacer(minLength: 10)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func hotkeyControl(key: String, text: Binding<String>) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            HotkeyRecorder(
                text: text,
                onRecordingChange: { model.onHotkeyRecording?($0) },
                onHint: { model.hotkeyHint[key] = $0 }
            )
            .frame(width: 170, height: 24)
            if let hint = model.hotkeyHint[key] {
                Text(hint).font(.system(size: 10.5)).foregroundStyle(.red)
            }
        }
    }

    private func chooseCustomConfigDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "选择配置目录"
        panel.message = "选择存放 prompts.yaml 与 commands.yaml 的纯文本目录（原文件若目标不存在会自动拷贝）"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Paths.updateCustomConfigDirectory(url)
            model.customConfigDirTick += 1
            model.onConfigDirChanged?()
            model.message = "✓ 配置目录已切换至 \(VocabularyLocator.display(url))"
            model.isError = false
        } catch {
            model.message = "切换目录失败：\(error.localizedDescription)"
            model.isError = true
        }
    }

    private func resetCustomConfigDir() {
        do {
            try Paths.updateCustomConfigDirectory(nil)
            model.customConfigDirTick += 1
            model.onConfigDirChanged?()
            model.message = "✓ 已恢复默认配置目录 ~/.config/promptdock"
            model.isError = false
        } catch {
            model.message = "恢复默认目录失败：\(error.localizedDescription)"
            model.isError = true
        }
    }

    private func chooseClipArchiveDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "选择"
        panel.message = "选择划词剪藏的 Markdown 笔记归档目录"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.general.clipArchiveDir = VocabularyLocator.display(url)
    }

    private func chooseVocabularyDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "选择"
        panel.message = "选择英语词汇表保存目录"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.general.vocabularyDir = VocabularyLocator.display(url)
    }
}

// MARK: - Tab 2: 🔌 模型服务（左 #eef0f4 列表 + 右 #ffffff 详情，支持 localhost 与 GLM 一键模板）

private struct ProvidersTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            // 左栏：已配置模型通道列表
            VStack(alignment: .leading, spacing: 0) {
                Text("已配置的模型通道（点击切换）")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(GlassTheme.inkSub)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)

                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(model.rows) { row in
                            providerSidebarItem(row)
                        }
                    }
                    .padding(.horizontal, 8)
                }

                Rectangle().fill(GlassTheme.divider).frame(height: 1)
                HStack(spacing: 6) {
                    GlassActionButton(title: "＋ 新增通道") {
                        model.addProvider()
                    }
                    if model.selection != nil {
                        GlassActionButton(title: "删除", danger: true) {
                            model.removeSelected()
                        }
                    }
                    Spacer()
                }
                .padding(10)
            }
            .frame(width: 270)
            .background(GlassTheme.sidebarBg)

            Rectangle().fill(GlassTheme.divider).frame(width: 1)

            // 右栏：纯白详情编辑区
            if let i = model.selectedIndex {
                ProviderDetailPane(model: model, index: i)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(GlassTheme.cardBg)
            } else {
                Text("点击左下角「＋ 新增通道」添加模型服务")
                    .foregroundStyle(GlassTheme.inkSub)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(GlassTheme.cardBg)
            }
        }
    }

    private func providerDotColor(_ form: ProviderForm) -> Color {
        let u = form.baseURL.lowercased()
        if u.contains("localhost") || u.contains("127.0.0.1") {
            return Color(red: 0.149, green: 0.502, blue: 0.922)
        }
        if form.protocolType == .anthropic {
            return Color(red: 0.851, green: 0.467, blue: 0.024)
        }
        return GlassTheme.emerald
    }

    private func providerSidebarItem(_ row: ProviderRow) -> some View {
        let selected = model.selection == row.id
        let isDefault = row.form.name == model.defaultProvider && !row.form.name.isEmpty
        let isCmdProv = row.form.name == model.general.commandProvider && !row.form.name.isEmpty
        return Button {
            model.selection = row.id
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle().fill(providerDotColor(row.form)).frame(width: 7.5, height: 7.5)
                    Text(row.form.name.isEmpty ? "（新通道）" : row.form.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(GlassTheme.ink)
                        .lineLimit(1)
                    Spacer()
                    if isDefault {
                        SettingsPillBadge(text: "默认", tone: .ok)
                    } else if isCmdProv {
                        SettingsPillBadge(text: "⌘K命令", tone: .neutral)
                    }
                }
                Text("\(row.form.model.isEmpty ? "未填模型" : row.form.model) · \(row.form.protocolType.rawValue)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(GlassTheme.inkSub)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? GlassTheme.cardBg : Color.clear)
                    .shadow(color: selected ? .black.opacity(0.06) : .clear, radius: 2, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? GlassTheme.emerald.opacity(0.32) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct ProviderDetailPane: View {
    @Bindable var model: SettingsModel
    let index: Int

    private var form: Binding<ProviderForm> { $model.rows[index].form }

    var body: some View {
        let row = model.rows[index]
        let hasKey = model.keyStatus[row.form.name] ?? false
        let isLocal = LLMClient.isLoopback(URL(string: row.form.baseURL))

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 顶部标题与操作栏
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.form.name.isEmpty ? "新建模型服务通道" : "通道：\(row.form.name)")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(GlassTheme.ink)
                        Text(isLocal
                             ? "本机回环直连通道：自动绕过系统代理直连，无需填写 API Key"
                             : "云端模型通道：API Key 加密保存在 macOS 系统钥匙串（Keychain）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(GlassTheme.inkSub)
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        GlassActionButton(title: model.isPinging ? "测试中…" : "⚡ 测试连通性") {
                            model.pingSelectedProvider()
                        }
                        .disabled(model.isPinging)

                        GlassActionButton(
                            title: model.defaultProvider == row.form.name ? "✓ 当前全局默认" : "设为全局默认",
                            primary: model.defaultProvider != row.form.name
                        ) {
                            if !row.form.name.isEmpty {
                                model.defaultProvider = row.form.name
                            }
                        }
                    }
                }

                // 快速套用预设模板芯片条
                VStack(alignment: .leading, spacing: 6) {
                    Text("快速套用模板（一键填入 Base URL、协议与推荐极速参数）：")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(GlassTheme.inkSub)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(ProviderPreset.builtIn) { preset in
                                Button {
                                    model.applyPreset(preset)
                                } label: {
                                    Text(preset.label)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .foregroundStyle(GlassTheme.emeraldDark)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4.5)
                                        .background(GlassTheme.emerald.opacity(0.10), in: Capsule())
                                        .overlay(Capsule().strokeBorder(GlassTheme.emerald.opacity(0.28), lineWidth: 0.8))
                                }
                                .buttonStyle(.plain)
                                .help("\(preset.baseURL) · \(preset.model)")
                            }
                        }
                    }
                }
                .padding(10)
                .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                // 双列网格：通道代号 + 接口协议 + 模型名称
                HStack(spacing: 12) {
                    fieldBox("服务代号（ID）") {
                        if row.isNew {
                            TextField("如 glm-air / local-ollama", text: form.name)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12.5, design: .monospaced))
                        } else {
                            Text(row.form.name)
                                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 8).padding(.vertical, 5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    fieldBox("接口协议（Protocol）") {
                        Picker("", selection: form.protocolType) {
                            Text("OpenAI (/chat/completions)").tag(LLMProtocol.openai)
                            Text("Anthropic (/v1/messages)").tag(LLMProtocol.anthropic)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                    }
                }

                HStack(spacing: 12) {
                    fieldBox("模型名称（Model ID）") {
                        TextField("如 glm-4.5-air / qwen2.5-coder:14b", text: form.model)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                    }
                    if model.savedCommandsEnabled {
                        fieldBox("⌘K 命令生成/解释专用路由") {
                            Picker("", selection: $model.general.commandProvider) {
                                Text("跟随全局默认服务 (\(model.defaultProvider))").tag("")
                                ForEach(model.providerNames, id: \.self) { name in
                                    Text("指定使用：\(name)").tag(name)
                                }
                            }
                            .labelsHidden()
                        }
                    }
                }

                fieldBox("接口地址 Base URL（支持 http://localhost:11434/v1 与 http://127.0.0.1:4000/v1 免代理直连）") {
                    TextField("https://open.bigmodel.cn/api/paas/v4 或 http://localhost:11434/v1", text: form.baseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                }

                fieldBox("API Key（存入 macOS Keychain，状态：\(hasKey ? "✓ 已存入钥匙串" : (isLocal ? "本机免 Key" : "未设置"))）") {
                    HStack(spacing: 8) {
                        SecureField(hasKey ? "••••••••••••••••（粘贴新 Key 可覆盖）" : "在此粘贴 sk-... 保存至系统钥匙串", text: $model.keyInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                        GlassActionButton(title: "保存 Key", primary: true) {
                            model.saveKey()
                        }
                        .disabled(model.keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if hasKey {
                            GlassActionButton(title: "清除 Key", danger: true) {
                                model.clearKey()
                            }
                        }
                    }
                }

                HStack(spacing: 12) {
                    fieldBox("max_tokens（可选）") {
                        TextField("留空使用默认值", text: form.maxTokens)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                    }
                    fieldBox("effort（可选）") {
                        Picker("", selection: form.effort) {
                            Text("跟随通用设置").tag("")
                            ForEach(["low", "medium", "high", "xhigh", "max"], id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                    }
                }

                fieldBox("附加请求参数 extra_body（JSON 对象，合并进请求体；如 DeepSeek 关闭思考 {\"thinking\": {\"type\": \"disabled\"}}，Ollama 关闭思考 {\"reasoning_effort\": \"none\"}）") {
                    TextEditor(text: form.extraBody)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(height: 64)
                        .padding(4)
                        .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(GlassTheme.divider, lineWidth: 1))
                }

                // 连通性测试反馈横幅
                HStack(spacing: 8) {
                    if model.isPinging {
                        ProgressView().controlSize(.small)
                        Text("正在向 \(row.form.baseURL) 发起真实流式探活…")
                            .font(.system(size: 12))
                            .foregroundStyle(GlassTheme.inkSub)
                    } else if let status = model.pingStatus {
                        Image(systemName: model.pingIsError ? "xmark.octagon.fill" : "bolt.horizontal.circle.fill")
                            .foregroundStyle(model.pingIsError ? Color.red : GlassTheme.emerald)
                        Text(status)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(model.pingIsError ? Color.red : GlassTheme.emeraldDark)
                            .lineLimit(2)
                    } else {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(GlassTheme.emerald)
                        Text("点右上角「⚡ 测试连通性」可现场验证流式首包延迟与代理绕行状态（保存全局配置后正式落盘）。")
                            .font(.system(size: 12))
                            .foregroundStyle(GlassTheme.inkSub)
                    }
                    Spacer()
                }
                .padding(11)
                .background(
                    (model.pingIsError ? Color.red : GlassTheme.emerald).opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
            }
            .padding(20)
        }
        .onChange(of: model.selection) {
            model.keyInput = ""
            model.pingStatus = nil
        }
    }

    private func fieldBox<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.62))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Tab 3: ⌨️ 终端命令与看板（扫描源顶栏 + 左灰列表 + 右白编辑区）

private struct CommandsTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            // Paste Schema 版本变更或权限异常告警条（严禁静默读空）
            if let status = model.pasteSyncStatus, let err = status.error, !err.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: status.schemaMismatch ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(status.schemaMismatch ? .red : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(err)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(status.schemaMismatch ? .red : GlassTheme.ink)
                            .lineLimit(2)
                        if status.permissionDenied {
                            // macOS 关掉授权框后不会再弹，tccutil reset 也不会重新弹（2026-12-10 实测），只能手动加
                            Text("完全磁盘访问权限的范围比 Paste 大，可以不开；加入后点「立即重扫」，仍失败请重启 PromptDock")
                                .font(.system(size: 11))
                                .foregroundStyle(GlassTheme.inkSub)
                        }
                    }
                    Spacer()
                    if status.permissionDenied {
                        GlassActionButton(title: "打开系统设置授权") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background((status.schemaMismatch ? Color.red : Color.orange).opacity(0.12))
            }

            // 顶部自动扫描源开关条（紧凑单行，880pt 最小窗宽下不溢出）
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        Text("扫描源：")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(GlassTheme.ink)
                            .fixedSize(horizontal: true, vertical: false)
                        Toggle("~/.zshrc", isOn: $model.general.scanZshrc)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: true, vertical: false)
                            .help("扫描 ~/.zshrc 中的 alias 与函数（自动跳过密钥）")
                        Toggle("~/scripts & bin", isOn: $model.general.scanScripts)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: true, vertical: false)
                            .help("扫描 ~/scripts 与 ~/.local/bin 可执行脚本及 README")
                        Toggle("Paste 看板", isOn: $model.general.scanPastePinboards)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: true, vertical: false)
                            .help("只读扫描 Paste 收藏看板（仅存内存）")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // 顶栏单行不折行，窗口最小宽度 880 下放不下文字按钮，只显示图标与路径数，说明放在悬停提示里
                let pathSeparators = ",，;；\n"
                let extraCount = (model.general.extraShellFiles + "," + model.general.extraScriptDirs)
                    .split(whereSeparator: { pathSeparators.contains($0) })
                    .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
                GlassActionButton(title: extraCount > 0 ? "⚙ \(extraCount)" : "⚙") {
                    model.showCustomScanPaths.toggle()
                }
                .help("自定义扫描路径：额外的 Shell 配置文件与脚本目录")
                let visibleCount = model.commandRows.filter { !$0.hidden }.count
                GlassActionButton(title: "↻ 重扫 (\(visibleCount))") {
                    model.rescanAndSyncCommands()
                }
                GlassActionButton(title: "＋ 新增命令", primary: true) {
                    model.addCustomCommand()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(GlassTheme.cardBg.opacity(0.85))

            if model.showCustomScanPaths {
                Rectangle().fill(GlassTheme.divider).frame(height: 1)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("额外 Shell 文件：")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(GlassTheme.ink)
                            .frame(width: 105, alignment: .leading)
                        TextField("可选，逗号分隔，如 ~/.zsh/aliases.zsh, ~/.bashrc", text: $model.general.extraShellFiles)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        GlassActionButton(title: "＋ 选择文件…") {
                            appendPickedPath(chooseDirectories: false)
                        }
                    }
                    HStack(spacing: 8) {
                        Text("额外脚本目录：")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(GlassTheme.ink)
                            .frame(width: 105, alignment: .leading)
                        TextField("可选，逗号分隔，如 ~/bin, ~/work/scripts", text: $model.general.extraScriptDirs)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        GlassActionButton(title: "＋ 选择目录…") {
                            appendPickedPath(chooseDirectories: true)
                        }
                    }
                    Text("提示：添加或修改扫描路径后点右下角「保存全局配置 ⌘S」即写入 prompts.yaml 并自动开启文件变更实时热重扫。")
                        .font(.system(size: 11))
                        .foregroundStyle(GlassTheme.inkSub)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(GlassTheme.cardBg)
            }

            Rectangle().fill(GlassTheme.divider).frame(height: 1)

            HStack(spacing: 0) {
                // 左栏：搜索框 + 分类过滤芯片 + 命令列表
                VStack(alignment: .leading, spacing: 8) {
                    TextField("搜标题 / 命令 / 口语词 / IP…", text: $model.commandQuery)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 10)
                        .padding(.top, 10)

                    let stats = model.commandSourceStats
                    let credCount = model.commandRows.filter { (!$0.hidden || model.commandShowHidden) && ($0.sensitive || $0.category == PromptGroups.credentialsGroupName) }.count
                    let hiddenCount = model.commandRows.filter(\.hidden).count

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            filterChip("all", label: "全部 \(model.filteredCommands.count)")
                            filterChip("cred", label: "🔐 凭据 \(credCount)")
                            filterChip("shell", label: "Shell \(stats.zshrcAndScript)")
                            filterChip("custom", label: "自定义 \(stats.customAndAI)")
                            Button {
                                model.commandShowHidden.toggle()
                            } label: {
                                Text("👁 含隐藏 \(hiddenCount)")
                                    .font(.system(size: 11, weight: model.commandShowHidden ? .semibold : .medium))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .foregroundStyle(model.commandShowHidden ? GlassTheme.emeraldDark : GlassTheme.inkSub)
                                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                                    .background(model.commandShowHidden ? GlassTheme.emerald.opacity(0.15) : Color.primary.opacity(0.05), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                    }

                    let visibleCmds = model.filteredCommands
                    if model.canReorderCommands, visibleCmds.count > 1 {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(model.general.emptyQueryOrder == .manual
                                 ? "拖拽或点 ↑↓ 调序（固定面板 ⌘1~⌘0）"
                                 : "拖拽或点 ↑↓ 调序（面板当前按使用频率排序）")
                                .font(.system(size: 10.5))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if !model.commandStore.order.isEmpty {
                                Button {
                                    model.resetCommandOrder()
                                } label: {
                                    Text("默认序")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .foregroundStyle(GlassTheme.emeraldDark)
                                }
                                .buttonStyle(.plain)
                                .help("清除手动排序，恢复按自定义 → Shell → Paste 的默认顺序")
                            }
                        }
                        .foregroundStyle(GlassTheme.inkSub)
                        .padding(.horizontal, 12)
                    }

                    ScrollView {
                        // 懒加载：Paste 看板条目多时只渲染可见行
                        LazyVStack(spacing: 3) {
                            ForEach(Array(visibleCmds.enumerated()), id: \.element.id) { index, cmd in
                                commandSidebarRow(cmd, position: index, visibleCount: visibleCmds.count)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 10)
                    }
                    .onDrop(of: [.text, .plainText], isTargeted: nil) { _ in
                        model.finishCommandDrag()
                        return true
                    }
                }
                .frame(width: 295)
                .background(GlassTheme.sidebarBg)

                Rectangle().fill(GlassTheme.divider).frame(width: 1)

                // 右栏：命令详情编辑区
                if model.selectedCommandIndex != nil {
                    CommandDetailPane(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(GlassTheme.cardBg)
                } else {
                    Text("在左侧选择一条命令查看或点右上角「＋ 新增自定义命令」")
                        .foregroundStyle(GlassTheme.inkSub)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(GlassTheme.cardBg)
                }
            }
        }
    }

    private func appendPickedPath(chooseDirectories: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = chooseDirectories
        panel.canChooseFiles = !chooseDirectories
        panel.allowsMultipleSelection = true
        panel.showsHiddenFiles = true
        panel.prompt = "添加"
        panel.message = chooseDirectories ? "选择要自动扫描可执行脚本的目录" : "选择要扫描 alias / 函数的 Shell 配置文件"
        guard panel.runModal() == .OK else { return }
        let picked = panel.urls.map { VocabularyLocator.display($0) }
        guard !picked.isEmpty else { return }
        if chooseDirectories {
            let cur = model.general.extraScriptDirs.trimmingCharacters(in: .whitespacesAndNewlines)
            model.general.extraScriptDirs = ([cur] + picked).filter { !$0.isEmpty }.joined(separator: ", ")
        } else {
            let cur = model.general.extraShellFiles.trimmingCharacters(in: .whitespacesAndNewlines)
            model.general.extraShellFiles = ([cur] + picked).filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    private func filterChip(_ key: String, label: String) -> some View {
        let active = model.commandSourceFilter == key
        return Button {
            model.commandSourceFilter = key
        } label: {
            Text(label)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(active ? GlassTheme.emeraldDark : GlassTheme.inkSub)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(active ? GlassTheme.emerald.opacity(0.15) : Color.primary.opacity(0.05), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func commandSidebarRow(_ cmd: CommandItem, position: Int, visibleCount: Int) -> some View {
        let selected = model.commandSelection == cmd.id
        let canReorder = model.canReorderCommands && visibleCount > 1
        let isFirst = position <= 0
        let isLast = position >= visibleCount - 1

        let rowBody = HStack(spacing: 7) {
            if canReorder {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(GlassTheme.inkSub.opacity(selected ? 0.85 : 0.45))
                    .frame(width: 11)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle().fill(GlassTheme.dotColor(for: cmd.category)).frame(width: 7, height: 7)
                    Text(cmd.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(cmd.hidden ? GlassTheme.inkSub : GlassTheme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if cmd.hidden {
                        Image(systemName: "eye.slash").font(.system(size: 10.5)).foregroundStyle(GlassTheme.inkSub)
                    }
                    if selected, canReorder {
                        HStack(spacing: 2) {
                            reorderStepButton(systemName: "chevron.up", disabled: isFirst, help: "上移一位") {
                                model.stepCommand(cmd.id, direction: .up)
                            }
                            reorderStepButton(systemName: "chevron.down", disabled: isLast, help: "下移一位") {
                                model.stepCommand(cmd.id, direction: .down)
                            }
                        }
                    }
                }
                Text(cmd.sensitive ? "🔒 敏感凭据 · \(cmd.sourceLabel)"
                     : "\(cmd.cmd.replacingOccurrences(of: "\n", with: " ").prefix(42)) · \(cmd.sourceLabel)")
                    .font(.system(size: 11))
                    .foregroundStyle(GlassTheme.inkSub)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? GlassTheme.cardBg : Color.clear)
                .shadow(color: selected ? .black.opacity(0.05) : .clear, radius: 2, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(selected ? GlassTheme.emerald.opacity(0.32) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectCommand(cmd.id)
        }
        .contextMenu {
            if canReorder {
                Button("⇈ 移到最前") { model.stepCommand(cmd.id, direction: .top) }
                    .disabled(isFirst)
                Button("↑ 上移一位") { model.stepCommand(cmd.id, direction: .up) }
                    .disabled(isFirst)
                Button("↓ 下移一位") { model.stepCommand(cmd.id, direction: .down) }
                    .disabled(isLast)
                Button("⇊ 移到最后") { model.stepCommand(cmd.id, direction: .bottom) }
                    .disabled(isLast)
                if !model.commandStore.order.isEmpty {
                    Divider()
                    Button("↺ 恢复默认命令排序") { model.resetCommandOrder() }
                }
            }
        }

        return Group {
            if canReorder {
                rowBody
                    .onDrag {
                        model.draggingCommandID = cmd.id
                        model.watchDragEnd()
                        return NSItemProvider(object: cmd.id as NSString)
                    }
                    .onDrop(of: [.text, .plainText], delegate: CommandRowDropDelegate(targetID: cmd.id, model: model))
            } else {
                rowBody
            }
        }
    }

    private func reorderStepButton(systemName: String, disabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(disabled ? GlassTheme.inkSub.opacity(0.3) : GlassTheme.emeraldDark)
                .frame(width: 18, height: 18)
                .background(Color.primary.opacity(disabled ? 0.02 : 0.06), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }
}

private struct CommandRowDropDelegate: DropDelegate {
    let targetID: String
    let model: SettingsModel

    func dropEntered(info: DropInfo) {
        model.moveCommandDuringDrag(to: targetID)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        model.finishCommandDrag()
        return true
    }
}

private struct CommandDetailPane: View {
    @Bindable var model: SettingsModel
    @FocusState private var cmdTextFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    if model.cmdSensitive {
                        SettingsPillBadge(text: "🛡️ 敏感凭据（只在本机显示，不发送给模型）", tone: .danger)
                    } else if model.cmdIsDeletable {
                        SettingsPillBadge(text: "来源：\(model.cmdSourceLabel)（存于 commands.yaml）", tone: .ok)
                    } else {
                        SettingsPillBadge(text: "来源：\(model.cmdSourceLabel)（自动扫描项 · 修改仅写覆盖层不碰原文件）", tone: .neutral)
                    }
                    Spacer()
                    // 人工标记/解除敏感（spec 16.5）：自动扫描项写覆盖层 sensitive，自定义项写条目本身
                    Toggle("🔒 敏感", isOn: $model.cmdSensitive)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                        .help("标记后：参数剥离、内容遮罩、不发送给模型、内容不参与搜索")
                    Toggle("👁 在面板中隐藏", isOn: $model.cmdHidden)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                }

                HStack(spacing: 12) {
                    cmdField("中文主标题（面板左栏显示）") {
                        TextField("如：查看端口占用", text: $model.cmdTitle)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5))
                    }
                    cmdField("所属彩色分类") {
                        TextField("如：网络 / 服务器与凭据 / 排障", text: $model.cmdCategory)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5))
                    }
                }

                cmdField(model.cmdIsPinboard ? "内容（只读，请在 Paste 中修改）"
                         : model.cmdSensitive ? "凭据内容（默认遮罩保护）" : "命令内容 / 模板（支持 <param> / {{param}} 填空槽与 {{now|格式}} 等内置变量）") {
                    if model.cmdSensitive {
                        HStack(spacing: 8) {
                            if model.cmdRevealSensitive {
                                TextField("凭据明文", text: $model.cmdText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .disabled(model.cmdIsPinboard)
                            } else {
                                SecureField("凭据已遮罩", text: $model.cmdText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .disabled(model.cmdIsPinboard)
                            }
                            GlassActionButton(title: model.cmdRevealSensitive ? "🙈 隐藏明文" : "👁 显示明文") {
                                model.cmdRevealSensitive.toggle()
                            }
                            GlassActionButton(title: "📋 复制") {
                                PasteService.copy(model.cmdText)
                                model.message = "✓ 已复制凭据到剪贴板"
                                model.isError = false
                            }
                        }
                    } else if model.cmdIsPinboard {
                        TextField("内容（只读）", text: $model.cmdText, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                            .lineLimit(2...4)
                            .disabled(true)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ZStack(alignment: .topLeading) {
                                TextEditor(text: $model.cmdText, selection: $model.cmdTextSelection)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .scrollContentBackground(.hidden)
                                    .focused($cmdTextFocused)
                                if model.cmdText.isEmpty {
                                    Text("如：tar -czf <dir>_{{now|yyyyMMdd_HHmmss}}.tar.gz <dir>")
                                        .font(.system(size: 12.5, design: .monospaced))
                                        .foregroundStyle(Color.primary.opacity(0.32))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .allowsHitTesting(false)
                                }
                            }
                            .frame(height: 68)
                            .padding(4)
                            .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(GlassTheme.divider, lineWidth: 1))
                            TemplateVariableHelperBar(
                                previewTexts: [(nil, model.cmdText)],
                                onInsert: { token in
                                    CursorTextInserter.insert(
                                        token,
                                        into: &model.cmdText,
                                        selection: &model.cmdTextSelection,
                                        isFocused: cmdTextFocused
                                    )
                                }
                            )
                        }
                    }
                }

                cmdField("口语化搜索同义词（空格分隔，支持全拼/首字母检索；AI 候选存入命令库时会追加当时的问法）") {
                    TextField("如：端口 占用 lsof", text: $model.cmdKeywords)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                }

                cmdField("用途说明（面板右栏主文）") {
                    TextField("简要说明命令用途或适用场景", text: $model.cmdDesc, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                        .lineLimit(1...3)
                }

                cmdField("关联服务器注释（# 开头，右栏自动从中提取 IP / 端口 / 域名 / SSH 生成速拷胶囊）") {
                    TextField("# 主机 IP、端口或账号角色说明", text: $model.cmdComment, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(2...4)
                }

                if !model.quickTokenPreview.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("自动提取的关联速拷胶囊（点击即可复制验证）：")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(GlassTheme.inkSub)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(model.quickTokenPreview, id: \.self) { tok in
                                    Button {
                                        PasteService.copy(tok.value)
                                        model.message = "⧉ 已复制：\(tok.value)"
                                        model.isError = false
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text("⧉").foregroundStyle(GlassTheme.emeraldDark)
                                            Text(tok.label).font(.system(size: 11.5, design: .monospaced))
                                        }
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .padding(.horizontal, 9).padding(.vertical, 4)
                                        .background(GlassTheme.emerald.opacity(0.10), in: Capsule())
                                        .overlay(Capsule().strokeBorder(GlassTheme.emerald.opacity(0.30), lineWidth: 0.8))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                HStack {
                    Text(model.cmdIsDeletable
                         ? "自定义与 AI 沉淀命令可直接编辑或物理删除（立即写回 commands.yaml）"
                         : "自动扫描项修改后以覆盖层写入 commands.yaml，绝不改动原脚本或 Paste 数据库")
                        .font(.system(size: 11.5))
                        .foregroundStyle(GlassTheme.inkSub)
                    Spacer()
                    if model.cmdIsDeletable {
                        GlassActionButton(title: "🗑️ 删除命令", danger: true) {
                            model.deleteSelectedCommand()
                        }
                    }
                    GlassActionButton(title: "保存此条命令修改", primary: true) {
                        model.saveCommandEdit()
                    }
                }
                .padding(.top, 4)
            }
            .padding(20)
        }
    }

    private func cmdField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.62))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Tab 4: ✦ 提示词与动作（左灰列表 + 右白编辑器）

private struct PromptsTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                // ① 顶栏：搜索框 + 新增下拉菜单 + 智能导入按钮
                HStack(spacing: 6) {
                    TextField("搜索标题、关键词、分组…", text: $model.promptQuery)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))

                    Menu {
                        Button("＋ 新增提示词") { model.addPrompt(type: .snippet) }
                        Button("⚡ 新增划词动作") { model.addPrompt(type: .action) }
                        if !model.hasSavePromptAction {
                            Divider()
                            Button("✨ 添加「存为提示词」动作") { model.addDefaultSavePromptAction() }
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(GlassTheme.ink)
                            .frame(width: 26, height: 24)
                            .background(GlassTheme.cardBg.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.13), lineWidth: 0.9))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("新增提示词或划词动作")

                    Button {
                        model.openImportWorkbench()
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(GlassTheme.emeraldDark)
                            .frame(width: 26, height: 24)
                            .background(GlassTheme.emerald.opacity(0.13), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(GlassTheme.emerald.opacity(0.30), lineWidth: 0.9))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("✨ 智能导入文章 / 提示词…")
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)

                // ② 类型分段 + 独立的「✨ 新导入」过滤开关
                HStack(spacing: 6) {
                    typeSegmentControl
                    Spacer(minLength: 4)
                    if !model.activeRecentImportIDs.isEmpty {
                        recentImportsTogglePill
                    }
                }
                .padding(.horizontal, 10)

                // ③ 视图切换（分组/平铺）+ 排序下拉 + 分组筛选下拉 + 通用多选开关
                HStack(spacing: 5) {
                    layoutToggleControl
                    sortMenuButton
                    groupFilterMenuButton
                    Spacer(minLength: 2)
                    Button {
                        model.toggleMultiSelectMode()
                    } label: {
                        Image(systemName: model.isMultiSelectingPrompts ? "checklist.checked" : "checklist")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(model.isMultiSelectingPrompts ? GlassTheme.emeraldDark : GlassTheme.inkSub)
                            .frame(width: 24, height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(model.isMultiSelectingPrompts ? GlassTheme.emerald.opacity(0.15) : Color.primary.opacity(0.05))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(model.isMultiSelectingPrompts ? GlassTheme.emerald.opacity(0.32) : Color.clear, lineWidth: 0.8)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(model.isMultiSelectingPrompts ? "退出批量多选" : "批量多选（归组 / 删除 / 清除标记）")
                }
                .padding(.horizontal, 10)

                Rectangle().fill(GlassTheme.divider).frame(height: 1)

                // ④ 列表正文（支持分组 / 不分组平铺）
                let visibleRows = model.visiblePromptRows
                if visibleRows.isEmpty {
                    emptyPromptListView
                } else if model.promptLayoutMode == .flat {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(visibleRows) { row in
                                promptSidebarRow(row, blockIDs: [])
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                    }
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            let expandAll = !model.promptQuery.trimmingCharacters(in: .whitespaces).isEmpty
                                || model.promptRecentOnly
                                || model.promptGroupFilter != nil
                            ForEach(model.visiblePromptSections, id: \.section.typeGroupKey) { entry in
                                let section = entry.section
                                let key = section.typeGroupKey
                                let collapsed = !expandAll && model.collapsedPromptSections.contains(key)
                                sectionHeader(section, collapsed: collapsed, key: key)
                                if !collapsed {
                                    ForEach(section.blocks, id: \.blockKey) { block in
                                        if let category = block.category {
                                            categoryHeader(category, group: section.group)
                                        }
                                        ForEach(block.ids, id: \.self) { id in
                                            if let uuid = UUID(uuidString: id), let row = entry.rows[uuid] {
                                                promptSidebarRow(row, blockIDs: block.ids)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 6)
                    }
                    .onDrop(of: [.text, .plainText], isTargeted: nil) { _ in
                        model.finishPromptDrag()
                        return true
                    }
                }

                Rectangle().fill(GlassTheme.divider).frame(height: 1)

                // ⑤ 底栏：平时极简状态栏；多选时变成通用批量工具栏
                if model.isMultiSelectingPrompts {
                    multiSelectBottomBar
                } else {
                    sidebarStatusFooter(visibleCount: visibleRows.count)
                }
            }
            .frame(width: 304)
            .background(GlassTheme.sidebarBg)
            .sheet(isPresented: $model.showImportSheet) {
                if let importModel = model.importModel {
                    PromptImportSheetView(model: importModel) {
                        model.showImportSheet = false
                    }
                }
            }

            Rectangle().fill(GlassTheme.divider).frame(width: 1)

            if let i = model.promptIndex {
                PromptDetailPane(model: model, index: i)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(GlassTheme.cardBg)
            } else {
                Text("选择左侧条目，或点左上角 ＋ / ✨ 新增或导入提示词")
                    .foregroundStyle(GlassTheme.inkSub)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(GlassTheme.cardBg)
            }
        }
    }

    // MARK: 顶栏筛选控件

    private var typeSegmentControl: some View {
        HStack(spacing: 2) {
            typePill(.all, label: "全部")
            typePill(.snippet, label: "提示词")
            typePill(.action, label: "动作")
        }
        .padding(2)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func typePill(_ filter: PromptTypeFilter, label: String) -> some View {
        let active = model.promptTypeFilter == filter
        return Button {
            model.promptTypeFilter = filter
            // 换类型后若当前分组筛选在新类型下不存在则复位
            if let g = model.promptGroupFilter, !model.availableGroupFilters.contains(where: { $0.name == g }) {
                model.promptGroupFilter = nil
            }
        } label: {
            Text(label)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? GlassTheme.ink : GlassTheme.inkSub)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(active ? GlassTheme.cardBg : Color.white.opacity(0.001))
                        .shadow(color: active ? .black.opacity(0.06) : .clear, radius: 1, y: 0.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private var recentImportsTogglePill: some View {
        let active = model.promptRecentOnly
        return Button {
            model.promptRecentOnly.toggle()
            model.confirmBatchDelete = false
        } label: {
            HStack(spacing: 3) {
                Text("✨ 新导入")
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                Text("\(model.activeRecentImportIDs.count)")
                    .font(.system(size: 10).monospacedDigit())
                    .opacity(0.75)
            }
            .foregroundStyle(active ? GlassTheme.emeraldDark : Color.primary.opacity(0.65))
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(active ? GlassTheme.emerald.opacity(0.16) : Color.primary.opacity(0.05)))
            .overlay(Capsule().strokeBorder(active ? GlassTheme.emerald.opacity(0.35) : Color.clear, lineWidth: 0.8))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(active ? "显示全部条目" : "只看最近导入的条目")
    }

    private var layoutToggleControl: some View {
        HStack(spacing: 1) {
            layoutPill(.grouped, icon: "folder", label: "分组")
            layoutPill(.flat, icon: "list.bullet", label: "平铺")
        }
        .padding(2)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .fixedSize()
    }

    private func layoutPill(_ mode: PromptLayoutMode, icon: String, label: String) -> some View {
        let active = model.promptLayoutMode == mode
        return Button {
            model.promptLayoutMode = mode
        } label: {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(label)
                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? GlassTheme.ink : GlassTheme.inkSub)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(active ? GlassTheme.cardBg : Color.white.opacity(0.001))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var sortMenuButton: some View {
        Menu {
            ForEach(PromptSortOrder.allCases, id: \.self) { order in
                Button {
                    model.promptSortOrder = order
                } label: {
                    if model.promptSortOrder == order {
                        Label(order.shortLabel, systemImage: "checkmark")
                    } else {
                        Text(order.shortLabel)
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(model.promptSortOrder.shortLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(model.promptSortOrder == .manual ? GlassTheme.inkSub : GlassTheme.emeraldDark)
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(model.promptSortOrder == .manual ? Color.primary.opacity(0.05) : GlassTheme.emerald.opacity(0.12))
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("切换排序方式")
    }

    private var groupFilterMenuButton: some View {
        let active = model.promptGroupFilter != nil
        let label = model.promptGroupFilter ?? "全部分组"
        return Menu {
            Button {
                model.promptGroupFilter = nil
            } label: {
                if model.promptGroupFilter == nil {
                    Label("全部分组", systemImage: "checkmark")
                } else {
                    Text("全部分组")
                }
            }
            if !model.availableGroupFilters.isEmpty { Divider() }
            ForEach(model.availableGroupFilters, id: \.name) { item in
                Button {
                    model.promptGroupFilter = item.name
                } label: {
                    let title = "\(item.name) (\(item.count))"
                    if model.promptGroupFilter == item.name {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(title)
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(label)
                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .frame(maxWidth: 78, alignment: .leading)
            .foregroundStyle(active ? GlassTheme.emeraldDark : GlassTheme.inkSub)
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(active ? GlassTheme.emerald.opacity(0.12) : Color.primary.opacity(0.05))
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("按分组筛选")
    }

    private var emptyPromptListView: some View {
        VStack(spacing: 8) {
            Text(model.hasActivePromptFilters ? "当前筛选条件下没有匹配条目" : "暂无提示词")
                .font(.system(size: 12.5))
                .foregroundStyle(GlassTheme.inkSub)
            if model.hasActivePromptFilters {
                Button("重置筛选") { model.resetPromptFilters() }
                    .font(.system(size: 11.5, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(GlassTheme.emeraldDark)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(GlassTheme.emerald.opacity(0.12), in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 底栏（状态 / 通用批量多选）

    private func sidebarStatusFooter(visibleCount: Int) -> some View {
        let total = model.prompts.count
        return HStack(spacing: 6) {
            Text(visibleCount == total ? "共 \(total) 条" : "显示 \(visibleCount) / \(total) 条")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(GlassTheme.inkSub)
            Spacer()
            if model.canReorderPrompts, total > 1 {
                Text("拖拽调序 · ⌘S 保存")
                    .font(.system(size: 10.5))
                    .foregroundStyle(GlassTheme.inkSub.opacity(0.8))
            } else if model.promptRecentOnly {
                Button("清除全部新导入标记") {
                    model.clearRecentImportMarks(ids: nil)
                }
                .font(.system(size: 10.5, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(GlassTheme.emeraldDark)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var multiSelectBottomBar: some View {
        let selected = model.visibleMultiSelectedRows
        let selectedCount = selected.count
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    model.toggleSelectAllVisible()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: model.allVisibleMultiSelected ? "checkmark.square.fill" : "square")
                            .font(.system(size: 12))
                            .foregroundStyle(model.allVisibleMultiSelected ? GlassTheme.emeraldDark : GlassTheme.inkSub)
                        Text(model.allVisibleMultiSelected ? "取消全选" : "全选")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(GlassTheme.ink)
                    }
                }
                .buttonStyle(.plain)

                Text("已选 \(selectedCount) 条")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(GlassTheme.inkSub)

                Spacer()

                Button("完成") { model.toggleMultiSelectMode() }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(GlassTheme.emeraldDark)
            }

            if model.confirmBatchDelete, selectedCount > 0 {
                HStack(spacing: 6) {
                    Text("确认删除 \(selectedCount) 条（立即生效）？")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(red: 0.78, green: 0.14, blue: 0.22))
                    Spacer()
                    Button("取消") { model.confirmBatchDelete = false }
                        .font(.system(size: 11))
                        .buttonStyle(.plain)
                        .foregroundStyle(GlassTheme.inkSub)
                    Button("确认删除") { model.deleteSelectedMultiPrompts() }
                        .font(.system(size: 11, weight: .semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(red: 0.82, green: 0.16, blue: 0.22))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.red.opacity(0.11), in: Capsule())
                }
            } else {
                HStack(spacing: 6) {
                    Menu {
                        Button("常用（不分组）") { model.batchMoveSelectedPrompts(group: nil) }
                        if !model.groupOptions.isEmpty { Divider() }
                        ForEach(model.groupOptions, id: \.self) { g in
                            Button(g) { model.batchMoveSelectedPrompts(group: g) }
                        }
                    } label: {
                        Text("归组 ▾")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(selectedCount > 0 ? GlassTheme.emeraldDark : GlassTheme.inkSub)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(GlassTheme.emerald.opacity(selectedCount > 0 ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(selectedCount == 0)

                    if model.selectedRowsContainRecentImport {
                        Button {
                            let ids = selected.map(\.form.id).filter { model.recentImportIDs.contains($0) }
                            model.clearRecentImportMarks(ids: ids)
                        } label: {
                            Text("清标记")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(GlassTheme.ink)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    Button {
                        model.confirmBatchDelete = true
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "trash").font(.system(size: 10))
                            Text("删除").font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(selectedCount > 0 ? Color(red: 0.82, green: 0.16, blue: 0.22) : GlassTheme.inkSub)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.red.opacity(selectedCount > 0 ? 0.09 : 0.03), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedCount == 0)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    // MARK: 分节与条目行

    private func sectionHeader(_ section: PromptSection, collapsed: Bool, key: String) -> some View {
        let isAction = section.type == .action
        let title: String = {
            if model.promptTypeFilter != .all {
                return section.group
            }
            return isAction
                ? (section.group == PromptGroups.defaultName ? "⚡ 划词动作" : "⚡ \(section.group)")
                : "✦ \(section.group)"
        }()
        return Button {
            if collapsed { model.collapsedPromptSections.remove(key) } else { model.collapsedPromptSections.insert(key) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 10)
                Text(title).font(.system(size: 11.5, weight: .semibold))
                Text("\(section.count)").font(.system(size: 11).monospacedDigit()).opacity(0.6)
                Spacer()
            }
            .foregroundStyle(GlassTheme.inkSub)
            .padding(.horizontal, 6)
            .padding(.top, 9)
            .padding(.bottom, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func categoryHeader(_ category: String, group: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(GlassTheme.dotColor(for: category)).frame(width: 6, height: 6)
            Text(category).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(GlassTheme.inkSub)
        .padding(.leading, 20)
        .padding(.top, 3)
    }

    private func rowSubtitleLeft(_ row: PromptRow) -> String {
        if model.promptLayoutMode == .flat {
            let g = row.form.group.trimmingCharacters(in: .whitespaces)
            let c = row.form.category.trimmingCharacters(in: .whitespaces)
            if g.isEmpty { return PromptGroups.defaultName }
            return c.isEmpty ? g : "\(g) · \(c)"
        }
        let kws = PromptForm.splitList(row.form.keywords)
        if !kws.isEmpty {
            return kws.prefix(4).joined(separator: " · ")
        }
        let firstLine = row.form.content
            .components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return firstLine
    }

    private func rowTimeText(_ row: PromptRow) -> String? {
        let date: Date? = model.promptSortOrder == .updatedDesc
            ? (row.form.updatedAt ?? row.form.createdAt)
            : (row.form.createdAt ?? row.form.updatedAt)
        guard let date else { return nil }
        return PromptTimestamp.relativeLabel(for: date)
    }

    private func promptSidebarRow(_ row: PromptRow, blockIDs: [String]) -> some View {
        let selected = model.promptSelection == row.id
        let isAction = row.form.type == .action
        let rowIDStr = row.id.uuidString
        let canReorder = model.canReorderPrompts && blockIDs.count > 1
        let pos = blockIDs.firstIndex(of: rowIDStr)
        let isFirst = (pos ?? 0) <= 0
        let isLast = (pos ?? 0) >= blockIDs.count - 1
        let subtitle = rowSubtitleLeft(row)
        let timeLabel = rowTimeText(row)

        let rowBody = HStack(spacing: 7) {
            if model.isMultiSelectingPrompts {
                let checked = model.multiSelectedRows.contains(row.id)
                Button {
                    model.toggleRowMultiSelection(row.id)
                } label: {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 13))
                        .foregroundStyle(checked ? GlassTheme.emeraldDark : GlassTheme.inkSub.opacity(0.6))
                }
                .buttonStyle(.plain)
            } else if canReorder {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(GlassTheme.inkSub.opacity(selected ? 0.75 : 0.32))
                    .frame(width: 10)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isAction ? Color(red: 0.557, green: 0.306, blue: 0.776) : GlassTheme.emerald)
                        .frame(width: 7, height: 7)
                    Text(row.form.title.isEmpty ? "（未命名）" : row.form.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(GlassTheme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if model.recentImportIDs.contains(row.form.id) {
                        Text("新导入")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(GlassTheme.emeraldDark)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(GlassTheme.emerald.opacity(0.14), in: Capsule())
                            .fixedSize()
                    }
                    if selected, canReorder {
                        HStack(spacing: 2) {
                            promptStepButton(systemName: "chevron.up", disabled: isFirst, help: "上移一位") {
                                model.stepPrompt(row.id, within: blockIDs, direction: .up)
                            }
                            promptStepButton(systemName: "chevron.down", disabled: isLast, help: "下移一位") {
                                model.stepPrompt(row.id, within: blockIDs, direction: .down)
                            }
                        }
                    }
                }
                if !subtitle.isEmpty || timeLabel != nil {
                    HStack(spacing: 6) {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(GlassTheme.inkSub)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let timeLabel {
                            Text(timeLabel)
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(GlassTheme.inkSub.opacity(0.75))
                                .fixedSize()
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? GlassTheme.cardBg : Color.clear)
                .shadow(color: selected ? .black.opacity(0.05) : .clear, radius: 2, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(selected ? GlassTheme.emerald.opacity(0.32) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if model.isMultiSelectingPrompts {
                model.toggleRowMultiSelection(row.id)
            }
            model.promptSelection = row.id
        }
        .contextMenu {
            if model.recentImportIDs.contains(row.form.id) {
                Button("清除「新导入」标记") {
                    model.clearRecentImportMarks(ids: [row.form.id])
                }
            }
            if canReorder {
                if model.recentImportIDs.contains(row.form.id) { Divider() }
                Button("⇈ 移到本组最前") { model.stepPrompt(row.id, within: blockIDs, direction: .top) }
                    .disabled(isFirst)
                Button("↑ 上移一位") { model.stepPrompt(row.id, within: blockIDs, direction: .up) }
                    .disabled(isFirst)
                Button("↓ 下移一位") { model.stepPrompt(row.id, within: blockIDs, direction: .down) }
                    .disabled(isLast)
                Button("⇊ 移到本组最后") { model.stepPrompt(row.id, within: blockIDs, direction: .bottom) }
                    .disabled(isLast)
            }
            Divider()
            Button("删除此条目", role: .destructive) {
                model.deleteSinglePrompt(rowID: row.id)
            }
        }

        return Group {
            if canReorder {
                rowBody
                    .onDrag {
                        model.draggingPromptID = row.id
                        model.watchDragEnd()
                        return NSItemProvider(object: rowIDStr as NSString)
                    }
                    .onDrop(of: [.text, .plainText], delegate: PromptRowDropDelegate(targetID: row.id, model: model))
            } else {
                rowBody
            }
        }
    }

    private func promptStepButton(systemName: String, disabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(disabled ? GlassTheme.inkSub.opacity(0.3) : GlassTheme.emeraldDark)
                .frame(width: 18, height: 18)
                .background(Color.primary.opacity(disabled ? 0.02 : 0.06), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }
}

private extension PromptSection {
    var typeGroupKey: String { "\(type.rawValue):\(group)" }
}

private extension PromptSection.Block {
    var blockKey: String { category.map { "cat:\($0)" } ?? "__uncat__" }
}

private struct PromptRowDropDelegate: DropDelegate {
    let targetID: UUID
    let model: SettingsModel

    func dropEntered(info: DropInfo) {
        model.movePromptDuringDrag(to: targetID)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        model.finishPromptDrag()
        return true
    }
}

private struct PromptDetailPane: View {
    private enum EditorField: Hashable { case system, content }

    @Bindable var model: SettingsModel
    let index: Int
    @FocusState private var focusedEditor: EditorField?

    private var form: Binding<PromptForm> { $model.prompts[index].form }

    var body: some View {
        let row = model.prompts[index]
        let isRecent = model.recentImportIDs.contains(row.form.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                // 顶部元信息条：唯一标识 ID、新导入标记、时间戳与删除入口（单行对齐，避免长 ID 挤乱下方表头）
                HStack(spacing: 8) {
                    if row.isNew {
                        HStack(spacing: 5) {
                            Text("ID")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(GlassTheme.inkSub)
                            TextField("英文、数字与连字符", text: form.id)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .frame(width: 190)
                        }
                    } else {
                        HStack(spacing: 5) {
                            Text("ID")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(GlassTheme.inkSub)
                            Text(row.form.id)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(GlassTheme.ink.opacity(0.78))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(GlassTheme.divider, lineWidth: 0.8))
                        .help("唯一标识 ID：\(row.form.id)")
                    }
                    if isRecent {
                        HStack(spacing: 4) {
                            Text("✨ 新导入")
                                .font(.system(size: 11, weight: .semibold))
                            Button {
                                model.clearRecentImportMarks(ids: [row.form.id])
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .buttonStyle(.plain)
                            .help("清除此条的「新导入」标记")
                        }
                        .foregroundStyle(GlassTheme.emeraldDark)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(GlassTheme.emerald.opacity(0.13), in: Capsule())
                        .fixedSize()
                    }
                    if let created = row.form.createdAt {
                        Text("添加于 \(PromptTimestamp.detailLabel(for: created))")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(GlassTheme.inkSub)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    if let updated = row.form.updatedAt, updated != row.form.createdAt {
                        Text("· 更新于 \(PromptTimestamp.detailLabel(for: updated))")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(GlassTheme.inkSub)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    Spacer(minLength: 4)
                    if model.confirmSingleDeleteID == row.id {
                        HStack(spacing: 6) {
                            Text("确认删除？")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color(red: 0.78, green: 0.14, blue: 0.22))
                            Button("取消") { model.confirmSingleDeleteID = nil }
                                .font(.system(size: 11.5))
                                .buttonStyle(.plain)
                                .foregroundStyle(GlassTheme.inkSub)
                            Button("删除") { model.deleteSinglePrompt(rowID: row.id) }
                                .font(.system(size: 11.5, weight: .semibold))
                                .buttonStyle(.plain)
                                .foregroundStyle(Color(red: 0.82, green: 0.16, blue: 0.22))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.red.opacity(0.11), in: Capsule())
                        }
                        .fixedSize()
                    } else {
                        Button {
                            if row.isNew {
                                model.deleteSinglePrompt(rowID: row.id)
                            } else {
                                model.confirmSingleDeleteID = row.id
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                Text("删除")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundStyle(Color(red: 0.82, green: 0.16, blue: 0.22))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("删除此提示词（立即生效）")
                    }
                }

                Rectangle().fill(GlassTheme.divider).frame(height: 1)

                HStack(alignment: .top, spacing: 12) {
                    pField("标题") {
                        TextField("显示名称", text: form.title)
                            .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("类型")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.primary.opacity(0.62))
                        if row.form.type == .script {
                            Text("脚本（暂不支持在此编辑类型）")
                                .font(.system(size: 12.5))
                                .padding(.vertical, 4)
                        } else {
                            Picker("", selection: form.type) {
                                Text("✦ 提示词片段").tag(PromptType.snippet)
                                Text("⚡ 划词动作").tag(PromptType.action)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .fixedSize()
                        }
                    }
                }

                if row.form.type == .action {
                    pField("处理方式") {
                        Picker("", selection: form.usesScript) {
                            Text("🤖 调用模型").tag(false)
                            Text("⚙︎ 本地脚本").tag(true)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 300)
                    }
                }

                if row.form.type == .action, row.form.usesScript {
                    pField("结果输出处理") {
                        Picker("", selection: form.output) {
                            Text("默认（替换选区）").tag(OutputMode?.none)
                            Text("面板内展示").tag(OutputMode?.some(.show))
                            Text("替换原选区").tag(OutputMode?.some(.replace))
                            Text("复制到剪贴板").tag(OutputMode?.some(.copy))
                            // 从模型动作切过来时保留原值，保存时按默认处理（spec 9.10）
                            if let o = row.form.output, !o.isSupportedByScript {
                                Text("\(o.rawValue)（脚本不支持，按默认）").tag(OutputMode?.some(o))
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 300)
                    }
                } else if row.form.type == .action {
                    HStack(spacing: 12) {
                        pField("模型服务通道") {
                            Picker("", selection: form.provider) {
                                Text("跟随全局默认 (\(model.defaultProvider))").tag("")
                                ForEach(model.providerNames, id: \.self) { Text($0).tag($0) }
                                if !row.form.provider.isEmpty, !model.providerNames.contains(row.form.provider) {
                                    Text("\(row.form.provider)（不存在）").tag(row.form.provider)
                                }
                            }
                            .labelsHidden()
                        }
                        pField("指定模型（可选）") {
                            TextField("留空使用通道默认模型", text: form.model)
                                .textFieldStyle(.roundedBorder)
                        }
                        pField("结果输出处理") {
                            Picker("", selection: form.output) {
                                Text("默认（替换选区）").tag(OutputMode?.none)
                                Text("面板内展示").tag(OutputMode?.some(.show))
                                Text("替换原选区").tag(OutputMode?.some(.replace))
                                Text("复制到剪贴板").tag(OutputMode?.some(.copy))
                                Text("解析为日程/待办").tag(OutputMode?.some(.schedule))
                                Text("直接复制原文（免模型）").tag(OutputMode?.some(.copyRaw))
                                Text("直接存入 Obsidian 笔记（免模型）").tag(OutputMode?.some(.obsidianClip))
                                Text("整理并存为提示词").tag(OutputMode?.some(.savePrompt))
                            }
                            .labelsHidden()
                        }
                    }
                }

                // 分组/分类（spec 9.7）：右侧下拉选已有项，也可直接输入新名字
                HStack(spacing: 12) {
                    pField("分组") {
                        HStack(spacing: 4) {
                            TextField("留空归入「常用」，可直接输入新组名", text: form.group)
                                .textFieldStyle(.roundedBorder)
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
                    pField("分类") {
                        HStack(spacing: 4) {
                            TextField("组内二级分类，可选；分组为空时忽略", text: form.category)
                                .textFieldStyle(.roundedBorder)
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

                HStack(spacing: 12) {
                    pField("关键词（逗号分隔，支持拼音首字母检索）") {
                        TextField("如 fy, 翻译", text: form.keywords)
                            .textFieldStyle(.roundedBorder)
                    }
                    pField("标签（逗号分隔，可选）") {
                        TextField("可选", text: form.tags)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                if row.form.type == .action, !row.form.usesScript {
                    pField("System 指令（可选，支持 {{now|格式}} 等内置变量）") {
                        TextEditor(text: form.system, selection: $model.promptSystemSelection)
                            .font(.system(size: 12.5, design: .monospaced))
                            .frame(height: 68)
                            .padding(4)
                            .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(GlassTheme.divider, lineWidth: 1))
                            .focused($focusedEditor, equals: .system)
                    }
                }

                let isScript = row.form.type == .action && row.form.usesScript
                pField(isScript ? "需求描述（✨ 生成脚本时发给默认服务，也作为说明保存）"
                       : row.form.type == .action ? "指令（用 {selection} 表示选中的文字，支持 {{now|格式}} 等内置变量）"
                       : "内容（{{说明}} 定位光标，{{now|格式}} 等内置变量自动展开）") {
                    TextEditor(text: form.content, selection: $model.promptContentSelection)
                        .font(.system(size: 12.5, design: .monospaced))
                        .frame(minHeight: isScript ? 60 : 160)
                        .padding(4)
                        .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(GlassTheme.divider, lineWidth: 1))
                        .focused($focusedEditor, equals: .content)
                }

                if !isScript {
                    let isModelAction = row.form.type == .action
                    let previewTexts: [(label: String?, text: String)] = isModelAction
                        ? [("System", row.form.system), ("指令", row.form.content)]
                        : [(nil, row.form.content)]
                    TemplateVariableHelperBar(
                        previewTexts: previewTexts,
                        onInsert: { token in
                            if isModelAction && focusedEditor == .system {
                                CursorTextInserter.insert(
                                    token,
                                    into: &form.wrappedValue.system,
                                    selection: &model.promptSystemSelection,
                                    isFocused: true
                                )
                            } else {
                                CursorTextInserter.insert(
                                    token,
                                    into: &form.wrappedValue.content,
                                    selection: &model.promptContentSelection,
                                    isFocused: focusedEditor == .content
                                )
                            }
                        }
                    )
                }

                if isScript {
                    ScriptLabSection(model: model, rowID: row.id, script: form.script)
                }

                Text("提示：编辑完成后点窗口右下角「保存全局配置 ⌘S」统一落盘生效。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(GlassTheme.inkSub)
            }
            .padding(20)
        }
        .onChange(of: row.id) {
            model.promptSystemSelection = nil
            model.promptContentSelection = nil
            model.confirmSingleDeleteID = nil
        }
    }

    private func pField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.62))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 常用内置变量快捷插入条与实时展开预览（命令、提示词与划词动作编辑区共用）。
private struct TemplateVariableHelperBar: View {
    let previewTexts: [(label: String?, text: String)]
    let onInsert: (String) -> Void

    private var activePreviews: [(label: String?, expanded: String)] {
        let needsClip = previewTexts.contains { TemplateVariables.referencesClipboard(in: $0.text) }
        let clip: String? = needsClip ? NSPasteboard.general.string(forType: .string) : nil
        let ctx = TemplateVariableContext.live(clipboard: { clip })
        return previewTexts.compactMap { entry in
            guard TemplateVariables.containsBuiltIn(in: entry.text) else { return nil }
            return (entry.label, TemplateVariables.expandBuiltInsOnly(entry.text, context: ctx))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("插入变量")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(GlassTheme.inkSub)
                    .fixedSize()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(TemplateVariables.quickInserts) { item in
                            Button {
                                onInsert(item.token)
                            } label: {
                                Text(item.label)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(GlassTheme.emeraldDark)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(GlassTheme.emerald.opacity(0.10), in: Capsule())
                                    .overlay(Capsule().strokeBorder(GlassTheme.emerald.opacity(0.24), lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)
                            .help("\(item.token)（点击在光标处插入）\n\(item.detail)")
                        }
                    }
                }
            }

            let previews = activePreviews
            if !previews.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(previews.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .top, spacing: 6) {
                            Text(item.label.map { "\($0)预览" } ?? "变量预览")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(GlassTheme.emeraldDark)
                                .fixedSize()
                            Text(item.expanded)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(GlassTheme.ink)
                                .lineLimit(3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(GlassTheme.divider, lineWidth: 1))
            }
        }
    }
}

// MARK: - 脚本动作：生成、编辑、试运行（spec 9.10）

private struct ScriptLabSection: View {
    @Bindable var model: SettingsModel
    let rowID: UUID
    @Binding var script: String

    private var lab: SettingsModel.ScriptLab { model.scriptLabs[rowID] ?? .init() }
    private var sample: Binding<String> {
        Binding(get: { model.scriptLabs[rowID]?.sample ?? "" },
                set: { model.scriptLabs[rowID, default: .init()].sample = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Button {
                    model.generateScript(rowID: rowID)
                } label: {
                    HStack(spacing: 5) {
                        if lab.generating { ProgressView().controlSize(.small) }
                        Text(lab.generating ? "生成中…" : "✨ 用模型生成脚本")
                    }
                }
                .disabled(lab.generating)
                .help("把需求描述发给默认服务，生成的代码会覆盖下面的脚本框")
                if let status = lab.status {
                    Text(status)
                        .font(.system(size: 11.5))
                        .foregroundStyle(lab.isError ? Color.red : GlassTheme.inkSub)
                        .lineLimit(2)
                }
            }

            field("脚本（JavaScript，定义 function transform(text)，返回处理后的字符串；本地运行，没有文件与网络能力）") {
                CodeTextEditor(text: $script)
                    .frame(minHeight: 140)
                    .padding(4)
                    .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(GlassTheme.divider, lineWidth: 1))
            }

            HStack(alignment: .top, spacing: 12) {
                field("试运行：示例输入（只在本地运行，不发给模型，不保存）") {
                    CodeTextEditor(text: sample)
                        .frame(height: 90)
                        .padding(4)
                        .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(GlassTheme.divider, lineWidth: 1))
                }
                field("输出") {
                    ScrollView {
                        Text(lab.result ?? "点 ▶ 运行查看结果")
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(lab.resultIsError ? Color.red : lab.result == nil ? GlassTheme.inkSub : GlassTheme.ink)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(8)
                    }
                    .frame(height: 98)
                    .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(GlassTheme.divider, lineWidth: 1))
                }
            }
            Button("▶ 运行") { model.testScript(rowID: rowID) }
                .disabled(script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.62))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 代码编辑框：关闭智能引号、破折号、文本替换与拼写纠正。系统设置开启智能引号时，
/// SwiftUI TextEditor 会把手敲的 " 换成 “，JavaScript 随即报语法错误。
private struct CodeTextEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        let tv = scroll.documentView as! NSTextView
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.drawsBackground = false
        tv.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        tv.textContainerInset = NSSize(width: 2, height: 4)
        tv.string = text
        tv.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let tv = scroll.documentView as? NSTextView, tv.string != text else { return }
        tv.string = text
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            text.wrappedValue = tv.string
        }
    }
}

// MARK: - Tab 5: 📊 调用历史台账（3 张 KPI 白卡 + 筛选栏 + 白卡台账表）

private struct HistoryTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 顶部 3 张 KPI 白卡（对齐 HTML 原型）
                HStack(spacing: 12) {
                    kpiCard(
                        value: "\(model.historyEntries.count) 笔",
                        subtitle: "本机 SQLite 累计记录（划词 + AI生命令 + 解释）"
                    )
                    kpiCard(
                        value: "\(Set(model.historyEntries.map(\.target)).count) 个通道",
                        subtitle: "涉及模型服务通道总数"
                    )
                    kpiCard(
                        value: model.historyEntries.first.map { Self.timeText($0.createdAt) } ?? "暂无记录",
                        subtitle: "最近一次模型调用时间"
                    )
                }

                // 筛选与搜索工具条
                HStack(spacing: 10) {
                    Picker("", selection: $model.historyKindFilter) {
                        Text("全部").tag("all")
                        Text("⌘K 生命令").tag("cmd_gen")
                        Text("📖 命令解释").tag("cmd_exp")
                        Text("⚡ 划词动作").tag("action")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 280)

                    Spacer()

                    TextField("搜索标题、输入或输出结果…", text: $model.historyQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 230)

                    GlassActionButton(title: "清空台账", danger: true) {
                        model.onClearHistory?()
                    }
                    .disabled(model.historyEntries.isEmpty)
                }

                // 台账白卡列表
                SettingsWhiteCard {
                    HStack(spacing: 10) {
                        Text("时间").frame(width: 95, alignment: .leading)
                        Text("类型").frame(width: 96, alignment: .leading)
                        Text("输入意图 / 选区摘要 → 输出结果").frame(maxWidth: .infinity, alignment: .leading)
                        Text("模型通道").frame(width: 150, alignment: .leading)
                        Text("操作").frame(width: 68, alignment: .trailing)
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(GlassTheme.inkSub)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.primary.opacity(0.025))

                    if model.filteredHistory.isEmpty {
                        Text(model.general.keepHistory
                             ? "暂无匹配的调用记录（使用 ⌘K 生命令、⌘E 解释或 ⌥Space 划词动作后将自动记录在此）"
                             : "当前未开启历史记录：请前往「⚙️ 通用与存储」勾选「记录调用历史台账」并保存")
                            .font(.system(size: 12.5))
                            .foregroundStyle(GlassTheme.inkSub)
                            .padding(24)
                            .frame(maxWidth: .infinity, alignment: .center)
                    } else {
                        ForEach(model.filteredHistory) { entry in
                            Rectangle().fill(GlassTheme.divider).frame(height: 1)
                            historyRow(entry)
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private func kpiCard(value: String, subtitle: String) -> some View {
        SettingsWhiteCard {
            VStack(alignment: .leading, spacing: 4) {
                Text(value)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(GlassTheme.ink)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(GlassTheme.inkSub)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }

    private func badgeInfo(for title: String) -> (String, SettingsBadgeTone) {
        if title.contains("AI 生命令") { return ("⌘K 生命令", .neutral) }
        if title.contains("命令解释") { return ("📖 命令解释", .warn) }
        return ("⚡ 划词动作", .ok)
    }

    private func historyRow(_ entry: HistoryEntry) -> some View {
        let expanded = model.expandedHistoryID == entry.id
        let (badgeText, tone) = badgeInfo(for: entry.title)
        let inOne = entry.input.replacingOccurrences(of: "\n", with: " ").prefix(42)
        let outOne = entry.output.replacingOccurrences(of: "\n", with: " ").prefix(52)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(Self.timeText(entry.createdAt))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(GlassTheme.inkSub)
                    .frame(width: 95, alignment: .leading)

                SettingsPillBadge(text: badgeText, tone: tone)
                    .frame(width: 96, alignment: .leading)

                Button {
                    model.expandedHistoryID = expanded ? nil : entry.id
                } label: {
                    Text("「\(inOne)」 → \(outOne)")
                        .font(.system(size: 12.5))
                        .foregroundStyle(GlassTheme.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Text(entry.target)
                    .font(.system(size: 11.5))
                    .foregroundStyle(GlassTheme.inkSub)
                    .lineLimit(1)
                    .frame(width: 150, alignment: .leading)

                GlassActionButton(title: "复制") {
                    model.onCopyHistory?(entry.output)
                    model.message = "✓ 已复制该条输出结果"
                    model.isError = false
                }
                .frame(width: 68, alignment: .trailing)
            }

            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    Text("输入原文：\(entry.input.prefix(800))")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(GlassTheme.inkSub)
                    Text("模型输出：\(entry.output.prefix(1500))")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(GlassTheme.ink)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private static func timeText(_ date: Date) -> String {
        date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
}
