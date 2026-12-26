import Foundation
import Testing
@testable import CabyApp

@Test func screenshotTextReconstructsRowsAndIndentationFromUnorderedFragments() throws {
    func fragment(_ text: String, x: Double, y: Double, confidence: Float = 0.9) -> ScreenshotCapture.Fragment {
        let box = CGRect(x: x, y: y, width: Double(text.count) * 0.02, height: 0.06)
        return .init(text: text, box: box, confidence: confidence)
    }
    let point = CGPoint(x: 200, y: 340)
    let result = try ScreenshotCapture.assemble([
        fragment("return 值", x: 0.18, y: 0.72),
        fragment("值:", x: 0.16, y: 0.81),
        fragment("结果", x: 0.10, y: 0.48, confidence: 0.69),
        fragment("if", x: 0.10, y: 0.80),
    ], at: point)
    #expect(result.text == "if 值:\n    return 值\n\n结果")
    #expect(result.uncertain && result.location == point)
    let empty = fragment("", x: 0, y: 0, confidence: 0)
    let accepted = try ScreenshotCapture.assemble([empty, fragment("x", x: 0.2, y: 0.1, confidence: 0.7)], at: point)
    #expect(accepted.text == "x" && !accepted.uncertain)
    #expect(throws: ScreenshotCapture.Failure.noText) {
        try ScreenshotCapture.assemble([empty], at: point)
    }
}
