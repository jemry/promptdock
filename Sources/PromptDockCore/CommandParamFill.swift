import Foundation

/// 命令参数填写的按键去向（spec 16.3「参数填写」）。参数顺序与右栏输入框一致。
public enum CommandParamFill {
    /// 空参数：没有填写（空白也算没填）、也没有默认值。
    public static func isEmpty(_ param: CommandParam, values: [String: String]) -> Bool {
        let value = (values[param.name] ?? "").trimmingCharacters(in: .whitespaces)
        return value.isEmpty && param.defaultValue.isEmpty
    }

    /// ↩ 的去向：返回要聚焦的参数名；nil 表示直接投递。
    /// - 光标在搜索框（`editing` 为 nil 或已不在列表中）：有参数就先进参数框——优先第一个空参数，
    ///   没有空参数（都有默认值或已填）进第一个参数框，可顺手修改；没有参数直接投递。
    /// - 光标在参数框：只看当前之后的空参数，后面没有就投递（不回头卡住，可连按 ↩ 跳过）。
    public static func returnTarget(params: [CommandParam], values: [String: String], editing: String?) -> String? {
        if let editing, let index = params.firstIndex(where: { $0.name == editing }) {
            return params[(index + 1)...].first { isEmpty($0, values: values) }?.name
        }
        return (params.first { isEmpty($0, values: values) } ?? params.first)?.name
    }

    /// ⇥ / ⇧⇥：在参数框之间循环；`current` 为 nil 时从第一个开始。
    public static func adjacent(params: [CommandParam], current: String?, step: Int) -> String? {
        guard !params.isEmpty else { return nil }
        guard let current, let index = params.firstIndex(where: { $0.name == current }) else {
            return params.first?.name
        }
        let next = ((index + step) % params.count + params.count) % params.count
        return params[next].name
    }
}
