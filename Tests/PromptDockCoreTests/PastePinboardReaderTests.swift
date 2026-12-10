import Foundation
import SQLite3
import Compression
import Testing
@testable import PromptDockCore

/// Paste 看板只在内存中读取（spec 16.4、16.5）：不写任何文件；表结构不兼容时明确报错。
@Suite struct PastePinboardReaderTests {

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 按 Paste 的表结构造一个最小库；路径带空格，覆盖 "Application Support" 这类目录。
    private func makePasteDB(in dir: URL, rows: [(pk: Int, list: String, title: String, text: String)]) throws -> URL {
        let folder = dir.appendingPathComponent("Application Support", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("db.sqlite")
        var db: OpaquePointer?
        #expect(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let schema = """
        CREATE TABLE ZLISTENTITY (Z_PK INTEGER PRIMARY KEY, ZNAME TEXT, ZRAWTYPE INTEGER);
        CREATE TABLE ZITEMENTITY (Z_PK INTEGER PRIMARY KEY, ZTITLE TEXT, ZRAWTYPE INTEGER, ZLIST INTEGER,
            ZRAWPREVIEW BLOB, ZDISPLAYORDERINPINBOARD INTEGER, ZSOURCEAPPLICATION INTEGER);
        CREATE TABLE ZITEMDATAENTITY (ZITEM INTEGER, ZRAWPASTEBOARDITEMS BLOB);
        CREATE TABLE ZAPPLICATIONENTITY (Z_PK INTEGER PRIMARY KEY, ZNAME TEXT);
        INSERT INTO ZAPPLICATIONENTITY VALUES (1, 'Terminal');
        """
        #expect(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK)
        var lists: [String: Int] = [:]
        for (i, row) in rows.enumerated() {
            let listPK = lists[row.list] ?? (lists.count + 1)
            if lists[row.list] == nil {
                lists[row.list] = listPK
                sqlite3_exec(db, "INSERT INTO ZLISTENTITY VALUES (\(listPK), '\(row.list)', 2);", nil, nil, nil)
            }
            let preview = String(data: try JSONSerialization.data(withJSONObject: ["text": row.text]), encoding: .utf8)!
            let sql = "INSERT INTO ZITEMENTITY VALUES (\(row.pk), '\(row.title)', 0, \(listPK), CAST('\(preview)' AS BLOB), \(i), 1);"
            #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        return url
    }

    private func listing(_ dir: URL) -> Set<String> {
        let e = FileManager.default.enumerator(atPath: dir.path)
        return Set((e?.allObjects as? [String]) ?? [])
    }

    // MARK: 当前 Paste 的存储格式（2026-12-10 本机实测：字段开头多 1 字节 0x01）

    /// 按 Paste 的方式编码剪贴板数据：0x01 + raw deflate(JSON)。
    private func pasteboardBlob(_ object: Any) throws -> Data {
        let json = try JSONSerialization.data(withJSONObject: object)
        let cap = json.count + 1024
        var dst = Data(count: cap)
        let n = dst.withUnsafeMutableBytes { d in json.withUnsafeBytes { s in
            compression_encode_buffer(d.bindMemory(to: UInt8.self).baseAddress!, cap,
                                      s.bindMemory(to: UInt8.self).baseAddress!, json.count, nil, COMPRESSION_ZLIB) } }
        return Data([0x01]) + dst.prefix(n)
    }

    @Test func decodesDataByTypePasteboardWithBase64Text() throws {
        let text = "ssh deploy@10.0.0.8 -p 2222"
        let blob = try pasteboardBlob([[
            "types": ["public.html", "public.utf8-plain-text"],
            "dataByType": [
                "public.html": Data("<b>x</b>".utf8).base64EncodedString(),
                "public.utf8-plain-text": Data(text.utf8).base64EncodedString(),
            ],
        ]])
        #expect(PastePinboardReader.extractLosslessText(preview: nil, pasteboard: blob) == text)
    }

    @Test func decodesLegacyTypeDataPasteboard() throws {
        let blob = try pasteboardBlob([["type": "public.utf8-plain-text", "data": Data("ls -la".utf8).base64EncodedString()]])
        #expect(PastePinboardReader.extractLosslessText(preview: nil, pasteboard: blob) == "ls -la")
    }

    @Test func previewWithLeadingVersionByteFallsBackToText() throws {
        let json = try JSONSerialization.data(withJSONObject: ["type": "text", "text": "git status", "textLength": 10])
        #expect(PastePinboardReader.extractLosslessText(preview: Data([0x01]) + json, pasteboard: nil) == "git status")
        let arr = try JSONSerialization.data(withJSONObject: ["type": "text", "text": ["git ", "log"]])
        #expect(PastePinboardReader.extractLosslessText(preview: Data([0x01]) + arr, pasteboard: nil) == "git log")
    }

    @Test func readsPinboardsInMemoryWithoutWritingAnyFile() throws {
        let dir = try tempDir()
        let db = try makePasteDB(in: dir, rows: [(100, "常用命令", "看日志", "tail -f /var/log/system.log")])
        let before = listing(dir)
        let modified = try FileManager.default.attributesOfItem(atPath: db.path)[.modificationDate] as? Date
        let read = PastePinboardReader.read(pasteDB: db)
        #expect(read.status?.ok == true)
        #expect(read.items.map(\.cmd) == ["tail -f /var/log/system.log"])
        #expect(listing(dir) == before)
        #expect(try FileManager.default.attributesOfItem(atPath: db.path)[.modificationDate] as? Date == modified)
    }

    @Test func sensitiveByTitleOrByListName() throws {
        let dir = try tempDir()
        let db = try makePasteDB(in: dir, rows: [
            (100, "常用", "生产库密码", "p@ss"),
            (101, "服务器", "跳板机", "ssh deploy@203.0.113.9"),
            (102, "常用", "看日志", "tail -f x.log"),
        ])
        let items = PastePinboardReader.read(pasteDB: db).items
        let byTitle = Dictionary(uniqueKeysWithValues: items.map { ($0.title, $0) })
        #expect(byTitle["生产库密码"]?.sensitive == true)
        #expect(byTitle["跳板机"]?.sensitive == true)            // 看板名含「服务器」
        #expect(byTitle["跳板机"]?.category == PromptGroups.credentialsGroupName)
        #expect(byTitle["看日志"]?.sensitive == false)
        // 凭据组与敏感标记一致
        for item in items { #expect((item.category == PromptGroups.credentialsGroupName) == item.sensitive) }
    }

    @Test func schemaMismatchReportsErrorAndReturnsNoItems() throws {
        let dir = try tempDir()
        let db = dir.appendingPathComponent("db.sqlite")
        var handle: OpaquePointer?
        #expect(sqlite3_open(db.path, &handle) == SQLITE_OK)
        sqlite3_exec(handle, "CREATE TABLE ZLISTENTITY (Z_PK INTEGER PRIMARY KEY, ZNAME TEXT);", nil, nil, nil)
        sqlite3_close(handle)
        let read = PastePinboardReader.read(pasteDB: db)
        #expect(read.items.isEmpty)
        #expect(read.status?.schemaMismatch == true)
        #expect(read.status?.error?.contains("Paste 库格式已变更") == true)
    }

    @Test func unreadableDatabaseReportsPermissionDenied() throws {
        let dir = try tempDir()
        let db = try makePasteDB(in: dir, rows: [(100, "常用命令", "看日志", "ls")])
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: db.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: db.path) }
        let read = PastePinboardReader.read(pasteDB: db)
        #expect(read.items.isEmpty)
        #expect(read.status?.permissionDenied == true)
        #expect(read.status?.schemaMismatch == false)
    }

    @Test func missingDatabaseReportsError() throws {
        let read = PastePinboardReader.read(pasteDB: try tempDir().appendingPathComponent("none.sqlite"))
        #expect(read.items.isEmpty)
        #expect(read.status?.ok == false)
    }
}
