import Foundation

/// 最近导入条目存储（spec 9.11，2026-12-25）：JSON 文件保存新导入的条目 id 集合，原子写盘。
/// 独立于 prompts.yaml，避免临时 UI 标签污染纯文本配置；列表展示时只对仍存在于当前库的 id 显示「新导入」标签。
public final class RecentImportsStore: @unchecked Sendable {
    public private(set) var ids: Set<String>

    private let fileURL: URL
    private let queue = DispatchQueue(label: "local.jemry.promptdock.recent-imports")

    /// - Parameter fileURL: 存储文件；不存在或损坏时按空处理，首次保存覆盖修复。
    public init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let list = try? JSONDecoder().decode([String].self, from: data) {
            ids = Set(list)
        } else {
            ids = []
        }
    }

    public func contains(_ id: String) -> Bool {
        queue.sync { ids.contains(id) }
    }

    /// 追加一批新导入的 id，立即写盘。
    @discardableResult
    public func add(_ newIDs: [String]) throws -> Set<String> {
        try queue.sync {
            let valid = newIDs.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !valid.isEmpty else { return ids }
            ids.formUnion(valid)
            try save()
            return ids
        }
    }

    /// 移除指定 id（如批量删除或手动清除单条标记），立即写盘。
    @discardableResult
    public func remove(_ targets: [String]) throws -> Set<String> {
        try queue.sync {
            let before = ids.count
            ids.subtract(targets)
            if ids.count != before { try save() }
            return ids
        }
    }

    /// 清空所有新导入标记（保留提示词条目本身），立即写盘。
    public func clear() throws {
        try queue.sync {
            guard !ids.isEmpty else { return }
            ids.removeAll()
            try save()
        }
    }

    private func save() throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(ids.sorted())
        try data.write(to: fileURL, options: .atomic)
    }
}
