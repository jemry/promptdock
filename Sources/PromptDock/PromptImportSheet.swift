import AppKit
import PromptDockCore
import SwiftUI
import UniformTypeIdentifiers

/// 设置窗口「✨ 智能导入」工作台状态模型（spec 9.11）。
@MainActor @Observable
final class PromptImportModel {
    enum Step: Equatable { case input, analyzing, review }
    enum ContentViewMode: Equatable { case edit, diff }

    var step: Step = .input
    var rawText: String = ""
    /// 本次整理选用的模型服务名；空串表示跟随全局默认服务。
    var selectedProvider: String = ""
    var progressText: String = ""
    var completedChunks: Int = 0
    var totalChunks: Int = 0
    var errorMessage: String?

    var drafts: [PromptImportDraft] = []
    var selectedDraftID: UUID?
    var contentMode: ContentViewMode = .edit
    var isImporting: Bool = false
    /// 当前审核内容是否未经模型整理（0ms 原样载入），用于按需展示「✨ AI 拆分/整理」入口。
    var isDirectDraft: Bool = false

    var suggestsAISplit: Bool {
        isDirectDraft && PromptImportChunker.looksLikeMultiplePrompts(rawText)
    }

    let settings: AppSettings
    let existingPrompts: [Prompt]
    let existingGroups: [String]
    let existingCategories: [String: [String]]
    let onImport: ([Prompt]) -> String?

    private var analyzeTask: Task<Void, Never>?

    init(
        settings: AppSettings,
        existingPrompts: [Prompt],
        existingGroups: [String],
        existingCategories: [String: [String]],
        onImport: @escaping ([Prompt]) -> String?
    ) {
        self.settings = settings
        self.existingPrompts = existingPrompts
        self.existingGroups = existingGroups
        self.existingCategories = existingCategories
        self.onImport = onImport
    }

    var providerNames: [String] {
        settings.providers.keys.sorted()
    }

    var estimatedChunks: Int {
        PromptImportChunker.chunk(rawText).count
    }

    var selectedDraftIndex: Int? {
        guard let id = selectedDraftID else { return nil }
        return drafts.firstIndex { $0.id == id }
    }

    var selectedCount: Int {
        drafts.filter(\.selected).count
    }

    var selectedSnippetCount: Int {
        drafts.filter { $0.selected && $0.type == .snippet }.count
    }

    var selectedActionCount: Int {
        drafts.filter { $0.selected && $0.type == .action }.count
    }

    var allSelected: Bool {
        !drafts.isEmpty && drafts.allSatisfy(\.selected)
    }

    /// 下拉菜单可选分组：合并现有分组与本批模型推荐的新分组。
    var allAvailableGroups: [String] {
        var result = existingGroups
        for d in drafts {
            let g = d.group.trimmingCharacters(in: .whitespaces)
            if !g.isEmpty, g != PromptGroups.defaultName, g != PromptGroups.favoritesName, !result.contains(g) {
                result.append(g)
            }
        }
        return result
    }

    func allAvailableCategories(in group: String) -> [String] {
        let clean = group.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, clean != PromptGroups.defaultName else { return [] }
        var result = existingCategories[clean] ?? []
        for d in drafts where d.group.trimmingCharacters(in: .whitespaces) == clean {
            let c = d.category.trimmingCharacters(in: .whitespaces)
            if !c.isEmpty, !result.contains(c) {
                result.append(c)
            }
        }
        return result
    }

    func pasteFromClipboard() {
        if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
            rawText = text
            errorMessage = nil
        } else {
            errorMessage = "剪贴板里没有文本内容"
        }
    }

    func loadFromFile() {
        let panel = NSOpenPanel()
        panel.title = "选择包含提示词的文本或 Markdown 文件"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        var types: [UTType] = [.plainText, .utf8PlainText]
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        if let markdown = UTType(filenameExtension: "markdown") { types.append(markdown) }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            rawText = try String(contentsOf: url, encoding: .utf8)
            errorMessage = nil
        } catch {
            errorMessage = "读取文件失败：\(error.localizedDescription)"
        }
    }

    func startAnalyze() {
        let chunks = PromptImportChunker.chunk(rawText)
        guard !chunks.isEmpty else {
            errorMessage = PromptImportError.emptyInput.localizedDescription
            return
        }

        let target: LLMTarget
        let apiKey: String?
        do {
            target = try PromptImportService.resolveTarget(providerName: selectedProvider, settings: settings)
            // 设置窗口是可交互窗口，readAPIKey 触发的钥匙串授权框可正常输入
            apiKey = KeychainStore.readAPIKey(provider: target.provider.name)
        } catch {
            errorMessage = "无法调用模型：\(error.localizedDescription)"
            return
        }

        errorMessage = nil
        step = .analyzing
        completedChunks = 0
        totalChunks = chunks.count
        let providerLabel = "\(target.provider.name) · \(target.model)"
        progressText = chunks.count > 1
            ? "正在请 \(providerLabel) 整理第 1 / \(chunks.count) 段…"
            : "正在请 \(providerLabel) 拆分并整理提示词…"

        let sourceSnapshot = rawText
        let existingPrompts = self.existingPrompts
        let existingGroups = self.existingGroups
        let existingCategories = self.existingCategories
        let settings = self.settings
        let started = Date()
        Log.info("智能导入开始：输入 \(sourceSnapshot.count) 字，共 \(chunks.count) 段，服务 \(providerLabel)")

        analyzeTask?.cancel()
        analyzeTask = Task { @MainActor [weak self] in
            var collected: [PromptImportDraft] = []
            var lastError: String?

            for (idx, chunk) in chunks.enumerated() {
                if Task.isCancelled { return }
                self?.completedChunks = idx
                self?.progressText = chunks.count > 1
                    ? "正在请 \(providerLabel) 整理第 \(idx + 1) / \(chunks.count) 段…"
                    : "正在请 \(providerLabel) 拆分并整理提示词…"

                let (system, user) = PromptImportService.buildPrompts(
                    text: chunk,
                    existingGroups: existingGroups,
                    existingCategories: existingCategories
                )
                do {
                    let request = try LLMRequestBuilder.build(
                        RenderedAction(system: system, userMessage: user, output: .show),
                        target: target,
                        apiKey: apiKey,
                        defaultEffort: settings.llm.effort
                    )
                    var output = ""
                    let stream = LLMClient.stream(request, protocol: target.provider.protocolType) {
                        LLMClient.sessionConfiguration(proxy: settings.network.proxy)
                    }
                    for try await event in stream {
                        if Task.isCancelled { return }
                        switch event {
                        case .text(let part): output += part
                        case .error(let type, let message):
                            throw LLMError("模型返回错误：\(message.isEmpty ? type : message)")
                        default: break
                        }
                    }
                    do {
                        let parsed = try PromptImportService.parse(
                            output,
                            sourceText: sourceSnapshot,
                            existingPrompts: existingPrompts,
                            existingGroups: existingGroups,
                            existingCategories: existingCategories
                        )
                        collected.append(contentsOf: parsed)
                    } catch PromptImportError.noPromptsFound {
                        // 长文中纯导语段跳过；单段或全部返回空数组时后面自动兜底为单条原样草稿，不阻断保存
                        continue
                    }
                } catch {
                    if Task.isCancelled { return }
                    lastError = error.localizedDescription
                    break
                }
            }

            guard let self, !Task.isCancelled else { return }
            self.completedChunks = chunks.count
            let elapsed = String(format: "%.1fs", Date().timeIntervalSince(started))

            if let lastError, collected.isEmpty {
                Log.error("智能导入失败（\(elapsed)）：\(lastError)")
                self.errorMessage = lastError
                self.step = .input
                return
            }
            if collected.isEmpty {
                if let fallback = PromptImportService.makeDirectDraft(
                    from: sourceSnapshot, existingPrompts: existingPrompts
                ) {
                    Log.info("智能导入模型未拆分（\(elapsed)），自动回退为单条原样草稿")
                    self.drafts = [fallback]
                    self.selectedDraftID = fallback.id
                    self.isDirectDraft = true
                    self.contentMode = .edit
                    self.errorMessage = nil
                    self.step = .review
                    return
                }
                Log.info("智能导入结束（\(elapsed)）：未识别到提示词")
                self.errorMessage = PromptImportError.noPromptsFound.localizedDescription
                self.step = .input
                return
            }

            Log.info("智能导入解析完成（\(elapsed)）：识别 \(collected.count) 条")
            self.drafts = collected
            self.selectedDraftID = collected.first?.id
            self.isDirectDraft = false
            self.contentMode = .edit
            self.errorMessage = lastError.map { "部分段落出错（已保留已解析的 \(collected.count) 条）：\($0)" }
            self.step = .review
        }
    }

    func cancelAnalyze() {
        analyzeTask?.cancel()
        analyzeTask = nil
        step = .input
    }

    /// 跳过模型，直接把当前文本作为 1 条原样草稿进入审核页（适合短指令或单条快速入库）。
    func proceedDirectlyAsSingle() {
        guard let draft = PromptImportService.makeDirectDraft(from: rawText, existingPrompts: existingPrompts) else {
            errorMessage = PromptImportError.emptyInput.localizedDescription
            return
        }
        errorMessage = nil
        drafts = [draft]
        selectedDraftID = draft.id
        isDirectDraft = true
        contentMode = .edit
        step = .review
    }

    func toggleSelectAll() {
        let target = !allSelected
        for i in drafts.indices { drafts[i].selected = target }
    }

    func applyBatchGroup(_ group: String, category: String = "") {
        let cleanGroup = group.trimmingCharacters(in: .whitespaces)
        let isDefault = cleanGroup.isEmpty || cleanGroup == PromptGroups.defaultName
        for i in drafts.indices where drafts[i].selected {
            drafts[i].group = isDefault ? "" : cleanGroup
            drafts[i].category = isDefault ? "" : category.trimmingCharacters(in: .whitespaces)
        }
    }

    func switchSelectedType(to newType: PromptType) {
        guard let i = selectedDraftIndex else { return }
        drafts[i].switchType(to: newType, sourceText: rawText)
    }

    func restoreSelectedOriginal() {
        guard let i = selectedDraftIndex else { return }
        drafts[i].restoreOriginal(sourceText: rawText)
    }

    func updateSelectedContent(_ newText: String) {
        guard let i = selectedDraftIndex else { return }
        drafts[i].content = newText
        drafts[i].refreshDiff(sourceText: rawText)
    }

    /// 校验并立即落盘；成功返回 true 以便关闭工作台。
    func commitImport() -> Bool {
        guard selectedCount > 0 else {
            errorMessage = "请至少勾选一条要导入的提示词"
            return false
        }
        isImporting = true
        defer { isImporting = false }

        do {
            let prompts = try PromptImportService.buildPromptsToImport(
                from: drafts,
                existingIDs: Set(existingPrompts.map(\.id))
            )
            if let failure = onImport(prompts) {
                errorMessage = failure
                return false
            }
            errorMessage = nil
            return true
        } catch {
            errorMessage = "\(error)"
            return false
        }
    }
}

// MARK: - 工作台 Sheet 视图

struct PromptImportSheetView: View {
    @Bindable var model: PromptImportModel
    var onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Rectangle().fill(GlassTheme.divider).frame(height: 1)

            switch model.step {
            case .input:
                inputBody
            case .analyzing:
                analyzingBody
            case .review:
                reviewBody
            }

            Rectangle().fill(GlassTheme.divider).frame(height: 1)
            footerBar
        }
        .frame(minWidth: 820, idealWidth: 860, minHeight: 540, idealHeight: 610)
        .background(GlassTheme.canvas)
    }

    // MARK: 顶栏

    private var headerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "sparkles")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(GlassTheme.emeraldDark)
                Text("智能导入提示词")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(GlassTheme.ink)
            }

            stepBadge

            Spacer()

            if model.step == .input || model.step == .review {
                HStack(spacing: 6) {
                    Text("模型服务")
                        .font(.system(size: 11.5))
                        .foregroundStyle(GlassTheme.inkSub)
                        .lineLimit(1)
                        .fixedSize()
                    Picker("", selection: $model.selectedProvider) {
                        Text("跟随默认 (\(model.settings.llm.provider))").tag("")
                        ForEach(model.providerNames, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 155)
                }
            }

            if model.step == .input {
                GlassActionButton(title: "粘贴剪贴板") { model.pasteFromClipboard() }
                GlassActionButton(title: "选择文件…") { model.loadFromFile() }
            } else if model.step == .review {
                GlassActionButton(
                    title: model.isDirectDraft ? "✨ AI 整理 / 拆分" : "✨ 重新 AI 整理",
                    primary: model.suggestsAISplit
                ) {
                    model.startAnalyze()
                }
                .help("调用所选模型自动拆分多条、补全关键词、推荐分类与划词动作")
            }

            Button {
                model.cancelAnalyze()
                onDismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(GlassTheme.inkSub)
            }
            .buttonStyle(.plain)
            .help("关闭")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(GlassTheme.cardBg)
    }

    private var stepBadge: some View {
        let label: String = switch model.step {
        case .input: "1/2 粘贴文章或提示词"
        case .analyzing: "整理中…"
        case .review: model.isDirectDraft ? "2/2 原样快速确认" : "2/2 核对分类、动作与 Diff"
        }
        return SettingsPillBadge(text: label, tone: model.step == .review ? .ok : .neutral)
    }

    // MARK: 阶段 1：输入原文

    private var inputBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.rawText)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(GlassTheme.cardBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(GlassTheme.divider, lineWidth: 1)
                    )

                if model.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("把文章、提示词合集或单条提示词粘贴到这里，或点右上角「选择文件…」导入 .md / .txt。\n\n整理规则：\n• 尽量保持原文措辞，自动去除编号、外层引号与解说杂音\n• 自动将 [占位符] 转为 {{占位符}}，并积极识别可做成「划词动作」的条目\n• 结合你现有的分组与分类推荐归类，所有修改均提供原文 Diff 对比与一键还原")
                        .font(.system(size: 12.5))
                        .foregroundStyle(GlassTheme.inkSub)
                        .padding(16)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 10) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 11.5))
                    .foregroundStyle(GlassTheme.emeraldDark)
                Text("隐私边界：仅发送此处文本与现有分组/分类名称，不发送你已有提示词的正文。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(GlassTheme.inkSub)
                Spacer()
                if !model.rawText.isEmpty {
                    Text("\(model.rawText.count) 字 · 预计 \(max(1, model.estimatedChunks)) 段")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(GlassTheme.inkSub)
                }
            }
        }
        .padding(18)
    }

    // MARK: 阶段 2：整理中

    private var analyzingBody: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
            Text(model.progressText)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(GlassTheme.ink)
            if model.totalChunks > 1 {
                ProgressView(value: Double(model.completedChunks), total: Double(model.totalChunks))
                    .frame(width: 280)
                    .tint(GlassTheme.emerald)
            }
            Text("正在拆分条目、保持原文并推荐分类与划词动作，稍候片刻…")
                .font(.system(size: 12))
                .foregroundStyle(GlassTheme.inkSub)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 阶段 3：左右分栏审核工作台

    private var reviewBody: some View {
        HStack(spacing: 0) {
            reviewSidebar
                .frame(width: 295)
                .background(GlassTheme.sidebarBg)

            Rectangle().fill(GlassTheme.divider).frame(width: 1)

            if let idx = model.selectedDraftIndex {
                reviewDetail(index: idx)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(GlassTheme.cardBg)
            } else {
                Text("选择左侧条目查看详情与原文 Diff")
                    .font(.system(size: 13))
                    .foregroundStyle(GlassTheme.inkSub)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(GlassTheme.cardBg)
            }
        }
    }

    private var reviewSidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    model.toggleSelectAll()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: model.allSelected ? "checkmark.square.fill" : "square")
                            .font(.system(size: 13))
                            .foregroundStyle(model.allSelected ? GlassTheme.emeraldDark : GlassTheme.inkSub)
                        Text("全选 (\(model.selectedCount)/\(model.drafts.count))")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(GlassTheme.ink)
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                Menu {
                    Button("常用（不分组）") { model.applyBatchGroup("") }
                    if !model.allAvailableGroups.isEmpty { Divider() }
                    ForEach(model.allAvailableGroups, id: \.self) { group in
                        Button(group) { model.applyBatchGroup(group) }
                    }
                } label: {
                    Text("批量归组 ▾")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(GlassTheme.emeraldDark)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(GlassTheme.emerald.opacity(0.11), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(model.selectedCount == 0)
                .help("将所有已勾选条目统一归入指定分组")
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach($model.drafts) { $draft in
                        reviewRow(draft: $draft)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        }
    }

    private func reviewRow(draft: Binding<PromptImportDraft>) -> some View {
        let item = draft.wrappedValue
        let isFocused = model.selectedDraftID == item.id
        let isAction = item.type == .action
        let newGroup = PromptImportService.isNewGroup(item.group, existingGroups: model.existingGroups)
        let newCat = PromptImportService.isNewCategory(item.category, in: item.group, existingCategories: model.existingCategories)
        let groupLabel: String = {
            let g = item.group.trimmingCharacters(in: .whitespaces)
            let c = item.category.trimmingCharacters(in: .whitespaces)
            if g.isEmpty { return "常用" }
            return c.isEmpty ? g : "\(g) · \(c)"
        }()

        return HStack(alignment: .top, spacing: 7) {
            Button {
                draft.wrappedValue.selected.toggle()
            } label: {
                Image(systemName: item.selected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13.5))
                    .foregroundStyle(item.selected ? GlassTheme.emeraldDark : GlassTheme.inkSub.opacity(0.6))
                    .padding(.top, 2)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(isAction ? Color(red: 0.557, green: 0.306, blue: 0.776) : GlassTheme.emerald)
                        .frame(width: 7, height: 7)
                    Text(item.title.isEmpty ? "（未命名）" : item.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(item.selected ? GlassTheme.ink : GlassTheme.inkSub)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    diffMiniBadge(item.diff.level)
                }

                HStack(spacing: 4) {
                    Text(groupLabel)
                        .font(.system(size: 10.5))
                        .foregroundStyle(GlassTheme.inkSub)
                        .lineLimit(1)
                    if newGroup || newCat {
                        Text("+新")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(GlassTheme.emeraldDark)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(GlassTheme.emerald.opacity(0.13), in: Capsule())
                    }
                    if isAction {
                        Text("动作")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.557, green: 0.306, blue: 0.776))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color(red: 0.557, green: 0.306, blue: 0.776).opacity(0.12), in: Capsule())
                    }
                    if item.duplicateMatch != nil {
                        Text("疑似重复")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.72, green: 0.36, blue: 0.04))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.15), in: Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isFocused ? GlassTheme.cardBg : Color.clear)
                .shadow(color: isFocused ? .black.opacity(0.05) : .clear, radius: 2, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isFocused ? GlassTheme.emerald.opacity(0.35) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectedDraftID = item.id
        }
    }

    private func diffMiniBadge(_ level: PromptImportDiff.ChangeLevel) -> some View {
        let (text, fg, bg): (String, Color, Color) = switch level {
        case .exact:
            ("原样", GlassTheme.emeraldDark, GlassTheme.emerald.opacity(0.12))
        case .placeholderOnly:
            ("占位符", Color(red: 0.14, green: 0.44, blue: 0.76), Color.blue.opacity(0.11))
        case .modified:
            ("有改动", Color(red: 0.72, green: 0.36, blue: 0.04), Color.orange.opacity(0.15))
        }
        return Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(bg, in: Capsule())
            .fixedSize()
    }

    // MARK: 审核右侧详情

    private func reviewDetail(index: Int) -> some View {
        // 安全快照，避免 SwiftUI 销毁视图时越界读取
        let snapshot = model.drafts[index]
        let titleBinding = Binding<String>(
            get: { model.drafts.indices.contains(index) ? model.drafts[index].title : snapshot.title },
            set: { if model.drafts.indices.contains(index) { model.drafts[index].title = $0 } }
        )
        let keywordsBinding = Binding<String>(
            get: { model.drafts.indices.contains(index) ? model.drafts[index].keywords : snapshot.keywords },
            set: { if model.drafts.indices.contains(index) { model.drafts[index].keywords = $0 } }
        )
        let groupBinding = Binding<String>(
            get: { model.drafts.indices.contains(index) ? model.drafts[index].group : snapshot.group },
            set: { if model.drafts.indices.contains(index) { model.drafts[index].group = $0 } }
        )
        let categoryBinding = Binding<String>(
            get: { model.drafts.indices.contains(index) ? model.drafts[index].category : snapshot.category },
            set: { if model.drafts.indices.contains(index) { model.drafts[index].category = $0 } }
        )
        let typeBinding = Binding<PromptType>(
            get: { model.drafts.indices.contains(index) ? model.drafts[index].type : snapshot.type },
            set: { model.switchSelectedType(to: $0) }
        )
        let outputBinding = Binding<OutputMode?>(
            get: { model.drafts.indices.contains(index) ? model.drafts[index].output : snapshot.output },
            set: { if model.drafts.indices.contains(index) { model.drafts[index].output = $0 } }
        )
        let contentBinding = Binding<String>(
            get: { model.drafts.indices.contains(index) ? model.drafts[index].content : snapshot.content },
            set: { model.updateSelectedContent($0) }
        )

        let isNewGroup = PromptImportService.isNewGroup(snapshot.group, existingGroups: model.existingGroups)
        let isNewCat = PromptImportService.isNewCategory(snapshot.category, in: snapshot.group, existingCategories: model.existingCategories)
        let categories = model.allAvailableCategories(in: snapshot.group)

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if model.suggestsAISplit {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(GlassTheme.emeraldDark)
                        Text("检测到内容可能包含多条提示词，可一键交给 AI 拆成多条并自动分类。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(GlassTheme.ink)
                        Spacer()
                        Button("✨ AI 拆分整理") { model.startAnalyze() }
                            .font(.system(size: 11, weight: .semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(GlassTheme.emeraldDark)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(GlassTheme.emerald.opacity(0.16), in: Capsule())
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(GlassTheme.emerald.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(GlassTheme.emerald.opacity(0.24), lineWidth: 0.8))
                }

                // 1. 类型与动作推荐提示
                HStack(spacing: 12) {
                    field("条目类型") {
                        Picker("", selection: typeBinding) {
                            Text("✦ 提示词片段").tag(PromptType.snippet)
                            Text("⚡ 划词动作").tag(PromptType.action)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                    }

                    if snapshot.type == .action {
                        field("结果输出方式") {
                            Picker("", selection: outputBinding) {
                                Text("面板内展示").tag(OutputMode?.some(.show))
                                Text("替换原选区").tag(OutputMode?.some(.replace))
                                Text("复制到剪贴板").tag(OutputMode?.some(.copy))
                            }
                            .labelsHidden()
                        }
                    }
                }

                if snapshot.aiSuggestedAction {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Color(red: 0.557, green: 0.306, blue: 0.776))
                        if snapshot.type == .action {
                            Text("AI 建议做成划词动作：\(snapshot.actionReason.isEmpty ? "适合直接对选中文本执行" : snapshot.actionReason)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(GlassTheme.ink)
                            Spacer()
                            Button("改回普通提示词") { model.switchSelectedType(to: .snippet) }
                                .font(.system(size: 11, weight: .medium))
                                .buttonStyle(.plain)
                                .foregroundStyle(GlassTheme.emeraldDark)
                        } else {
                            Text("已按你的选择改为普通提示词（AI 原本建议为划词动作）")
                                .font(.system(size: 11.5))
                                .foregroundStyle(GlassTheme.inkSub)
                            Spacer()
                            Button("恢复为划词动作") { model.switchSelectedType(to: .action) }
                                .font(.system(size: 11, weight: .medium))
                                .buttonStyle(.plain)
                                .foregroundStyle(Color(red: 0.557, green: 0.306, blue: 0.776))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(red: 0.557, green: 0.306, blue: 0.776).opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                if let dup = snapshot.duplicateMatch {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.orange)
                        Text("与已有条目「\(dup.title)」相似度 \(Int((dup.score * 100).rounded()))%，已默认取消勾选；如仍需导入可在左侧重新勾选。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color(red: 0.62, green: 0.30, blue: 0.03))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
                }

                if !snapshot.diff.sourceAnchored {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.orange)
                        Text("原始摘录未在输入全文中精确匹配到，建议核对下方正文是否与文章一致。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color(red: 0.62, green: 0.30, blue: 0.03))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                // 2. 标题与关键词
                HStack(spacing: 12) {
                    field("标题") {
                        TextField("显示名称", text: titleBinding)
                            .textFieldStyle(.roundedBorder)
                    }
                    field("关键词（逗号分隔）") {
                        TextField("如 思考, 批评", text: keywordsBinding)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                // 3. 分组与分类（宽松推荐 + 随时手调）
                HStack(spacing: 12) {
                    field(isNewGroup ? "分组（+新分组）" : "分组") {
                        HStack(spacing: 4) {
                            TextField("留空归入「常用」，可输入新组名", text: groupBinding)
                                .textFieldStyle(.roundedBorder)
                            Menu {
                                Button("常用（不分组）") {
                                    groupBinding.wrappedValue = ""
                                    categoryBinding.wrappedValue = ""
                                }
                                if !model.allAvailableGroups.isEmpty { Divider() }
                                ForEach(model.allAvailableGroups, id: \.self) { g in
                                    Button(g) {
                                        if g != snapshot.group, !model.allAvailableCategories(in: g).contains(snapshot.category) {
                                            categoryBinding.wrappedValue = ""
                                        }
                                        groupBinding.wrappedValue = g
                                    }
                                }
                            } label: { Image(systemName: "chevron.up.chevron.down") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                .help("选择分组")
                        }
                    }

                    field(isNewCat ? "分类（+新分类）" : "分类") {
                        HStack(spacing: 4) {
                            TextField("二级分类，可选", text: categoryBinding)
                                .textFieldStyle(.roundedBorder)
                            Menu {
                                Button("不分类") { categoryBinding.wrappedValue = "" }
                                if !categories.isEmpty { Divider() }
                                ForEach(categories, id: \.self) { c in
                                    Button(c) { categoryBinding.wrappedValue = c }
                                }
                            } label: { Image(systemName: "chevron.up.chevron.down") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                .disabled(snapshot.group.trimmingCharacters(in: .whitespaces).isEmpty)
                                .help("选择分类")
                        }
                    }
                }

                // 4. 正文编辑 / 原文 Diff 对比
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Picker("", selection: $model.contentMode) {
                            Text("编辑正文").tag(PromptImportModel.ContentViewMode.edit)
                            Text("对比原文 (Diff)").tag(PromptImportModel.ContentViewMode.diff)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 210)

                        diffStatusPill(snapshot.diff.level)

                        Spacer()

                        if snapshot.diff.level != .exact, !snapshot.sourceExcerpt.isEmpty {
                            Button {
                                model.restoreSelectedOriginal()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.uturn.backward")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text("还原原文")
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                                .foregroundStyle(GlassTheme.emeraldDark)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(GlassTheme.emerald.opacity(0.11), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("放弃占位符与文字微调，恢复为文章中的原始正文")
                        }
                    }

                    if model.contentMode == .edit {
                        TextEditor(text: contentBinding)
                            .font(.system(size: 12.5, design: .monospaced))
                            .frame(minHeight: 165)
                            .padding(6)
                            .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(GlassTheme.divider, lineWidth: 1))
                    } else {
                        diffComparisonView(snapshot)
                    }
                }
            }
            .padding(18)
        }
    }

    private func diffStatusPill(_ level: PromptImportDiff.ChangeLevel) -> some View {
        let tone: SettingsBadgeTone = switch level {
        case .exact: .ok
        case .placeholderOnly: .neutral
        case .modified: .warn
        }
        return SettingsPillBadge(text: level.label, tone: tone)
    }

    private func diffComparisonView(_ draft: PromptImportDraft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(buildDiffAttributedString(draft.diff.segments))
                .font(.system(size: 13))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, minHeight: 145, alignment: .topLeading)
                .padding(12)
                .background(GlassTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(GlassTheme.divider, lineWidth: 1))

            HStack(spacing: 14) {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.red.opacity(0.22)).frame(width: 10, height: 10)
                    Text("红色删除线 = 原文被去掉的部分")
                }
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(GlassTheme.emerald.opacity(0.25)).frame(width: 10, height: 10)
                    Text("绿色高亮 = 新增或转换后的部分")
                }
                Spacer()
            }
            .font(.system(size: 11))
            .foregroundStyle(GlassTheme.inkSub)
        }
    }

    private func buildDiffAttributedString(_ segments: [PromptImportDiff.Segment]) -> AttributedString {
        var result = AttributedString()
        for seg in segments {
            var part = AttributedString(seg.text)
            switch seg.kind {
            case .equal:
                part.foregroundColor = GlassTheme.ink
            case .delete:
                part.foregroundColor = Color(red: 0.76, green: 0.14, blue: 0.20)
                part.backgroundColor = Color.red.opacity(0.14)
                part.strikethroughStyle = .single
            case .insert:
                part.foregroundColor = GlassTheme.emeraldDark
                part.backgroundColor = GlassTheme.emerald.opacity(0.18)
                part.font = .system(size: 13, weight: .semibold)
            }
            result.append(part)
        }
        return result
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.62))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 底栏

    private var footerBar: some View {
        HStack(spacing: 10) {
            if model.step == .review {
                GlassActionButton(title: "← 返回原文") {
                    model.errorMessage = nil
                    model.step = .input
                }
                Text("已选 \(model.selectedCount) 条（\(model.selectedSnippetCount) 提示词 · \(model.selectedActionCount) 动作）")
                    .font(.system(size: 11.5))
                    .foregroundStyle(GlassTheme.inkSub)
                    .lineLimit(1)
            }

            if let err = model.errorMessage {
                Text(err)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.78, green: 0.14, blue: 0.22))
                    .lineLimit(2)
            }

            Spacer()

            switch model.step {
            case .input:
                let emptyInput = model.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                GlassActionButton(title: "取消") { onDismiss() }
                GlassActionButton(title: "直接按单条存") {
                    model.proceedDirectlyAsSingle()
                }
                .disabled(emptyInput)
                .help("跳过大模型，直接作为 1 条原样提示词进入确认页")
                GlassActionButton(title: "✨ 开始整理", primary: true) {
                    model.startAnalyze()
                }
                .disabled(emptyInput)

            case .analyzing:
                GlassActionButton(title: "取消整理", danger: true) {
                    model.cancelAnalyze()
                }

            case .review:
                GlassActionButton(title: "取消") { onDismiss() }
                GlassActionButton(title: "导入选中的 \(model.selectedCount) 条（立即生效）", primary: true) {
                    if model.commitImport() {
                        onDismiss()
                    }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(model.selectedCount == 0 || model.isImporting)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(GlassTheme.cardBg)
    }
}
