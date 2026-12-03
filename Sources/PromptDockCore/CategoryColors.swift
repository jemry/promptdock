import Foundation

/// 分类颜色分配（spec 8.1，2026-12-03）：纯函数、确定性、同组内不重复。
/// 内置分类保留语义色；其余按传入顺序取备用色板的空闲槽位；色板用尽后按黄金角生成新色相。
/// 颜色用 RGB 分量表达，UI 层负责转成平台颜色。
public struct CategoryRGB: Equatable, Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red; self.green = green; self.blue = blue
    }
}

public enum CategoryColors {
    /// 内置「想象力」分类的语义配色：七色彼此拉开，适配浅色主题。
    public static let named: [String: CategoryRGB] = [
        "极限量化": CategoryRGB(0.76, 0.33, 0.24),   // 赭红
        "时空倒转": CategoryRGB(0.48, 0.36, 0.78),   // 紫
        "角色附身": CategoryRGB(0.23, 0.44, 0.77),   // 蓝
        "物理约束": CategoryRGB(0.24, 0.56, 0.35),   // 绿
        "颠倒黑白": CategoryRGB(0.36, 0.36, 0.40),   // 炭灰
        "类比迁移": CategoryRGB(0.18, 0.56, 0.54),   // 青
        "疯狂实验": CategoryRGB(0.75, 0.29, 0.54),   // 玫红
    ]

    /// 未收录分类的备用色板：与语义配色错开的色系。
    public static let palette: [CategoryRGB] = [
        CategoryRGB(0.82, 0.55, 0.16),   // 琥珀
        CategoryRGB(0.35, 0.32, 0.72),   // 靛蓝
        CategoryRGB(0.48, 0.52, 0.20),   // 橄榄
        CategoryRGB(0.55, 0.38, 0.26),   // 棕
        CategoryRGB(0.20, 0.55, 0.75),   // 天蓝
        CategoryRGB(0.80, 0.55, 0.65),   // 藕粉
        CategoryRGB(0.16, 0.42, 0.38),   // 墨绿
        CategoryRGB(0.72, 0.60, 0.18),   // 金黄
    ]

    /// 分类名的稳定码点散列（不用 Hasher：每次进程随机，颜色会跳变）。
    public static func stableHash(_ name: String) -> Int {
        var hash = 0
        for scalar in name.unicodeScalars { hash = (hash &* 31 &+ Int(scalar.value)) & 0xFFFF }
        return hash
    }

    /// 为同一组内的分类分配颜色：结果两两不同（含语义色与备用色之间）。
    /// - Parameter categories: 该组分类的展示顺序；同一输入必得同一输出。
    public static func assign(_ categories: [String]) -> [String: CategoryRGB] {
        var result: [String: CategoryRGB] = [:]
        var used = Set<CategoryRGB>()
        var overflow = 0
        var paletteUsed = Set<Int>()

        for category in categories where result[category] == nil {
            if let color = named[category] {
                // 语义色优先；极端情况下若已被占用（同名不会发生），仍保证唯一
                if !used.contains(color) {
                    result[category] = color
                    used.insert(color)
                    continue
                }
            }
            // 备用色板：从稳定散列起点找空闲槽位
            var slot = stableHash(category) % palette.count
            var scanned = 0
            while paletteUsed.contains(slot) && scanned < palette.count {
                slot = (slot + 1) % palette.count
                scanned += 1
            }
            if paletteUsed.count < palette.count, !paletteUsed.contains(slot) {
                paletteUsed.insert(slot)
                let color = palette[slot]
                result[category] = color
                used.insert(color)
            } else {
                // 色板用尽：黄金角生成互不相同的色相
                overflow += 1
                let color = generated(index: overflow)
                result[category] = color
                used.insert(color)
            }
        }
        return result
    }

    /// 无组上下文（收藏 tab 跨组、预览）：稳定散列取色即可。
    public static func color(for name: String) -> CategoryRGB {
        if let color = named[name] { return color }
        return palette[stableHash(name) % palette.count]
    }

    /// 第 n 个生成色：黄金角分布色相转 RGB，与备用色板也无重叠。
    static func generated(index: Int) -> CategoryRGB {
        let degrees = (Double(index) * 137.508).truncatingRemainder(dividingBy: 360)
        return hslToRGB(hue: degrees / 360, saturation: 0.55, lightness: 0.42)
    }

    /// HSL → RGB（s、l ∈ 0...1；h ∈ 0...1）。
    static func hslToRGB(hue h: Double, saturation s: Double, lightness l: Double) -> CategoryRGB {
        func f(_ n: Double) -> Double {
            let k = (n + h * 12).truncatingRemainder(dividingBy: 12)
            let a = s * min(l, 1 - l)
            return l - a * max(-1, min(k - 3, min(9 - k, 1)))
        }
        return CategoryRGB(f(0), f(8), f(4))
    }
}
