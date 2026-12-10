import Foundation
import Testing
@testable import PromptDockCore

/// 任务 8 的修复：参数替换、分类推断、脚本解码、存入笔记读取失败不覆盖。
@Suite struct CommandParsingFixesTests {

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: 参数替换

    @Test func resolvesBracesWithSpacesAndInlineDefaults() {
        let template = "ssh {{ user }}@{{host:example.com}} -p <port>"
        let params = CommandParameterParser.extract(from: template)
        #expect(params.map(\.name) == ["port", "user", "host"])
        let out = CommandParameterParser.resolve(template, params: params, values: ["user": "me", "port": "2222"])
        #expect(out == "ssh me@example.com -p 2222")
    }

    @Test func overriddenDefaultStillReplacesInlineDefaultPlaceholder() {
        let template = "lsof -iTCP:{{port:8080}}"
        let params = CommandParameterParser.extract(from: template, defaults: ["port": "9090"])
        #expect(CommandParameterParser.resolve(template, params: params, values: [:]) == "lsof -iTCP:9090")
        #expect(CommandParameterParser.resolve(template, params: params, values: ["port": "1"]) == "lsof -iTCP:1")
    }

    @Test func unfilledParamWithoutDefaultStaysAsAnglePlaceholder() {
        let template = "echo {{name}} <x>"
        let params = CommandParameterParser.extract(from: template)
        #expect(CommandParameterParser.resolve(template, params: params, values: [:]) == "echo <name> <x>")
    }

    // MARK: 分类推断

    @Test func categoryComesFromSourceSectionOrUncategorized() {
        #expect(ShellCommandScanner.inferCategory(section: " 网络工具 ", name: "mail", desc: "detail") == "网络工具")
        #expect(ShellCommandScanner.inferCategory(section: "", name: "mail", desc: "claude ai") == ShellCommandScanner.uncategorizedName)
    }

    // MARK: 脚本解码

    @Test func scriptHeaderTruncatedInsideMultibyteCharIsStillRead() throws {
        let dir = try tempDir()
        let script = dir.appendingPathComponent("backup.sh")
        // 让第 4096 字节落在一个三字节汉字中间
        let header = "#!/bin/zsh\n# 每日备份脚本\n"
        let padding = String(repeating: "# 汉", count: 2000)
        try (header + padding).write(to: script, atomically: true, encoding: .utf8)
        let items = ShellCommandScanner.scanScriptsDirectory(at: dir)
        let item = try #require(items.first { $0.cmd == "backup.sh" })
        #expect(item.title.contains("每日备份脚本"))
    }

    // MARK: 真实环境发现的扫描问题（2026-12-10）

    @Test func scriptEncodingAndModelineCommentsAreNotTitles() throws {
        let dir = try tempDir()
        let script = dir.appendingPathComponent("babeldoc")
        try "#!/usr/bin/env python\n# -*- coding: utf-8 -*-\n# vim: set ts=4 :\n# shellcheck disable=SC2034\nimport re\n"
            .write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let item = try #require(ShellCommandScanner.scanScriptsDirectory(at: dir).first)
        #expect(item.title == "babeldoc")
        #expect(!item.comment.contains("coding"))
    }

    @Test func separatorOnlyLinesAreNotSections() throws {
        let dir = try tempDir()
        let rc = dir.appendingPathComponent("zshrc")
        try """
            # =====================
            # Python Environment
            # =====================
            alias venv='source .venv/bin/activate'
            # =====================
            # End Python Environment
            # =====================

            alias ll='ls -la'
            # ===== 网络 =====
            alias myip='curl ifconfig.me'
            """.write(to: rc, atomically: true, encoding: .utf8)
        let items = ShellCommandScanner.scanZshrc(at: rc)
        let byCmd = Dictionary(uniqueKeysWithValues: items.map { ($0.cmd, $0) })
        #expect(byCmd["venv"]?.category == "Python Environment")
        #expect(byCmd["ll"]?.category == ShellCommandScanner.uncategorizedName)
        #expect(byCmd["myip"]?.category == "网络")
        #expect(!items.contains { $0.category.allSatisfy { $0 == "=" } })
    }

    @Test func longCommentFirstLineIsNotTruncatedIntoTitle() throws {
        let dir = try tempDir()
        let rc = dir.appendingPathComponent("zshrc")
        try """
            # Set personal aliases, overriding those provided by oh-my-zsh libs,
            # plugins, and themes.
            alias duankou='lsof -i'
            alias psg='ps aux | grep'
            # 查看端口占用
            alias port='lsof -nP -iTCP'
            """.write(to: rc, atomically: true, encoding: .utf8)
        let byCmd = Dictionary(uniqueKeysWithValues: ShellCommandScanner.scanZshrc(at: rc).map { ($0.cmd, $0) })
        #expect(byCmd["duankou"]?.title == "duankou")
        #expect(byCmd["psg"]?.title == "psg")
        #expect(byCmd["port"]?.title == "查看端口占用")
    }

    @Test func machOBinariesAreSkipped() throws {
        let dir = try tempDir()
        let bin = dir.appendingPathComponent("tool")
        var bytes: [UInt8] = [0xCF, 0xFA, 0xED, 0xFE]
        bytes += Array("# 看起来像注释".utf8)
        try Data(bytes).write(to: bin)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
        #expect(ShellCommandScanner.scanScriptsDirectory(at: dir).isEmpty)
    }

    // MARK: 存入笔记

    @Test func archiveRefusesToOverwriteUnreadableExistingNote() throws {
        let dir = try tempDir()
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let first = try ClipNoteArchiver.archive(text: "第一条", result: nil, actionLabel: "收藏", sourceApp: nil,
                                                 targetDirectory: dir, split: .month, now: now)
        let garbage = Data([0xFF, 0xFE, 0xFD, 0x00, 0x81])
        try garbage.write(to: first)
        #expect(throws: (any Error).self) {
            try ClipNoteArchiver.archive(text: "第二条", result: nil, actionLabel: "收藏", sourceApp: nil,
                                         targetDirectory: dir, split: .month, now: now)
        }
        #expect(try Data(contentsOf: first) == garbage)
    }

    @Test func archiveAppendsToExistingNote() throws {
        let dir = try tempDir()
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let url = try ClipNoteArchiver.archive(text: "第一条", result: nil, actionLabel: "收藏", sourceApp: nil,
                                               targetDirectory: dir, split: .month, now: now)
        try ClipNoteArchiver.archive(text: "第二条", result: "结果", actionLabel: "收藏", sourceApp: nil,
                                     targetDirectory: dir, split: .month, now: now)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("第一条") && text.contains("第二条") && text.contains("结果"))
        #expect(text.components(separatedBy: "title:").count == 2)   // 只有一个文件头
    }
}
