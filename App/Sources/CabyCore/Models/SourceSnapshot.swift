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
