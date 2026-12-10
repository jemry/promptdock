import Compression
import Foundation
import SQLite3

/// Paste 看板读取状态。
public struct PasteSyncStatus: Sendable, Equatable {
    public var ok: Bool
    public var count: Int
    public var schemaMismatch: Bool
    /// 系统拒绝读取（macOS 保护其他 App 的容器数据）：需要用户在系统设置中授予完全磁盘访问权限。
    public var permissionDenied: Bool
    public var error: String?

    public init(ok: Bool, count: Int, schemaMismatch: Bool = false, permissionDenied: Bool = false, error: String? = nil) {
        self.ok = ok
        self.count = count
        self.schemaMismatch = schemaMismatch
        self.permissionDenied = permissionDenied
        self.error = error
    }

    /// 读取 Paste 数据需要的权限说明（设置页与日志共用）。
    public static let permissionHint = "没有读取 Paste 数据的权限：需要在 系统设置 → 隐私与安全性 → 完全磁盘访问权限 中加入 PromptDock"
}

public enum PastePinboardReader {
    public static let defaultPasteDBPath: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Containers/com.wiheads.paste/Data/Library/Application Support/Paste/db.sqlite")

    /// 判定为凭据的标题关键词与看板名关键词（spec 16.4）。
    static let sensitiveTitleWords = ["密码", "token", "key", "授权码", "激活码", "令牌", "secret", "口令"]
    static let sensitiveListWords = ["服务器", "密码", "凭据"]

    /// 只读打开 Paste 数据库并读取收藏看板（spec 16.5）：结果只在内存中，不写任何文件。
    /// 表结构不兼容或无法打开时返回空列表与错误状态。
    public static func read(pasteDB: URL = defaultPasteDBPath) -> CommandPinboardRead {
        guard FileManager.default.fileExists(atPath: pasteDB.path) else {
            return CommandPinboardRead(items: [], status: PasteSyncStatus(ok: false, count: 0, error: "未找到 Paste 数据库文件"))
        }
        // 先用只读方式试开文件：系统拒绝时（EPERM / EACCES）单独报权限问题，不和格式变更混在一起
        let fd = open(pasteDB.path, O_RDONLY)
        if fd < 0 {
            let code = errno
            if code == EPERM || code == EACCES {
                return CommandPinboardRead(items: [], status: PasteSyncStatus(
                    ok: false, count: 0, permissionDenied: true, error: PasteSyncStatus.permissionHint))
            }
            return CommandPinboardRead(items: [], status: PasteSyncStatus(
                ok: false, count: 0, error: "无法打开 Paste 数据库（错误码 \(code)）"))
        }
        close(fd)

        var db: OpaquePointer?
        let uri = pasteDB.absoluteString + "?mode=ro"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK, let db else {
            let code = db.map { sqlite3_extended_errcode($0) } ?? SQLITE_NOMEM
            if let db { sqlite3_close(db) }
            return CommandPinboardRead(items: [], status: PasteSyncStatus(
                ok: false, count: 0, error: "无法打开 Paste 数据库（SQLite 错误码 \(code)）"))
        }
        defer { sqlite3_close(db) }

        if let schemaErr = verifyPasteSchema(db) {
            return CommandPinboardRead(items: [], status: PasteSyncStatus(ok: false, count: 0, schemaMismatch: true, error: schemaErr))
        }

        let sql = """
        SELECT l.ZNAME, i.Z_PK, i.ZTITLE, i.ZRAWTYPE, a.ZNAME, i.ZRAWPREVIEW, d.ZRAWPASTEBOARDITEMS
        FROM ZITEMENTITY i
        JOIN ZLISTENTITY l ON i.ZLIST = l.Z_PK
        LEFT JOIN ZAPPLICATIONENTITY a ON i.ZSOURCEAPPLICATION = a.Z_PK
        LEFT JOIN ZITEMDATAENTITY d ON d.ZITEM = i.Z_PK
        WHERE l.ZRAWTYPE = 2
        ORDER BY l.Z_PK, i.ZDISPLAYORDERINPINBOARD
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return CommandPinboardRead(items: [], status: PasteSyncStatus(
                ok: false, count: 0, schemaMismatch: true, error: "Paste 库格式已变更：准备看板查询语句失败"))
        }
        defer { sqlite3_finalize(stmt) }

        var results: [CommandItem] = []
        var seenKey = Set<String>()
        var candidateRowCount = 0
        while sqlite3_step(stmt) == SQLITE_ROW {
            let listName = colString(stmt, 0) ?? "看板"
            let pk = Int(sqlite3_column_int64(stmt, 1))
            let rawTitle = colString(stmt, 2)
            let rtype = Int(sqlite3_column_int(stmt, 3))
            let appName = colString(stmt, 4) ?? "Paste"
            // Paste 自带的示例条目（来源为 Paste 本身、主键很小）不导入
            if appName == "Paste" && pk < 20 { continue }
            candidateRowCount += 1
            let text = extractLosslessText(preview: colBlob(stmt, 5), pasteboard: colBlob(stmt, 6))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }

            let t = (rawTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isSensitive = sensitiveTitleWords.contains { t.lowercased().contains($0) }
                || sensitiveListWords.contains { listName.contains($0) }
            let isURL = (rtype == 4) || text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://")
            let category = isSensitive ? PromptGroups.credentialsGroupName
                : isURL ? "收藏片段"
                : ShellCommandScanner.inferCategory(section: listName, name: t, desc: "")
            let finalTitle = t.isEmpty ? String(text.components(separatedBy: .newlines).first?.prefix(24) ?? "收藏项") : t
            let item = CommandItem(
                id: "pinboard:\(pk)",
                sourceKind: .pinboard,
                sourceLabel: "Paste · \(listName)",
                title: finalTitle,
                cmd: text,
                category: category,
                keywords: ShellCommandScanner.tokenizeKeywords("\(listName) \(finalTitle) \(appName)"),
                desc: "Paste「\(listName)」收藏：\(finalTitle)",
                comment: "# 看板：\(listName) · 来源应用：\(appName)",
                sensitive: isSensitive
            )
            if seenKey.insert("\(item.title)::\(item.cmd)").inserted { results.append(item) }
        }

        // 防静默读空：有看板记录却一条都解不出来，说明 Paste 改了存储格式
        if candidateRowCount > 0 && results.isEmpty {
            return CommandPinboardRead(items: [], status: PasteSyncStatus(
                ok: false, count: 0, schemaMismatch: true,
                error: "Paste 库格式已变更（检测到 \(candidateRowCount) 条看板记录但内容解码为空）"))
        }
        return CommandPinboardRead(items: results, status: PasteSyncStatus(ok: true, count: results.count))
    }

    /// 探测 Paste CoreData SQLite 必需的表与字段；若 Paste 大版本升级改了表结构，明确返回「Paste 库格式已变更」。
    private static func verifyPasteSchema(_ db: OpaquePointer) -> String? {
        let required: [(table: String, columns: Set<String>)] = [
            ("ZLISTENTITY", ["Z_PK", "ZNAME", "ZRAWTYPE"]),
            ("ZITEMENTITY", ["Z_PK", "ZTITLE", "ZRAWTYPE", "ZLIST", "ZRAWPREVIEW", "ZDISPLAYORDERINPINBOARD"]),
            ("ZITEMDATAENTITY", ["ZITEM", "ZRAWPASTEBOARDITEMS"]),
        ]
        for spec in required {
            var stmt: OpaquePointer?
            let pragma = "PRAGMA table_info(\(spec.table))"
            guard sqlite3_prepare_v2(db, pragma, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return "Paste 库格式已变更（无法读取表 \(spec.table)）"
            }
            var found = Set<String>()
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let name = colString(stmt, 1) { found.insert(name.uppercased()) }
            }
            sqlite3_finalize(stmt)
            if found.isEmpty {
                return "Paste 库格式已变更（缺少核心表 \(spec.table)）"
            }
            let missing = spec.columns.subtracting(found).sorted()
            if !missing.isEmpty {
                return "Paste 库格式已变更（表 \(spec.table) 缺少字段：\(missing.joined(separator: ", "))）"
            }
        }
        return nil
    }

    private static func colString(_ stmt: OpaquePointer, _ idx: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: cStr)
    }

    private static func colBlob(_ stmt: OpaquePointer, _ idx: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(stmt, idx) else { return nil }
        let len = Int(sqlite3_column_bytes(stmt, idx))
        guard len > 0 else { return nil }
        return Data(bytes: bytes, count: len)
    }

    /// 文本类型的优先顺序：纯文本优先，其次链接。
    private static let textUTIs = ["public.utf8-plain-text", "public.url", "public.plain-text"]

    /// 取条目的完整文本：先解剪贴板数据，失败再用预览。
    /// Paste 的两个字段开头都有 1 字节版本号（实测为 0x01）；剪贴板数据是 raw deflate 压缩的 JSON，
    /// 当前格式为 `[{types, dataByType: {UTI: base64}}]`，旧格式为 `[{type, data}]`，两种都兼容。
    static func extractLosslessText(preview: Data?, pasteboard: Data?) -> String {
        if let pb = pasteboard, pb.count > 1, let entries = inflateJSON(pb.dropFirst(1)) as? [[String: Any]] {
            for uti in textUTIs {
                for entry in entries {
                    if let byType = entry["dataByType"] as? [String: Any], let value = byType[uti] as? String {
                        return decodeTextValue(value)
                    }
                    if (entry["type"] as? String) == uti, let value = entry["data"] as? String {
                        return decodeTextValue(value)
                    }
                }
            }
        }
        if let prev = preview, let obj = previewObject(prev) {
            if let str = obj["text"] as? String { return str }
            if let url = obj["url"] as? String { return url }
            if let arr = obj["text"] as? [Any] {
                return arr.compactMap { $0 as? String }.joined()
            }
        }
        return ""
    }

    private static func decodeTextValue(_ value: String) -> String {
        if let data = Data(base64Encoded: value), let text = String(data: data, encoding: .utf8) { return text }
        return value
    }

    private static func previewObject(_ data: Data) -> [String: Any]? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return obj }
        guard data.first == 0x01 else { return nil }
        return try? JSONSerialization.jsonObject(with: data.dropFirst(1)) as? [String: Any]
    }

    private static func inflateJSON(_ compressed: Data) -> Any? {
        guard !compressed.isEmpty else { return nil }
        let dstSize = max(compressed.count * 24, 131_072)
        var dst = Data(count: dstSize)
        let decodedCount = dst.withUnsafeMutableBytes { dstPtr -> Int in
            compressed.withUnsafeBytes { srcPtr -> Int in
                guard let dBase = dstPtr.bindMemory(to: UInt8.self).baseAddress,
                      let sBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dBase, dstSize, sBase, compressed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard decodedCount > 0 else { return nil }
        return try? JSONSerialization.jsonObject(with: dst.prefix(decodedCount))
    }
}
