import SwiftUI

@MainActor
enum CursorTextInserter {
    /// 在 SwiftUI `TextSelection` 的光标/选区处插入文本，并将光标移到插入内容末尾；
    /// 未聚焦或选区无效时追加到末尾。
    static func insert(
        _ token: String,
        into text: inout String,
        selection: inout TextSelection?,
        isFocused: Bool
    ) {
        guard isFocused,
              let sel = selection,
              case .selection(let range) = sel.indices,
              range.lowerBound >= text.startIndex,
              range.upperBound <= text.endIndex,
              range.lowerBound <= range.upperBound,
              range.lowerBound.samePosition(in: text) != nil,
              range.upperBound.samePosition(in: text) != nil else {
            text += token
            selection = TextSelection(insertionPoint: text.endIndex)
            return
        }
        let startOffset = text.distance(from: text.startIndex, to: range.lowerBound)
        text.replaceSubrange(range, with: token)
        let newIndex = text.index(text.startIndex, offsetBy: startOffset + token.count)
        selection = TextSelection(insertionPoint: newIndex)
    }
}
