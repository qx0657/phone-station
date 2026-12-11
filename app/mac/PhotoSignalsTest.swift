import Foundation

@main
enum PhotoSignalsTest {
    static func main() {
        let flat = [UInt8](repeating: 40, count: 8 * 8 * 3)
        precondition(PhotoSignals.meanAbsDifference(flat, flat) == 0)
        precondition(PhotoSignals.similar(flat, flat))
        var near = flat
        near[0] = 42
        precondition(PhotoSignals.similar(flat, near))
        let opposite = [UInt8](repeating: 255, count: flat.count)
        precondition(!PhotoSignals.similar(flat, opposite))
        precondition(PhotoSignals.meanAbsDifference(flat, [1, 2]) == 1)
        precondition(PhotoSignals.blurry(flat, width: 8, height: 8))
        var sharp = [UInt8](repeating: 0, count: 8 * 8 * 3)
        for y in 0..<8 {
            for x in 0..<8 where (x + y).isMultiple(of: 2) {
                let index = (y * 8 + x) * 3
                sharp[index] = 255
                sharp[index + 1] = 255
                sharp[index + 2] = 255
            }
        }
        precondition(!PhotoSignals.blurry(sharp, width: 8, height: 8))
        precondition(PhotoSignals.allowsDelete(reason: "user"))
        precondition(!PhotoSignals.allowsDelete(reason: "ocr"))
        precondition(!PhotoSignals.allowsDelete(reason: "similar"))
        precondition(!PhotoSignals.allowsDelete(reason: "blur"))
        print("PhotoSignalsTest ok")
    }
}
