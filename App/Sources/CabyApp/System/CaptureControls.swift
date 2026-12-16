import AppKit
import CabyCore
import KeyboardShortcuts
import Vision

@MainActor
extension KeyboardShortcuts.Name {
    static let explainSelection = Self("selection", default: .init(.c, modifiers: [.option]))
    static let manualInput = Self("manual", default: .init(.c, modifiers: [.option, .shift]))
    static let screenshotTeaching = Self("screenshot", default: .init(.s, modifiers: [.option, .shift]))
    static let translateSelection = Self("translateSelection", default: .init(.d, modifiers: [.option]))
    static let translateScreenshot = Self("translateScreenshot", default: .init(.s, modifiers: [.option]))
    static let inputTranslation = Self("inputTranslation", default: .init(.a, modifiers: [.option]))
    static let recognizeScreenshot = Self("recognizeScreenshot")
    static let cabyShortcuts: [Self] = [
        .explainSelection, .manualInput, .screenshotTeaching, .translateSelection, .translateScreenshot,
        .inputTranslation, .recognizeScreenshot
    ]
}

@MainActor
enum CabyShortcuts {
    static func restoreSaved(_ shortcuts: [String: String]) {
        for name in KeyboardShortcuts.Name.cabyShortcuts {
            guard let saved = shortcuts[name.rawValue] else { continue }
            if saved.isEmpty {
                KeyboardShortcuts.setShortcut(nil, for: name)
            } else if let shortcut = try? JSONDecoder().decode(KeyboardShortcuts.Shortcut.self, from: Data(saved.utf8)) {
                KeyboardShortcuts.setShortcut(shortcut, for: name)
            }
        }
    }

    /// 先写入设置，保存成功后再更新系统注册。
    static func save(_ shortcut: KeyboardShortcuts.Shortcut?, for name: KeyboardShortcuts.Name, model: CabyModel) throws {
        let saved = try encoded(shortcut)
        try model.updateSettings { $0.shortcuts[name.rawValue] = saved }
        if KeyboardShortcuts.getShortcut(for: name) != shortcut || shortcut == nil {
            KeyboardShortcuts.setShortcut(shortcut, for: name)
        }
    }

    static func restoreDefaults(model: CabyModel) throws {
        let names = KeyboardShortcuts.Name.cabyShortcuts
        var shortcuts = model.settings.shortcuts
        for name in names { shortcuts[name.rawValue] = try encoded(name.defaultShortcut) }
        try model.updateSettings { $0.shortcuts = shortcuts }
        // 清除旧注册，避免交换过的按键在逐项恢复时互相注销。
        for name in names { KeyboardShortcuts.setShortcut(nil, for: name) }
        for name in names { KeyboardShortcuts.setShortcut(name.defaultShortcut, for: name) }
    }

    private static func encoded(_ shortcut: KeyboardShortcuts.Shortcut?) throws -> String {
        try shortcut.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) } ?? ""
    }
}

enum ScreenshotCapture {
    struct Recognition: Sendable {
        let text: String
        let uncertain: Bool
        let location: CGPoint
    }

    enum Failure: LocalizedError {
        case permission, noText

        var errorDescription: String? {
            switch self {
            case .permission: "请在「Caby 设置 → 通用 → 系统权限」开启屏幕录制并重启 Caby，或使用手动输入。"
            case .noText: "截图中没有识别到文字。请缩小截图范围或手动输入。"
            }
        }
    }

    @MainActor
    static func capture(forTranslation: Bool) async throws -> Recognition? {
        guard CGPreflightScreenCaptureAccess() else { throw Failure.permission }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-x", "-t", "png", file.path]
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                process.terminationHandler = { _ in continuation.resume() }
                do { try process.run() }
                catch { continuation.resume(throwing: error) }
            }
        } onCancel: {
            Task { @MainActor in
                if process.isRunning { process.terminate() }
            }
        }
        try Task.checkCancellation()
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let location = NSEvent.mouseLocation
        return try await Task.detached(priority: .userInitiated) {
            try recognize(file, at: location, forTranslation: forTranslation)
        }.value
    }

    private static func recognize(_ file: URL, at location: CGPoint, forTranslation: Bool) throws -> Recognition {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = forTranslation
        if forTranslation {
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]
        }
        try VNImageRequestHandler(url: file).perform([request])
        let observations = (request.results ?? []).compactMap { observation -> Line? in
            guard let candidate = observation.topCandidates(1).first, !candidate.string.isEmpty else { return nil }
            return Line(text: candidate.string, box: observation.boundingBox, confidence: candidate.confidence)
        }
        guard let left = observations.map(\.box.minX).min() else { throw Failure.noText }
        let widths = observations.map { $0.box.width / Double($0.text.count) }.sorted()
        let heights = observations.map(\.box.height).sorted()
        let unitWidth = max(0.0001, widths[widths.count / 2])
        let unitHeight = max(0.0001, heights[heights.count / 2])
        let ordered = observations.sorted { $0.box.midY > $1.box.midY }
        var rows: [[Line]] = []
        for line in ordered {
            if let previous = rows.last?.first, abs(previous.box.midY - line.box.midY) < unitHeight * 0.45 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }

        var output: [String] = []
        var lastY: Double?
        for row in rows {
            let row = row.sorted { $0.box.minX < $1.box.minX }
            guard let first = row.first else { continue }
            if let lastY, lastY - first.box.midY > unitHeight * 2.4 { output.append("") }
            var text = ""
            var cursor = left
            for line in row {
                let spaces = min(80, max(0, Int(((line.box.minX - cursor) / unitWidth).rounded())))
                text += String(repeating: " ", count: text.isEmpty ? spaces : max(1, spaces)) + line.text
                cursor = line.box.maxX
            }
            output.append(text)
            lastY = first.box.midY
        }
        return Recognition(text: output.joined(separator: "\n"),
                           uncertain: observations.contains { $0.confidence < 0.7 }, location: location)
    }

    private struct Line {
        let text: String
        let box: CGRect
        let confidence: Float
    }
}
