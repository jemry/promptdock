import PromptDockCore
import AppKit
import ApplicationServices
import SwiftUI

extension Color {
    static let dockAccent = GlassTheme.emerald
}
extension NSColor {
    static let dockAccent = GlassTheme.nsEmerald
}

struct PromptPanelView: View {
    @Bindable var model: PanelModel
    var onActivate: (PanelCommand) -> Void
    var onAddPrompt: (String, [String], String, String?, String?) -> String? = { _, _, _, _, _ in nil }
    var onUpdatePrompt: (Prompt, String, [String], String, String?, String?) -> String? = { _, _, _, _, _, _ in nil }
    var onDeletePrompt: (String) -> String? = { _ in nil }
    var onRunPrompt: (Prompt) -> Void = { _ in }
    var onToggleFavorite: (String) -> Void = { _ in }
    var onBatchEdit: (PromptBatchEdit) -> String? = { _ in nil }
    var onCreateGroup: (String) -> String? = { _ in nil }
    var onCreateCategory: (String, String) -> String? = { _, _ in nil }
    var onGenerateKeywords: (String, @escaping ([String]) -> Void) -> Void = { _, _ in }
    var onBack: () -> Void = {}
    var onToggleSpeech: (String) -> Void = { _ in }
    var onDiscardSelection: () -> Void = {}
    var onFavorite: (String, String, PhoneticInfo?, @escaping (FavoriteResult) -> Void) -> Void = { _, _, _, _ in }
    var onConfirmCapture: (ExternalCapture) -> Void = { _ in }
    var onArchiveToNote: () -> Void = {}
    var onSaveAICandidate: (CommandItem) -> Void = { _ in }
    var onAddAction: () -> Void = {}
    var onQuickAddCommand: (String, String, String) -> String? = { _, _, _ in nil }
    var onToggleScheduleKind: () -> Void = {}
    var onConfirmSchedule: () -> Void = {}
    var onUndoSchedule: () -> Void = {}

    @FocusState private var searchFocused: Bool
    @FocusState private var addTitleFocused: Bool
    @FocusState private var addContentFocused: Bool
    @FocusState private var focusedParamName: String?

    private var isActionMode: Bool { model.domain == .actions }
    /// 宿主提示条只在命令页显示；动作页显示选区；提示词页只在有提示时显示（spec 16.3）。
    private var showsStatusCapsule: Bool {
        model.domain == .actions || model.domain == .commands || model.notice != nil
    }
    private var showsResult: Bool {
        (model.mode != .prompts || model.runningPrompt != nil) && model.phase != .choosing
    }
    private var isEditing: Bool { model.editingPrompt != nil }
    private var isScheduleResult: Bool { showsResult && model.activeOutputMode == .schedule }

    var body: some View {
        VStack(spacing: 0) {
            if showsResult {
                resultHeader
            } else if model.isFormActive {
                formHeader
            } else {
                topSearchRow
                if showsStatusCapsule { statusCapsuleRow }
                if model.commandsEnabled { domainSegmentedRow }
                subcategoryRow
            }

            if let pending = model.pendingDelete, !model.isFormActive, !showsResult {
                deleteConfirmBar(pending)
            }
            if let capture = model.pendingCapture, !model.isFormActive, !showsResult {
                captureConfirmBar(capture)
            }
            if model.fallbackActive && !showsResult && !model.isFormActive {
                fallbackBar
            }

            Rectangle().fill(GlassTheme.divider).frame(height: 1)

            if model.isScheduleCard {
                ScheduleCardView(model: model, onToggleKind: onToggleScheduleKind,
                                 onConfirm: onConfirmSchedule, onUndo: onUndoSchedule)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if showsResult {
                resultBody
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.isFormActive {
                promptForm
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                mainSplitArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if model.showQuickAddCommand && !showsResult && !model.isFormActive {
                Rectangle().fill(GlassTheme.divider).frame(height: 1)
                quickAddCommandDrawer
            }

            Rectangle().fill(GlassTheme.divider).frame(height: 1)
            footerBar
        }
        .frame(width: 780, height: 500)
        .background(
            ZStack {
                FrostedPopoverBackground()
                Color.white.opacity(0.28)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.76), lineWidth: 1)
        )
        .environment(\.colorScheme, .light)
        .tint(GlassTheme.emerald)
        .onChange(of: model.focusRequest) {
            searchFocused = true
        }
        .onAppear { searchFocused = true }
        // 打开表单时标题框获得焦点，关闭后回到搜索框（与 main 一致）；关闭时清空输入，下次打开是全新状态
        .onChange(of: model.addingPrompt) {
            model.keywordRequest += 1; model.generatingKeywords = false; formFocusChanged()
            if !model.addingPrompt && model.editingPrompt == nil { model.clearFormState() }
        }
        .onChange(of: model.editingPrompt) {
            model.keywordRequest += 1; model.generatingKeywords = false; formFocusChanged()
            if model.editingPrompt == nil && !model.addingPrompt { model.clearFormState() }
        }
    }

    private func formFocusChanged() {
        if model.isFormActive {
            addTitleFocused = true
        } else {
            searchFocused = true
        }
    }

    // MARK: - 1. 顶部 22pt 无框大字搜索栏

    private var topSearchRow: some View {
        // 粘贴多行内容（输入回退模式下常见）时单行输入框会把文字垂直居中挤压、首行被裁掉：
        // 改为纵向可增长，最多 5 行后内部滚动；图标与清除按钮对齐首行
        HStack(alignment: .firstTextBaseline, spacing: 11) {
            Image(systemName: model.isGeneratingAI ? "sparkles" : "magnifyingglass")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(model.isGeneratingAI ? GlassTheme.emerald : Color.black.opacity(0.42))

            TextField(placeholderText, text: $model.query, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(GlassTheme.ink)
                .focused($searchFocused)
                .onSubmit {
                    // 无结果时按 ↩ 不外发（spec 16.6）
                    onActivate(.paste)
                }

            if model.isGeneratingAI {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.small)
                    Text("AI 生成中…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(GlassTheme.emeraldDark)
                }
            } else if !model.query.isEmpty {
                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.black.opacity(0.32))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    private var placeholderText: String {
        switch model.domain {
        case .commands:
            return model.aiGenerateEnabled
                ? "搜索命令、服务器 IP、拼音首字母，或描述需求后按 ⌘K 生成…"
                : "搜索终端命令、服务器 IP、口语词、拼音首字母…"
        case .actions:
            return model.isInputFallbackMode
                ? "直接输入要翻译 / 解释 / 总结 / 记日程的内容，按 ↩ 执行…"
                : "筛选要对选中文本执行的动作（解释 / 翻译 / 总结 / 收藏）…"
        case .prompts:
            return "搜索提示词标题、关键词或拼音首字母…"
        }
    }

    // MARK: - 2. 宿主与选区感知轻胶囊

    private var statusCapsuleRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 7, height: 7)
                Text(statusBannerText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.notice != nil ? GlassTheme.emeraldDark : Color.black.opacity(0.72))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if model.domain == .actions, !model.isInputFallbackMode {
                    Button { onDiscardSelection() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.black.opacity(0.38))
                    }
                    .buttonStyle(.plain)
                    .help("丢弃捕获选区，改为直接输入内容")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(
                model.notice != nil ? GlassTheme.emerald.opacity(0.12) : Color.black.opacity(0.055),
                in: Capsule()
            )

            Spacer()

            if model.domain == .actions, !model.selectionText.isEmpty {
                phoneticText
                speechButton(text: model.selectionText, help: model.isSpeaking ? "停止朗读" : "朗读选中文本")
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 8)
    }

    private var statusDotColor: Color {
        if model.notice != nil { return GlassTheme.emerald }
        if model.domain == .actions { return Color(red: 0.557, green: 0.306, blue: 0.776) }
        if !AXIsProcessTrusted() { return Color.orange }
        return GlassTheme.emerald
    }

    private var statusBannerText: String {
        if let notice = model.notice, !notice.isEmpty {
            return notice
        }
        if model.domain == .actions {
            if model.isInputFallbackMode {
                return "当前无选中文本：在上方输入待处理内容后选择右侧动作按 ↩ 执行"
            }
            let oneLine = model.selectionText.replacingOccurrences(of: "\n", with: " ⏎ ")
            let src = model.selectionSourceApp.map { " · 来自 \($0)" } ?? ""
            return "已捕获选中文本 (\(model.selectionText.count) 字\(src))：\(oneLine)"
        }
        if !AXIsProcessTrusted() {
            return "ⓘ 未授予辅助功能权限：按 ↩ 将自动复制内容到剪贴板"
        }
        if model.hostIsTerminal {
            return "当前宿主 \(model.hostAppName)：↩ 粘贴到命令行（只填不自动执行）· ⌘↩ 复制 · ⌘E 解释"
        }
        return "当前宿主 \(model.hostAppName)：↩ 复制或上屏 · ⇧↩ 送入终端 · ⌘E 解释"
    }

    // MARK: - 3. 第一层四大工作域立体纯白分段胶囊槽

    private var domainSegmentedRow: some View {
        HStack {
            HStack(spacing: 3) {
                domainPill(.commands, label: ">_ 终端命令", count: model.commandItems.count)
                domainPill(.actions, label: "⚡ 划词动作", count: model.actionPromptCount)
                domainPill(.prompts, label: "✦ 提示词库", count: model.snippetPromptCount)
            }
            .padding(3)
            .background(Color.black.opacity(0.06), in: Capsule())
            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 7)
    }

    private func domainPill(_ dom: PaletteDomain, label: String, count: Int?) -> some View {
        let active = model.domain == dom
        return Button {
            model.switchDomain(dom)
        } label: {
            HStack(spacing: 5) {
                Text(label)
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                if let count {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.black.opacity(active ? 0.58 : 0.40))
                }
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(active ? GlassTheme.ink : Color.black.opacity(0.62))
            .padding(.horizontal, 12)
            .padding(.vertical, 4.5)
            .background {
                if active {
                    Capsule()
                        .fill(Color.white.opacity(0.96))
                        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 4. 第二层彩色圆点子分类胶囊排

    @ViewBuilder
    private var subcategoryRow: some View {
        if model.domain == .commands && !model.commandSubcategories.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.commandSubcategories, id: \.name) { item in
                        commandSubcatChip(name: item.name, count: item.count)
                    }
                }
                .padding(.horizontal, 22)
            }
            .padding(.bottom, 8)
        } else if model.domain == .prompts && model.hasGroups {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.groupTabs, id: \.self) { g in
                        promptGroupChip(g)
                    }
                    if !model.groupCategories.isEmpty {
                        Rectangle().fill(GlassTheme.divider).frame(width: 1, height: 14)
                        ForEach(model.groupCategories, id: \.self) { c in
                            categoryChip(name: c)
                        }
                    }
                }
                .padding(.horizontal, 22)
            }
            .padding(.bottom, 8)
        }
    }

    private func commandSubcatChip(name: String, count: Int) -> some View {
        let active = model.selectedCommandSubcat == name
        let display = name == "all" ? "全部" : name
        let special = (name == "all" || name.hasPrefix("⭐") || name.hasPrefix("🔥"))
        return Button {
            model.selectCommandSubcat(name)
        } label: {
            HStack(spacing: 5) {
                if !special {
                    Circle()
                        .fill(GlassTheme.dotColor(for: name))
                        .frame(width: 6.5, height: 6.5)
                }
                Text(display)
                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 11).monospacedDigit())
                    .opacity(0.65)
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(active ? GlassTheme.emeraldDark : Color.black.opacity(0.62))
            .padding(.horizontal, 10)
            .padding(.vertical, 3.5)
            .background(
                Capsule().fill(active ? GlassTheme.emerald.opacity(0.14) : Color.black.opacity(0.045))
            )
            .overlay(
                Capsule().strokeBorder(active ? GlassTheme.emerald.opacity(0.32) : Color.clear, lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    private func promptGroupChip(_ group: String) -> some View {
        let active = model.activeGroup == group
        return Button {
            model.selectGroup(group)
        } label: {
            HStack(spacing: 4) {
                if group == PromptGroups.favoritesName {
                    Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Color(red: 0.90, green: 0.65, blue: 0.10))
                }
                Text(group).font(.system(size: 12, weight: active ? .semibold : .medium))
                Text("\(model.count(inGroup: group))").font(.system(size: 11).monospacedDigit()).opacity(0.65)
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(active ? GlassTheme.emeraldDark : Color.black.opacity(0.62))
            .padding(.horizontal, 10)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(active ? GlassTheme.emerald.opacity(0.14) : Color.black.opacity(0.045)))
            .overlay(Capsule().strokeBorder(active ? GlassTheme.emerald.opacity(0.32) : Color.clear, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    private func categoryChip(name: String?) -> some View {
        let active = model.activeCategory == name
        return Button { model.selectCategory(name) } label: {
            HStack(spacing: 4) {
                if let name {
                    Circle().fill(categoryColor(name, inGroup: model.activeGroup)).frame(width: 6.5, height: 6.5)
                }
                Text(name ?? "全部").font(.system(size: 12, weight: active ? .semibold : .medium))
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(active ? GlassTheme.emeraldDark : Color.black.opacity(0.62))
            .padding(.horizontal, 9).padding(.vertical, 3.5)
            .background(Capsule().fill(active ? GlassTheme.emerald.opacity(0.14) : Color.black.opacity(0.045)))
        }
        .buttonStyle(.plain)
    }

    private var fallbackBar: some View {
        HStack(spacing: 5) {
            Image(systemName: "sparkle.magnifyingglass").font(.caption2)
            Text("当前子分类无命中，已自动跨库匹配展示 \(model.results.count) 条相关结果").font(.caption)
        }
        .foregroundStyle(GlassTheme.emeraldDark)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22).padding(.bottom, 6)
    }

    // MARK: - 5. 黄金左窄右宽分栏主体（312pt + 1pt + 467pt）

    private var mainSplitArea: some View {
        HStack(spacing: 0) {
            leftListColumn
                .frame(width: 312)
            Rectangle()
                .fill(GlassTheme.divider)
                .frame(width: 1)
            rightDetailColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var leftListColumn: some View {
        let selectedID = model.selected?.prompt.id
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Color.clear.frame(height: 0).id("__LIST_TOP__")
                    if model.isGeneratingAI && !model.results.isEmpty {
                        listSectionHeader("✨ 正在生成候选命令…")
                    }
                    let candidateIDs = model.aiCandidateIDs
                    ForEach(Array(model.results.enumerated()), id: \.element.id) { index, item in
                        // ⌘K 候选在顶部单独成组，下方是本地命中（spec 16.3）
                        if !candidateIDs.isEmpty, index == 0 {
                            listSectionHeader("✨ AI 生成 · 修改搜索词或按 Esc 清除")
                        }
                        if !candidateIDs.isEmpty, index == candidateIDs.count {
                            listSectionHeader("本地命令")
                        }
                        rowEntry(
                            item.prompt,
                            selected: item.id == selectedID,
                            hovered: model.hoveredID == item.id,
                            rowIndex: model.rowIndexByID[item.id],
                            commandHeld: model.commandKeyHeld && model.phase == .choosing
                        )
                        .id(item.id)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .onChange(of: model.scrollRequestToken) {
                guard let target = model.scrollTargetID else { return }
                if target == "__LIST_TOP__" {
                    proxy.scrollTo("__LIST_TOP__", anchor: .top)
                } else {
                    proxy.scrollTo(target)
                }
            }
            .overlay {
                if model.results.isEmpty {
                    emptyListGuide
                }
            }
        }
    }

    private func listSectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(GlassTheme.emeraldDark)
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var emptyListGuide: some View {
        VStack(spacing: 10) {
            if model.isGeneratingAI {
                Image(systemName: "sparkles")
                    .font(.system(size: 24))
                    .foregroundStyle(GlassTheme.emerald)
                Text("正在生成候选命令…")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(GlassTheme.inkSub)
            } else if !model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.domain == .commands {
                Text("未找到匹配的本地命令")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(GlassTheme.inkSub)
                // 无结果时按 ↩ 不外发，只有 ⌘K 或点击这里才会请求模型（spec 16.3、16.6）
                if model.aiGenerateEnabled {
                    GlassActionButton(title: "✨ 按 ⌘K 让 AI 生成命令", primary: true) {
                        onActivate(.askAICommand)
                    }
                }
            } else {
                Text("暂无匹配条目")
                    .font(.system(size: 13))
                    .foregroundStyle(GlassTheme.inkSub)
            }
        }
        .padding(20)
    }

    private func handleRowClick(_ id: String) {
        focusedParamName = nil
        model.selectByID(id)
        let now = Date()
        if let last = model.lastRowClick,
           now.timeIntervalSince(last.date) < NSEvent.doubleClickInterval,
           last.id == id {
            model.lastRowClick = nil
            onActivate(.paste)
        } else {
            model.lastRowClick = (date: now, id: id)
        }
    }

    private func rowSubtitle(for prompt: Prompt) -> String {
        if let cmd = model.commandsByID[prompt.id] {
            if cmd.sensitive {
                return "🔒 敏感凭据 · \(cmd.sourceLabel)"
            }
            let oneLine = cmd.cmd.replacingOccurrences(of: "\n", with: " ; ")
            let text = oneLine.count > 52 ? String(oneLine.prefix(52)) + "…" : oneLine
            return cmd.sourceKind == .aiCandidate ? "✨ " + text : text
        }
        if !prompt.keywords.isEmpty {
            return prompt.keywords.joined(separator: " · ")
        }
        let oneLine = prompt.content.replacingOccurrences(of: "\n", with: " ")
        return oneLine.count > 52 ? String(oneLine.prefix(52)) + "…" : oneLine
    }

    private func rowCategory(for prompt: Prompt) -> String {
        if let cmd = model.commandsByID[prompt.id] {
            return cmd.category
        }
        if prompt.isScriptAction {
            return "脚本动作"
        }
        if prompt.type == .action {
            return "AI动作"
        }
        return prompt.category ?? prompt.group ?? "提示词"
    }

    private func rowEntry(_ prompt: Prompt, selected: Bool, hovered: Bool, rowIndex: Int?, commandHeld: Bool = false) -> some View {
        let isCmd = model.commandsByID[prompt.id] != nil
        let isFav = model.favorites.contains(prompt.id)
        return Button {
            handleRowClick(prompt.id)
        } label: {
            FastGlassRowView(
                index: rowIndex,
                category: rowCategory(for: prompt),
                title: prompt.title,
                subtitle: rowSubtitle(for: prompt),
                isFavorite: isFav,
                selected: selected,
                hovered: hovered,
                commandHeld: commandHeld
            )
            .equatable()
        }
        .buttonStyle(.plain)
        .onHover { hovering in model.hoveredID = hovering ? prompt.id : nil }
        .contextMenu {
            Button(isFav ? "取消收藏" : "⭐ 收藏置顶") {
                onToggleFavorite(prompt.id)
            }
            if !isCmd && prompt.type == .snippet {
                Divider()
                moveToMenu(prompt)
                Divider()
                Button("编辑提示词…") { beginEdit(prompt) }
                Button("删除…", role: .destructive) { model.pendingDelete = prompt }
            }
        }
    }

    // MARK: - 6. 右栏通透白底详情与速拷胶囊区

    private var rightDetailColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let cmd = model.selectedCommand {
                    commandDetailCard(cmd)
                } else if let prompt = model.selected?.prompt {
                    promptDetailCard(prompt)
                } else {
                    Text("在左侧选择一条命令或输入需求")
                        .font(.system(size: 13))
                        .foregroundStyle(GlassTheme.inkSub)
                        .padding(.top, 40)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 15)
        }
        .onChange(of: focusedParamName) {
            model.isEditingCommandParam = (focusedParamName != nil)
            model.editingParamName = focusedParamName
        }
        .onChange(of: model.paramFocusToken) {
            focusedParamName = model.paramFocusTarget
        }
    }

    private func commandWebURL(resolved: String, tokens: [QuickCopyToken]) -> URL? {
        let trimmed = resolved.trimmingCharacters(in: .whitespacesAndNewlines)
        if (trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://")),
           !trimmed.contains(where: \.isWhitespace),
           let u = URL(string: trimmed) {
            return u
        }
        for tok in tokens {
            let v = tok.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if v.lowercased().hasPrefix("http://") || v.lowercased().hasPrefix("https://"),
               let u = URL(string: v) {
                return u
            }
            if v.contains(":"), !v.hasPrefix("ssh ") {
                let parts = v.split(separator: ":")
                if parts.count == 2, let port = Int(parts[1]),
                   ![22, 3306, 5432, 6379, 2181, 9092, 27017, 1521].contains(port),
                   let u = URL(string: "http://\(v)") {
                    return u
                }
            }
        }
        return nil
    }

    private func commandDetailCard(_ cmd: CommandItem) -> some View {
        let resolved = model.selectedResolvedCommand ?? cmd.cmd
        let masked = cmd.sensitive && !model.revealSensitiveInPanel
        let displayCmd = masked
            ? "••••••••••••••••  （默认防窥遮罩 · 按 ↩ 或 ⌘↩ 直接复制）"
            : (resolved.count > 680 ? String(resolved.prefix(680)) + "…" : resolved)
        let isFav = model.favorites.contains(cmd.id)
        let openableURL = commandWebURL(resolved: resolved, tokens: cmd.quickTokens)

        return VStack(alignment: .leading, spacing: 11) {
            // 顶部来源面包屑 + 状态标签
            HStack(spacing: 6) {
                Circle()
                    .fill(GlassTheme.dotColor(for: cmd.category))
                    .frame(width: 7.5, height: 7.5)
                Text("\(cmd.category) · 来源：\(cmd.sourceLabel)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(GlassTheme.inkSub)
                    .lineLimit(1)
                Spacer()
                if cmd.sensitive {
                    SettingsPillBadge(text: "🔒 不发送给模型", tone: .danger)
                } else if isFav {
                    SettingsPillBadge(text: "★ 已收藏", tone: .ok)
                }
            }

            if cmd.warn {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("风险操作提示：请核对目标环境与进程后再执行")
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color(red: 0.72, green: 0.34, blue: 0.04))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            // 中文标题与用途主文
            Text(cmd.desc.isEmpty ? cmd.title : cmd.desc)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(GlassTheme.ink)
                .fixedSize(horizontal: false, vertical: true)

            // 通透磨砂白底命令代码与参数填空卡
            VStack(alignment: .leading, spacing: 8) {
                Text(displayCmd)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(masked ? GlassTheme.inkSub : GlassTheme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if resolved.count > 680 && !masked {
                    Text("… 共 \(resolved.count) 字符，按 ↩ 或 ⌘↩ 复制完整内容")
                        .font(.system(size: 11))
                        .foregroundStyle(GlassTheme.inkSub)
                }

                if !masked {
                    let varTokens = TemplateVariables.extractTokens(from: cmd.cmd)
                    if !varTokens.isEmpty {
                        Text("动态变量：\(varTokens.joined(separator: "  ")) · 投递时实时更新")
                            .font(.system(size: 10.5))
                            .foregroundStyle(GlassTheme.emeraldDark.opacity(0.85))
                            .lineLimit(2)
                    }
                }

                if !cmd.params.isEmpty && !cmd.sensitive {
                    Rectangle().fill(GlassTheme.divider).frame(height: 1)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("参数填空（↩ 进入 / 跳到下一个空参数，填完投递 · ⇥ 切换 · esc 返回搜索）")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(GlassTheme.inkSub)
                        ForEach(cmd.params) { p in
                            HStack(spacing: 8) {
                                Text("<\(p.name)>")
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(GlassTheme.emeraldDark)
                                    .frame(minWidth: 66, alignment: .leading)
                                TextField(
                                    p.defaultValue.isEmpty ? "填入 \(p.name)" : p.defaultValue,
                                    text: Binding(
                                        get: { model.commandParamValues[p.name] ?? p.defaultValue },
                                        set: { model.commandParamValues[p.name] = $0 }
                                    )
                                )
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(GlassTheme.emerald.opacity(0.35), lineWidth: 1)
                                )
                                .focused($focusedParamName, equals: p.name)
                                // ↩ 由面板按键监听统一处理（先跳空参数，再投递），这里不再提交
                            }
                        }
                    }
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.64), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.09), lineWidth: 1)
            )

            // 单行防折行动作胶囊排（严守铁律 ⑤）
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    GlassActionButton(
                        title: cmd.sensitive ? "↩ 复制凭据" : (model.hostIsTerminal ? "↩ 填入终端" : "↩ 复制命令"),
                        primary: true
                    ) {
                        onActivate(.paste)
                    }

                    if cmd.sensitive {
                        GlassActionButton(title: model.revealSensitiveInPanel ? "🙈 隐藏明文" : "👁 显示明文") {
                            model.revealSensitiveInPanel.toggle()
                        }
                    } else {
                        if !model.hostIsTerminal {
                            GlassActionButton(title: "⇧↩ 送终端") {
                                onActivate(.shiftPaste)
                            }
                        }
                        GlassActionButton(title: "⧉ 复制 ⌘↩") {
                            onActivate(.copy)
                        }
                        GlassActionButton(title: model.explainCard == nil ? "📖 解释 ⌘E" : "收起解释") {
                            onActivate(.explainCommand)
                        }
                    }

                    // 凭据处于遮罩状态时不提供打开网页，避免绕过遮罩
                    if let url = openableURL, !(cmd.sensitive && !model.revealSensitiveInPanel) {
                        GlassActionButton(title: "🌐 打开网页") {
                            NSWorkspace.shared.open(url)
                        }
                    }

                    if cmd.sourceKind == .aiCandidate {
                        // 候选不自动入库；带危险标记的不提供入库（spec 16.3）
                        if !cmd.warn {
                            let saved = model.savedAICandidateIDs.contains(cmd.id)
                            GlassActionButton(title: saved ? "✓ 已存入命令库" : "📥 存入命令库") {
                                onSaveAICandidate(cmd)
                            }
                            .disabled(saved)
                        }
                    } else {
                        GlassActionButton(title: isFav ? "★ 已收藏" : "☆ 收藏") {
                            onToggleFavorite(cmd.id)
                        }
                    }
                }
            }

            // 关联速拷胶囊排（IP / IP:Port / 端口 / 域名 / 配对 SSH）
            if !cmd.quickTokens.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("关联速拷（点击即复制）：")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.50))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(cmd.quickTokens, id: \.self) { tok in
                                Button {
                                    PasteService.copy(tok.value)
                                    model.notice = "⧉ 已复制：\(tok.value)"
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("⧉")
                                            .font(.system(size: 11))
                                            .foregroundStyle(GlassTheme.emeraldDark)
                                        Text(tok.label)
                                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                            .lineLimit(1)
                                            .foregroundStyle(GlassTheme.ink)
                                    }
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.74), in: Capsule())
                                    .overlay(
                                        Capsule().strokeBorder(GlassTheme.emerald.opacity(0.32), lineWidth: 0.9)
                                    )
                                }
                                .buttonStyle(.plain)
                                .help("点击复制：\(tok.value)")
                            }
                        }
                    }
                }
            }

            // 命令参数拆解白卡或本地服务器注释
            if model.isExplaining {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("正在生成命令拆解说明…")
                        .font(.system(size: 12))
                        .foregroundStyle(GlassTheme.inkSub)
                }
            } else if let explain = model.explainCard, !explain.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("📖 命令参数与安全拆解")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(GlassTheme.emeraldDark)
                    Text(explain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.black.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.58), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(GlassTheme.emerald.opacity(0.22), lineWidth: 1)
                )
            } else if !cmd.comment.isEmpty {
                Text(cmd.comment)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Color.black.opacity(0.52))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func promptDetailCard(_ prompt: Prompt) -> some View {
        let isAction = prompt.type == .action
        let isFav = model.favorites.contains(prompt.id)
        let raw = model.previewPromptContent(prompt)
        let display = raw.count > 1200 ? String(raw.prefix(1200)) + "…" : raw
        let varTokens: [String] = {
            guard !prompt.isScriptAction else { return [] }
            var seen = Set<String>()
            let combined = TemplateVariables.extractTokens(from: prompt.system ?? "")
                + TemplateVariables.extractTokens(from: prompt.content)
            return combined.filter { seen.insert($0).inserted }
        }()

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Circle()
                    .fill(GlassTheme.dotColor(for: rowCategory(for: prompt)))
                    .frame(width: 7.5, height: 7.5)
                Text(prompt.isScriptAction ? "⚙︎ 脚本动作 · 本地处理，不调用模型" : isAction ? "⚡ 划词动作 · 选中文字流式处理" : ([prompt.group ?? "常用", prompt.category].compactMap { $0 }.joined(separator: " · ")))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(GlassTheme.inkSub)
                Spacer()
                if isFav {
                    SettingsPillBadge(text: "★ 已收藏", tone: .ok)
                }
            }

            Text(prompt.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(GlassTheme.ink)

            VStack(alignment: .leading, spacing: 6) {
                Text(display)
                    .font(.system(size: 13))
                    .foregroundStyle(GlassTheme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if raw.count > 1200 {
                    Text("… 共 \(raw.count) 字符，按 ↩ 粘贴完整内容")
                        .font(.system(size: 11))
                        .foregroundStyle(GlassTheme.inkSub)
                }
                if !varTokens.isEmpty {
                    Text("动态变量：\(varTokens.joined(separator: "  ")) · 执行时实时更新")
                        .font(.system(size: 10.5))
                        .foregroundStyle(GlassTheme.emeraldDark.opacity(0.85))
                        .lineLimit(2)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.64), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.09), lineWidth: 1)
            )

            HStack(spacing: 7) {
                GlassActionButton(title: isAction ? "↩ 立即执行动作" : "↩ 粘贴提示词", primary: true) {
                    onActivate(.paste)
                }
                GlassActionButton(title: "⧉ 复制 ⌘↩") {
                    onActivate(.copy)
                }
                if !isAction {
                    GlassActionButton(title: "✨ 处理剪贴板") {
                        onRunPrompt(prompt)
                    }
                    GlassActionButton(title: "✎ 编辑") {
                        beginEdit(prompt)
                    }
                }
                GlassActionButton(title: isFav ? "★ 已收藏" : "☆ 收藏") {
                    onToggleFavorite(prompt.id)
                }
            }
        }
    }

    // MARK: - 7. 朗读、音标与结果视图

    @ViewBuilder private var phoneticText: some View {
        if let phonetic = model.phonetic {
            HStack(spacing: 4) {
                Text(phonetic.ipa)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                if let gloss = phonetic.gloss, !gloss.isEmpty {
                    Text(gloss)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func speechButton(text: String, help: String) -> some View {
        Button {
            onToggleSpeech(text)
        } label: {
            Image(systemName: model.isSpeaking ? "stop.circle.fill" : "speaker.wave.2")
                .font(.system(size: 13))
        }
        .buttonStyle(.plain)
        .foregroundStyle(model.isSpeaking ? GlassTheme.emerald : GlassTheme.inkSub)
        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.isSpeaking)
        .help(help)
    }

    private var favoriteVocabularyButton: some View {
        Button {
            guard !model.favorited, !model.favoriting else { return }
            model.favoriting = true
            onFavorite(model.activeInput, model.output, model.phonetic) { result in
                model.favoriting = false
                switch result {
                case .saved(let message):
                    model.favorited = true
                    model.notice = message
                case .failed(let message):
                    model.notice = message
                }
            }
        } label: {
            HStack(spacing: 4) {
                if model.favoriting {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: model.favorited ? "star.fill" : "star")
                }
                Text(model.favorited ? "已收生词本" : "收生词本")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(model.favorited ? Color(red: 0.85, green: 0.60, blue: 0.08) : GlassTheme.ink)
            .padding(.horizontal, 9).padding(.vertical, 4.5)
            .background(Color.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.black.opacity(0.12), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func runBatchEdit(_ edit: PromptBatchEdit) {
        if let error = onBatchEdit(edit) { model.notice = error }
    }

    /// 条目右键「移动到 ▸」（spec 8.1，2026-12-03）：扁平列表一屏列全——
    /// 「分组（不分类）」+「分组 · 分类」，组与分类一次落盘。
    /// 新建分组/分类统一在 + 表单里（2026-12-03 用户要求：不在这两处重复入口）。
    /// 不用多层嵌套子菜单：macOS 上三层嵌套在 contextMenu 里渲染不稳（实测用户看不到尾部项）。
    @ViewBuilder private func moveToMenu(_ prompt: Prompt) -> some View {
        Menu {
            Button("常用") { runBatchEdit(.move(id: prompt.id, group: nil, category: nil)) }
                .disabled(prompt.group == nil)
            ForEach(model.groupTabs.filter { $0 != PromptGroups.defaultName && $0 != PromptGroups.favoritesName },
                    id: \.self) { group in
                let categories = model.categories(inGroup: group)
                Button("\(group)（不分类）") {
                    runBatchEdit(.move(id: prompt.id, group: group, category: nil))
                }
                .disabled(prompt.group == group && prompt.category == nil)
                ForEach(categories, id: \.self) { category in
                    Button("\(group) · \(category)") {
                        runBatchEdit(.move(id: prompt.id, group: group, category: category))
                    }
                    .disabled(prompt.group == group && prompt.category == category)
                }
            }
        } label: {
            Label("移动到", systemImage: "folder")
        }
    }
    func categoryColor(_ name: String, inGroup group: String) -> Color {
        let assigned = CategoryColors.assign(model.categories(inGroup: group))
        return Self.color(assigned[name] ?? CategoryColors.color(for: name))
    }

    func categoryColor(_ name: String) -> Color {
        Self.color(CategoryColors.color(for: name))
    }

    private static func color(_ rgb: CategoryRGB) -> Color {
        Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    private var resultHeader: some View {
        HStack(spacing: 10) {
            Button { onBack() } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                    Text("返回")
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(GlassTheme.emeraldDark)
            }
            .buttonStyle(.plain)

            Image(systemName: isScheduleResult ? "calendar.badge.plus"
                  : model.activePrompt?.isScriptAction == true ? "gearshape" : "sparkles")
                .foregroundStyle(GlassTheme.emerald)
            Text(model.activePrompt?.title ?? "")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(GlassTheme.ink)
            Text(model.activeTargetLabel)
                .font(.caption)
                .foregroundStyle(GlassTheme.inkSub)
            Spacer()
            switch model.phase {
            case .running:
                ProgressView().controlSize(.small)
                Text(isScheduleResult ? "解析中…" : model.activePrompt?.isScriptAction == true ? "运行中…" : model.isThinking && model.output.isEmpty ? "思考中…" : "生成中…")
                    .font(.caption)
                    .foregroundStyle(GlassTheme.inkSub)
            case .done:
                SettingsPillBadge(text: isScheduleResult ? (model.scheduleSaved == nil ? "待确认" : "已写入") : "✓ 生成完成", tone: .ok)
            case .failed:
                SettingsPillBadge(text: "执行失败", tone: .danger)
            case .choosing:
                EmptyView()
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var resultBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let notice = model.notice, !notice.isEmpty {
                        Text(notice)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(GlassTheme.emeraldDark)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(GlassTheme.emerald.opacity(0.12), in: Capsule())
                    }
                    if case .failed(let message) = model.phase {
                        Text(message)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.red)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if isScheduleResult && model.phase == .running {
                        Text("正在解析为日程或待办事项…").foregroundStyle(GlassTheme.inkSub)
                        Text(model.activeInput).foregroundStyle(GlassTheme.inkSub)
                    } else {
                        let outText = model.output.count > 6000 ? String(model.output.prefix(6000)) + "\n…（输出较长，点复制获取全文）" : model.output
                        Text(outText)
                            .font(.system(size: 14))
                            .foregroundStyle(GlassTheme.ink)
                            .textSelection(.enabled)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .background(Color.white.opacity(0.68), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.black.opacity(0.08), lineWidth: 1))
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .onChange(of: model.output) { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    // MARK: - 8. 快速新增命令浅色内嵌条

    private var quickAddCommandDrawer: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("⊕ 快速收录常用命令到 commands.yaml（支持 <port> 参数占位槽）")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(GlassTheme.emeraldDark)
                Spacer()
                Button("收起") { model.showQuickAddCommand = false }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(GlassTheme.inkSub)
            }
            HStack(spacing: 8) {
                TextField("中文标题（如：实时追日志）", text: $model.quickCmdTitle)
                    .textFieldStyle(.roundedBorder)
                TextField("Shell 命令（如：backup_<db>_{{now|yyyyMMdd}}.sql）", text: $model.quickCmdText)
                    .textFieldStyle(.roundedBorder)
                TextField("搜索同义词（空格分隔）", text: $model.quickCmdKeywords)
                    .textFieldStyle(.roundedBorder)
                GlassActionButton(title: "保存", primary: true) {
                    let t = model.quickCmdTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    let c = model.quickCmdText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !c.isEmpty else {
                        model.notice = "请先填写 Shell 命令内容"
                        return
                    }
                    if let err = onQuickAddCommand(t.isEmpty ? c : t, c, model.quickCmdKeywords) {
                        model.notice = err
                    } else {
                        model.quickCmdTitle = ""
                        model.quickCmdText = ""
                        model.quickCmdKeywords = ""
                        model.showQuickAddCommand = false
                        model.notice = "✓ 已收录到 commands.yaml"
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.58))
    }

    // MARK: - 新增 / 编辑表单

    private var formHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: isEditing ? "pencil.circle" : "plus.circle").foregroundStyle(.secondary)
            if isEditing {
                Text("编辑提示词").font(.system(size: 18, weight: .medium))
            } else {
                // 新增时可切换 Tab：新增提示词 | 新增分组（spec 8.1，2026-12-03）
                Picker("", selection: $model.formTab) {
                    Text("新增提示词").tag(FormTab.addPrompt)
                    Text("新增分组").tag(FormTab.manageGroups)
                }
                .pickerStyle(.segmented)
                .frame(width: 230)
            }
            Text(model.formTab == .manageGroups && !isEditing
                 ? "新建 / 重命名 / 删除分组与分类，空分组也会保留"
                 : "保存后写入 prompts.yaml，立即生效")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 14)
    }

    private var promptForm: some View {
        Group {
            if model.formTab == .manageGroups && !isEditing {
                manageGroupsForm
            } else {
                addEditForm
            }
        }
    }

    // MARK: 分组管理（Tab 2）

    private var manageGroupsForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            if editableGroups.isEmpty {
                Text("暂无自定义分组，所有提示词都在「常用」里")
                    .font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(editableGroups, id: \.self) { group in
                            groupTreeRow(group)
                        }
                    }
                }
            }
            if let addError = model.addError {
                Text(addError).font(.callout).foregroundStyle(.red).lineLimit(2)
            }
            Divider()
            // 新建分组（2026-12-03）：空分组存声明列表，tab 栏立即出现（0 条）
            HStack(spacing: 8) {
                TextField("新分组名称", text: $model.newGroupName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                    .onSubmit { createGroup() }
                Button("新建分组") { createGroup() }
                    .disabled(model.newGroupName.trimmingCharacters(in: .whitespaces).isEmpty)
                Spacer()
                Button("完成") { model.dismissForm() }
            }
        }
        .padding(16)
        .onAppear {
            // 首次进入默认展开全部分组：二级分类与「新建分类」入口一眼可见（2026-12-03）
            if model.expandedGroups.isEmpty { model.expandedGroups = Set(editableGroups) }
        }
    }

    private func createGroup() {
        let name = model.newGroupName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if let error = onCreateGroup(name) {
            model.addError = error
            return
        }
        model.addError = nil
        model.newGroupName = ""
        model.expandedGroups.insert(name)
    }

    private func createCategory(inGroup group: String) {
        let name = model.newCategoryName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if let error = onCreateCategory(name, group) {
            model.addError = error
            return
        }
        model.addError = nil
        model.newCategoryName = ""
        model.newCategoryInGroup = nil
    }

    private var editableGroups: [String] {
        model.groupTabs.filter { $0 != PromptGroups.defaultName && $0 != PromptGroups.favoritesName }
    }

    /// 分组行：folder 图标 + 展开箭头 + 重命名/删除；展开后列分类。
    private func groupTreeRow(_ group: String) -> some View {
        let isExpanded = model.expandedGroups.contains(group)
        let categories = model.categories(inGroup: group)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        if isExpanded { model.expandedGroups.remove(group) }
                        else { model.expandedGroups.insert(group) }
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2).frame(width: 14)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                Image(systemName: "folder.fill").font(.caption).foregroundStyle(.secondary)
                if model.renamingGroup == group {
                    TextField("新名称", text: $model.renameText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 160)
                        .onSubmit { commitRenameGroup(group) }
                    Button("确定") { commitRenameGroup(group) }
                    Button("取消") { model.renamingGroup = nil; model.renameText = "" }
                } else {
                    Text(group).font(.callout.weight(.medium))
                    Text("\(model.count(inGroup: group)) 条").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        model.renamingGroup = group
                        model.renamingCategory = nil
                        model.renameText = group
                    } label: {
                        Image(systemName: "pencil").font(.caption)
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("重命名分组")
                    Button { runBatchEdit(.deleteGroup(group: group)) } label: {
                        Image(systemName: "trash").font(.caption)
                    }
                    .buttonStyle(.plain).foregroundStyle(.red.opacity(0.7))
                    .help("删除分组（条目移回常用）")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)   // 重命名态也靠左，不居中
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))

            if isExpanded {
                VStack(spacing: 2) {
                    ForEach(categories, id: \.self) { category in
                        categoryTreeRow(group: group, category: category)
                    }
                    // 二级新建：展开分组下直接建分类（2026-12-03）
                    HStack(spacing: 6) {
                        if model.newCategoryInGroup == group {
                            TextField("新分类名称", text: $model.newCategoryName)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 140)
                                .onSubmit { createCategory(inGroup: group) }
                            Button("确定") { createCategory(inGroup: group) }
                                .disabled(model.newCategoryName.trimmingCharacters(in: .whitespaces).isEmpty)
                            Button("取消") { model.newCategoryInGroup = nil; model.newCategoryName = "" }
                        } else {
                            Button {
                                model.newCategoryInGroup = group
                                model.newCategoryName = ""
                            } label: {
                                Label("新建分类", systemImage: "plus.circle").font(.caption)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                }
                .padding(.leading, 24).padding(.top, 4)
            }
        }
    }

    private func categoryTreeRow(group: String, category: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(categoryColor(category, inGroup: group)).frame(width: 6, height: 6)
            if model.renamingCategory?.group == group, model.renamingCategory?.category == category {
                TextField("新名称", text: $model.renameText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                    .onSubmit { commitRenameCategory(group: group, category: category) }
                Button("确定") { commitRenameCategory(group: group, category: category) }
                Button("取消") { model.renamingCategory = nil; model.renameText = "" }
            } else {
                Text(category).font(.callout)
                Text("\(model.count(inGroup: group, category: category)) 条")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    model.renamingCategory = (group, category)
                    model.renamingGroup = nil
                    model.renameText = category
                } label: {
                    Image(systemName: "pencil").font(.caption2)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("重命名分类")
                Button { runBatchEdit(.deleteCategory(group: group, category: category)) } label: {
                    Image(systemName: "trash").font(.caption2)
                }
                .buttonStyle(.plain).foregroundStyle(.red.opacity(0.7))
                .help("删除分类（条目移入「全部」）")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)   // 重命名态也靠左，不居中
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.02)))
    }

    private func commitRenameGroup(_ group: String) {
        let name = model.renameText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != group else { model.renamingGroup = nil; return }
        if let error = onBatchEdit(.renameGroup(from: group, to: name)) {
            model.addError = error
            return
        }
        model.addError = nil
        model.renamingGroup = nil
        model.renameText = ""
        if let index = model.expandedGroups.firstIndex(of: group) {   // 展开状态跟着新名字走
            model.expandedGroups.remove(group)
            model.expandedGroups.insert(name)
            _ = index
        }
    }

    private func commitRenameCategory(group: String, category: String) {
        let name = model.renameText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != category else { model.renamingCategory = nil; return }
        if let error = onBatchEdit(.renameCategory(group: group, from: category, to: name)) {
            model.addError = error
            return
        }
        model.addError = nil
        model.renamingCategory = nil
        model.renameText = ""
    }

    // MARK: 新增/编辑提示词表单

    private var addEditForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("名称").font(.caption).foregroundStyle(.secondary)
                TextField("例如：周报骨架", text: $model.addTitle)
                    .textFieldStyle(.roundedBorder)
                    .focused($addTitleFocused)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("关键词（可选，逗号或空格分隔，用于搜索）").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    // ✨：从「内容」提炼关键词（走默认模型服务）
                    Button(action: generateKeywords) {
                        if model.generatingKeywords {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "wand.and.stars").font(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .disabled(model.generatingKeywords)
                    .help("用大模型从内容提炼关键词")
                }
                TextField("例如：周报 weekly 汇报", text: $model.addKeywords)
                    .textFieldStyle(.roundedBorder)
            }
            // 分组 + 分类两级联动（spec 8.1，2026-12-03）：组下有分类才出现分类下拉，
            // 只能选已有分组/分类；新建统一走「新增分组」Tab（2026-12-03）
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("分组").font(.caption).foregroundStyle(.secondary)
                        Picker("", selection: $model.addGroup) {
                            Text("常用").tag("")
                            ForEach(model.groupTabs.filter { $0 != PromptGroups.defaultName && $0 != PromptGroups.favoritesName },
                                    id: \.self) { group in
                                Text(group).tag(group)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 150, alignment: .leading)
                    }
                    if showCategoryPicker {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("分类").font(.caption).foregroundStyle(.secondary)
                            Picker("", selection: $model.addCategory) {
                                Text("不分类").tag("")
                                ForEach(formCategories, id: \.self) { category in
                                    Text(category).tag(category)
                                }
                            }
                            .pickerStyle(.menu)
                            .frame(width: 150, alignment: .leading)
                        }
                    }
                    Spacer()
                }
            }
            .onChange(of: model.addGroup) {
                model.addCategory = ""   // 换组后旧分类不再适用
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("内容").font(.caption).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(TemplateVariables.quickInserts) { item in
                                Button {
                                    CursorTextInserter.insert(
                                        item.token,
                                        into: &model.addContent,
                                        selection: &model.addContentSelection,
                                        isFocused: addContentFocused
                                    )
                                } label: {
                                    Text(item.label)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(GlassTheme.emeraldDark)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(GlassTheme.emerald.opacity(0.10), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .help("\(item.token)（点击在光标处插入）— \(item.detail)")
                            }
                        }
                    }
                }
                TextEditor(text: $model.addContent, selection: $model.addContentSelection)
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .scrollContentBackground(.hidden)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.3)))
                    .focused($addContentFocused)
                if TemplateVariables.containsBuiltIn(in: model.addContent) {
                    let previewCtx = model.makeVariableContext(for: [model.addContent])
                    Text("预览：\(TemplateVariables.expandBuiltInsOnly(model.addContent, context: previewCtx))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(GlassTheme.inkSub)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            HStack(spacing: 12) {
                if let addError = model.addError {
                    Text(addError).font(.callout).foregroundStyle(.red).lineLimit(2)
                }
                Spacer()
                Button("取消") {
                    model.addError = nil
                    model.clearFormState()
                    model.dismissForm()
                }
                Button("保存") { saveForm() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.addTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || model.addContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
    }

    /// 右键「编辑…」：回填条目并切到表单。
    private func beginEdit(_ prompt: Prompt) {
        model.addTitle = prompt.title
        model.addKeywords = prompt.keywords.joined(separator: " ")
        model.addContent = prompt.content
        model.addContentSelection = nil
        model.addGroup = prompt.group ?? ""
        model.addCategory = prompt.category ?? ""
        model.addError = nil
        model.editingPrompt = prompt
    }

    /// 右键「删除…」后的确认条：确认才写盘（写前备份 .bak），失败时以面板 notice 提示。
    private func deleteConfirmBar(_ prompt: Prompt) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "trash").foregroundStyle(.red)
            Text("删除「\(prompt.title)」？").lineLimit(1)
            Spacer()
            Button("取消") { model.pendingDelete = nil }
            Button("删除", role: .destructive) {
                model.pendingDelete = nil
                if let error = onDeletePrompt(prompt.id) { model.notice = error }
            }
        }
        .font(.callout)
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    /// 浏览器插件「收藏」的确认条（spec 8.1，2026-12-04）：确认后才调模型、写词汇表。
    private func captureConfirmBar(_ capture: ExternalCapture) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "star").foregroundStyle(.secondary)
            Text("收藏「\(capture.text)」到词汇表？").lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("取消") { model.pendingCapture = nil }
            Button("收藏 ↩") {
                model.pendingCapture = nil
                onConfirmCapture(capture)
            }
        }
        .font(.callout)
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func generateKeywords() {
        let content = model.addContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else {
            model.addError = "先填「内容」，再生成关键词"
            return
        }
        model.generatingKeywords = true
        model.keywordRequest += 1
        let request = model.keywordRequest
        onGenerateKeywords(content) { keywords in
            guard request == model.keywordRequest else { return }   // 表单已关闭或重开，丢弃旧结果
            model.generatingKeywords = false
            if keywords.isEmpty {
                model.addError = "关键词生成失败：模型服务不可用或返回为空，稍后再试"
            } else {
                model.addError = nil
                model.addKeywords = keywords.joined(separator: " ")
            }
        }
    }

    // MARK: 表单分组/分类联动

    /// 表单当前生效的分组名（nil = 常用）。分组只能选已有值，新建在「新增分组」Tab（2026-12-03）。
    private var formGroup: String? {
        model.addGroup.isEmpty ? nil : model.addGroup
    }

    /// 分类下拉是否出现：挂在有分类的分组下。
    private var showCategoryPicker: Bool {
        guard let group = formGroup else { return false }
        return !model.categories(inGroup: group).isEmpty
    }

    private var formCategories: [String] {
        guard let group = formGroup else { return [] }
        return model.categories(inGroup: group)
    }

    private func saveForm() {
        let title = model.addTitle.trimmingCharacters(in: .whitespaces)
        let content = model.addContent.trimmingCharacters(in: .whitespaces)
        // 逗号（中英文）、顿号、空白都可以作分隔符
        let keywords = model.addKeywords.split(whereSeparator: { ",，、 ".contains($0) }).map(String.init)
        // 分组：常用 = nil；分类只在有分组时有效
        let group = formGroup
        let category = group == nil ? nil : (model.addCategory.isEmpty ? nil : model.addCategory)
        let error: String?
        if let editing = model.editingPrompt {
            error = onUpdatePrompt(editing, title, keywords, content, group, category)
        } else {
            error = onAddPrompt(title, keywords, content, group, category)
        }
        if let error {
            model.addError = error
            return
        }
        model.clearFormState()
        model.dismissForm()
    }


    // MARK: - 9. 底部极简快捷键徽章栏

    /// 结果阶段的按键提示（与 main 的 footerHints 一致，spec 9.x）。
    private var resultKeyHints: some View {
        Text(resultKeyHintText)
            .font(.system(size: 11))
            .foregroundStyle(GlassTheme.inkSub)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var resultKeyHintText: String {
        switch model.phase {
        case .choosing: return ""
        case .running: return "esc 取消"
        case .failed: return "↩ 重试   esc 关闭"
        case .done:
            switch model.activeOutputMode {
            case .replace: return "↩ 替换原文   ⌘↩ 复制   esc 关闭"
            case .copy, .copyRaw: return "已复制到剪贴板   esc 关闭"
            case .obsidianClip, .savePrompt: return "esc 关闭"
            case .show: return "↩ 复制   esc 关闭"
            case .schedule:
                return model.scheduleSaved == nil
                    ? "↩ 写入   ⇥ 日程/待办   ← 返回   esc 关闭"
                    : "⌘Z 撤销   ↩ 关闭   esc 关闭"
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Text(footerCountLabel)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(GlassTheme.inkSub)
                .fixedSize(horizontal: true, vertical: false)

            Spacer()

            if showsResult && !isScheduleResult {
                // 生成中、失败、输出为空时不能存入笔记或收藏（会写入空内容或半截内容）
                let outputReady = model.phase == .done
                    && !model.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                GlassActionButton(title: "📑 存入 Obsidian 笔记", primary: true) {
                    onArchiveToNote()
                }
                .disabled(!outputReady)
                favoriteVocabularyButton
                    .disabled(!outputReady)
                GlassActionButton(title: "⧉ 复制结果") {
                    PasteService.copy(model.output)
                    model.notice = "✓ 已复制生成结果"
                }
                .disabled(!outputReady)
                phoneticText
                speechButton(text: model.output, help: model.isSpeaking ? "停止朗读" : "朗读结果")
                resultKeyHints
            } else if isScheduleResult {
                resultKeyHints
            } else if !model.isFormActive {
                // ⊕ 按页区分：提示词页新增提示词，命令页新增命令（仅功能开启时），动作页新增动作（去设置页）
                if model.domain != .commands || model.commandsEnabled {
                    Button {
                        switch model.domain {
                        case .prompts:
                            model.clearFormState()
                            model.addingPrompt = true
                        case .commands:
                            model.showQuickAddCommand.toggle()
                        case .actions:
                            onAddAction()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus.circle")
                            Text(model.domain == .prompts ? "新增提示词" : model.domain == .commands ? "新增命令" : "新增动作")
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(GlassTheme.emeraldDark)
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                }

                // 只提示当前页真实可用的键（spec 16.2）：复制是 ⌘↩；⇥ 在关闭命令功能时切分组、开启时切页
                HStack(spacing: 10) {
                    if model.domain == .actions {
                        GlassKeyHint(key: "↩", label: "执行")
                    } else {
                        // 命令页在非终端宿主里 ↩ 只复制（与右栏主按钮一致）
                        GlassKeyHint(key: "↩", label: model.domain == .commands && !model.hostIsTerminal ? "复制" : "粘贴")
                        GlassKeyHint(key: "⌘↩", label: "复制")
                    }
                    if model.domain == .commands {
                        GlassKeyHint(key: "⌘E", label: "解释")
                        if model.aiGenerateEnabled {
                            GlassKeyHint(key: "⌘K", label: "AI 生成")
                        }
                    }
                    if model.commandsEnabled {
                        GlassKeyHint(key: "⇥", label: "切页")
                    } else if model.domain == .prompts && model.hasGroups {
                        GlassKeyHint(key: "⇥", label: "分组")
                    }
                    if (model.domain == .prompts && model.hasGroups)
                        || (model.domain == .commands && model.commandSubcategories.count > 1) {
                        GlassKeyHint(key: "[]", label: "分类")
                    }
                    GlassKeyHint(key: "⌘1-9", label: "直选")
                    GlassKeyHint(key: "esc", label: "关闭")
                }
            } else {
                GlassKeyHint(key: "⌘↩", label: "保存")
                GlassKeyHint(key: "esc", label: "取消")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8.5)
    }

    private var footerCountLabel: String {
        if isScheduleResult {
            return model.scheduleDraft.map { $0.kind == .event ? "日程确认" : "待办确认" } ?? "日程"
        }
        return showsResult ? "输出 \(model.output.count) 字" : "\(model.results.count) 条"
    }
}

/// 细滚动条：SwiftUI 在 macOS 上的 ScrollView 底层是 NSScrollView，滚动条样式只能在 AppKit 层替换。
/// 系统默认滚动条约 15pt 且画一条浅色轨道，在浅灰面板上又粗又白，很突兀（用户反馈）。
/// 这里收窄到 4pt、不画轨道、thumb 用 3pt 半透明胶囊，融入背景。
final class ThinScroller: NSScroller {
    override class func scrollerWidth(for controlSize: NSControl.ControlSize,
                                      scrollerStyle: NSScroller.Style) -> CGFloat { 4 }

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.width = 4
        return size
    }

    override func draw(_ dirtyRect: NSRect) {
        // 不画轨道底色（系统默认那条浅色底就是「白条」的来源）
    }

    override func drawKnob() {
        let k = rect(for: .knob)
        let width: CGFloat = 3
        let rect = NSRect(x: k.midX - width / 2, y: k.minY + 2,
                          width: width, height: max(0, k.height - 4))
        NSColor.secondaryLabelColor.withAlphaComponent(0.5).setFill()
        NSBezierPath(roundedRect: rect, xRadius: width / 2, yRadius: width / 2).fill()
    }
}

/// 递归把视图树里的 NSScrollView 滚动条换成细版。已是细版则跳过，避免 layout 阶段反复赋值触发递归。
extension NSView {
    func installThinScrollers() {
        if let scroll = self as? NSScrollView {
            if !(scroll.verticalScroller is ThinScroller) {
                scroll.scrollerStyle = .overlay
                scroll.drawsBackground = false
                scroll.backgroundColor = .clear
                scroll.autohidesScrollers = true
                scroll.verticalScroller = ThinScroller()
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        for sub in subviews { sub.installThinScrollers() }
    }
}

/// 面板宿主视图：SwiftUI 会在视图更新时重建内部 NSScrollView，
/// 所以在每次 layout 后都重新安装细滚动条（内部有幂等判断，不会递归）。
final class PanelHostingView: NSHostingView<PromptPanelView> {
    override func layout() {
        super.layout()
        installThinScrollers()
    }
}
