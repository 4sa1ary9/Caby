import ApplicationServices
import CabyCore
import Foundation

struct CapturedContext: Equatable, Sendable {
    enum Origin: Sendable {
        case disabled, buffer, file, title, unavailable
    }

    let origin: Origin
    let prompt: PromptContext?
    let lines: ClosedRange<Int>?

    var label: String {
        switch origin {
        case .disabled: return "关闭"
        case .title: return "仅标题"
        case .unavailable: return "不可用"
        case .buffer, .file:
            let source = origin == .buffer ? "编辑器缓冲区" : "当前文件"
            guard let lines else { return source }
            return "\(source) · 第 \(lines.lowerBound)–\(lines.upperBound) 行"
        }
    }
}

@MainActor
enum ContextCapture {
    static func capture(for source: SourceSnapshot, enabled: Bool) async -> CapturedContext {
        guard enabled else { return CapturedContext(origin: .disabled, prompt: nil, lines: nil) }
        return await Task.detached(priority: .userInitiated) {
            readContext(for: source)
        }.value
    }

    private nonisolated static func readContext(for source: SourceSnapshot) -> CapturedContext {
        let fallback = titleContext(for: source)
        guard AXIsProcessTrusted(), let pid = source.processID, let expectedRange = source.selectedRange,
              expectedRange.length > 0
        else { return fallback }

        let app = SelectionAccessibility.application(pid: pid)
        let window = SelectionAccessibility.element(app, kAXFocusedWindowAttribute)
        let focus = SelectionAccessibility.element(app, kAXFocusedUIElementAttribute)
        let activeDocument = SelectionAccessibility.documentURL(focus: focus, window: window)
        if let document = source.documentURL {
            guard activeDocument?.standardizedFileURL == document.standardizedFileURL else { return fallback }
        } else if let title = source.windowTitle {
            guard let window, SelectionAccessibility.value(window, kAXTitleAttribute) as? String == title
            else { return fallback }
        }

        if let focus,
           SelectionAccessibility.selectionRange(focus) == expectedRange,
           let buffer = textBuffer(at: focus),
           Range(expectedRange, in: buffer) != nil {
            return makeContext(buffer, source: source, range: expectedRange, origin: .buffer) ?? fallback
        }

        if let document = source.documentURL,
           window.flatMap({ SelectionAccessibility.value($0, kAXEditedAttribute) as? Bool }) != true,
           let text = savedDocument(at: document),
           let result = makeContext(text, source: source, range: expectedRange, origin: .file) {
            return result
        }
        return fallback
    }

    private nonisolated static func textBuffer(at element: AXUIElement) -> String? {
        let count = SelectionAccessibility.value(element, kAXNumberOfCharactersAttribute) as? Int
        guard count.map({ $0 <= maximumDocumentSize }) != false else { return nil }
        let raw = SelectionAccessibility.value(element, kAXValueAttribute)
        let text = raw as? String ?? (raw as? NSAttributedString)?.string
        guard let text, text.utf8.count <= maximumDocumentSize else { return nil }
        return text
    }

    private nonisolated static func savedDocument(at url: URL) -> String? {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= maximumDocumentSize,
              let handle = try? FileHandle(forReadingFrom: url)
        else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximumDocumentSize + 1),
              data.count <= maximumDocumentSize else { return nil }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        return String(data: data, encoding: .utf8)
    }

    private nonisolated static func makeContext(
        _ buffer: String, source: SourceSnapshot, range: NSRange, origin: CapturedContext.Origin
    ) -> CapturedContext? {
        guard let selected = Range(range, in: buffer), buffer[selected].utf8.elementsEqual(source.text.utf8)
        else { return nil }
        let title = contextName(source.documentURL?.lastPathComponent ?? source.windowTitle)
        let maxCharacters = PromptBuilder.maximumContextLength
        let before = buffer[..<selected.lowerBound]
        let after = buffer[selected.upperBound...]
        let nearestBefore = nearby(before.suffix(maxCharacters), preceding: true)
        let nearestAfter = nearby(after.prefix(maxCharacters), preceding: false)
        let declarations = contextDeclarations(in: before[..<nearestBefore.startIndex])
        let header = declarations.isEmpty ? "" : "导入与声明\n\(declarations)\n\n"
        let beforeHeading = nearestBefore.isEmpty ? "" : "选区之前\n"
        let afterHeading = nearestAfter.isEmpty ? "" : "\n选区之后\n"
        let available = maxCharacters - (title?.count ?? 0) - header.count - beforeHeading.count - afterHeading.count
        let beforeCount = min(nearestBefore.count, max(available / 2, available - nearestAfter.count))
        let afterCount = min(nearestAfter.count, available - beforeCount)
        let preceding = nearestBefore.suffix(beforeCount)
        let following = nearestAfter.prefix(afterCount)
        let firstLine = before.reduce(1) { $0 + ($1.isNewline ? 1 : 0) }
        let lineFrom = firstLine - preceding.reduce(0) { $0 + ($1.isNewline ? 1 : 0) }
        let lineThrough = firstLine + buffer[selected].reduce(0) { $0 + ($1.isNewline ? 1 : 0) }
            + following.reduce(0) { $0 + ($1.isNewline ? 1 : 0) }
        return CapturedContext(
            origin: origin, prompt: PromptContext(
                text: header + beforeHeading + preceding + afterHeading + following, fileOrWindowName: title
            ), lines: lineFrom...lineThrough
        )
    }

    private nonisolated static func nearby(_ text: Substring, preceding: Bool) -> Substring {
        if preceding {
            guard let boundary = text.indices.reversed().lazy.filter({ text[$0].isNewline }).dropFirst(60).first
            else { return text }
            return text[text.index(after: boundary)...]
        }
        guard let boundary = text.indices.lazy.filter({ text[$0].isNewline }).dropFirst(60).first else { return text }
        return text[..<boundary]
    }

    private nonisolated static func contextDeclarations(in text: Substring) -> String {
        let lines = text.prefix(18_000).split(whereSeparator: \.isNewline)
        return String(lines.lazy.filter { line in
            let line = String(line)
            return declaration.firstMatch(in: line, range: NSRange(location: 0, length: line.utf16.count)) != nil
        }.prefix(12).joined(separator: "\n").prefix(750))
    }

    private nonisolated static func titleContext(for source: SourceSnapshot) -> CapturedContext {
        if let title = contextName(source.windowTitle) {
            return CapturedContext(origin: .title, prompt: PromptContext(text: "", fileOrWindowName: title), lines: nil)
        }
        return CapturedContext(origin: .unavailable, prompt: nil, lines: nil)
    }

    private nonisolated static func contextName(_ title: String?) -> String? {
        guard let title, title.contains(where: { !$0.isWhitespace }) else { return nil }
        return String(title.prefix(200))
    }

    private nonisolated static let maximumDocumentSize = 2 * 1_024 * 1_024
    private nonisolated static let declaration = try! NSRegularExpression(
        pattern: #"^\h*(?:#\h*include\b|import\b|from\h+[\w.]+\h+import\b|using\b|package\b|(?:export\h+)?(?:class|interface|struct|enum|def|async\h+def|function|fn|func|type)\h+\w+)"#
    )
}
