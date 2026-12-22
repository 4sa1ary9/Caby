import Foundation

public struct SourceSnapshot: Equatable, Sendable {
    public enum Origin: Sendable {
        case accessibility, copy, manual, screenshot
    }

    public let text: String
    public let origin: Origin
    public let processID: Int32?
    public let bundleID: String?
    public let windowTitle: String?
    public let documentURL: URL?
    public let selectedRange: NSRange?

    public init(
        text: String, origin: Origin, processID: Int32? = nil, bundleID: String? = nil,
        windowTitle: String? = nil, documentURL: URL? = nil, selectedRange: NSRange? = nil
    ) {
        self.text = text
        self.origin = origin
        self.processID = processID
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.documentURL = documentURL
        self.selectedRange = selectedRange
    }
}

/// 开始教学时为选区读取到的额外上下文及其来源。
public struct CapturedContext: Equatable, Sendable {
    public enum Origin: Sendable {
        case disabled, buffer, file, title, unavailable
    }

    public let origin: Origin
    public let prompt: PromptContext?
    public let lines: ClosedRange<Int>?

    public init(origin: Origin, prompt: PromptContext?, lines: ClosedRange<Int>?) {
        self.origin = origin
        self.prompt = prompt
        self.lines = lines
    }

    public var label: String {
        switch origin {
        case .disabled: return "当前未读取上下文"
        case .title: return "当前仅读取窗口标题"
        case .unavailable: return "当前无法读取上下文"
        case .buffer, .file:
            let source = origin == .buffer ? "已读取编辑器缓冲区" : "已读取当前文件"
            guard let lines else { return source }
            return "\(source) · 第 \(lines.lowerBound)–\(lines.upperBound) 行"
        }
    }
}
