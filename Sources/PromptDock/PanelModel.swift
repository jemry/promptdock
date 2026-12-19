import AppKit
import Foundation
import PromptDockCore
import SwiftUI

enum PanelMode: Equatable {
    /// ⌥Space（无选区）/ ⌥C：检索命令与提示词。
    case prompts
    /// ⌥Space（有选区）/ ⌥⇧Space：对选中文字执行动作。
    case actions(selection: String)
}

/// 顶层工作域（分段胶囊导航）
enum PaletteDomain: String, CaseIterable, Equatable {
    case commands
    case actions
    case prompts

    /// Core 的 PanelPage 与本类型同 raw value（spec 16.3）。
    init(page: PanelPage) {
        self = PaletteDomain(rawValue: page.rawValue) ?? .prompts
    }
}

enum ActionPhase: Equatable {
    case choosing
    case running
    case done
    case failed(String)
}

/// 浏览器插件经 promptdock://capture 传入的待收藏内容（spec 8.1，2026-12-04）：
/// 面板顶部显示确认条，用户确认后才调模型并写入词汇表。
struct ExternalCapture: Equatable {
    var text: String
    var context: String
    var pageURL: String
    var title: String
}

/// + 按钮弹出的表单 Tab（spec 8.1，2026-12-03）。
enum FormTab: Equatable {
    case addPrompt
    case manageGroups
}

@MainActor
@Observable
final class PanelModel {
    // MARK: 宿主环境与顶层工作域

    var domain: PaletteDomain = .prompts
    /// 终端命令总开关（spec 16.2）：关闭时面板行为与引入前一致（无顶层页签、⇥ 切分组）。
    private(set) var commandsEnabled = false
    /// ⌘K 生成命令开关（spec 16.1）。
    private(set) var aiGenerateEnabled = false
    /// 无搜索词时的排序（spec 7.3）：manual 严格按设置页顺序，frecency 按使用频率。
    var emptyQueryOrder: EmptyQueryOrder = .manual
    /// 开启时的顶层页（spec 16.3）。
    static let visibleDomains: [PaletteDomain] = [.commands, .actions, .prompts]
    var hostAppName: String = "当前应用"
    var hostIsTerminal: Bool = false

    // MARK: 终端命令引擎

    private(set) var commandItems: [CommandItem] = []
    private(set) var commandsByID: [String: CommandItem] = [:]
    private(set) var sensitiveCommandIDs: Set<String> = []
    /// ⌘K 生成的候选：留在命令页、显示在列表顶部；修改搜索词或按 Esc 清除（spec 16.3）。
    private(set) var aiCandidates: [CommandItem] = []
    /// 本次面板会话中已手动「存入命令库」的候选，按钮显示为已存入。
    var savedAICandidateIDs: Set<String> = []
    var isGeneratingAI = false
    var explainCard: String?
    var isExplaining = false
    var commandParamValues: [String: String] = [:]
    var isEditingCommandParam = false
    /// 面板有焦点时是否按住了 ⌘（行号显示 ⌘1…⌘0 直选提示）。
    var commandKeyHeld = false
    /// 光标所在的参数框（由视图的焦点同步过来）；nil 表示不在参数框里。
    var editingParamName: String?
    /// 让视图把光标移到指定参数框：改 target 后递增 token（spec 16.3「参数填写」）。
    private(set) var paramFocusTarget: String?
    private(set) var paramFocusToken = 0

    func focusParam(_ name: String) {
        paramFocusTarget = name
        paramFocusToken += 1
    }

    /// 光标回到搜索框。
    func focusSearch() {
        focusRequest += 1
    }
    var revealSensitiveInPanel = false

    private(set) var commandSubcategories: [(name: String, count: Int)] = []
    var selectedCommandSubcat: String = "all"

    var showQuickAddCommand = false
    var quickCmdTitle = ""
    var quickCmdText = ""
    var quickCmdKeywords = ""

    private(set) var rowIndexByID: [String: Int] = [:]
    private(set) var scrollRequestToken = 0
    private(set) var scrollTargetID: String?
    private var lastSyncedSelectedID: String?
    private var suppressQueryDidSet = false
    /// 单次条目选中期间缓存的 UUID，保证预览稳定且与执行一致。
    private var variableSessionUUID = UUID().uuidString.lowercased()

    func makeVariableContext(for texts: [String], now: Date = Date(), includeClipboard: Bool = true) -> TemplateVariableContext {
        let clip: String? = (includeClipboard && texts.contains { TemplateVariables.referencesClipboard(in: $0) })
            ? NSPasteboard.general.string(forType: .string)
            : nil
        let uuid = variableSessionUUID
        return TemplateVariableContext.live(
            now: now,
            uuid: { uuid },
            clipboard: { clip },
            includeClipboard: includeClipboard
        )
    }

    var selectedCommand: CommandItem? {
        guard let id = selected?.prompt.id else { return nil }
        return commandsByID[id]
    }

    var selectedResolvedCommand: String? {
        guard let cmd = selectedCommand else { return nil }
        guard !cmd.sensitive else { return cmd.cmd }
        return CommandParameterParser.resolve(
            cmd.cmd,
            params: cmd.params,
            values: commandParamValues,
            context: makeVariableContext(for: [cmd.cmd])
        )
    }

    func resolveCommandForDelivery(_ cmd: CommandItem) -> String {
        guard !cmd.sensitive else { return cmd.cmd }
        return CommandParameterParser.resolve(
            cmd.cmd,
            params: cmd.params,
            values: commandParamValues,
            context: makeVariableContext(for: [cmd.cmd], now: Date())
        )
    }

    func resolveCommandForExplain(_ cmd: CommandItem) -> String {
        guard !cmd.sensitive else { return cmd.cmd }
        return CommandParameterParser.resolve(
            cmd.cmd,
            params: cmd.params,
            values: commandParamValues,
            context: makeVariableContext(for: [cmd.cmd], now: Date(), includeClipboard: false)
        )
    }

    func previewPromptContent(_ prompt: Prompt) -> String {
        guard !prompt.isScriptAction else { return prompt.content }
        return TemplateVariables.expandBuiltInsOnly(
            prompt.content,
            context: makeVariableContext(for: [prompt.content])
        )
    }

    func variableContextForPrompt(_ prompt: Prompt, now: Date = Date()) -> TemplateVariableContext {
        makeVariableContext(for: [prompt.content, prompt.system ?? ""], now: now)
    }

    func setCommandItems(_ items: [CommandItem]) {
        commandItems = items
        // 目录重新装配（例如候选刚存入命令库）时保留当前候选
        rebuildCommandIndex()
        sensitiveCommandIDs = Set(items.filter(\.sensitive).map(\.id))
        rebuildCommandSubcategories()
        if phase == .choosing { recompute() }
    }

    func showAICandidates(_ items: [CommandItem]) {
        aiCandidates = items
        rebuildCommandIndex()
        isGeneratingAI = false
        isThinking = false
        explainCard = nil
        recompute()
    }

    /// 清除候选；返回是否真的清除了（Esc 先清候选，再按一次才关面板）。
    @discardableResult
    func clearAICandidates() -> Bool {
        guard !aiCandidates.isEmpty else { return false }
        aiCandidates = []
        rebuildCommandIndex()
        recompute()
        return true
    }

    var aiCandidateIDs: Set<String> { Set(aiCandidates.map(\.id)) }

    private func rebuildCommandIndex() {
        var map = Dictionary(uniqueKeysWithValues: commandItems.map { ($0.id, $0) })
        for item in aiCandidates { map[item.id] = item }
        commandsByID = map
    }

    var snippetPromptCount: Int {
        allPrompts.filter { $0.type == .snippet && commandsByID[$0.id] == nil }.count
    }

    var actionPromptCount: Int {
        allPrompts.filter { $0.type == .action }.count
    }

    func switchDomain(_ target: PaletteDomain) {
        guard domain != target else { return }
        domain = target
        explainCard = nil
        isExplaining = false
        showQuickAddCommand = false
        switch target {
        case .actions:
            if case .prompts = mode { mode = .actions(selection: "") }
        case .commands, .prompts:
            if case .actions = mode { mode = .prompts }
        }
        recompute()
    }

    func selectCommandSubcat(_ subcat: String) {
        guard selectedCommandSubcat != subcat else { return }
        selectedCommandSubcat = subcat
        recompute()
    }

    /// 只在内容真的变化时重排：输入框获得焦点时会把同样的值写回一次，无条件重排会冲掉外部入口的预选（2026-12-07 实测）。
    var query = "" {
        didSet {
            guard !suppressQueryDidSet, query != oldValue else { return }
            if !aiCandidates.isEmpty {
                aiCandidates = []
                rebuildCommandIndex()
            }
            recompute()
        }
    }
    private(set) var results: [RankedPrompt] = []
    var selection = 0 {
        didSet { syncSelectedCommandState() }
    }
    var notice: String?

    // MARK: 面板内表单与交互状态（原视图 @State，本机 CommandLineTools 无 SwiftUIMacros，统一收拢到模型层）

    /// 新增/编辑表单共用的输入状态。
    var addTitle = ""
    var addKeywords = ""
    var addContent = ""
    var addContentSelection: TextSelection? = nil
    /// 分组选择："" = 常用；其余为已有分组（新建走「新增分组」Tab，2026-12-03）。
    var addGroup = ""
    /// 分类选择："" = 不分类；其余为已有分类（只能选）。
    var addCategory = ""
    var addError: String?
    var generatingKeywords = false
    /// 关键词生成请求的序号：表单关闭或重开后递增，迟到的旧结果不回填。
    var keywordRequest = 0
    /// 上一次行点击（时间、条目 id），用于自定义双击检测（单击立即选中不延迟）。
    var lastRowClick: (date: Date, id: String)?
    /// 鼠标悬停的行：悬停用中性浅底，与键盘选中态区分开。
    var hoveredID: String?
    /// 分组管理 Tab 里展开的分组。
    var expandedGroups: Set<String> = []
    /// 正在重命名的分组/分类（行内输入框）。
    var renamingGroup: String?
    var renamingCategory: (group: String, category: String)?
    var renameText = ""
    /// 「新增分组」Tab 底部的新建输入框。
    var newGroupName = ""
    /// 正在新建分类的分组与其输入框内容（2026-12-03）。
    var newCategoryInGroup: String?
    var newCategoryName = ""

    /// 清空表单的所有状态（保存/取消/关闭表单时调用）。
    func clearFormState() {
        addTitle = ""; addKeywords = ""; addContent = ""; addContentSelection = nil; addError = nil
        addGroup = ""; addCategory = ""
        renamingGroup = nil; renamingCategory = nil; renameText = ""
        newGroupName = ""; newCategoryInGroup = nil; newCategoryName = ""
        generatingKeywords = false
        keywordRequest += 1
    }
    /// 每次面板显示时递增，触发搜索框重新获得焦点。
    private(set) var focusRequest = 0
    /// 面板内嵌「新增提示词」表单（spec 8.1）：true 时主区域切换为表单。
    var addingPrompt = false
    /// 表单内 Tab：新增提示词 / 分组管理（spec 8.1，2026-12-03）。
    var formTab: FormTab = .addPrompt
    /// 面板内嵌「编辑提示词」表单（spec 8.1）：非 nil 时主区域切换为表单并回填该条目。
    var editingPrompt: Prompt?

    /// 右键「删除」后等待确认的条目（spec 8.1）：非 nil 时面板顶部显示确认条。
    /// 不用 NSAlert / SwiftUI alert：弹窗会让面板失去焦点而自动关闭。
    var pendingDelete: Prompt?

    /// 外部入口待确认的收藏（spec 8.1，2026-12-04）：非 nil 时面板顶部显示确认条，↩ 确认、Esc 取消。
    var pendingCapture: ExternalCapture?

    /// 新增或编辑表单任一激活时为 true：按键路由按表单模式处理。
    var isFormActive: Bool { addingPrompt || editingPrompt != nil }

    /// 关闭表单回到列表（Esc / 取消按钮共用）。
    func dismissForm() {
        addingPrompt = false
        editingPrompt = nil
        formTab = .addPrompt
    }

    private(set) var mode: PanelMode = .prompts
    /// 选区来自哪个应用（spec 9.2）：顶部栏显示「来自 X」，帮助识别误判。
    private(set) var selectionSourceApp: String?
    var phase: ActionPhase = .choosing
    var output = ""
    private(set) var activePrompt: Prompt?
    /// 本次执行发给模型的输入文本（选区或剪贴板），收藏词汇表时取它做原文。
    private(set) var activeInput = ""
    private(set) var activeOutputMode: OutputMode = .replace
    /// 当前调用的「服务 · 模型」，显示在结果面板标题栏。
    private(set) var activeTargetLabel = ""
    /// 模型正在思考、尚未输出正文。
    var isThinking = false
    /// ⌥Space 面板内通过 ✨ 直接跑模型的条目（spec 8.1）：非 nil 时面板处于结果阶段。
    private(set) var runningPrompt: Prompt?
    /// 系统语音合成状态（spec 8.1）：🔊 按钮据此切换为 ⏹。
    var isSpeaking = false
    /// 当前朗读文本的音标与释义（spec 9.4）：模型异步返回，标在 🔊 左侧；换朗读/返回/重开面板时清空。
    var phonetic: PhoneticInfo?
    /// 本次结果是否已收藏到词汇表（spec 9.4）：⭐ 据此变实心。
    var favorited = false
    /// 收藏进行中（模型提炼词条正文）：⭐ 转进度圈，防连点。
    var favoriting = false
    /// 剪贴板是否可 ✨ 直接跑模型：面板打开时读取一次；空剪贴板下 ✨ 禁用（点错不弹警告）。
    var clipboardHasText = false
    /// 收藏条目的 id 集合（spec 8.1，2026-12-03）：AppDelegate 在每次 show 时从 FavoritesStore 同步，
    /// ⭐/⌘D 切换后由 AppDelegate 写盘并回写此集合。
    var favorites: Set<String> = []
    /// 声明式空分组（DeclaredGroupsStore）：与派生分组合并进 tab 栏（2026-12-03）。
    private(set) var declaredGroups: [String] = []
    /// 声明式空分类（DeclaredCategoriesStore，组名 → 分类）：与派生分类合并（2026-12-03）。
    private(set) var declaredCategories: [String: [String]] = [:]

    // MARK: 日程确认卡（spec 9.9）

    /// 模型解析出的草稿：非 nil 且 phase == .done 时显示确认卡。
    var scheduleDraft: ScheduleDraft?
    /// 当前类型可写的日历 / 清单（未授权时为空，只显示「系统默认」）。
    var scheduleOptions: [ScheduleCalendarOption] = []
    /// 选中的日历 id；"" = 系统默认。
    var scheduleCalendarID = ""
    /// 系统默认日历名（已授权时显示在「系统默认」后面）。
    var scheduleDefaultTitle: String?
    /// 日程提前提醒分钟数（ScheduleSettings.noAlert = 不提醒）。
    var scheduleAlert = 15
    /// 已写入：卡片只读，⌘Z 撤销。
    var scheduleSaved: SavedSchedule?
    /// settings.schedule.default_duration：全天开关切回定时时用。
    var scheduleDurationMinutes = 60
    /// 写入或申请权限中：防重复提交。
    var scheduleBusy = false

    /// 确认卡阶段（含已写入）。
    var isScheduleCard: Bool { activeOutputMode == .schedule && phase == .done && scheduleDraft != nil }

    private func resetSchedule() {
        scheduleDraft = nil
        scheduleOptions = []
        scheduleCalendarID = ""
        scheduleDefaultTitle = nil
        scheduleSaved = nil
        scheduleBusy = false
    }

    /// 声明分组变化后刷新 tab（新增/重命名/删除空分组）。
    func updateDeclaredGroups(_ groups: [String]) {
        declaredGroups = groups
        recompute()
    }

    /// 声明数据整体刷新（一次批量操作同时动组和分类时用，避免 recompute 两次）。
    func updateDeclared(groups: [String]?, categories: [String: [String]]?) {
        if let groups { declaredGroups = groups }
        if let categories { declaredCategories = categories }
        recompute()
    }

    // MARK: 分组与分类（spec 8.1，2026-12-03）

    /// 顶部 tab（首现顺序，「常用」打头）；无分组条目时只有默认组，UI 以 hasGroups 隐藏分组栏。
    private(set) var groupTabs: [String] = []
    /// 当前分组的分类列表（首现顺序）；「常用」组与无分类的分组为空。
    private(set) var groupCategories: [String] = []
    /// 当前分组。热重载后组可能消失，recompute 里会纠回默认组。
    private(set) var activeGroup = PromptGroups.defaultName
    /// 当前分类；nil = 该组全部。
    private(set) var activeCategory: String?
    /// 当前范围零命中且有关键词：兜底显示该 type 全部条目的匹配，列表上方提示。
    private(set) var fallbackActive = false

    /// 是否显示分组栏：存在至少一个显式分组。
    var hasGroups: Bool { groupTabs.count > 1 }


    func count(inGroup group: String, category: String? = nil) -> Int {
        let visible = allPrompts.filter { $0.type == .snippet && commandsByID[$0.id] == nil }
        if group == PromptGroups.favoritesName {
            return PromptGroups.filterFavorites(visible, ids: favorites).count
        }
        return PromptGroups.filter(visible, group: group, category: category).count
    }

    func categories(inGroup group: String) -> [String] {
        let visible = allPrompts.filter { $0.type == .snippet && commandsByID[$0.id] == nil }
        return PromptGroups.categories(of: visible, group: group, declared: declaredCategories[group] ?? [])
    }

    func selectGroup(_ group: String) {
        guard group != activeGroup else { return }
        activeGroup = group
        activeCategory = nil
        recompute()
    }

    func selectCategory(_ category: String?) {
        guard category != activeCategory else { return }
        activeCategory = category
        recompute()
    }

    /// ⇥ 在四大顶层工作域间循环切换
    /// ⇥：命令功能关闭时切到下一个分组（spec 8.1）；开启时在顶层页间循环，动作面板带选区时不切（spec 16.3）。
    /// ⇥ / ⇧⇥：关闭命令功能时只向前切分组（⇧⇥ 与 ⇥ 相同，与引入前一致）；开启时在顶层页之间前后切换。
    func cycleGroup(step: Int = 1) {
        guard commandsEnabled else {
            guard let index = groupTabs.firstIndex(of: activeGroup) else { return }
            selectGroup(groupTabs[(index + 1) % groupTabs.count])
            return
        }
        if case .actions(let selection) = mode, !selection.isEmpty { return }
        let all = Self.visibleDomains
        let idx = all.firstIndex(of: domain) ?? 0
        switchDomain(all[((idx + step) % all.count + all.count) % all.count])
    }

    /// [ / ] 在当前工作域的第二层分类胶囊间循环切换
    func cycleCategory(_ delta: Int) {
        if domain == .commands {
            let cats = commandSubcategories.map(\.name)
            guard cats.count > 1, let idx = cats.firstIndex(of: selectedCommandSubcat) else { return }
            selectCommandSubcat(cats[(idx + delta + cats.count) % cats.count])
        } else if domain == .prompts {
            // 与 spec 8.1 一致：只在分类间循环（「全部」参与循环）
            let options: [String?] = [nil] + groupCategories
            guard !groupCategories.isEmpty,
                  let index = options.firstIndex(where: { $0 == activeCategory }) else { return }
            selectCategory(options[(index + delta + options.count) % options.count])
        }
    }

    private var allPrompts: [Prompt] = []
    private var frecency: [String: Double] = [:]

    var selected: RankedPrompt? {
        results.indices.contains(selection) ? results[selection] : nil
    }

    var selectionText: String {
        if case .actions(let text) = mode {
            // 无选区输入回退（spec 8.1）：读取不到选区时，搜索框输入的内容就是待处理文本
            return text.isEmpty ? query : text
        }
        return ""
    }

    /// 动作面板无选区（未选中/读取失败）时的输入回退模式：输入框输入待处理内容，
    /// 列表不过滤保持全量（输入的是问题不是搜索词），回车把输入文本当选区执行。
    var isInputFallbackMode: Bool {
        if case .actions(let text) = mode { return text.isEmpty }
        return false
    }

    /// 顶部栏 ✕（spec 9.2）：选区是误判时丢弃，切到输入模式。输入框里原本是搜索词，一并清空。
    func discardSelection() {
        guard case .actions(let text) = mode, !text.isEmpty, phase == .choosing else { return }
        mode = .actions(selection: "")
        selectionSourceApp = nil
        phonetic = nil
        query = ""          // didSet 触发 recompute：输入模式下列表全量
        recompute()         // query 本来就为空时 didSet 不改变结果，这里显式刷新一次
        focusRequest += 1
    }


    func prepare(mode: PanelMode, prompts: [Prompt], frecency: [String: Double], notice: String?,
                 selectionSourceApp: String? = nil, favorites: Set<String> = [],
                 declaredGroups: [String] = [], declaredCategories: [String: [String]] = [:],
                 commandItems: [CommandItem] = [], initialGroup: String? = nil,
                 commandsEnabled: Bool = false, aiGenerateEnabled: Bool = false,
                 defaultPage: PanelPage? = nil) {
        self.mode = mode
        self.commandsEnabled = commandsEnabled
        self.aiGenerateEnabled = commandsEnabled && aiGenerateEnabled
        self.selectionSourceApp = selectionSourceApp
        self.commandItems = commandItems
        self.commandsByID = Dictionary(uniqueKeysWithValues: commandItems.map { ($0.id, $0) })
        self.sensitiveCommandIDs = Set(commandItems.filter(\.sensitive).map(\.id))
        self.aiCandidates = []
        self.savedAICandidateIDs = []
        self.allPrompts = prompts
        self.frecency = frecency
        self.notice = notice
        self.favorites = favorites
        self.declaredGroups = declaredGroups
        self.declaredCategories = declaredCategories
        phase = .choosing
        output = ""
        activePrompt = nil
        runningPrompt = nil
        phonetic = nil
        favorited = false
        favoriting = false
        activeInput = ""
        explainCard = nil
        isExplaining = false
        isGeneratingAI = false
        revealSensitiveInPanel = false
        isEditingCommandParam = false
        showQuickAddCommand = false
        quickCmdTitle = ""
        quickCmdText = ""
        quickCmdKeywords = ""
        hoveredID = nil
        lastRowClick = nil
        lastSyncedSelectedID = nil
        variableSessionUUID = UUID().uuidString.lowercased()
        resetSchedule()
        addingPrompt = false
        editingPrompt = nil
        pendingDelete = nil
        pendingCapture = nil
        fallbackActive = false
        results = []        // 输入回退模式会保留已选动作，重开面板不能沿用上一次的选中项
        selection = 0

        switch mode {
        case .actions:
            self.domain = .actions
        case .prompts:
            if let g = initialGroup {
                if g == PromptGroups.commandsGroupName {
                    self.domain = .commands
                    self.selectedCommandSubcat = "all"
                } else if g == PromptGroups.credentialsGroupName {
                    self.domain = .commands
                    self.selectedCommandSubcat = PromptGroups.credentialsGroupName
                } else {
                    self.domain = .prompts
                    self.activeGroup = g
                    self.activeCategory = nil
                }
            } else {
                // 普通打开（spec 16.3）：落在设置指定的默认页，未配置或不可用时回落提示词库
                let landing = PaletteDomain(page: PanelSettings(defaultPage: defaultPage).resolvedDefaultPage(commandsEnabled: commandsEnabled))
                self.domain = landing
                switch landing {
                case .prompts:
                    self.activeGroup = PromptGroups.defaultName
                    self.activeCategory = nil
                case .commands:
                    self.selectedCommandSubcat = "all"
                case .actions:
                    // 注意：prepare 开头已把局部 mode 赋给 self.mode，这里必须改属性（对齐 switchDomain 语义）
                    if case .prompts = mode { self.mode = .actions(selection: "") }
                }
            }
        }

        suppressQueryDidSet = true
        self.query = ""
        suppressQueryDidSet = false
        rebuildCommandSubcategories()
        recompute()
        focusRequest += 1
    }

    func update(prompts: [Prompt]) {
        allPrompts = prompts
        recompute()
    }

    /// 外部入口指定了动作 id 时预选该条（spec 8.1，2026-12-04）：只选中不执行，↩ 才执行。
    func preselect(promptID: String) {
        if allPrompts.contains(where: { $0.id == promptID && $0.type == .snippet }) {
            domain = .prompts
            recompute()
        }
        guard let index = results.firstIndex(where: { $0.prompt.id == promptID }) else { return }
        selection = index
        requestScroll(to: promptID)
    }

    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        selection = min(max(selection + delta, 0), results.count - 1)
        if let id = selected?.prompt.id {
            requestScroll(to: id)
        }
    }

    func selectByID(_ id: String) {
        guard let idx = results.firstIndex(where: { $0.prompt.id == id }) else { return }
        selection = idx
    }

    func refreshAfterFavoriteToggle() {
        rebuildCommandSubcategories()
        recompute()
    }

    func beginAction(_ prompt: Prompt, input: String, output mode: OutputMode, targetLabel: String) {
        activePrompt = prompt
        activeInput = input
        activeOutputMode = mode
        activeTargetLabel = targetLabel
        isThinking = false
        output = ""
        phonetic = nil
        favorited = false
        favoriting = false
        resetSchedule()
        phase = .running
    }

    /// ⌥Space 面板内 ✨ 直接跑模型（spec 8.1）：输入为剪贴板文本，结果只显示不覆盖，↩ 复制。
    func beginPromptRun(_ prompt: Prompt, input: String, targetLabel: String) {
        runningPrompt = prompt
        beginAction(prompt, input: input, output: .show, targetLabel: targetLabel)
    }

    /// 结果页返回动作列表（spec 9.4）：不关面板，清空本次结果，焦点回搜索框，选区保留可重跑。
    func backToChoosing() {
        phase = .choosing
        output = ""
        isThinking = false
        activePrompt = nil
        runningPrompt = nil
        phonetic = nil
        favorited = false
        favoriting = false
        activeInput = ""
        resetSchedule()
        notice = nil
        query = ""          // 触发 recompute，列表回到完整动作列表
        focusRequest += 1
    }

    private func requestScroll(to targetID: String) {
        scrollTargetID = targetID
        scrollRequestToken += 1
    }

    private func syncSelectedCommandState() {
        let currentID = selected?.prompt.id
        guard currentID != lastSyncedSelectedID else { return }
        lastSyncedSelectedID = currentID
        variableSessionUUID = UUID().uuidString.lowercased()
        explainCard = nil
        isExplaining = false
        revealSensitiveInPanel = false
        if let id = currentID, let cmd = commandsByID[id], !cmd.params.isEmpty {
            commandParamValues = Dictionary(uniqueKeysWithValues: cmd.params.map { ($0.name, $0.defaultValue) })
        } else {
            commandParamValues = [:]
        }
    }

    private func rebuildCommandSubcategories() {
        var counts: [String: Int] = [:]
        var favCnt = 0
        var freqCnt = 0
        for it in commandItems {
            counts[it.category, default: 0] += 1
            if favorites.contains(it.id) { favCnt += 1 }
            if (frecency[it.id] ?? 0) > 0 { freqCnt += 1 }
        }
        var out: [(String, Int)] = [("all", commandItems.count)]
        if favCnt > 0 { out.append(("⭐ 收藏", favCnt)) }
        if freqCnt > 0 { out.append(("🔥 常用", freqCnt)) }
        let preferredOrder = [PromptGroups.credentialsGroupName]
        for k in preferredOrder {
            if let c = counts.removeValue(forKey: k), c > 0 {
                out.append((k, c))
            }
        }
        for k in counts.keys.sorted() {
            if let c = counts[k], c > 0 {
                out.append((k, c))
            }
        }
        commandSubcategories = out
        if !out.contains(where: { $0.0 == selectedCommandSubcat }) {
            selectedCommandSubcat = "all"
        }
    }

    private func refreshRowIndices() {
        var map: [String: Int] = [:]
        for (idx, item) in results.enumerated() {
            map[item.prompt.id] = idx + 1
        }
        rowIndexByID = map
    }

    private func recompute() {
        fallbackActive = false

        switch domain {
        case .actions:
            let preserve = emptyQueryOrder == .manual
            let actions = allPrompts.filter { $0.type == .action }
            // 只有「空查询 + 按设置页顺序」才需要对齐分节：有查询或按频率时排序比较器是全序，输入顺序不影响结果
            let visible = preserve && (isInputFallbackMode || Matcher.isEmptyQuery(query))
                ? PromptGroups.alignedWithSections(actions) : actions
            if isInputFallbackMode {
                let keep = selected?.prompt.id
                results = Matcher.rank(prompts: visible, frecency: frecency, query: "", preserveOrderWhenEmpty: preserve)
                refreshRowIndices()
                selection = keep.flatMap { id in results.firstIndex { $0.prompt.id == id } } ?? 0
                syncSelectedCommandState()
            } else {
                results = Matcher.rank(prompts: visible, frecency: frecency, query: query, preserveOrderWhenEmpty: preserve)
                refreshRowIndices()
                selection = 0
                syncSelectedCommandState()
                requestScroll(to: "__LIST_TOP__")
            }

        case .commands:
            let filteredCmds: [CommandItem]
            switch selectedCommandSubcat {
            case "all":
                filteredCmds = commandItems
            case "⭐ 收藏":
                filteredCmds = commandItems.filter { favorites.contains($0.id) }
            case "🔥 常用":
                filteredCmds = commandItems.filter { (frecency[$0.id] ?? 0) > 0 }
            default:
                filteredCmds = commandItems.filter { $0.category == selectedCommandSubcat }
            }
            let virtualPrompts = filteredCmds.map { $0.toVirtualPrompt() }
            // 「🔥 常用」芯片始终按频率；其余按设置（spec 7.3）
            let useFrecencyOnEmpty = selectedCommandSubcat == "🔥 常用" || emptyQueryOrder == .frecency
            var ranked = Matcher.rank(
                prompts: virtualPrompts,
                frecency: frecency,
                query: query,
                skipContentIDs: sensitiveCommandIDs,
                preserveOrderWhenEmpty: !useFrecencyOnEmpty
            )

            if !query.isEmpty && ranked.isEmpty {
                if selectedCommandSubcat != "all" {
                    let allCmdVirtual = commandItems.map { $0.toVirtualPrompt() }
                    ranked = Matcher.rank(prompts: allCmdVirtual, frecency: frecency, query: query, skipContentIDs: sensitiveCommandIDs)
                }
                if ranked.isEmpty {
                    let snippets = allPrompts.filter { $0.type == .snippet }
                    ranked = Matcher.rank(prompts: snippets, frecency: frecency, query: query)
                }
                fallbackActive = !ranked.isEmpty
            }
            // ⌘K 候选排在本地命中的前面
            let candidates = aiCandidates.enumerated().map { index, item in
                RankedPrompt(prompt: item.toVirtualPrompt(), score: Double(aiCandidates.count - index),
                             matchScore: 1, frecency: 0)
            }
            results = candidates + ranked
            refreshRowIndices()
            selection = 0
            syncSelectedCommandState()
            requestScroll(to: "__LIST_TOP__")

        case .prompts:
            let preserve = emptyQueryOrder == .manual
            let snippets = allPrompts.filter { $0.type == .snippet }
            // 对齐分节不改变分组 tab 与分类顺序（都按首现），只在需要保序时做
            let visible = preserve && Matcher.isEmptyQuery(query)
                ? PromptGroups.alignedWithSections(snippets, declared: declaredGroups) : snippets
            groupTabs = PromptGroups.tabs(of: visible, favorites: favorites, declared: declaredGroups)
            if !groupTabs.contains(activeGroup) { activeGroup = PromptGroups.defaultName }
            groupCategories = PromptGroups.categories(of: visible, group: activeGroup,
                                                      declared: declaredCategories[activeGroup] ?? [])
            if let category = activeCategory, !groupCategories.contains(category) { activeCategory = nil }

            let scoped: [Prompt]
            if activeGroup == PromptGroups.favoritesName {
                scoped = PromptGroups.filterFavorites(visible, ids: favorites)
            } else {
                scoped = PromptGroups.filter(visible, group: activeGroup, category: activeCategory)
            }
            let ranked = Matcher.rank(prompts: scoped, frecency: frecency, query: query, preserveOrderWhenEmpty: preserve)
            if !query.isEmpty, ranked.isEmpty, hasGroups {
                results = Matcher.rank(prompts: visible, frecency: frecency, query: query)
                fallbackActive = !results.isEmpty
            } else {
                results = ranked
            }
            refreshRowIndices()
            selection = 0
            syncSelectedCommandState()
            requestScroll(to: "__LIST_TOP__")
        }
    }
}
