import Foundation
import Testing
@testable import PromptDockCore

@Suite struct CategoryColorsTests {

    @Test func builtInCategoriesKeepNamedColors() {
        let assigned = CategoryColors.assign(["极限量化", "时空倒转"])
        #expect(assigned["极限量化"] == CategoryColors.named["极限量化"])
        #expect(assigned["时空倒转"] == CategoryColors.named["时空倒转"])
    }

    @Test func colorsAreUniqueWithinGroup() {
        let names = (1...20).map { "分类\($0)" }
        let assigned = CategoryColors.assign(names)
        #expect(assigned.count == names.count)
        // 组内两两不同（备用色板 8 + 黄金角生成 12 互不重复）
        #expect(Set(assigned.values).count == names.count)
    }

    @Test func namedAndPaletteDoNotClash() {
        let assigned = CategoryColors.assign(["极限量化", "任意分类A", "任意分类B"])
        #expect(Set(assigned.values).count == 3)
    }

    @Test func assignmentIsStableAcrossCalls() {
        let names = ["甲", "乙", "丙", "丁"]
        #expect(CategoryColors.assign(names) == CategoryColors.assign(names))
    }

    @Test func differentGroupsMayReuseColors() {
        // 组间允许同色，组内不允许——两组的输入各自唯一即可
        let groupA = CategoryColors.assign(["甲", "乙"])
        let groupB = CategoryColors.assign(["甲", "乙"])
        #expect(groupA == groupB)
    }

    @Test func emptyInputGivesEmptyMap() {
        #expect(CategoryColors.assign([]).isEmpty)
    }
}
