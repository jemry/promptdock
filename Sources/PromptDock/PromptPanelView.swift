import PromptDockCore
import AppKit
import SwiftUI

// 应用主题色：低饱和深松绿 #3F7D5B（克制、不荧光，适配暖色毛玻璃背景）
extension Color {
    static let dockAccent = Color(red: 63 / 255, green: 125 / 255, blue: 91 / 255)
}
extension NSColor {
    static let dockAccent = NSColor(srgbRed: 63 / 255, green: 125 / 255, blue: 91 / 255, alpha: 1)
}

struct PromptPanelView: View {
    @Bindable var model: PanelModel
    var onActivate: (PanelCommand) -> Void
    /// 面板内新增表单保存：参数为（名称、关键词、内容、分组、分类，nil=常用/不分类），返回 nil 成功，否则为表单内显示的错误信息。
    var onAddPrompt: (String, [String], String, String?, String?) -> String? = { _, _, _, _, _ in nil }
    /// 编辑表单保存：参数为（打开表单时的原条目、名称、关键词、内容、分组、分类），返回 nil 成功。
    /// id 不随改名变化（使用统计按 id 关联）；原条目用于检测编辑期间的外部修改。
    var onUpdatePrompt: (Prompt, String, [String], String, String?, String?) -> String? = { _, _, _, _, _, _ in nil }
    /// 删除条目：返回 nil 成功。
    var onDeletePrompt: (String) -> String? = { _ in nil }
    /// ✨ 直接用大模型跑该条（输入=剪贴板文本，spec 8.1）。
    var onRunPrompt: (Prompt) -> Void = { _ in }
    /// ⭐ 收藏切换（spec 8.1）：AppDelegate 落盘并回写 model.favorites。
    var onToggleFavorite: (String) -> Void = { _ in }
    /// 分组/分类批量操作（spec 8.1，2026-12-03）：返回 nil 成功，否则为错误信息（面板 notice 显示）。
    var onBatchEdit: (PromptBatchEdit) -> String? = { _ in nil }
    /// 新建空分组（「新增分组」Tab）：返回 nil 成功，否则为错误信息。
    var onCreateGroup: (String) -> String? = { _ in nil }
    /// 在指定分组下新建空分类：参数（分类名、组名），返回 nil 成功。
    var onCreateCategory: (String, String) -> String? = { _, _ in nil }
    /// 表单内「生成关键词」：从内容文本提炼搜索关键词，回调返回（空数组=失败）。
    var onGenerateKeywords: (String, @escaping ([String]) -> Void) -> Void = { _, _ in }
    /// 结果页/生成中点击返回箭头：由外部取消进行中的请求，模型状态由 backToChoosing 处理。
    var onBack: () -> Void = {}
    /// 🔊 朗读/停止朗读：参数为要读的文本（动作面板读选中原文，结果页读模型输出）。
    var onToggleSpeech: (String) -> Void = { _ in }
    /// 顶部栏 ✕：丢弃误判的选区，切到输入模式（spec 9.2）。
    var onDiscardSelection: () -> Void = {}
    /// ⭐ 收藏到词汇表（spec 9.8）：（原文、模型解释、音标释义，回调收藏结果）。
    /// 异步：收藏时先用模型把解释提炼成精简要点。
    var onFavorite: (String, String, PhoneticInfo?, @escaping (FavoriteResult) -> Void) -> Void = { _, _, _, _ in }
    /// 外部收藏确认条的「收藏」按钮（与 ↩ 同一路径）。
    var onConfirmCapture: (ExternalCapture) -> Void = { _ in }
    /// 📑 存入笔记：原文 + 结果按 clipArchive 配置写入笔记目录（2026-12-09 收编）。
    var onArchiveToNote: () -> Void = {}
    /// 日程确认卡（spec 9.9）：类型切换、写入、撤销。
    var onToggleScheduleKind: () -> Void = {}
    var onConfirmSchedule: () -> Void = {}
    var onUndoSchedule: () -> Void = {}

    @FocusState private var searchFocused: Bool
    @FocusState private var addTitleFocused: Bool

    private var isActionMode: Bool { model.mode != .prompts }
    /// 结果阶段：⌥⇧Space 动作执行中/完成/失败，或 ⌥Space 面板 ✨ 跑模型中。
    private var showsResult: Bool {
        (isActionMode || model.runningPrompt != nil) && model.phase != .choosing
    }
    private var isEditing: Bool { model.editingPrompt != nil }
    /// 日程动作（output: schedule）的结果阶段：解析中、确认卡、失败。
    private var isScheduleResult: Bool { showsResult && model.activeOutputMode == .schedule }

    var body: some View {
        VStack(spacing: 0) {
            if showsResult { resultHeader }
            else if model.isFormActive { formHeader }
            else { searchField }
            if let notice = model.notice {
                // 克制版提示条：淡灰胶囊 + 次级小字，替代原先的大段橙色文字（视觉过重）
                HStack(spacing: 4) {
                    Image(systemName: "info.circle").font(.caption2)
                    Text(notice).font(.caption)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(.quaternary.opacity(0.5)))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
            if let pending = model.pendingDelete, !model.isFormActive, !showsResult { deleteConfirmBar(pending) }
            if let capture = model.pendingCapture, !model.isFormActive, !showsResult { captureConfirmBar(capture) }
            if isActionMode && !showsResult && !model.isFormActive { selectionBar }
            if !isActionMode && !showsResult && !model.isFormActive && model.hasGroups { groupBar }
            if model.fallbackActive && !showsResult && !model.isFormActive { fallbackBar }
            hairline
            if model.isScheduleCard {
                ScheduleCardView(model: model, onToggleKind: onToggleScheduleKind,
                                 onConfirm: onConfirmSchedule, onUndo: onUndoSchedule)
            } else if showsResult {
                resultBody
            } else if model.isFormActive {
                promptForm
            } else {
                HStack(spacing: 0) {
                    resultList.frame(width: 300)
                    verticalHairline
                    preview
                }
            }
            hairline
            footer
        }
        .frame(width: 720, height: 420)
        .background(VisualEffectBackground())
        .tint(Color.dockAccent)
        .onChange(of: model.focusRequest, initial: true) { searchFocused = true }
        .onChange(of: model.addingPrompt) {
            model.keywordRequest += 1; model.generatingKeywords = false; formFocusChanged()
            // 表单关闭（Esc / 保存 / 取消）后清空输入，下次打开是全新状态
            if !model.addingPrompt { model.clearFormState() }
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

    /// 极细分隔线：系统 Divider 在毛玻璃上偏白偏重，这里用 6% 前景色。
    private var hairline: some View {
        Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1)
    }
    private var verticalHairline: some View {
        Rectangle().fill(Color.primary.opacity(0.07)).frame(width: 1)
    }

    // MARK: - 选择阶段

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: isActionMode ? "wand.and.stars" : "magnifyingglass").foregroundStyle(.secondary)
            TextField(
                isActionMode
                    ? (model.isInputFallbackMode ? "输入要处理的内容…（↑↓ 选动作，↩ 执行）" : "选择要执行的动作…")
                    : "搜索提示词…",
                text: $model.query
            )
            .textFieldStyle(.plain)
            .font(.system(size: 20))
            .focused($searchFocused)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
    }

    /// 顶部栏（spec 9.2）：两种模式必须一眼可辨。
    /// 选区模式：「选中 N 字 · 来自 X」+ 摘要 + ✕（误判时一键丢弃）；输入模式：主题绿胶囊突出「直接输入」。
    private var selectionBar: some View {
        let text = model.selectionText
        let oneLine = text.replacingOccurrences(of: "\n", with: " ⏎ ")
        let inputMode = model.isInputFallbackMode
        return HStack(spacing: 6) {
            if inputMode {
                Label("直接输入要处理的内容", systemImage: "square.and.pencil")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.dockAccent)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.dockAccent.opacity(0.12)))
                if !text.isEmpty {
                    Text("输入 \(text.count) 字").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("选中 \(text.count) 字" + (model.selectionSourceApp.map { " · 来自 \($0)" } ?? ""))
                    .font(.caption.weight(.medium))
                    .fixedSize()
                Text(oneLine).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Button { onDiscardSelection() } label: {
                    Image(systemName: "xmark.circle.fill").font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .help("不是你要处理的内容？丢弃选区，改为直接输入")
            }
            Spacer()
            phoneticText
            // 🔊 固定在最右端不随音标伸缩：听清不认识的词；配合回车执行「解释」类动作边听边看
            speechButton(text: text, help: model.isSpeaking ? "停止朗读" : "朗读\(inputMode ? "输入的内容" : "选中的原文")")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    /// 音标 + 简要中文释义（模型异步返回），长在 🔊 左侧，喇叭钉在右端不动。
    @ViewBuilder private var phoneticText: some View {
        if let phonetic = model.phonetic {
            HStack(spacing: 4) {
                Text(phonetic.ipa)
                    .font(.system(.caption, design: .monospaced))
                if let gloss = phonetic.gloss {
                    Text(gloss).font(.caption)
                }
            }
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    /// 🔊/⏹ 组合按钮：朗读中全局显示 ⏹（无论读的是原文还是结果），点击即停。
    private func speechButton(text: String, help: String) -> some View {
        Button { onToggleSpeech(text) } label: {
            Image(systemName: model.isSpeaking ? "stop.circle" : "speaker.wave.2")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .help(help)
    }

    /// ⭐ 收藏到词汇表：提炼中转进度圈，成功后变实心黄星，防重复收藏。
    private var favoriteButton: some View {
        Button { favorite() } label: {
            if model.favoriting {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: model.favorited ? "star.fill" : "star")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(model.favorited ? Color.yellow : .secondary)
        .disabled(model.favoriting
                  || model.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .help(model.favorited ? "已收藏到词汇表" : "收藏到词汇表（自动提炼精简要点）")
    }

    private func favorite() {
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
    }

    private var resultList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.results.enumerated()), id: \.element.prompt.id) { index, item in
                        row(item.prompt,
                            selected: index == model.selection,
                            hovered: model.hoveredID == item.prompt.id,
                            number: index < 10 ? index + 1 : nil)
                            .id(item.prompt.id)
                            .contentShape(Rectangle())
                            .onHover { hovering in model.hoveredID = hovering ? item.prompt.id : nil }
                            // 不用 onTapGesture(count:2)+onTapGesture 组合：SwiftUI 为区分单双击
                            // 会把单击延迟约 300ms（等双击窗口过期），手感明显卡顿（实测踩坑）。
                            // 改为单击立即选中，300ms 内二次点击同一条才视为双击粘贴。
                            .onTapGesture {
                                model.selection = index
                                let now = Date()
                                if let last = model.lastRowClick, now.timeIntervalSince(last.date) < NSEvent.doubleClickInterval,
                                   last.id == item.prompt.id {
                                    model.lastRowClick = nil
                                    onActivate(.paste)
                                } else {
                                    model.lastRowClick = (date: now, id: item.prompt.id)
                                }
                            }
                            .contextMenu {
                                // 编辑/删除只对提示词面板开放（命令条目走设置窗口「终端命令与看板」页）；动作面板的条目仍在设置窗口维护
                                if !isActionMode, model.commandsByID[item.prompt.id] == nil {
                                    moveToMenu(item.prompt)
                                    Divider()
                                    Button("编辑…") { beginEdit(item.prompt) }
                                    Divider()
                                    Button("删除…", role: .destructive) { model.pendingDelete = item.prompt }
                                }
                            }
                    }
                }
                .padding(6)
            }
            .onChange(of: model.selection) {
                if let id = model.selected?.prompt.id { proxy.scrollTo(id) }
            }
            .overlay {
                if model.results.isEmpty {
                    Text(emptyText).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
        }
    }

    private var emptyText: String {
        if !model.query.isEmpty { return isActionMode ? "没有匹配的动作" : "没有匹配的提示词" }
        if !isActionMode, model.activeCategory != nil { return "该分类暂无提示词" }
        return isActionMode ? "还没有动作\n在 prompts.yaml 中添加 type: action 的条目" : "还没有提示词"
    }

    private func row(_ prompt: Prompt, selected: Bool, hovered: Bool, number: Int?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                // 数字角标：提示可按数字键直选（0 = 第 10 条）；搜索中数字是输入内容，角标隐藏
                if let number, model.query.isEmpty, model.phase == .choosing, !model.isFormActive, !model.isInputFallbackMode {
                    Text("\(number == 10 ? 0 : number)")
                        .font(.caption2.monospaced().weight(.medium))
                        .foregroundStyle(selected ? Color.dockAccent : Color.secondary.opacity(0.6))
                        .frame(width: 14)
                }
                // 分类色点：分组条目的归类一目了然（常用组条目无分类，不显示）
                if let category = prompt.category {
                    Circle().fill(categoryColor(category, inGroup: prompt.group ?? model.activeGroup))
                        .frame(width: 6, height: 6)
                }
                Text(prompt.title)
                    .font(.system(size: 14, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                if let cmd = model.commandsByID[prompt.id] {
                    if cmd.sensitive {
                        Text("🔒").font(.caption)
                    } else {
                        Image(systemName: "terminal").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if !prompt.keywords.isEmpty {
                    Text(prompt.keywords.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(selected ? Color.dockAccent.opacity(0.75) : Color.secondary)
                        .lineLimit(1)
                }
                // ✨：剪贴板内容 + 该提示词直接跑大模型，结果在面板内显示（spec 8.1）。
                // 动作面板的输入是选区，不显示，避免和剪贴板输入混淆。
                // 空剪贴板直接禁用：✨ 在行内容易误触，弹警告条太吵，引导进 tooltip
                if !isActionMode {
                    Button { onRunPrompt(prompt) } label: {
                        Image(systemName: "wand.and.stars")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .disabled(!model.clipboardHasText)
                    .help(model.clipboardHasText ? "用大模型处理剪贴板内容" : "剪贴板没有文本：先复制要处理的内容（⌘C）")
                    // ⭐ 收藏（spec 8.1）：已收藏实心常显，未收藏仅悬停显示，避免满屏星标噪音
                    favoriteButton(id: prompt.id, hovered: hovered)
                }
            }
        }
        .foregroundStyle(Color.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 8)
        // 悬停用中性浅底，键盘选中用低饱和绿底 + 内描边 + 左侧圆角指示条，三层都收在同一圆角里
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.dockAccent.opacity(0.13)
                      : hovered ? Color.primary.opacity(0.055) : Color.clear)
        }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.dockAccent.opacity(0.18), lineWidth: 0.5)
            }
        }
        .overlay(alignment: .leading) {
            if selected {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.dockAccent)
                    .frame(width: 3)
                    .padding(.vertical, 9)
                    .padding(.leading, 3)
            }
        }
        .animation(.easeOut(duration: 0.12), value: selected)
        .animation(.easeOut(duration: 0.12), value: hovered)
    }

    private var preview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let cmd = model.selectedCommand {
                    commandPreview(cmd)
                } else {
                    // 分组条目在预览顶部标注归属（色点与列表一致）
                    if let prompt = model.selected?.prompt, let category = prompt.category {
                        HStack(spacing: 5) {
                            Circle().fill(categoryColor(category, inGroup: prompt.group ?? model.activeGroup))
                                .frame(width: 7, height: 7)
                            Text([prompt.group, category].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(model.selected?.prompt.content ?? "")
                        .font(.system(size: 13))
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .padding(14)
        }
    }

    // MARK: 命令预览卡（2026-12-09 收编）：命令文本 + 速拷胶囊 + 解释 + 动作按钮

    private func commandPreview(_ cmd: CommandItem) -> some View {
        let resolved = model.selectedResolvedCommand ?? cmd.cmd
        let displayCommand = resolved.count > 680 ? String(resolved.prefix(680)) + "…" : resolved
        let groupName = cmd.sensitive || cmd.category == PromptGroups.credentialsGroupName
            ? PromptGroups.credentialsGroupName : PromptGroups.commandsGroupName
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Circle().fill(categoryColor(cmd.category, inGroup: groupName))
                    .frame(width: 7, height: 7)
                Text([groupName, cmd.category, cmd.sourceLabel].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if cmd.warn {
                    Text("⚠️ 有风险").font(.caption).foregroundStyle(.orange)
                }
                if cmd.sensitive {
                    Text("🔒 敏感凭据 · 禁止外发").font(.caption).foregroundStyle(.orange)
                }
            }
            Text(displayCommand)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            if resolved.count > 680 {
                Text("共 \(resolved.count) 字符，↩ 粘贴完整内容").font(.caption2).foregroundStyle(.secondary)
            }
            if !cmd.params.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(cmd.params) { param in
                        Text("&lt;\(param.name)&gt;" + (param.defaultValue.isEmpty ? "（投递前手工填）" : " 默认 \(param.defaultValue)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if model.isExplaining {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("解释生成中…").font(.caption).foregroundStyle(.secondary)
                }
            } else if let explain = model.explainCard {
                Text(explain)
                    .font(.system(size: 12))
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.dockAccent.opacity(0.08)))
            }
            if !cmd.desc.isEmpty {
                Text(cmd.desc).font(.caption).frame(maxWidth: .infinity, alignment: .topLeading)
            }
            if !cmd.comment.isEmpty {
                Text(cmd.comment).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            if !cmd.quickTokens.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(cmd.quickTokens, id: \.self) { token in
                            Button {
                                PasteService.copy(token.value)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "doc.on.doc").font(.caption2)
                                    Text(token.label).lineLimit(1)
                                }
                                .font(.caption)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Color.dockAccent.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                            .fixedSize(horizontal: true, vertical: false)
                            .help("复制：\(token.value)")
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                if !cmd.sensitive {
                    Button {
                        onActivate(.explainCommand)
                    } label: {
                        Text(model.explainCard == nil ? "📖 解释 ⌘E" : "收起解释")
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Color.dockAccent)
                    .fixedSize(horizontal: true, vertical: false)
                }
                if resolved.lowercased().hasPrefix("http") {
                    Button {
                        if let url = URL(string: resolved) { NSWorkspace.shared.open(url) }
                    } label: {
                        Text("🌐 打开网页")
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Color.dockAccent)
                    .fixedSize(horizontal: true, vertical: false)
                }
                Button {
                    onActivate(.shiftPaste)
                } label: {
                    Text("⇧↩ 送终端")
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(Color.dockAccent)
                .fixedSize(horizontal: true, vertical: false)
                if model.aiCandidates.isEmpty {
                    Text("⌘K 用自然语言生成命令")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - 分组与分类（spec 8.1，2026-12-03）

    /// 搜索框下方：分组 tab（分段样式）+ 组内分类 chips。存在 group 条目时才显示。
    private var groupBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    ForEach(model.groupTabs, id: \.self) { group in
                        groupTab(group)
                    }
                }
                .padding(2)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                Spacer()
            }
            .padding(.horizontal, 16)
            if !model.groupCategories.isEmpty { categoryChips }
        }
        .padding(.bottom, 8)
    }

    /// 批量操作的统一出口：失败以面板 notice 提示。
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
    /// 行尾 ⭐ 收藏按钮（spec 8.1）：与词汇表收藏一致用黄色实心星。
    private func favoriteButton(id: String, hovered: Bool) -> some View {
        let favorited = model.favorites.contains(id)
        return Button { onToggleFavorite(id) } label: {
            Image(systemName: favorited ? "star.fill" : "star")
                .font(.caption)
        }
        .buttonStyle(.plain)
        .foregroundStyle(favorited ? Color.yellow : Color.secondary)
        .opacity(favorited ? 1 : (hovered ? 0.6 : 0))
        .help(favorited ? "取消收藏（⌘D）" : "收藏（⌘D）")
    }

    private func groupTab(_ group: String) -> some View {
        let active = model.activeGroup == group
        return Button { model.selectGroup(group) } label: {
            HStack(spacing: 4) {
                if group == PromptGroups.favoritesName {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.yellow.opacity(active ? 1 : 0.7))
                }
                Text(group).font(.caption.weight(active ? .semibold : .medium))
                Text("\(model.count(inGroup: group))")
                    .font(.caption2)
                    .foregroundStyle(active ? Color.secondary : Color.secondary.opacity(0.6))
            }
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background {
                if active {
                    // 活动段「抬起」：浅底 + 微投影，macOS 分段控件的手感
                    Capsule().fill(Color(nsColor: .controlBackgroundColor))
                        .shadow(color: .black.opacity(0.10), radius: 1.5, y: 0.5)
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? Color.primary : Color.secondary)
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                categoryChip(name: nil)   // 「全部」
                ForEach(model.groupCategories, id: \.self) { category in
                    categoryChip(name: category)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func categoryChip(name: String?) -> some View {
        let active = model.activeCategory == name
        return Button { model.selectCategory(name) } label: {
            HStack(spacing: 4) {
                if let name {
                    Circle().fill(categoryColor(name, inGroup: model.activeGroup)).frame(width: 6, height: 6)
                }
                Text(name ?? "全部").font(.caption.weight(active ? .semibold : .medium))
                Text("\(model.count(inGroup: model.activeGroup, category: name))")
                    .font(.caption2)
                    .foregroundStyle(active ? Color.secondary.opacity(0.8) : Color.secondary.opacity(0.5))
            }
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(Capsule().fill(active ? Color.dockAccent.opacity(0.12) : Color.primary.opacity(0.045)))
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? Color.dockAccent : Color.secondary)
        .overlay {
            if active {
                Capsule().strokeBorder(Color.dockAccent.opacity(0.25), lineWidth: 0.5)
            }
        }
    }

    /// 范围兜底提示（spec 8.1）：当前组/分类零命中，已退回全部条目的匹配。
    private var fallbackBar: some View {
        HStack(spacing: 4) {
            Image(systemName: "info.circle").font(.caption2)
            Text("当前范围没有命中——已显示全部提示词中的 \(model.results.count) 条").font(.caption)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.bottom, 6)
    }

    /// 组内分类取色（2026-12-03）：分配逻辑在 Core（CategoryColors.assign），保证同组不撞色且有单测。
    func categoryColor(_ name: String, inGroup group: String) -> Color {
        let assigned = CategoryColors.assign(model.categories(inGroup: group))
        return Self.color(assigned[name] ?? CategoryColors.color(for: name))
    }

    /// 无组上下文的场景（收藏 tab 跨组、预览）：稳定散列取色即可。
    func categoryColor(_ name: String) -> Color {
        Self.color(CategoryColors.color(for: name))
    }

    private static func color(_ rgb: CategoryRGB) -> Color {
        Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    // MARK: - 结果阶段

    private var resultHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: isScheduleResult ? "calendar.badge.plus" : "wand.and.stars").foregroundStyle(.secondary)
            Text(model.activePrompt?.title ?? "").font(.system(size: 18, weight: .medium))
            Text(model.activeTargetLabel).font(.caption).foregroundStyle(.secondary)
            Spacer()
            switch model.phase {
            case .running:
                ProgressView().controlSize(.small)
                Text(isScheduleResult ? "解析中…" : model.isThinking && model.output.isEmpty ? "思考中…" : "生成中…")
                    .foregroundStyle(.secondary)
            case .done:
                // 克制版状态标签（用户选定方向）：小圆点示状态色，文字用次级灰
                HStack(spacing: 4) {
                    Circle().fill(isScheduleResult && model.scheduleSaved == nil ? Color.orange : Color.green)
                        .frame(width: 4, height: 4)
                    Text(isScheduleResult ? (model.scheduleSaved == nil ? "待确认" : "已写入") : "完成")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            case .failed:
                HStack(spacing: 4) {
                    Circle().fill(Color.red).frame(width: 4, height: 4)
                    Text("失败")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            case .choosing:
                EmptyView()
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
    }

    private var resultBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if case .failed(let message) = model.phase {
                        Text(message).foregroundStyle(.red).padding(.bottom, 8)
                    }
                    if isScheduleResult && model.phase == .running {
                        // 日程解析中不显示原始 JSON：只显示原文供核对
                        Text("正在把下面的内容解析成日程或待办…").foregroundStyle(.secondary).padding(.bottom, 6)
                        Text(model.activeInput).foregroundStyle(.secondary)
                    } else {
                    Text(model.output)
                        .font(.system(size: 14))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .foregroundStyle(isScheduleResult ? .secondary : .primary)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(16)
            }
            .onChange(of: model.output) { proxy.scrollTo("bottom", anchor: .bottom) }
        }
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
                Text("内容").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $model.addContent)
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .scrollContentBackground(.hidden)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.3)))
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

    // MARK: - 底栏

    private var footer: some View {
        HStack {
            Text(footerLeft).foregroundStyle(.secondary)
            Spacer()
            if showsResult && !isScheduleResult {
                favoriteButton
                Button {
                    onArchiveToNote()
                } label: {
                    Image(systemName: "square.and.arrow.down.on.square")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("存入笔记（原文 + 结果，写入归档目录）")
                .padding(.trailing, 12)
                phoneticText
                    .padding(.trailing, 8)
                speechButton(text: model.output, help: model.isSpeaking ? "停止朗读" : "朗读结果")
                    .padding(.trailing, 12)
            }
            if showsBackButton {
                Button { onBack() } label: {
                    Image(systemName: "chevron.backward.circle")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(model.phase == .running ? "取消并返回动作列表" : "返回动作列表")
                .padding(.trailing, 12)
            }
            if showsAddButton {
                Button {
                    // 每次打开都是全新表单：不继承上次/当前分组 tab 的选择（2026-12-03 用户要求）
                    model.clearFormState()
                    model.addingPrompt = true
                } label: {
                    Image(systemName: "plus.circle")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("新增提示词")
                .padding(.trailing, 12)
            }
            Text(footerHints).foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    /// 只在 Prompt 面板的选择阶段显示新增入口；动作模式、结果阶段与表单激活时不显示。
    private var showsAddButton: Bool {
        model.mode == .prompts && !showsResult && !model.isFormActive
    }

    /// 动作模式或 ✨ 跑模型时（选完之后的所有阶段）都显示返回箭头：生成中点击取消请求，
    /// 完成/失败点击回到列表，不关面板。
    private var showsBackButton: Bool {
        (isActionMode || model.runningPrompt != nil) && model.phase != .choosing
    }

    private var footerLeft: String {
        if isScheduleResult {
            return model.scheduleDraft.map { $0.kind == .event ? "日程" : "待办" } ?? "日程"
        }
        return showsResult ? "\(model.output.count) 字" : "\(model.results.count) 条"
    }

    private var footerHints: String {
        if model.isFormActive { return "⌘↩ 保存    esc 取消" }
        guard isActionMode else {
            // 分组栏在场时提示新键位；选择阶段之外不提示（结果页没有分组操作）
            if model.phase == .choosing, model.hasGroups {
                return "↩ 粘贴    ⌘↩ 复制    ⇥ 分组    [ ] 分类    esc 关闭"
            }
            return "↩ 粘贴    ⌘↩ 复制    esc 关闭"
        }
        switch model.phase {
        case .choosing: return "↩ 执行    esc 关闭"
        case .running: return "esc 取消"
        case .failed: return "↩ 重试    esc 关闭"
        case .done:
            switch model.activeOutputMode {
            case .replace: return "↩ 替换原文    ⌘↩ 复制    esc 关闭"
            case .copy: return "已复制到剪贴板    esc 关闭"
            case .show: return "↩ 复制    esc 关闭"
            case .schedule:
                return model.scheduleSaved == nil
                    ? "↩ 写入    ⇥ 日程/待办    ← 返回    esc 关闭"
                    : "⌘Z 撤销    ↩ 关闭    esc 关闭"
            }
        }
    }
}

/// 毛玻璃背景，跟随系统深浅色。
struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        // 固定浅色 vibrant 材质：深色壁纸下 behindWindow 不再把面板拖成灰紫
        view.appearance = NSAppearance(named: .vibrantLight)
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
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
