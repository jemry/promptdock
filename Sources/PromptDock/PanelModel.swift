import Foundation
import PromptDockCore

enum PanelMode: Equatable {
    /// ⌥Space：检索并粘贴 snippet。
    case prompts
    /// ⌥⇧Space：对选中文字执行 action。
    case actions(selection: String)
}

/// 顶栏内联输入条已移除（2026-12-03）：分组/分类的新建与重命名统一走 + 表单的两个 Tab。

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
    // MARK: 终端命令引擎（2026-12-09 收编）

    /// hydrate 后的完整命令目录（含速拷胶囊），由 AppDelegate 在加载/沉淀后装配。
    private(set) var commandItems: [CommandItem] = []
    /// 命令 id → 条目（含 AI 候选）：选中项 id 命中即为命令条目，↩ 走命令投递而非提示词粘贴。
    private(set) var commandsByID: [String: CommandItem] = [:]
    /// ⌘K AI 生成的候选命令：非空且处于候选态时列表只显示候选（选择阶段）。
    private(set) var aiCandidates: [CommandItem] = []
    var isGeneratingAI = false
    /// ⌘E 解释卡内容；nil = 未展开。sensitive 条目只显示本地注释。
    var explainCard: String?
    var isExplaining = false

    /// 当前选中的命令条目（常规目录或 AI 候选）。
    var selectedCommand: CommandItem? {
        guard let id = selected?.prompt.id else { return nil }
        return commandsByID[id]
    }

    /// 选中命令按参数默认值渲染后的实际文本（AI 候选与普通命令一致）。
    var selectedResolvedCommand: String? {
        guard let cmd = selectedCommand else { return nil }
        return CommandParameterParser.resolve(cmd.cmd, params: cmd.params, values: [:])
    }

    /// 装配命令目录：虚拟 Prompt 与真提示词一起进分组/检索管道（「终端命令」「服务器与凭据」自动成组）。
    func setCommandItems(_ items: [CommandItem]) {
        commandItems = items
        commandsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        aiCandidates = []
        if phase == .choosing { recompute() }
    }

    /// ⌘K 结果上屏：列表切换为 AI 候选（保持给出顺序），候选也进 commandsByID 走统一投递。
    func showAICandidates(_ items: [CommandItem]) {
        aiCandidates = items
        for item in items { commandsByID[item.id] = item }
        isGeneratingAI = false
        explainCard = nil
        recompute()
    }

    /// 只在内容真的变化时重排：输入框获得焦点时会把同样的值写回一次，无条件重排会冲掉外部入口的预选（2026-12-07 实测）。
    var query = "" { didSet { if query != oldValue { aiCandidates = []; recompute() } } }
    private(set) var results: [RankedPrompt] = []
    var selection = 0
    var notice: String?

    // MARK: 面板内表单与交互状态（原视图 @State，本机 CommandLineTools 无 SwiftUIMacros，统一收拢到模型层）

    /// 新增/编辑表单共用的输入状态。
    var addTitle = ""
    var addKeywords = ""
    var addContent = ""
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
        addTitle = ""; addKeywords = ""; addContent = ""; addError = nil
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

    /// 分组/分类下的条目数（tab 与 chips 的计数角标）。
    func count(inGroup group: String, category: String? = nil) -> Int {
        let wanted: PromptType = mode == .prompts ? .snippet : .action
        let visible = allPrompts.filter { $0.type == wanted }
        if group == PromptGroups.favoritesName {
            return PromptGroups.filterFavorites(visible, ids: favorites).count
        }
        return PromptGroups.filter(visible, group: group, category: category).count
    }

    /// 指定分组的分类列表（含声明空分类）：条目右键「移动到」与表单分类下拉共用。
    func categories(inGroup group: String) -> [String] {
        let wanted: PromptType = mode == .prompts ? .snippet : .action
        return PromptGroups.categories(of: allPrompts.filter { $0.type == wanted },
                                       group: group, declared: declaredCategories[group] ?? [])
    }

    func selectGroup(_ group: String) {
        guard group != activeGroup else { return }
        activeGroup = group
        activeCategory = nil
        aiCandidates = []      // 切组离开 AI 候选态
        recompute()
    }

    func selectCategory(_ category: String?) {
        guard category != activeCategory else { return }
        activeCategory = category
        recompute()
    }

    /// ⇥ 下一个分组（循环）。
    func cycleGroup() {
        guard let index = groupTabs.firstIndex(of: activeGroup) else { return }
        selectGroup(groupTabs[(index + 1) % groupTabs.count])
    }

    /// [ / ] 切换分类（nil=全部 参与循环）。
    func cycleCategory(_ delta: Int) {
        let options: [String?] = [nil] + groupCategories
        guard let index = options.firstIndex(where: { $0 == activeCategory }) else { return }
        selectCategory(options[(index + delta + options.count) % options.count])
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
                 commandItems: [CommandItem] = [], initialGroup: String? = nil) {
        self.mode = mode
        self.selectionSourceApp = selectionSourceApp
        // 命令条目转虚拟 Prompt 混入统一检索管道：「终端命令」「服务器与凭据」自动成组（spec 收编 2026-12-09）
        self.commandItems = commandItems
        self.commandsByID = Dictionary(uniqueKeysWithValues: commandItems.map { ($0.id, $0) })
        self.aiCandidates = []
        self.allPrompts = prompts + commandItems.map { $0.toVirtualPrompt() }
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
        resetSchedule()
        addingPrompt = false
        editingPrompt = nil
        pendingDelete = nil
        pendingCapture = nil
        activeGroup = initialGroup ?? PromptGroups.defaultName
        activeCategory = nil
        fallbackActive = false
        results = []        // 输入回退模式会保留已选动作，重开面板不能沿用上一次的选中项
        selection = 0
        query = ""          // 触发 recompute
        recompute()
        focusRequest += 1
    }

    func update(prompts: [Prompt]) {
        allPrompts = prompts
        recompute()
    }

    /// 外部入口指定了动作 id 时预选该条（spec 8.1，2026-12-04）：只选中不执行，↩ 才执行。
    func preselect(promptID: String) {
        guard let index = results.firstIndex(where: { $0.prompt.id == promptID }) else { return }
        selection = index
    }

    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        selection = min(max(selection + delta, 0), results.count - 1)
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

    private func recompute() {
        // ⌘K AI 候选态：列表只显示候选（保持模型给出的推荐顺序），输入或切组即退出
        if !aiCandidates.isEmpty, mode == .prompts, phase == .choosing {
            results = aiCandidates.enumerated().map { index, item in
                RankedPrompt(prompt: item.toVirtualPrompt(), score: Double(aiCandidates.count - index),
                             matchScore: 1, frecency: 0)
            }
            selection = 0
            return
        }
        let wanted: PromptType = mode == .prompts ? .snippet : .action
        let visible = allPrompts.filter { $0.type == wanted }
        fallbackActive = false

        guard mode == .prompts else {
            // 输入回退模式不过滤：输入框承载待处理内容，动作列表始终全量可选
            if isInputFallbackMode {
                // 列表不随输入变化，保留已选动作（菜单「新建日程…」预选后边打字边保持，spec 9.9）
                let keep = selected?.prompt.id
                results = Matcher.rank(prompts: visible, frecency: frecency, query: "")
                selection = keep.flatMap { id in results.firstIndex { $0.prompt.id == id } } ?? 0
            } else {
                results = Matcher.rank(prompts: visible, frecency: frecency, query: query)
                selection = 0
            }
            return
        }

        // 分组只在提示词面板生效：tab/分类随数据派生，热重载后当前组消失则纠回默认组
        groupTabs = PromptGroups.tabs(of: visible, favorites: favorites, declared: declaredGroups)
        if !groupTabs.contains(activeGroup) { activeGroup = PromptGroups.defaultName }
        groupCategories = PromptGroups.categories(of: visible, group: activeGroup,
                                                  declared: declaredCategories[activeGroup] ?? [])
        if let category = activeCategory, !groupCategories.contains(category) { activeCategory = nil }

        // 收藏 tab 跨分组混合显示；其余 tab 按组 + 分类过滤
        let scoped: [Prompt]
        if activeGroup == PromptGroups.favoritesName {
            scoped = PromptGroups.filterFavorites(visible, ids: favorites)
        } else {
            scoped = PromptGroups.filter(visible, group: activeGroup, category: activeCategory)
        }
        let ranked = Matcher.rank(prompts: scoped, frecency: frecency, query: query)
        if !query.isEmpty, ranked.isEmpty, hasGroups {
            // 范围兜底（spec 8.1）：当前组/分类零命中时退回该 type 全部条目，fallbackActive 提示
            results = Matcher.rank(prompts: visible, frecency: frecency, query: query)
            fallbackActive = !results.isEmpty
        } else {
            results = ranked
        }
        selection = 0
    }
}
