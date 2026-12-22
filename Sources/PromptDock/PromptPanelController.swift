import AppKit
import PromptDockCore
import QuartzCore
import SwiftUI

/// 面板打开动画（对齐 OneDeck）：115ms 淡入并从下方 5pt 升起，首帧的布局开销藏在淡入里。
/// 关闭不做动画，当场移除，对齐系统 Spotlight：点上别处或按 Esc 的那一帧面板就不在了。
/// 2026-12-21 试过 85ms 淡出 + 上移 3pt，体感不如 Spotlight 干脆，已去掉。
private enum PanelAnimation {
    static let fadeIn: TimeInterval = 0.115
    static var inCurve: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0) }
    static let travel: CGFloat = 5
}

/// 面板关闭的触发方式，只用于耗时日志。
enum PanelCloseReason { case command, resign }

private func elapsedMs(_ since: DispatchTime) -> Int {
    Int((DispatchTime.now().uptimeNanoseconds - since.uptimeNanoseconds) / 1_000_000)
}

/// 不抢占前台应用激活状态、但能接收键盘输入的浮动面板（spec 8.2 第 2 步）。
final class FloatingPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 500),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .aqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class PromptPanelController: NSObject, NSWindowDelegate {
    let model = PanelModel()
    /// 回车 / ⌘回车：由调用方根据当前模式与阶段决定行为。
    var onCommand: (PanelCommand) -> Void = { _ in }
    /// 面板关闭（Esc、点击外部、被隐藏）时调用，用于取消进行中的请求。
    var onClose: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    /// 面板内新增表单保存：转发给 AppDelegate，返回 nil 成功。
    var onAddPrompt: (String, [String], String, String?, String?) -> String? = { _, _, _, _, _ in nil }
    /// 编辑表单保存：（打开表单时的原条目、名称、关键词、内容、分组、分类）→ 返回 nil 成功。
    var onUpdatePrompt: (Prompt, String, [String], String, String?, String?) -> String? = { _, _, _, _, _, _ in nil }
    /// 删除条目：id → 返回 nil 成功。
    var onDeletePrompt: (String) -> String? = { _ in nil }
    /// 结果页/生成中返回时，若有进行中的模型请求则取消（AppDelegate 接线）。
    var onBackFromResult: () -> Void = {}
    /// ✨ 直接跑模型（剪贴板输入），由 AppDelegate 实现。
    var onRunPrompt: (Prompt) -> Void = { _ in }
    /// ⭐ 收藏切换（行尾按钮 / ⌘D 共用），由 AppDelegate 落盘并回写 model.favorites。
    var onToggleFavorite: (String) -> Void = { _ in }
    /// 分组/分类批量管理（右键子菜单 / 分组管理 Tab），由 AppDelegate 落盘，返回错误信息或 nil。
    var onBatchEdit: (PromptBatchEdit) -> String? = { _ in nil }
    /// 新建空分组（「新增分组」Tab），由 AppDelegate 写入声明列表，返回错误信息或 nil。
    var onCreateGroup: (String) -> String? = { _ in nil }
    /// 在指定分组下新建空分类（参数：分类名、组名），返回错误信息或 nil。
    var onCreateCategory: (String, String) -> String? = { _, _ in nil }
    /// 表单内「生成关键词」：内容文本 → 关键词（回调，空=失败）。
    var onGenerateKeywords: (String, @escaping ([String]) -> Void) -> Void = { _, _ in }
    /// 🔊 朗读时查音标：文本 → 音标与释义（回调，nil=无结果或不适用），由 AppDelegate 实现。
    var onLookupPhonetic: (String, @escaping (PhoneticInfo?) -> Void) -> Void = { _, _ in }
    /// ⭐ 收藏到词汇表：（原文、模型解释、音标释义，回调 nil=成功），由 AppDelegate 实现。
    var onFavorite: (String, String, PhoneticInfo?, @escaping (FavoriteResult) -> Void) -> Void = { _, _, _, _ in }
    /// 外部入口收藏确认后执行（调模型 + 写词汇表），由 AppDelegate 实现。
    var onConfirmCapture: (ExternalCapture) -> Void = { _ in }
    /// 📑 存入笔记（结果页 footer），由 AppDelegate 按 clipArchive 配置写盘。
    var onArchiveToNote: () -> Void = {}
    var onSaveAICandidate: (CommandItem) -> Void = { _ in }
    var onAddAction: () -> Void = {}
    var onQuickAddCommand: (String, String, String) -> String? = { _, _, _ in nil }
    /// 终端命令开关（spec 16.1），由 AppDelegate 在配置加载后设置，每次 show 时传给模型。
    var commandsEnabled = false
    var aiGenerateEnabled = false
    /// ⌥Space 普通打开时的默认顶层页（spec 16.3）；nil = 提示词库。
    var defaultPage: PanelPage?
    /// 无搜索词时的排序（spec 7.3），由 AppDelegate 在配置加载后设置，立即同步给模型。
    var emptyQueryOrder: EmptyQueryOrder = .manual {
        didSet { model.emptyQueryOrder = emptyQueryOrder }
    }
    /// 日程确认卡 ⇥ / 类型切换按钮：日程 ↔ 待办（spec 9.9），由 AppDelegate 实现（需要设置与日历列表）。
    var onToggleScheduleKind: () -> Void = {}
    /// 日程确认卡 ⌘Z / 撤销按钮：删除刚写入的一条。
    var onUndoSchedule: () -> Void = {}
    /// 系统授权框弹出期间为 true：面板失焦不关闭，避免丢掉确认卡（spec 9.9）。
    var suspendAutoHide = false
    /// 🔊 朗读开关（选中原文 / 模型输出），由内部 SpeechService 实现。
    private let speech = SpeechService()

    private let panel = FloatingPanel()
    private var keyMonitor: Any?
    private weak var lastExternalApp: NSRunningApplication?
    /// 呼出面板时的宿主：剪贴板工具关闭后前台回到它，面板才拿回焦点（spec 8.1）
    private var hostPID: pid_t?
    /// 剪贴板工具打开期间的轮询（工具关闭时既可能有、也可能没有激活通知，只能轮询窗口）
    private var clipboardToolTimer: Timer?
    private var persistentAppTracker: NSObjectProtocol?
    private var toolLifecycleObservers: [NSObjectProtocol] = []
    /// 鼠标在面板外按下的监听：失焦时据此判断「是点走的」（面板不抢激活状态，点回原应用没有应用激活通知）。
    private var clickMonitor: Any?
    private var lastExternalClickAt: Date?
    /// 最近一次外部应用（不含剪贴板工具）被激活的时间。
    private var lastExternalActivation: Date?
    /// 本次面板打开的时刻：只采信打开之后的外部激活/点击，避免把打开前刚切应用误判为「用户切走」。
    private var shownAt: Date?
    /// 正在运行的剪贴板工具的 pid。只在应用启动/退出时重算：失焦路径上现查「运行中的应用」要 6–8ms，
    /// 排在移除面板之前就成了关闭延迟。
    private var runningToolPIDs: Set<pid_t> = []
    /// 本次失焦的时刻与判定路径，只用于耗时日志。
    private var resignedAt: DispatchTime?
    private var resignPath = ""
    /// 面板打开世代号：每次 show 递增，用于丢弃跨会话的迟到异步回调（⌘C 探测、0.3s 失焦延迟判定）。
    private(set) var showGeneration = 0
    /// 本次打开后用户是否操作过（按键或点击）：⌥Space 的 ⌘C 降级探测晚到时，用户已开始操作就不再切到动作面板。
    private(set) var interactedSinceShow = false
    /// 启动后还没打开过面板：首次打开要现场建整棵视图，单独记一条冷启动耗时。
    private var hasShown = false
    /// 音标查询令牌：新朗读开始时递增，迟到的查询结果按令牌丢弃（对齐关键词生成的迟到处理）。
    private var phoneticToken = 0

    var isVisible: Bool { panel.isVisible }

    override init() {
        super.init()
        panel.delegate = self
        // 朗读状态同步到面板模型，两个 🔊 按钮据此切换形态（任意一处朗读中，两处都显示 ⏹）
        speech.onStateChanged = { [weak self] speaking in
            self?.model.isSpeaking = speaking
        }
        let host = PanelHostingView(rootView: PromptPanelView(
            model: model,
            onActivate: { [weak self] command in _ = self?.handle(command) },
            onAddPrompt: { [weak self] title, keywords, content, group, category in
                // 不能写 `self?.onAddPrompt(...) ?? "保存失败"`：optional chaining 会把结果包成
                // String??，?? 只解一层，成功(nil) 会被错翻成 "保存失败"（实测踩坑）
                guard let self else { return "保存失败" }
                return self.onAddPrompt(title, keywords, content, group, category)
            },
            onUpdatePrompt: { [weak self] original, title, keywords, content, group, category in
                guard let self else { return "保存失败" }
                return self.onUpdatePrompt(original, title, keywords, content, group, category)
            },
            onDeletePrompt: { [weak self] id in
                guard let self else { return "删除失败" }
                return self.onDeletePrompt(id)
            },
            onRunPrompt: { [weak self] prompt in self?.onRunPrompt(prompt) },
            onToggleFavorite: { [weak self] id in self?.onToggleFavorite(id) },
            // 这三个回调成功都返回 nil：必须 guard 解包，不能 `self?.f(...) ?? "错误"`
            // （可选链把 String? 包成 String??，?? 只解一层，成功会被错翻成错误文案）
            onBatchEdit: { [weak self] edit in
                guard let self else { return "配置不可用" }
                return self.onBatchEdit(edit)
            },
            onCreateGroup: { [weak self] name in
                guard let self else { return "配置不可用" }
                return self.onCreateGroup(name)
            },
            onCreateCategory: { [weak self] name, group in
                guard let self else { return "配置不可用" }
                return self.onCreateCategory(name, group)
            },
            onGenerateKeywords: { [weak self] content, completion in
                self?.onGenerateKeywords(content, completion) ?? completion([])
            },
            onBack: { [weak self] in self?.handleBackFromResult() },
            onToggleSpeech: { [weak self] text in self?.toggleSpeech(text) },
            onDiscardSelection: { [weak self] in
                guard let self else { return }
                self.speech.stop()          // 可能正在朗读被丢弃的选区
                self.phoneticToken += 1
                self.model.discardSelection()
            },
            onFavorite: { [weak self] source, explanation, phonetic, completion in
                guard let self else { completion(.failed("收藏失败")); return }
                self.onFavorite(source, explanation, phonetic, completion)
            },
            onConfirmCapture: { [weak self] capture in self?.confirmCapture(capture) },
            onArchiveToNote: { [weak self] in self?.onArchiveToNote() },
            onSaveAICandidate: { [weak self] cmd in self?.onSaveAICandidate(cmd) },
            onAddAction: { [weak self] in self?.onAddAction() },
            onQuickAddCommand: { [weak self] t, c, kw in self?.onQuickAddCommand(t, c, kw) },
            onToggleScheduleKind: { [weak self] in self?.onToggleScheduleKind() },
            onConfirmSchedule: { [weak self] in self?.onCommand(.paste) },
            onUndoSchedule: { [weak self] in self?.onUndoSchedule() }
        ))
        // 透明标题栏区域默认算作安全区，内容会让出这一条，露出白色窗口底色；让内容铺满整个窗口
        host.safeAreaRegions = []
        // 面板固定浅色外观：毛玻璃与文字语义色都按浅色解析。
        // 深色壁纸下 behindWindow 混合会把 popover 材质拖成灰紫，主题绿叠上去发闷（用户反馈）
        host.safeAreaRegions = []
        host.appearance = NSAppearance(named: .aqua)
        panel.contentView = host
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastExternalApp = front
            model.hostAppName = front.localizedName ?? "桌面"
            model.hostIsTerminal = PasteService.isTerminalApp(front)
        }
        persistentAppTracker = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app,
                      app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                      app.bundleIdentifier.map({ !ClipboardToolFocus.tools.contains($0) }) ?? true else { return }
                self.lastExternalApp = app
                self.lastExternalActivation = Date()
            }
        }
        runningToolPIDs = Self.runningToolPIDs()
        toolLifecycleObservers = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
        ].map { name in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.runningToolPIDs = Self.runningToolPIDs() }
            }
        }
    }

    private static func runningToolPIDs() -> Set<pid_t> {
        var pids: Set<pid_t> = []
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier, ClipboardToolFocus.tools.contains(id) {
                pids.insert(app.processIdentifier)
            }
        }
        return pids
    }

    func show(mode: PanelMode, prompts: [Prompt], frecency: [String: Double], notice: String?,
              selectionSourceApp: String? = nil, favorites: Set<String> = [],
              declaredGroups: [String] = [], declaredCategories: [String: [String]] = [:],
              commandItems: [CommandItem] = [], initialGroup: String? = nil) {
        let started = DispatchTime.now()
        // 打开时读一次剪贴板可跑性：空剪贴板 ✨ 直接禁用，误触不再弹橙色警告（引导进 tooltip）
        model.clipboardHasText = (NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        model.prepare(mode: mode, prompts: prompts, frecency: frecency, notice: notice,
                      selectionSourceApp: selectionSourceApp, favorites: favorites,
                      declaredGroups: declaredGroups, declaredCategories: declaredCategories,
                      commandItems: commandsEnabled ? commandItems : [],
                      initialGroup: commandsEnabled ? initialGroup : nil,
                      commandsEnabled: commandsEnabled, aiGenerateEnabled: aiGenerateEnabled,
                      defaultPage: defaultPage)
        position()
        let frontApp = NSWorkspace.shared.frontmostApplication
        let targetHost: NSRunningApplication? = {
            if let frontApp, frontApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                lastExternalApp = frontApp
                return frontApp
            }
            return lastExternalApp
        }()
        hostPID = targetHost?.processIdentifier
        if let targetHost {
            model.hostAppName = targetHost.localizedName ?? "桌面"
            model.hostIsTerminal = PasteService.isTerminalApp(targetHost)
        }
        showGeneration += 1
        shownAt = Date()
        lastExternalClickAt = nil
        lastExternalActivation = nil
        interactedSinceShow = false
        let cold = !hasShown
        hasShown = true

        // 从隐藏状态打开 → 淡入；面板本来就开着（如 ⌥Space 探测到选区后切到动作面板）→ 不闪
        let fadeIn = !panel.isVisible
        let target = panel.frame.origin
        if fadeIn {
            panel.alphaValue = 0
            panel.setFrameOrigin(NSPoint(x: target.x, y: target.y - PanelAnimation.travel))
        }
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
        installClickMonitor()
        if fadeIn {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = PanelAnimation.fadeIn
                ctx.timingFunction = PanelAnimation.inCurve
                ctx.allowsImplicitAnimation = true
                panel.animator().alphaValue = 1
                panel.animator().setFrameOrigin(target)
            }
        }
        let ready = elapsedMs(started)
        // 首帧提交时刻：completionBlock 在当前事务（布局 + 绘制）提交后执行
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard self != nil else { return }
                Log.info("面板打开\(cold ? "（冷启动首开）" : "")：准备 \(ready)ms · 首帧 \(elapsedMs(started))ms")
            }
        }
        CATransaction.commit()
    }

    private func installClickMonitor() {
        removeClickMonitor()
        // 只看别的应用收到的鼠标按下；键盘事件不监听
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.lastExternalClickAt = Date() }
        }
    }

    private func removeClickMonitor() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    private func confirmCapture(_ capture: ExternalCapture) {
        model.pendingCapture = nil
        model.notice = "正在生成解释…"
        onConfirmCapture(capture)
    }

    /// 授权框关闭后把焦点拿回面板。
    func refocus() {
        guard panel.isVisible else { return }
        panel.makeKeyAndOrderFront(nil)
    }

    /// 关闭面板：窗口当场移除（不做动画），清理同步做完（取消在途请求、停朗读、撤监听）。
    func hide(reason: PanelCloseReason = .command) {
        guard panel.isVisible else { return }
        let started = DispatchTime.now()
        let resignLag = resignedAt.map(elapsedMs)
        model.commandKeyHeld = false
        removeKeyMonitor()
        removeClickMonitor()
        panel.orderOut(nil)
        // 淡入途中被关：立即终止在途动画并把透明度落回终值，避免下次打开互相干扰
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            panel.animator().alphaValue = 1
        }
        stopClipboardToolWatch()
        speech.stop()   // 面板关闭即停读
        phoneticToken += 1   // 在途音标查询作废
        onClose()
        let done = elapsedMs(started)
        if reason == .command {
            Log.info("面板关闭（按键/回车）：\(done)ms")
        } else {
            Log.info("面板关闭（失焦·\(resignPath)）：失焦后 \(resignLag ?? -1)ms 开始关闭，耗时 \(done)ms")
        }
    }

    func update(prompts: [Prompt]) {
        model.update(prompts: prompts)
    }

    // 失去焦点（点到别处）时关闭。例外：剪贴板工具（Paste ⇧⌘V）弹出时保持打开，工具关闭后拿回焦点。
    // 延迟判断：工具窗口在失焦后才完全出现。工具选中后自动粘贴的 ⌘V 会落进宿主，不归面板（spec 8.1）
    //
    // 2026-12-22 改：不再一律等 0.3s（点走后面板要多停 0.3s，系统 Spotlight 是当场消失）。
    // 能确定不是工具弹窗的时候就当场关：工具没在运行；或 0.2s 内鼠标在面板外按下过、别的应用刚被激活
    // （⇧⌘V 是键盘触发的，不会有这两个信号）。面板不抢激活状态，点回原应用没有激活通知，鼠标信号必须有。
    nonisolated func windowDidResignKey(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard !suspendAutoHide, panel.isVisible, clipboardToolTimer == nil else { return }
            let now = Date()
            resignedAt = DispatchTime.now()
            if let closeReason = ClipboardToolFocus.immediateCloseReason(
                toolRunning: !runningToolPIDs.isEmpty,
                mousePressed: NSEvent.pressedMouseButtons != 0,
                lastExternalClickAt: lastExternalClickAt,
                lastExternalActivationAt: lastExternalActivation,
                shownAt: shownAt,
                now: now
            ) {
                switch closeReason {
                case .noToolRunning: resignPath = "剪贴板工具未运行"
                case .externalClick: resignPath = "鼠标点走"
                case .appActivated:  resignPath = "应用切换"
                }
                hide(reason: .resign)
                return
            }
            let generation = showGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.showGeneration == generation,
                      self.panel.isVisible, !self.panel.isKeyWindow,
                      !self.suspendAutoHide, self.clipboardToolTimer == nil else { return }
                switch ClipboardToolFocus.onResign(toolVisible: Self.clipboardToolVisible(pids: self.runningToolPIDs)) {
                case .wait:
                    Log.info("剪贴板工具打开，面板保持打开")
                    self.startClipboardToolWatch()
                default:
                    self.resignPath = "0.3s 后判定无工具窗口"
                    self.hide(reason: .resign)
                }
            }
        }
    }

    private func startClipboardToolWatch() {
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.clipboardToolTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clipboardToolTimer = timer
    }

    private func stopClipboardToolWatch() {
        clipboardToolTimer?.invalidate()
        clipboardToolTimer = nil
    }

    private func clipboardToolTick() {
        guard panel.isVisible else { stopClipboardToolWatch(); return }
        let decision = ClipboardToolFocus.onTick(
            toolVisible: Self.clipboardToolVisible(pids: runningToolPIDs), panelIsKey: panel.isKeyWindow,
            frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            hostPID: hostPID, ownPID: ProcessInfo.processInfo.processIdentifier)
        switch decision {
        case .wait: break
        case .done: stopClipboardToolWatch()
        case .refocus:
            stopClipboardToolWatch()
            panel.makeKeyAndOrderFront(nil)
            Log.info("剪贴板工具已关闭，面板重新获得焦点")
        case .hide:
            stopClipboardToolWatch()
            resignPath = "剪贴板工具关闭后切走"
            hide(reason: .resign)
        }
    }

    /// 屏幕上是否有剪贴板工具的窗口（Paste 关闭时没有任何屏幕窗口，2026-12-15 实测）。
    private static func clipboardToolVisible(pids: Set<pid_t>) -> Bool {
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        return list.contains { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? Int32, pids.contains(pid) else { return false }
            return (w[kCGWindowAlpha as String] as? Double ?? 1) > 0
        }
    }

    /// 返回 true 表示命令已处理（事件吞掉），false 表示当前场景不适用（放行给输入控件）。
    @discardableResult
    private func handle(_ command: PanelCommand) -> Bool {
        // 表单模式（新增/编辑/分组管理）：Esc 关闭表单回到列表；其余按键（回车、↑↓、←）交给表单控件
        if model.isFormActive {
            if command == .close {
                model.dismissForm()
                return true
            }
            return false
        }
        // 外部收藏确认条：↩ 确认、Esc 只取消确认条（不关面板），其余按键照常
        if model.pendingCapture != nil {
            switch command {
            case .paste, .copy:
                if let capture = model.pendingCapture { confirmCapture(capture) }
                return true
            case .close:
                model.pendingCapture = nil
                return true
            default:
                break
            }
        }
        switch command {
        case .moveUp:
            if model.phase == .choosing { model.move(-1) }
            return true
        case .moveDown:
            if model.phase == .choosing { model.move(1) }
            return true
        case .close where model.isEditingCommandParam:
            // 参数框里按 Esc 回到搜索框，不关面板
            model.focusSearch()
            return true
        case .close:
            // 有 ⌘K 候选时 Esc 先清除候选，再按一次才关闭面板（spec 16.3）
            if model.phase == .choosing, model.clearAICandidates() { return true }
            hide()
            return true
        case .paste, .shiftPaste:
            // 命令有空参数时 ↩ / ⇧↩ 先跳参数，填完再投递（spec 16.3「参数填写」）
            if model.phase == .choosing, !model.isFormActive, let cmd = model.selectedCommand,
               let target = CommandParamFill.returnTarget(params: cmd.params, values: model.commandParamValues,
                                                          editing: model.editingParamName) {
                model.focusParam(target)
                return true
            }
            if command == .paste {
                // 无结果时按 ↩ 不外发（spec 16.6）：⌘K 是唯一的生成入口
                onCommand(command)
                return true
            }
            // ⇧↩ 只对命令条目有「强制送终端」的含义；提示词、动作与 ↩ 相同（spec 16.3）
            onCommand(model.selectedCommand != nil && model.phase == .choosing ? .shiftPaste : .paste)
            return true
        case .copy:
            onCommand(command)
            return true
        case .cycleGroup where model.isEditingCommandParam,
             .cycleGroupBackward where model.isEditingCommandParam:
            // 参数框里 ⇥ / ⇧⇥ 在参数之间循环，不切页
            if let cmd = model.selectedCommand,
               let next = CommandParamFill.adjacent(params: cmd.params, current: model.editingParamName,
                                                    step: command == .cycleGroup ? 1 : -1) {
                model.focusParam(next)
            }
            return true
        case .explainCommand:
            // ⌘E 仅命令页、选中命令条目时生效；其余场景放行给输入框（spec 16.2、16.3）
            guard model.commandsEnabled, model.domain == .commands, model.phase == .choosing,
                  model.selectedCommand != nil else { return false }
            onCommand(command)
            return true
        case .askAICommand:
            // ⌘K 仅命令页且开启了 AI 生成时生效（spec 16.3）
            guard model.aiGenerateEnabled, model.domain == .commands,
                  model.phase == .choosing else { return false }
            onCommand(command)
            return true
        case .select(let index):
            // ⌘ 数字直选：搜索中也可用（裸数字键是输入内容，不会到这里）。
            // 选中后与 ↩ 走同一路径，命令带参数时先进参数框（spec 8.1、16.3）
            guard model.phase == .choosing, !model.isFormActive,
                  !model.isEditingCommandParam, !model.showQuickAddCommand,
                  model.results.indices.contains(index - 1) else { return false }
            model.selection = index - 1
            return handle(.paste)
        case .openSettings:
            // 先关面板再开设置窗口：面板是浮动窗口，留着会盖住设置窗口
            hide()
            onOpenSettings()
            return true
        case .back:
            // ← 只在结果/生成中阶段有意义（动作面板或 ✨ 跑模型）；列表与搜索框里放行（光标移动）
            guard model.phase != .choosing, model.mode != .prompts || model.runningPrompt != nil else { return false }
            // 日程确认卡里正在编辑标题等输入框时，← 是移动光标
            if model.isScheduleCard, panel.firstResponder is NSTextView { return false }
            handleBackFromResult()
            return true
        case .cycleGroup where model.isScheduleCard, .cycleGroupBackward where model.isScheduleCard:
            // 日程确认卡：⇥ 切换日程 / 待办；已写入后不可改
            guard model.scheduleSaved == nil, !model.scheduleBusy else { return true }
            onToggleScheduleKind()
            return true
        case .cycleGroup, .cycleGroupBackward:
            if model.commandsEnabled {
                guard model.phase == .choosing, !model.isEditingCommandParam, !model.showQuickAddCommand else { return false }
                // 搜索框里 ⇥ / ⇧⇥ 只管前后切页；进参数框用 ↩（spec 16.3）
                model.cycleGroup(step: command == .cycleGroup ? 1 : -1)
            } else {
                // ⇥ 分组循环：仅提示词面板、选择阶段、存在分组条目时生效（spec 8.1）；⇧⇥ 与 ⇥ 相同
                guard model.mode == .prompts, model.phase == .choosing, model.hasGroups else { return false }
                model.cycleGroup()
            }
            return true
        case .cycleCategory(let delta):
            if model.commandsEnabled {
                guard model.phase == .choosing, !model.isEditingCommandParam, !model.showQuickAddCommand,
                      (model.domain == .commands || model.domain == .prompts) else { return false }
            } else {
                // [ / ] 分类循环：当前分组有分类才生效（spec 8.1）
                guard model.mode == .prompts, model.phase == .choosing, !model.groupCategories.isEmpty else { return false }
            }
            model.cycleCategory(delta)
            return true
        case .toggleFavorite:
            // ⌘D 收藏选中条目：仅提示词面板、选择阶段且有选中项时生效
            guard model.mode == .prompts, model.phase == .choosing,
                  let id = model.selected?.prompt.id else { return false }
            onToggleFavorite(id)
            return true
        case .undo:
            // ⌘Z 只在日程已写入时生效，其余场景交给输入框（文本撤销）
            guard model.isScheduleCard, model.scheduleSaved != nil, !model.scheduleBusy else { return false }
            onUndoSchedule()
            return true
        }
    }

    /// 结果页/生成中返回动作列表：生成中先取消请求，朗读同步停止，再清状态回列表，选区保留可重跑。
    private func handleBackFromResult() {
        speech.stop()   // 返回列表后没有可停止的按钮，不能让声音悬空继续读
        phoneticToken += 1
        if model.phase == .running { onBackFromResult() }
        model.backToChoosing()
    }

    /// 🔊 点击：停止当前朗读；或开始朗读并异步查音标，结果标在按钮右边。
    private func toggleSpeech(_ text: String) {
        if speech.isSpeaking {
            speech.stop()
            return
        }
        model.phonetic = nil
        speech.speak(text)
        phoneticToken += 1
        let token = phoneticToken
        onLookupPhonetic(text) { [weak self] info in
            guard let self, token == self.phoneticToken, let info else { return }
            self.model.phonetic = info
        }
    }

    /// 在鼠标所在屏幕水平居中、偏上显示。
    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { panel.center(); return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - size.width / 2,
            y: frame.minY + frame.height * 0.72 - size.height / 2
        ))
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                // 面板内点过按钮/列表/页签也算用户已在操作（⌥Space 的 ⌘C 降级探测晚到时不再切页）
                self.interactedSinceShow = true
                return event
            }
            if event.type == .flagsChanged {
                // 按住 ⌘ 时行号显示直选提示；只看 ⌘，其余修饰键组合不提示
                let flags = event.modifierFlags
                let held = flags.contains(.command) && flags.isDisjoint(with: [.shift, .option, .control])
                if self.model.commandKeyHeld != held { self.model.commandKeyHeld = held }
                return event
            }
            let composing = (self.panel.firstResponder as? NSTextView)?.hasMarkedText() ?? false
            // 面板里按过任何键就算用户已在操作（⌥Space 的 ⌘C 降级探测晚到时不再切页）
            self.interactedSinceShow = true
            // 输入框多行时 ↑↓ 先在文字里移动光标，到首行/末行再切列表（spec 9.2）；单行照旧切列表
            if event.keyCode == 125 || event.keyCode == 126, !composing,
               self.model.phase == .choosing, self.caretShouldMove(up: event.keyCode == 126) {
                return event
            }
            guard let command = PanelKeyRouter.command(
                keyCode: event.keyCode,
                commandKey: event.modifierFlags.contains(.command),
                controlKey: event.modifierFlags.contains(.control),
                shiftKey: event.modifierFlags.contains(.shift),
                optionKey: event.modifierFlags.contains(.option),
                hasMarkedText: composing
            ) else { return event }
            // handle 返回 false 表示该命令在当前场景不适用（如 ← 在搜索框里），事件放行给输入控件
            return self.handle(command) ? nil : event
        }
    }

    /// 首响应者是输入框且光标不在对应边界行时返回 true。行信息用 TextKit 2 全文排版的视觉行起点，
    /// 不用屏幕坐标：滚出可见区域的行取不到坐标（2026-12-15 实测）。
    private func caretShouldMove(up: Bool) -> Bool {
        guard let tv = panel.firstResponder as? NSTextView,
              let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager else { return false }
        let doc = tlm.documentRange
        var starts: [Int] = []
        tlm.ensureLayout(for: doc)
        tlm.enumerateTextLayoutFragments(from: doc.location, options: [.ensuresLayout, .ensuresExtraLineFragment]) { frag in
            let base = tcm.offset(from: doc.location, to: frag.rangeInElement.location)
            for line in frag.textLineFragments { starts.append(base + line.characterRange.location) }
            return true
        }
        let sel = tv.selectedRange()
        return CaretLineRouting.movesCaret(up: up, lineStarts: starts, text: tv.string,
                                           selection: sel.location..<NSMaxRange(sel),
                                           upstream: tv.selectionAffinity == .upstream)
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}
