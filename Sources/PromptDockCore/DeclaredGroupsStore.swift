import Foundation

/// 声明式分组存储（spec 6.1 / 8.1，2026-12-03）：分组通常由条目的 `group` 字段派生，
/// 但「新增分组」Tab 需要能创建尚未放条目的空分组——这里按顺序存一份声明列表，
/// 与派生分组合并后出现在 tab 栏。JSON 数组、原子写盘，损坏时按空处理。
public final class DeclaredGroupsStore: @unchecked Sendable {
    public enum StoreError: Error, Equatable {
        case emptyName
        case reservedName
        case duplicate
    }

    public private(set) var groups: [String]

    private let fileURL: URL
    private let queue = DispatchQueue(label: "local.jemry.promptdock.declared-groups")

    public init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let list = try? JSONDecoder().decode([String].self, from: data) {
            groups = list
        } else {
            groups = []
        }
    }

    /// 追加一个声明分组（顺序即 tab 顺序）；空白/保留名/重名拒绝。
    public func add(_ name: String) throws {
        try queue.sync {
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { throw StoreError.emptyName }
            guard trimmed != PromptGroups.defaultName, trimmed != PromptGroups.favoritesName else {
                throw StoreError.reservedName
            }
            guard !groups.contains(trimmed) else { throw StoreError.duplicate }
            groups.append(trimmed)
            try save()
        }
    }

    /// 重命名（保持位置）；改到已有名字 = 合并去重；改到「常用」= 并入默认组，声明项移除。
    /// 不存在的名字忽略。
    public func rename(_ name: String, to newName: String) throws {
        try queue.sync {
            let trimmed = newName.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { throw StoreError.emptyName }
            guard trimmed != PromptGroups.favoritesName else { throw StoreError.reservedName }
            guard let index = groups.firstIndex(of: name) else { return }
            if trimmed == PromptGroups.defaultName {
                groups.remove(at: index)
                try save()
                return
            }
            groups[index] = trimmed
            // 去重时保留首次出现位置（即被改名的这一处）
            var seen = Set<String>()
            groups = groups.filter { seen.insert($0).inserted }
            try save()
        }
    }

    public func remove(_ name: String) throws {
        try queue.sync {
            guard groups.contains(name) else { return }
            groups.removeAll { $0 == name }
            try save()
        }
    }

    private func save() throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(groups)
        try data.write(to: fileURL, options: .atomic)
    }
}
