/// 面板输入框多行时 ↑↓ 的分流（spec 9.2）：光标不在首行时 ↑ 移动光标，不在末行时 ↓ 移动光标，
/// 否则交给列表切换选中项。单行（含空）一律交给列表，与改动前一致。
///
/// 行信息来自 TextKit 2 全文排版的视觉行起点（UTF-16 偏移，含自动折行与末尾换行后的额外空行），
/// 不用屏幕坐标：超过可见区域的行拿不到坐标（2026-12-15 实测，首行滚出可见区时坐标为 0）。
public enum CaretLineRouting {

    /// 位置 `loc` 所在的视觉行。自动折行处同一位置既是上一行行尾又是下一行行首，按亲和方向区分；
    /// 前一个字符是换行符时只能是下一行行首。
    public static func lineIndex(of loc: Int, lineStarts: [Int], text: String, upstream: Bool) -> Int {
        guard let i = lineStarts.lastIndex(where: { $0 <= loc }) else { return 0 }
        if i > 0, lineStarts[i] == loc, upstream, !isNewline(before: loc, in: text) { return i - 1 }
        return i
    }

    /// true = 事件交给输入框移动光标；false = 交给列表。
    /// `selection` 为 UTF-16 范围：↑ 看选区头，↓ 看选区尾（有选区时尾部按行尾处理）。
    public static func movesCaret(up: Bool, lineStarts: [Int], text: String,
                                  selection: Range<Int>, upstream: Bool) -> Bool {
        guard lineStarts.count > 1 else { return false }
        if up {
            return lineIndex(of: selection.lowerBound, lineStarts: lineStarts, text: text, upstream: upstream) > 0
        }
        let tailUpstream = selection.isEmpty ? upstream : true
        return lineIndex(of: selection.upperBound, lineStarts: lineStarts, text: text, upstream: tailUpstream)
            < lineStarts.count - 1
    }

    private static func isNewline(before loc: Int, in text: String) -> Bool {
        let u = Array(text.utf16)
        guard loc > 0, loc <= u.count else { return false }
        return u[loc - 1] == 10 || u[loc - 1] == 13 || u[loc - 1] == 0x2028
    }
}
