import Foundation

/// 声明式分类存储（spec 6.1 / 8.1，2026-12-03）：分类通常由条目的 `category` 字段派生，
/// 但「新增分组」Tab 需要能给尚无条目的分类建位——这里按组存一份声明列表：
/// `{"组名": ["分类1", "分类2"]}`，与派生分类合并显示。原子写盘，损坏时按空处理。
public final class DeclaredCategoriesStore: @unchecked Sendable {
    public enum StoreError: Error, Equatable {
        case emptyName
        case duplicate
    }

    /// 组名 → 分类名（声明顺序即展示顺序）。
    public private(set) var all: [String: [String]]

    private let fileURL: URL
    private let queue = DispatchQueue(label: "local.jemry.promptdock.declared-categories")

    public init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let map = try? JSONDecoder().decode([String: [String]].self, from: data) {
            all = map
        } else {
            all = [:]
        }
    }

    public func categories(of group: String) -> [String] {
        all[group] ?? []
    }

    /// 给组追加一个空分类（顺序即 chips 顺序）；空白/重名拒绝。
    public func add(_ name: String, to group: String) throws {
        try queue.sync {
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { throw StoreError.emptyName }
            var list = all[group] ?? []
            guard !list.contains(trimmed) else { throw StoreError.duplicate }
            list.append(trimmed)
            all[group] = list
            try save()
        }
    }

    /// 组内重命名（保持位置）；改到已有分类名 = 合并去重。不存在的分类忽略。
    public func rename(in group: String, from name: String, to newName: String) throws {
        try queue.sync {
            let trimmed = newName.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { throw StoreError.emptyName }
            guard var list = all[group], let index = list.firstIndex(of: name) else { return }
            list[index] = trimmed
            var seen = Set<String>()
            list = list.filter { seen.insert($0).inserted }
            all[group] = list.isEmpty ? nil : list
            try save()
        }
    }

    public func remove(_ name: String, from group: String) throws {
        try queue.sync {
            guard var list = all[group], list.contains(name) else { return }
            list.removeAll { $0 == name }
            all[group] = list.isEmpty ? nil : list
            try save()
        }
    }

    /// 分组重命名时跟着搬家；目标组已有同名分类则合并去重；并入「常用」时直接丢弃（默认组不承载分类）。
    public func renameGroup(from oldName: String, to newName: String) throws {
        try queue.sync {
            guard let list = all[oldName] else { return }
            all[oldName] = nil
            if newName.trimmingCharacters(in: .whitespaces) == PromptGroups.defaultName {
                try save()
                return
            }
            var merged = all[newName] ?? []
            for category in list where !merged.contains(category) { merged.append(category) }
            all[newName] = merged.isEmpty ? nil : merged
            try save()
        }
    }

    /// 分组删除时一并清掉它的声明分类。
    public func removeGroup(_ group: String) throws {
        try queue.sync {
            guard all[group] != nil else { return }
            all[group] = nil
            try save()
        }
    }

    private func save() throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(all)
        try data.write(to: fileURL, options: .atomic)
    }
}
