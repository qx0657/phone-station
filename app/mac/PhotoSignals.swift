import Foundation

/// 相似和模糊只在本机用缩略图像素计算。文字识别不能成为删除依据。
enum PhotoSignals {
    /// 与截图整理相同：平均绝对差不超过 0.01 才算相似。
    static let meanMax = 0.01
    /// 拉普拉斯方差低于这个值，缩略图几乎没有边缘，标成可能模糊。
    static let blurryBelow = 12.0

    static func meanAbsDifference(_ left: [UInt8], _ right: [UInt8]) -> Double {
        guard left.count == right.count, !left.isEmpty else { return 1 }
        var sum = 0
        for index in 0..<left.count {
            sum += abs(Int(left[index]) - Int(right[index]))
        }
        return Double(sum) / Double(left.count) / 255
    }

    static func similar(_ left: [UInt8], _ right: [UInt8]) -> Bool {
        meanAbsDifference(left, right) <= meanMax
    }

    static func blurScore(_ rgb: [UInt8], width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3, rgb.count >= width * height * 3 else { return 0 }
        var values: [Double] = []
        values.reserveCapacity((width - 2) * (height - 2))
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let lap = gray(rgb, width, x, y - 1) + gray(rgb, width, x, y + 1)
                    + gray(rgb, width, x - 1, y) + gray(rgb, width, x + 1, y)
                    - 4 * gray(rgb, width, x, y)
                values.append(lap)
            }
        }
        let mean = values.reduce(0, +) / Double(values.count)
        return values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
    }

    static func blurry(_ rgb: [UInt8], width: Int, height: Int) -> Bool {
        blurScore(rgb, width: width, height: height) < blurryBelow
    }

    /// 只有用户明确点删除才允许。相似、模糊和文字识别都不能当删除理由。
    static func allowsDelete(reason: String) -> Bool {
        reason == "user"
    }

    private static func gray(_ rgb: [UInt8], _ width: Int, _ x: Int, _ y: Int) -> Double {
        let index = (y * width + x) * 3
        return (Double(rgb[index]) + Double(rgb[index + 1]) + Double(rgb[index + 2])) / 3
    }
}
