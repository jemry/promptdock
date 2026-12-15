import Foundation
import Testing
@testable import PromptDockCore

/// 脚本动作（spec 9.10）：运行器、生成解析、配置解析与写回、设置表单。
@Suite struct ScriptRunnerTests {

    @Test func 去掉换行() throws {
        let script = #"function transform(text) { return text.replace(/\r?\n/g, ""); }"#
        #expect(try ScriptRunner.run(script: script, input: "第一行\n第二行\r\n第三行") == "第一行第二行第三行")
    }

    @Test func 中文与emoji原样往返且不去首尾空白() throws {
        let script = "function transform(text) { return text; }"
        let input = "  你好 👋🏽\n\n"
        #expect(try ScriptRunner.run(script: script, input: input) == input)
    }

    @Test func 可以用辅助函数() throws {
        let script = """
        function upper(s) { return s.toUpperCase(); }
        function transform(text) { return upper(text); }
        """
        #expect(try ScriptRunner.run(script: script, input: "ab") == "AB")
    }

    @Test func 缺少transform报错() {
        #expect(throws: ScriptError.missingTransform) {
            try ScriptRunner.run(script: "function other(t) { return t; }", input: "x")
        }
    }

    @Test func 返回非字符串报错() {
        for body in ["return 1;", "return null;", "", "return {a: 1};"] {
            #expect(throws: ScriptError.notString) {
                try ScriptRunner.run(script: "function transform(text) { \(body) }", input: "x")
            }
        }
    }

    @Test func 语法错误带行号() {
        do {
            _ = try ScriptRunner.run(script: "function transform(text) {\n  return text +;\n}", input: "x")
            Issue.record("应当报错")
        } catch let ScriptError.exception(message, line) {
            #expect(!message.isEmpty)
            #expect(line == 2)
        } catch {
            Issue.record("错误类型不对：\(error)")
        }
    }

    @Test func 运行时异常带信息() {
        do {
            _ = try ScriptRunner.run(script: "function transform(text) { throw new Error('坏了'); }", input: "x")
            Issue.record("应当报错")
        } catch let ScriptError.exception(message, _) {
            #expect(message.contains("坏了"))
        } catch {
            Issue.record("错误类型不对：\(error)")
        }
    }

    @Test func 死循环按超时中断() {
        let started = Date()
        #expect(throws: ScriptError.timeout) {
            try ScriptRunner.run(script: "function transform(text) { while (true) {} }", input: "x", timeout: 0.2)
        }
        #expect(Date().timeIntervalSince(started) < 2)
    }

    @Test func 顶层死循环也按超时中断() {
        #expect(throws: ScriptError.timeout) {
            try ScriptRunner.run(script: "while (true) {}\nfunction transform(t) { return t; }", input: "x", timeout: 0.2)
        }
    }

    @Test func 没有宿主对象() throws {
        let script = """
        function transform(text) {
          return [typeof require, typeof fetch, typeof console, typeof setTimeout, typeof XMLHttpRequest].join(",");
        }
        """
        #expect(try ScriptRunner.run(script: script, input: "") == "undefined,undefined,undefined,undefined,undefined")
    }

    @Test func 每次执行互不影响() throws {
        let script = "var n = (typeof n === 'number') ? n + 1 : 1; function transform(t) { return String(n); }"
        #expect(try ScriptRunner.run(script: script, input: "") == "1")
        #expect(try ScriptRunner.run(script: script, input: "") == "1")
    }

    @Test func 输入里的特殊字符不会被当成代码() throws {
        let script = "function transform(text) { return text; }"
        let input = "\"); while(true){} (\" ` ${x} \\ </script>"
        #expect(try ScriptRunner.run(script: script, input: input) == input)
    }
}

@Suite struct ScriptGeneratorTests {

    @Test func 只发送需求描述() {
        let (system, user) = ScriptGenerator.buildPrompts(description: "去掉换行符")
        #expect(user.contains("去掉换行符"))
        #expect(system.contains("function transform(text)"))
    }

    @Test func 取代码块() throws {
        let raw = "好的，脚本如下：\n```javascript\nfunction transform(text) {\n  return text.trim();\n}\n```\n说明：去掉首尾空白。"
        #expect(try ScriptGenerator.parse(raw) == "function transform(text) {\n  return text.trim();\n}")
    }

    @Test func 没有代码块时取全文() throws {
        let raw = "\nfunction transform(text) { return text; }\n\n"
        #expect(try ScriptGenerator.parse(raw) == "function transform(text) { return text; }")
    }

    @Test func 截掉思考内容() throws {
        let raw = "```js\nfunction transform(a) { return 1; }\n```\n</think>\n```js\nfunction transform(text) { return text; }\n```"
        #expect(try ScriptGenerator.parse(raw) == "function transform(text) { return text; }")
    }

    @Test func 没有transform时报错() {
        #expect(throws: ScriptError.missingTransform) {
            try ScriptGenerator.parse("抱歉，我无法完成。")
        }
    }

    @Test func 静态检查是否定义了transform() {
        #expect(ScriptGenerator.definesTransform("function transform(text) {}"))
        #expect(ScriptGenerator.definesTransform("function  transform (t) {}"))
        #expect(ScriptGenerator.definesTransform("const transform = (text) => text;"))
        #expect(!ScriptGenerator.definesTransform("function transformer(text) {}"))
        #expect(!ScriptGenerator.definesTransform(""))
    }
}

@Suite struct ScriptActionConfigTests {

    @Test func 解析script字段() throws {
        let yaml = """
        version: 1
        prompts:
          - id: join
            title: 去掉换行
            type: action
            output: copy
            content: 去掉所有换行符
            script: |
              function transform(text) {
                return text.replace(/\\n/g, "");
              }
        """
        let result = try PromptLibraryParser.parse(yaml)
        #expect(result.warnings.isEmpty)
        let p = try #require(result.library.prompts.first)
        #expect(p.type == .action)
        #expect(p.output == .copy)
        // 文档末尾的 | 块没有结尾换行
        #expect(p.script == "function transform(text) {\n  return text.replace(/\\n/g, \"\");\n}")
        #expect(p.isScriptAction)
    }

    @Test func 脚本动作的不支持的output给警告并按默认处理() throws {
        let yaml = """
        version: 1
        prompts:
          - id: join
            title: 去掉换行
            type: action
            output: schedule
            content: 去掉所有换行符
            script: "function transform(t) { return t; }"
        """
        let result = try PromptLibraryParser.parse(yaml)
        #expect(result.warnings.count == 1)
        #expect(result.library.prompts.first?.output == nil)
    }

    @Test func snippet上的script给警告并忽略() throws {
        let yaml = """
        version: 1
        prompts:
          - id: s
            title: 片段
            content: 正文
            script: "function transform(t) { return t; }"
        """
        let result = try PromptLibraryParser.parse(yaml)
        #expect(result.warnings.count == 1)
        #expect(result.library.prompts.first?.script == nil)
    }

    @Test func 空script视为模型动作() throws {
        let yaml = """
        version: 1
        prompts:
          - id: a
            title: 动作
            type: action
            content: 润色
            script: ""
        """
        let p = try #require(try PromptLibraryParser.parse(yaml).library.prompts.first)
        #expect(p.script == nil)
        #expect(!p.isScriptAction)
    }

    @Test func 写回后可以往返() throws {
        let original = "version: 1\nprompts: []\n"
        let base = try PromptLibraryParser.parse(original).library
        var target = base
        target.prompts = [Prompt(id: "join", title: "去掉换行", type: .action, content: "去掉所有换行符\n",
                                 output: .show,
                                 script: "function transform(text) {\n  return text.replace(/\\r?\\n/g, \"\");\n}\n")]
        let updated = try ConfigWriter.update(original, from: base, to: target)
        #expect(try PromptLibraryParser.parse(updated).library == target)
        #expect(updated.contains("script: |\n"))
    }
}

@Suite struct ScriptActionFormTests {

    private let script = "function transform(text) { return text; }"

    @Test func 表单往返() throws {
        let p = Prompt(id: "a", title: "t", type: .action, content: "描述", output: .copy, script: script)
        let form = PromptForm(p)
        #expect(form.usesScript)
        #expect(form.script == script)
        #expect(try form.validated(providers: []) == p)
    }

    @Test func 模型动作表单不带script() throws {
        let p = Prompt(id: "a", title: "t", type: .action, content: "润色", provider: "x")
        let form = PromptForm(p)
        #expect(!form.usesScript)
        #expect(try form.validated(providers: ["x"]) == p)
    }

    @Test func 切回模型时丢弃脚本() throws {
        var form = PromptForm(Prompt(id: "a", title: "t", type: .action, content: "描述", script: script))
        form.usesScript = false
        #expect(try form.validated(providers: []).script == nil)
    }

    @Test func 片段类型忽略脚本() throws {
        var form = PromptForm(id: "a", title: "t", type: .snippet, content: "c")
        form.usesScript = true
        form.script = script
        #expect(try form.validated(providers: []).script == nil)
    }

    @Test func 脚本缺少transform拒绝保存() {
        var form = PromptForm(id: "a", title: "t", type: .action, content: "描述")
        form.usesScript = true
        form.script = "  "
        #expect(throws: SettingsWriterError.self) { try form.validated(providers: []) }
        form.script = "function other() {}"
        #expect(throws: SettingsWriterError.self) { try form.validated(providers: []) }
    }

    @Test func 脚本动作不支持的输出方式按默认保存() throws {
        var form = PromptForm(id: "a", title: "t", type: .action, content: "描述", output: .schedule)
        form.usesScript = true
        form.script = script
        #expect(try form.validated(providers: []).output == nil)
    }

    @Test func 脚本动作不检查服务是否存在() throws {
        var form = PromptForm(id: "a", title: "t", type: .action, content: "描述", provider: "已删除")
        form.usesScript = true
        form.script = script
        #expect(throws: Never.self) { try form.validated(providers: []) }
    }
}

/// 真实调用 OpenAI 兼容的本机服务生成脚本（默认跳过）：
/// PROMPTDOCK_LIVE_SCRIPT_MODEL=<模型> [PROMPTDOCK_LIVE_SCRIPT_BASE_URL=http://127.0.0.1:8081/v1] swift test --filter LiveScriptGeneration
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PROMPTDOCK_LIVE_SCRIPT_MODEL"] != nil))
struct LiveScriptGenerationTests {

    @Test(.timeLimit(.minutes(3)))
    func 生成去掉换行的脚本并运行() async throws {
        let env = ProcessInfo.processInfo.environment
        let model = env["PROMPTDOCK_LIVE_SCRIPT_MODEL"]!
        let base = env["PROMPTDOCK_LIVE_SCRIPT_BASE_URL"] ?? "http://127.0.0.1:8081/v1"
        let provider = ProviderConfig(name: "live", protocolType: .openai, baseURL: URL(string: base)!, model: model,
                                      extraBody: try JSONSerialization.data(withJSONObject: ["reasoning_effort": "none"]))
        let (system, user) = ScriptGenerator.buildPrompts(description: "去掉所有换行符")
        let request = try LLMRequestBuilder.build(
            RenderedAction(system: system, userMessage: user, output: .show),
            target: LLMTarget(provider: provider, model: model), apiKey: nil, defaultEffort: "medium")
        let started = Date()
        var text = ""
        for try await event in LLMClient.stream(request, protocol: .openai, configuration: { LLMClient.sessionConfiguration(proxy: nil) }) {
            if case .text(let t) = event { text += t }
        }
        let script = try ScriptGenerator.parse(text)
        print("LIVE script (\(String(format: "%.1fs", Date().timeIntervalSince(started)))):\n\(script)")
        #expect(try ScriptRunner.run(script: script, input: "第一行\n第二行\r\n第三行") == "第一行第二行第三行")
    }
}
