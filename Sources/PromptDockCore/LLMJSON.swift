import Foundation

/// 从模型输出中取结构化 JSON（日程解析与 ⌘K 候选共用）。
/// 思考内容泄漏时（qwen 会输出「JSON </think> JSON」）只看 </think> 之后；
/// 按括号配对（跳过字符串里的括号）逐个尝试，前后的说明文字、代码块标记都忽略。
enum LLMJSON {
    static func firstObject(in raw: String) -> [String: Any]? {
        first(in: raw, open: "{", close: "}") { $0 as? [String: Any] }
    }

    static func firstArrayOfObjects(in raw: String) -> [[String: Any]]? {
        first(in: raw, open: "[", close: "]") { $0 as? [[String: Any]] }
    }

    private static func first<T>(in raw: String, open: Character, close: Character, as cast: (Any) -> T?) -> T? {
        var text = Substring(raw)
        if let end = raw.range(of: "</think>", options: .backwards) { text = raw[end.upperBound...] }
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            guard chars[i] == open else { i += 1; continue }
            var depth = 0, inString = false, escaped = false, j = i
            while j < chars.count {
                let c = chars[j]
                if inString {
                    if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                } else if c == "\"" {
                    inString = true
                } else if c == open {
                    depth += 1
                } else if c == close {
                    depth -= 1
                    if depth == 0 { break }
                }
                j += 1
            }
            guard j < chars.count else { return nil }
            if let data = String(chars[i...j]).data(using: .utf8),
               let value = try? JSONSerialization.jsonObject(with: data), let typed = cast(value) {
                return typed
            }
            i += 1
        }
        return nil
    }
}
