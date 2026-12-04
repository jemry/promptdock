import Foundation

/// 收藏条目存储（spec 6.1 / 8.1，2026-12-03）：JSON 文件按 id 去重，原子替换写盘。
/// 只存 id 不清洗：配置里删除条目后收藏 id 原样保留，失效与否由面板按当前库判断。
public final class FavoritesStore: @unchecked Sendable {
    public private(set) var ids: Set<String>

    private let fileURL: URL
    private let queue = DispatchQueue(label: "local.jemry.promptdock.favorites")

    /// - Parameter fileURL: 存储文件；不存在按空收藏处理，损坏时也按空处理（首次保存即覆盖修复）。
    public init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let list = try? JSONDecoder().decode([String].self, from: data) {
            ids = Set(list)
        } else {
            ids = []
        }
    }

    /// 切换收藏状态，返回切换后的全集；立即写盘。
    @discardableResult
    public func toggle(_ id: String) throws -> Set<String> {
        try queue.sync {
            if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
            try save()
            return ids
        }
    }

    private func save() throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 排序后写盘：diff 和手工检查时顺序稳定
        let data = try JSONEncoder().encode(ids.sorted())
        try data.write(to: fileURL, options: .atomic)
    }
}
