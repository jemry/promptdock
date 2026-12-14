import Foundation

/// 列表拖拽与快捷移动（置顶 / 上移 / 下移 / 置底）纯逻辑，支持在筛选子集视图下安全映射回全量数组。
public enum ItemReorder {
    public enum Direction: Sendable, Equatable {
        case up
        case down
        case top
        case bottom
    }

    /// 将 `movingID` 移动到 `toTargetID` 所在槽位（往上拖插到目标前，往下拖落到目标后）。
    @discardableResult
    public static func move<T>(
        in list: inout [T],
        id: (T) -> String,
        movingID: String,
        toTargetID: String
    ) -> Bool {
        guard movingID != toTargetID,
              let fromIndex = list.firstIndex(where: { id($0) == movingID }),
              let toIndex = list.firstIndex(where: { id($0) == toTargetID }),
              fromIndex != toIndex else {
            return false
        }
        let item = list.remove(at: fromIndex)
        list.insert(item, at: toIndex)
        return true
    }

    /// 在当前可见子集 `visibleIDs` 的上下文中对 `targetID` 执行上移 / 下移 / 置顶 / 置底。
    @discardableResult
    public static func step<T>(
        in list: inout [T],
        id: (T) -> String,
        targetID: String,
        withinVisibleIDs visibleIDs: [String],
        direction: Direction
    ) -> Bool {
        guard let pos = visibleIDs.firstIndex(of: targetID) else { return false }
        switch direction {
        case .up:
            guard pos > 0 else { return false }
            return move(in: &list, id: id, movingID: targetID, toTargetID: visibleIDs[pos - 1])
        case .down:
            guard pos + 1 < visibleIDs.count else { return false }
            return move(in: &list, id: id, movingID: targetID, toTargetID: visibleIDs[pos + 1])
        case .top:
            guard pos > 0,
                  let fromIndex = list.firstIndex(where: { id($0) == targetID }) else { return false }
            let item = list.remove(at: fromIndex)
            let anchorID = visibleIDs[0]
            let insertAt = list.firstIndex(where: { id($0) == anchorID }) ?? 0
            list.insert(item, at: insertAt)
            return true
        case .bottom:
            guard pos + 1 < visibleIDs.count,
                  let fromIndex = list.firstIndex(where: { id($0) == targetID }),
                  let anchorID = visibleIDs.last else { return false }
            let item = list.remove(at: fromIndex)
            if let anchorIdx = list.firstIndex(where: { id($0) == anchorID }) {
                list.insert(item, at: anchorIdx + 1)
            } else {
                list.append(item)
            }
            return true
        }
    }
}
