import AppKit
import Observation

extension NSPasteboard {
    @MainActor
    func copyText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        clearContents()
        return setString(text, forType: .string)
    }
}

/// 每个窗口或按钮独立持有，重复复制同一项也从最后一次成功开始计时。
@MainActor @Observable
final class CopyFeedback<Target: Equatable> {
    private var copied: (target: Target, text: String)?
    var target: Target? { copied?.target }
    @ObservationIgnored private var expiry: Task<Void, Never>?

    func matches(_ text: String, for target: Target) -> Bool {
        guard let copied, copied.target == target else { return false }
        return copied.text.utf8.elementsEqual(text.utf8)
    }

    func copy(_ text: String, for target: Target, to pasteboard: NSPasteboard = .general) {
        clear()
        guard pasteboard.copyText(text) else { return }
        copied = (target, text)
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.copied = nil
        }
    }

    func clear() {
        expiry?.cancel()
        expiry = nil
        copied = nil
    }
}
