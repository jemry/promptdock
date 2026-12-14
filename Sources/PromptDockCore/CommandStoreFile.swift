import Foundation
import Yams

/// 对 commands.yaml 的一次增量修改（spec 16.5）：面板与设置页只提交修改，不提交整份数据。
public enum CommandStoreEdit: Sendable, Equatable {
    /// 新条目放在最前；同 id 已存在则原位替换。
    case upsertCustom(CommandItem)
    case deleteCustom(id: String)
    /// nil 表示删除该键的覆盖层。
    case setOverride(key: String, CommandOverride?)
    /// 更新全量命令排序（空数组表示清除自定义排序，恢复默认顺序）。
    case setOrder([String])
}

public enum CommandStoreLoadResult: Sendable, Equatable {
    case missing
    case loaded(CommandStoreData)
    case invalid(String)

    /// 文件不存在或格式错误时为空数据（内置示例不在这里，见 CommandCatalogAssembler）。
    public var data: CommandStoreData {
        if case .loaded(let data) = self { return data }
        return CommandStoreData()
    }

    public var errorMessage: String? {
        if case .invalid(let message) = self { return message }
        return nil
    }
}

/// commands.yaml 的读写（spec 16.5）。
///
/// - 读取：宽松解码；格式错误时返回 `.invalid`，不回落到内置示例。
/// - 写入：每次都基于磁盘当前内容应用修改（多处同时持有旧数据也不会互相覆盖）；格式错误时拒绝写入；
///   写前备份为 `.bak`；只重写有变化的顶层段，其余文本（含注释）逐字保留；写入软链接指向的真实文件。
public enum CommandStoreFile {

    public static func load(_ url: URL) -> CommandStoreLoadResult {
        let target = url.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: target.path) else { return .missing }
        guard let text = try? String(contentsOf: target, encoding: .utf8) else {
            return .invalid("commands.yaml 无法读取（不是 UTF-8 文本？）")
        }
        do {
            return .loaded(try parse(text))
        } catch {
            return .invalid("commands.yaml 格式有误：\(error)")
        }
    }

    @discardableResult
    public static func apply(_ edits: [CommandStoreEdit], to url: URL) throws -> CommandStoreData {
        try update(url) { data in
            for edit in edits { apply(edit, to: &data) }
        }
    }

    /// 基于磁盘当前内容执行修改并写回（保护措施同 `apply`）。
    @discardableResult
    public static func update(_ url: URL, _ mutate: (inout CommandStoreData) throws -> Void) throws -> CommandStoreData {
        let fm = FileManager.default
        let target = url.resolvingSymlinksInPath()
        let originalText: String?
        if fm.fileExists(atPath: target.path) {
            guard let text = try? String(contentsOf: target, encoding: .utf8) else {
                throw SettingsWriterError("commands.yaml 无法读取（不是 UTF-8 文本？），已拒绝写入")
            }
            originalText = text
        } else {
            originalText = nil
        }

        let current: CommandStoreData
        do {
            current = try originalText.map(parse) ?? CommandStoreData()
        } catch {
            throw SettingsWriterError("commands.yaml 格式有误，已拒绝写入，请先修复：\(error)")
        }

        var updated = current
        try mutate(&updated)
        guard try canonical(updated) != canonical(current) else { return current }

        let newText = try render(original: originalText, current: current, updated: updated)
        let reparsed: CommandStoreData
        do {
            reparsed = try parse(newText)
        } catch {
            throw SettingsWriterError("写入后的 commands.yaml 无法解析（\(error)），已放弃写入")
        }
        guard try canonical(reparsed) == canonical(updated) else {
            throw SettingsWriterError("写入后的 commands.yaml 与预期不一致，已放弃写入")
        }

        // 写前再读一次：读取到写入之间文件被外部改过就放弃
        if let originalText {
            let now = try? String(contentsOf: target, encoding: .utf8)
            guard now == originalText else {
                throw SettingsWriterError("commands.yaml 刚被外部修改过，为避免覆盖已放弃写入，请重试")
            }
            let backup = target.deletingLastPathComponent()
                .appendingPathComponent(target.lastPathComponent + ".bak")
            try? fm.removeItem(at: backup)
            try fm.copyItem(at: target, to: backup)
        } else {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try newText.write(to: target, atomically: true, encoding: .utf8)
        return updated
    }

    // MARK: - 内部

    static func parse(_ text: String) throws -> CommandStoreData {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return CommandStoreData() }
        if trimmed.hasPrefix("{") {
            return try JSONDecoder().decode(CommandStoreData.self, from: Data(trimmed.utf8))
        }
        return try YAMLDecoder().decode(CommandStoreData.self, from: text)
    }

    private static func apply(_ edit: CommandStoreEdit, to data: inout CommandStoreData) {
        switch edit {
        case .upsertCustom(let item):
            if let index = data.custom.firstIndex(where: { $0.id == item.id }) {
                data.custom[index] = item
            } else {
                data.custom.insert(item, at: 0)
                if !data.order.isEmpty {
                    data.order = CommandStore.sanitizeOrder([item.id] + data.order)
                }
            }
        case .deleteCustom(let id):
            data.custom.removeAll { $0.id == id }
            if !data.order.isEmpty {
                data.order.removeAll { $0 == id }
            }
        case .setOverride(let key, let override):
            data.overrides[key] = override
        case .setOrder(let ids):
            data.order = CommandStore.sanitizeOrder(ids)
        }
    }

    /// 只比较会写入文件的内容（派生字段不参与）。
    private static func canonical(_ data: CommandStoreData) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(data)
    }

    private static func render(original: String?, current: CommandStoreData, updated: CommandStoreData) throws -> String {
        let customText = try section("custom", updated.custom, sortKeys: false)
        let overridesText = try section("overrides", updated.overrides, sortKeys: true)
        let orderText = updated.order.isEmpty ? nil : try section("order", updated.order, sortKeys: false)
        // 新文件、空文件、旧的 JSON 文件：整体写成 YAML
        guard let original, !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !original.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") else {
            if let orderText {
                return "version: \(updated.version)\n\n\(orderText)\n\n\(customText)\n\n\(overridesText)\n"
            }
            return "version: \(updated.version)\n\n\(customText)\n\n\(overridesText)\n"
        }
        var lines = original.components(separatedBy: "\n")
        if updated.order != current.order {
            if let orderText {
                let hasOrder = lines.contains { $0 == "order:" || $0.hasPrefix("order:") }
                let versionIndex = lines.firstIndex { $0 == "version:" || $0.hasPrefix("version:") }
                try ConfigWriter.replaceSection("order", with: orderText, in: &lines, insertAfter: versionIndex == nil ? nil : "version")
                // 新插在 version 后面时补一个空行，与其他段的间隔一致；清除时 removeTopLevelSection 连同其后空行一起删，文件逐字节还原
                if !hasOrder, let versionIndex {
                    lines.insert("", at: versionIndex + 1)
                }
            } else {
                removeTopLevelSection("order", in: &lines)
            }
        }
        if try canonical(CommandStoreData(custom: updated.custom)) != canonical(CommandStoreData(custom: current.custom)) {
            try ConfigWriter.replaceSection("custom", with: customText, in: &lines, insertAfter: nil)
        }
        if try canonical(CommandStoreData(overrides: updated.overrides)) != canonical(CommandStoreData(overrides: current.overrides)) {
            try ConfigWriter.replaceSection("overrides", with: overridesText, in: &lines, insertAfter: nil)
        }
        return lines.joined(separator: "\n")
    }

    private static func removeTopLevelSection(_ key: String, in lines: inout [String]) {
        guard let start = lines.firstIndex(where: { $0 == "\(key):" || $0.hasPrefix("\(key): ") || $0.hasPrefix("\(key):\t") }) else {
            return
        }
        var end = start + 1
        while end < lines.count {
            let line = lines[end]
            if let first = line.first, first != " ", first != "\t", first != "#", first != "-" {
                break
            }
            end += 1
        }
        var keep = end
        while keep > start + 1 {
            let prev = lines[keep - 1]
            let trimmed = prev.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || prev.hasPrefix("#") {
                keep -= 1
            } else {
                break
            }
        }
        var removeEnd = keep
        if removeEnd < lines.count, lines[removeEnd].trimmingCharacters(in: .whitespaces).isEmpty {
            removeEnd += 1
        }
        lines.removeSubrange(start..<removeEnd)
    }

    private static func section<T: Encodable>(_ key: String, _ value: T, sortKeys: Bool) throws -> String {
        let body = try YAMLEncoder().encode(value)
        var node = try Yams.compose(yaml: body) ?? Node.mapping(Node.Mapping([]))
        if sortKeys, case .mapping(let mapping) = node {
            let pairs = mapping.map { ($0.key, $0.value) }.sorted { ($0.0.string ?? "") < ($1.0.string ?? "") }
            node = .mapping(Node.Mapping(pairs))
        }
        var text = try Yams.serialize(node: .mapping(Node.Mapping([(Node(key), node)])),
                                      indent: 2, width: -1, allowUnicode: true)
        while text.hasSuffix("\n") || text.hasSuffix("...") {
            if text.hasSuffix("...") { text.removeLast(3) } else { text.removeLast() }
        }
        return text
    }
}
