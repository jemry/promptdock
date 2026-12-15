import Foundation
import JavaScriptCore

/// 脚本动作的失败原因（spec 9.10）。
public enum ScriptError: Error, Equatable, LocalizedError {
    case missingTransform
    case notString
    case timeout
    case exception(message: String, line: Int?)

    public var errorDescription: String? {
        switch self {
        case .missingTransform: return "脚本没有定义 transform(text) 函数"
        case .notString: return "transform 必须返回字符串"
        case .timeout: return "脚本执行超时（超过 \(Int(ScriptRunner.defaultTimeout)) 秒），已中断"
        case .exception(let message, let line):
            return line.map { "脚本第 \($0) 行出错：\(message)" } ?? "脚本出错：\(message)"
        }
    }

    /// 日志用的类别，不含脚本内容。
    public var category: String {
        switch self {
        case .missingTransform: return "missing_transform"
        case .notString: return "not_string"
        case .timeout: return "timeout"
        case .exception: return "exception"
        }
    }
}

// JavaScriptCore 的执行时限：符号在系统库中导出，但不在公开头文件里（JSContextRefPrivate.h）。
// callback 返回 true 即终止脚本。
private typealias ShouldTerminate = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool

@_silgen_name("JSContextGroupSetExecutionTimeLimit")
private func setExecutionTimeLimit(
    _ group: JSContextGroupRef, _ limit: Double, _ callback: ShouldTerminate?, _ context: UnsafeMutableRawPointer?)

/// 在进程内的 JavaScriptCore 沙箱里运行脚本动作：每次新建上下文，只有语言本身，没有文件、网络、定时器等宿主对象。
public enum ScriptRunner {
    public static let defaultTimeout: TimeInterval = 2

    /// 同步执行，调用方负责放到后台线程。
    public static func run(script: String, input: String, timeout: TimeInterval = defaultTimeout) throws(ScriptError) -> String {
        let group = JSContextGroupCreate()!
        defer { JSContextGroupRelease(group) }
        let flag = TimeoutFlag()
        let box = Unmanaged.passRetained(flag)
        defer { box.release() }
        setExecutionTimeLimit(group, timeout, { _, info in
            if let info { Unmanaged<TimeoutFlag>.fromOpaque(info).takeUnretainedValue().fired = true }
            return true
        }, box.toOpaque())

        let globalRef = JSGlobalContextCreateInGroup(group, nil)!
        defer { JSGlobalContextRelease(globalRef) }
        guard let context = JSContext(jsGlobalContextRef: globalRef) else {
            throw .exception(message: "无法创建脚本环境", line: nil)
        }
        // JavaScriptCore 自带 console 对象：去掉它，宿主对象一个不留
        context.globalObject.deleteProperty("console")

        func check() throws(ScriptError) {
            if flag.fired { throw .timeout }
            if let exc = context.exception {
                context.exception = nil
                let line = exc.objectForKeyedSubscript("line").flatMap { $0.isNumber ? Int($0.toInt32()) : nil }
                throw .exception(message: exc.toString() ?? "未知错误", line: line)
            }
        }

        context.evaluateScript(script)
        try check()
        // 用 typeof 取 transform：顶层 const/let 声明不会挂到全局对象上
        guard let fn = context.evaluateScript("typeof transform === 'function' ? transform : undefined"),
              !fn.isUndefined else {
            try check()
            throw .missingTransform
        }
        let result = fn.call(withArguments: [input])
        try check()
        guard let result, result.isString, let text = result.toString() else { throw .notString }
        return text
    }

    private final class TimeoutFlag: @unchecked Sendable {
        var fired = false
    }
}

/// 让模型生成脚本（spec 9.10）：只发送需求描述，不发示例输入或选区。
public enum ScriptGenerator {
    public static let systemPrompt = """
    你是 JavaScript 工程师，为一个本地文本处理工具编写脚本。要求：
    1. 定义 function transform(text)：参数是待处理的文本（字符串），返回处理后的字符串。可以另写辅助函数。
    2. 只用标准 JavaScript（ES2020）。运行环境没有任何宿主对象：require、import、console、fetch、setTimeout、DOM 都不存在。
    3. 输入可能包含中文、emoji、\\r\\n 换行，处理时不要破坏这些字符。
    4. 只输出代码，放在一个 ```javascript 代码块里，不要解释。
    """

    /// 生成脚本用默认服务及其默认模型。
    public static func resolveTarget(settings: Settings) throws(LLMError) -> LLMTarget {
        try LLMTargetResolver.resolve(prompt: Prompt(id: "", title: "", content: ""), settings: settings)
    }

    public static func buildPrompts(description: String) -> (system: String, user: String) {
        (systemPrompt, "需求：\n" + description.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 从模型输出中取脚本：先截掉 </think> 之前的内容（思考泄漏），有代码块取第一个，否则取全文。
    public static func parse(_ raw: String) throws(ScriptError) -> String {
        var text = Substring(raw)
        if let end = raw.range(of: "</think>", options: .backwards) { text = raw[end.upperBound...] }
        var code = String(text)
        if let open = text.range(of: "```") {
            let afterFence = text[open.upperBound...]
            // 跳过语言标记所在的行
            let bodyStart = afterFence.firstIndex(of: "\n").map { afterFence.index(after: $0) } ?? afterFence.startIndex
            let body = afterFence[bodyStart...]
            code = String(body.range(of: "```").map { body[..<$0.lowerBound] } ?? body)
        }
        code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard definesTransform(code) else { throw .missingTransform }
        return code
    }

    private static let transformPattern = try! NSRegularExpression(
        pattern: #"(\bfunction\s+transform\s*\()|(\b(const|let|var)\s+transform\s*=)"#)

    /// 静态检查：是否声明了 transform（保存前校验用，不执行代码）。
    public static func definesTransform(_ script: String) -> Bool {
        transformPattern.firstMatch(in: script, range: NSRange(script.startIndex..., in: script)) != nil
    }
}
