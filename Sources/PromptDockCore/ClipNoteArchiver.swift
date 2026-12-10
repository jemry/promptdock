import Foundation

public struct ClipNoteArchiverError: Error, Equatable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// 将划词原文与 AI 处理结果归档写入 Markdown 笔记目录（默认自动关联活跃 Obsidian 库的 `剪藏/划词收集/`）。
public enum ClipNoteArchiver {
    public static func defaultSubfolder(inVault vaultURL: URL) -> URL {
        vaultURL.appendingPathComponent("剪藏/划词收集", isDirectory: true)
    }

    @discardableResult
    public static func archive(
        text: String,
        result: String?,
        actionLabel: String,
        sourceApp: String?,
        topicHint: String? = nil,
        targetDirectory: URL,
        split: ClipArchiveSplit,
        now: Date = Date()
    ) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: targetDirectory, withIntermediateDirectories: true)

        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        let yyyy = String(format: "%04d", comps.year ?? 2026)
        let mm = String(format: "%02d", comps.month ?? 1)
        let dd = String(format: "%02d", comps.day ?? 1)
        let hhmm = String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
        let stamp = String(format: "%02d%02d%02d", comps.hour ?? 0, comps.minute ?? 0, comps.second ?? 0)

        let fileName: String
        switch split {
        case .topic:
            let safeTopic = sanitizeFileName(topicHint ?? inferTopicTitle(from: text, action: actionLabel))
            fileName = "\(yyyy)-\(mm)-\(safeTopic).md"
        case .month:
            fileName = "\(yyyy)-\(mm).md"
        case .day:
            fileName = "\(yyyy)-\(mm)-\(dd).md"
        case .single:
            let safeTopic = sanitizeFileName(topicHint ?? inferTopicTitle(from: text, action: actionLabel))
            fileName = "\(yyyy)-\(mm)-\(dd)-\(stamp)-\(safeTopic).md"
        }

        let fileURL = targetDirectory.appendingPathComponent(fileName)
        let srcTag = (sourceApp?.isEmpty == false) ? " · 来源：\(sourceApp!)" : ""
        var entry = "\n## \(yyyy)-\(mm)-\(dd) \(hhmm) · \(actionLabel)\(srcTag)\n\n"
        entry += "### 原文\n\n```text\n\(text.trimmingCharacters(in: .whitespacesAndNewlines))\n```\n"
        if let r = result?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty {
            entry += "\n### 结果\n\n\(r)\n"
        }

        if fm.fileExists(atPath: fileURL.path) {
            // 读不了（如不是 UTF-8）就报错，绝不当作空文件整体重写（spec 16.8）；能读就只追加
            guard (try? String(contentsOf: fileURL, encoding: .utf8)) != nil else {
                throw ClipNoteArchiverError("笔记文件无法读取（不是 UTF-8 文本？），为避免覆盖已停止写入：\(fileURL.lastPathComponent)")
            }
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(entry.utf8))
        } else {
            let header = "---\ntitle: \(fileName.replacingOccurrences(of: ".md", with: ""))\ncreated: \(yyyy)-\(mm)-\(dd)\ntags: [划词收集, PromptDock]\n---\n"
            try (header + entry).write(to: fileURL, atomically: true, encoding: .utf8)
        }
        return fileURL
    }

    private static func inferTopicTitle(from text: String, action: String) -> String {
        let firstLine = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? action
        let trimmed = String(firstLine.prefix(16))
        return trimmed.isEmpty ? action : trimmed
    }

    private static func sanitizeFileName(_ raw: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>#[]`")
            .union(.newlines)
            .union(.controlCharacters)
        let cleaned = raw.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "快捷剪藏" : String(cleaned.prefix(28))
    }
}
