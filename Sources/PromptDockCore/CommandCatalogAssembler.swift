import Foundation

/// Paste 看板一次读取的结果。
public struct CommandPinboardRead: Sendable, Equatable {
    public var items: [CommandItem]
    public var status: PasteSyncStatus?

    public init(items: [CommandItem], status: PasteSyncStatus?) {
        self.items = items
        self.status = status
    }
}

/// 命令目录的各个来源。读取器由调用方注入：App 传真实文件读取，测试传计数桩。
public struct CommandCatalogSources: Sendable {
    public var zshrc: @Sendable () -> [CommandItem]
    public var scripts: @Sendable () -> [CommandItem]
    public var pinboards: @Sendable () -> CommandPinboardRead
    public var store: @Sendable () -> CommandStoreLoadResult

    public init(zshrc: @escaping @Sendable () -> [CommandItem],
                scripts: @escaping @Sendable () -> [CommandItem],
                pinboards: @escaping @Sendable () -> CommandPinboardRead,
                store: @escaping @Sendable () -> CommandStoreLoadResult) {
        self.zshrc = zshrc
        self.scripts = scripts
        self.pinboards = pinboards
        self.store = store
    }
}

/// 装配好的命令目录。
public struct CommandCatalog: Sendable, Equatable {
    /// 面板检索用（不含隐藏条目）。
    public var visible: [CommandItem]
    /// 设置页用（含隐藏条目）。
    public var all: [CommandItem]
    public var store: CommandStoreData
    /// 未读取 Paste 看板时为 nil。
    public var pasteStatus: PasteSyncStatus?
    /// commands.yaml 格式错误时的提示（此时只用自动扫描的结果，写入一律被拒绝）。
    public var storeError: String?

    public static let empty = CommandCatalog(visible: [], all: [], store: CommandStoreData(), pasteStatus: nil)

    public init(visible: [CommandItem], all: [CommandItem], store: CommandStoreData, pasteStatus: PasteSyncStatus?,
                storeError: String? = nil) {
        self.visible = visible
        self.all = all
        self.store = store
        self.pasteStatus = pasteStatus
        self.storeError = storeError
    }
}

/// 命令目录装配（spec 16.2、16.9）：总开关关闭时不调用任何读取器；各来源只在对应开关生效时读取。
/// 纯同步函数，可能做文件与 SQLite 读取，App 在后台任务中调用。
public enum CommandCatalogAssembler {
    public static func assemble(_ settings: CommandScanSettings, sources: CommandCatalogSources) -> CommandCatalog {
        guard settings.enabled else { return .empty }
        let load = sources.store()
        let store = load.data
        // 内置示例只在内存中参与显示，不写入文件（spec 16.4）；用户可用覆盖层隐藏
        var display = store
        let ownIDs = Set(store.custom.map(\.id))
        display.custom += CommandStore.defaultCheatsheet().filter { !ownIDs.contains($0.id) }
        var auto: [CommandItem] = []
        if settings.zshrcActive { auto += sources.zshrc() }
        if settings.scriptsActive { auto += sources.scripts() }
        auto = ShellCommandScanner.deduplicate(auto)
        let pins = settings.pastePinboardsActive ? sources.pinboards() : CommandPinboardRead(items: [], status: nil)
        return CommandCatalog(
            visible: CommandStore.mergeCatalog(store: display, autoItems: auto, pinboardItems: pins.items, includeHidden: false),
            all: CommandStore.mergeCatalog(store: display, autoItems: auto, pinboardItems: pins.items, includeHidden: true),
            store: store,
            pasteStatus: pins.status,
            storeError: load.errorMessage
        )
    }
}
