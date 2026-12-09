import Compression
import Foundation
import SQLite3

/// 只读读取本机 Paste.app 收藏看板（`ZLISTENTITY.ZRAWTYPE = 2`）并与 `~/.secrets/promptdock-pinboards.json` (0600) 合并。
public enum PastePinboardReader {
    public static let defaultPasteDBPath: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Containers/com.wiheads.paste/Data/Library/Application Support/Paste/db.sqlite")

    public static let defaultPinboardsSecretFile: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".secrets/promptdock-pinboards.json")

    private struct PinboardVaultFile: Codable {
        var schemaVersion: Int = 1
        var updatedAt: String
        var items: [CommandItem]
    }

    /// 读取 `~/.secrets/promptdock-pinboards.json` 中的缓存看板项；若尚不存在且可读 Paste DB 则自动同步一次。
    public static func loadItems(
        secretFile: URL = defaultPinboardsSecretFile,
        pasteDB: URL = defaultPasteDBPath,
        autoSyncIfMissing: Bool = true
    ) -> [CommandItem] {
        if !FileManager.default.fileExists(atPath: secretFile.path), autoSyncIfMissing {
            _ = syncFromPasteDatabase(pasteDB: pasteDB, secretFile: secretFile)
        }
        guard let data = try? Data(contentsOf: secretFile) else { return [] }
        if let decoded = try? JSONDecoder().decode(PinboardVaultFile.self, from: data) {
            return decoded.items
        }
        // 兼容旧格式 JSON（如从 cmdx_pinboards.json 迁移的结构）
        return parseLegacyPinboardJSON(data)
    }

    /// 从 Paste SQLite 只读同步收藏看板，保留 `secretFile` 中已有的深度注释与标题校准，并以 `0600` 权限原子落盘。
    @discardableResult
    public static func syncFromPasteDatabase(
        pasteDB: URL = defaultPasteDBPath,
        secretFile: URL = defaultPinboardsSecretFile
    ) -> (ok: Bool, count: Int, error: String?) {
        guard FileManager.default.fileExists(atPath: pasteDB.path) else {
            let existing = loadItems(secretFile: secretFile, pasteDB: pasteDB, autoSyncIfMissing: false)
            return (!existing.isEmpty, existing.count, existing.isEmpty ? "未找到 Paste 数据库文件" : nil)
        }

        // 先加载已有条目保留人工/迁移过的精准标题、分类、关键词与注释
        var preservedByID: [String: CommandItem] = [:]
        for item in loadItems(secretFile: secretFile, pasteDB: pasteDB, autoSyncIfMissing: false) {
            preservedByID[item.id] = item
        }

        var db: OpaquePointer?
        let uri = "file:\(pasteDB.path)?mode=ro"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            let existing = Array(preservedByID.values)
            return (!existing.isEmpty, existing.count, "读取 Paste 数据库需授予完全磁盘访问权限")
        }
        defer { sqlite3_close(db) }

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
            return (false, 0, "查询 Paste 看板表结构失败")
        }
        defer { sqlite3_finalize(stmt) }

        var results: [CommandItem] = []
        var seenKey = Set<String>()

        while sqlite3_step(stmt) == SQLITE_ROW {
            let listName = colString(stmt, 0) ?? "看板"
            let pk = Int(sqlite3_column_int64(stmt, 1))
            let rawTitle = colString(stmt, 2)
            let rtype = Int(sqlite3_column_int(stmt, 3))
            let appName = colString(stmt, 4) ?? "Paste"
            let prevBlob = colBlob(stmt, 5)
            let pbBlob = colBlob(stmt, 6)

            if appName == "Paste" && pk < 20 { continue }
            let text = extractLosslessText(preview: prevBlob, pasteboard: pbBlob).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }

            let itemID = "pinboard:\(pk)"
            if var existing = preservedByID[itemID] {
                existing.cmd = text
                existing.quickTokens = QuickTokenExtractor.extract(
                    title: existing.title, desc: existing.desc, comment: existing.comment, cmd: text, sensitive: existing.sensitive
                )
                let dk = "\(existing.title)::\(existing.cmd)"
                if seenKey.insert(dk).inserted { results.append(existing) }
                continue
            }

            let t = (rawTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let lowT = t.lowercased()
            let isSens = ["密码", "token", "key", "授权码", "激活码", "令牌", "secret", "口令"].contains(where: { lowT.contains($0) })
            let isURL = (rtype == 4) || text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://")
            let category: String
            if isSens || listName.contains("服务器") {
                category = PromptGroups.credentialsGroupName
            } else if isURL {
                category = "收藏片段"
            } else {
                category = ShellCommandScanner.inferCategory(section: listName, name: t, desc: text)
            }
            let finalTitle = t.isEmpty ? String(text.components(separatedBy: .newlines).first?.prefix(24) ?? "收藏项") : t
            let item = CommandItem(
                id: itemID,
                sourceKind: .pinboard,
                sourceLabel: "Paste · \(listName)",
                title: finalTitle,
                cmd: text,
                category: category,
                keywords: ShellCommandScanner.tokenizeKeywords("\(listName) \(finalTitle) \(appName)"),
                desc: "Paste「\(listName)」收藏：\(finalTitle)",
                comment: "# 看板分组：\(listName) · 来源应用：\(appName)",
                sensitive: isSens
            )
            let dk = "\(item.title)::\(item.cmd)"
            if seenKey.insert(dk).inserted { results.append(item) }
        }

        // 保留在 secretFile 中存在但不在本次扫描中的手工补充凭据项
        let scannedIDs = Set(results.map(\.id))
        for (id, old) in preservedByID where !scannedIDs.contains(id) {
            results.append(old)
        }

        do {
            try saveSecretFile(results, to: secretFile)
            return (true, results.count, nil)
        } catch {
            return (false, results.count, error.localizedDescription)
        }
    }

    public static func saveSecretFile(_ items: [CommandItem], to secretFile: URL = defaultPinboardsSecretFile) throws {
        let fm = FileManager.default
        let dir = secretFile.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let fmt = ISO8601DateFormatter()
        let payload = PinboardVaultFile(updatedAt: fmt.string(from: Date()), items: items)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(payload)
        let tmp = secretFile.appendingPathExtension("tmp")
        try data.write(to: tmp, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
        if fm.fileExists(atPath: secretFile.path) {
            _ = try fm.replaceItemAt(secretFile, withItemAt: tmp)
        } else {
            try fm.moveItem(at: tmp, to: secretFile)
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: secretFile.path)
    }

    public static func parseLegacyPinboardJSON(_ data: Data) -> [CommandItem] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawItems = root["items"] as? [[String: Any]] else { return [] }
        var out: [CommandItem] = []
        for r in rawItems {
            guard let id = r["id"] as? String,
                  let cmd = r["cmd"] as? String, !cmd.isEmpty else { continue }
            let title = (r["title"] as? String) ?? String(cmd.prefix(24))
            let cat = (r["category"] as? String) ?? PromptGroups.credentialsGroupName
            let source = (r["source"] as? String) ?? "Paste 看板"
            let desc = (r["desc"] as? String) ?? title
            let comment = (r["comment"] as? String) ?? ""
            let sens = (r["sensitive"] as? Bool) ?? false
            let kwStr = (r["keywords"] as? String) ?? ""
            let kws = (r["keywords"] as? [String]) ?? ShellCommandScanner.tokenizeKeywords(kwStr)
            out.append(CommandItem(
                id: id,
                sourceKind: .pinboard,
                sourceLabel: source,
                title: title,
                cmd: cmd,
                category: cat,
                keywords: kws,
                desc: desc,
                comment: comment,
                sensitive: sens
            ))
        }
        return out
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

    private static func extractLosslessText(preview: Data?, pasteboard: Data?) -> String {
        if let pb = pasteboard, pb.count > 1 {
            let sub = pb.dropFirst(1)
            let dstSize = max(sub.count * 24, 131_072)
            var dst = Data(count: dstSize)
            let decodedCount = dst.withUnsafeMutableBytes { dstPtr -> Int in
                sub.withUnsafeBytes { srcPtr -> Int in
                    guard let dBase = dstPtr.bindMemory(to: UInt8.self).baseAddress,
                          let sBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(dBase, dstSize, sBase, sub.count, nil, COMPRESSION_ZLIB)
                }
            }
            if decodedCount > 0 {
                let rawJSON = dst.prefix(decodedCount)
                if let arr = try? JSONSerialization.jsonObject(with: rawJSON) as? [[String: Any]] {
                    for uti in ["public.utf8-plain-text", "public.url", "public.plain-text"] {
                        for entry in arr {
                            if (entry["type"] as? String) == uti, let d = entry["data"] as? String {
                                if let b64 = Data(base64Encoded: d), let utf8 = String(data: b64, encoding: .utf8) {
                                    return utf8
                                }
                                return d
                            }
                        }
                    }
                }
            }
        }
        if let prev = preview,
           let obj = try? JSONSerialization.jsonObject(with: prev) as? [String: Any] {
            if let str = obj["text"] as? String { return str }
            if let url = obj["url"] as? String { return url }
            if let arr = obj["text"] as? [Any] {
                return arr.compactMap { $0 as? String }.joined()
            }
        }
        return ""
    }
}
