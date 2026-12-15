import CoreGraphics
import Foundation

public struct TeachingPanelLayout: Equatable, Sendable {
    public static let defaultMainWidth: CGFloat = 500
    public static let sidebarHandleWidth: CGFloat = 6
    /// 模式栏及其旁边的侧栏标题。
    public static let barHeight: CGFloat = 40

    private static let minimumMainWidth: CGFloat = 380
    private static let minimumSidebarWidth: CGFloat = 275
    private static let maximumSidebarWidth: CGFloat = 460
    private static let defaultInputHeight: CGFloat = 340
    private static let defaultResultHeight: CGFloat = 500
    private static let minimumHeight: CGFloat = 180
    private static let screenInset: CGFloat = 6
    /// 工具栏，加上它和模式栏下方的分隔线。
    private static let toolbarHeight: CGFloat = 42
    /// 底部操作栏（含分隔线）收起时的高度。
    private static let actionBarHeight: CGFloat = 40
    private static let measuredHeightSlack: CGFloat = 4

    private var mainWidth = defaultMainWidth
    private var draggedSidebarWidth: CGFloat?
    private var keepsResultHeight = false
    private var measuredExplanationID: UUID?
    private var measuredLessonLayout: DeviceSettings.LessonLayout?

    public init() {}

    public mutating func resetSidebarDrag() { draggedSidebarWidth = nil }

    public func displayedSidebarWidth(preferredWidth: CGFloat, in windowWidth: CGFloat) -> CGFloat {
        draggedSidebarWidth ?? Self.sidebarWidth(preferredWidth, in: windowWidth)
    }

    public mutating func dragSidebar(
        by translation: CGFloat, ended: Bool, preferredWidth: CGFloat, in windowWidth: CGFloat
    ) -> CGFloat? {
        let savedWidth = Self.sidebarWidth(preferredWidth, in: windowWidth)
        let width = Self.sidebarWidth(savedWidth - translation, in: windowWidth)
        draggedSidebarWidth = ended ? nil : width
        return ended && width != savedWidth ? width : nil
    }

    public mutating func openingFrame(
        anchor: CGRect?, mouse: CGPoint, visibleFrame: CGRect, savedFrame: CGRect?,
        isResult: Bool, settings: DeviceSettings
    ) -> (frame: CGRect, minSize: CGSize) {
        mainWidth = max(Self.minimumMainWidth, savedFrame?.width ?? Self.defaultMainWidth)
        let size = windowWidths(in: visibleFrame, isResult: isResult, settings: settings)
        let height = min(isResult ? Self.defaultResultHeight : Self.defaultInputHeight, Self.heightLimit(in: visibleFrame))
        let below = (anchor?.minY ?? mouse.y) - height - 8
        let x = settings.panelPinned ? (savedFrame?.minX ?? anchor?.midX ?? mouse.x) : (anchor?.minX ?? mouse.x)
        let y = settings.panelPinned ? (savedFrame?.minY ?? below)
            : (below >= visibleFrame.minY ? below : (anchor?.maxY ?? mouse.y) + 8)
        let frame = CGRect(x: x, y: y, width: size.width, height: height)
        return (Self.clamped(frame, to: visibleFrame), CGSize(width: size.minimum, height: Self.minimumHeight))
    }

    public func reflowedFrame(
        _ frame: CGRect, in visibleFrame: CGRect, isResult: Bool, enteringResult: Bool, settings: DeviceSettings
    ) -> (frame: CGRect, minSize: CGSize) {
        let size = windowWidths(in: visibleFrame, isResult: isResult, settings: settings)
        var resized = frame
        resized.size.width = size.width
        if enteringResult {
            let height = min(max(frame.height, Self.defaultResultHeight), Self.heightLimit(in: visibleFrame))
            resized.origin.y = frame.maxY - height
            resized.size.height = height
        }
        return (Self.clamped(resized, to: visibleFrame), CGSize(width: size.minimum, height: Self.minimumHeight))
    }

    /// 由 `explanationID` 和 `lessonLayout` 决定高度策略：新的讲解恢复自动调整高度，同一讲解内切换卡片布局则保持当前高度。
    public mutating func measuredFrame(
        _ frame: CGRect, in visibleFrame: CGRect, resultBodyHeight: CGFloat?, showsActionBar: Bool, isResult: Bool,
        explanationID: UUID?, mode: TeachingMode, lessonLayout: DeviceSettings.LessonLayout
    ) -> CGRect? {
        if explanationID != measuredExplanationID {
            keepsResultHeight = false
        } else if let measuredLessonLayout, measuredLessonLayout != lessonLayout {
            keepsResultHeight = true
        }
        measuredExplanationID = explanationID
        measuredLessonLayout = lessonLayout
        if isResult {
            guard !keepsResultHeight, draggedSidebarWidth == nil,
                  lessonLayout != .cards || !mode.sections.contains(.syntax)
            else { return nil }
        }
        let chrome = Self.toolbarHeight + Self.barHeight + (showsActionBar ? Self.actionBarHeight : 0)
        let preferredHeight = resultBodyHeight.map { $0 + chrome } ?? Self.defaultInputHeight
        let height = min(max(Self.minimumHeight, preferredHeight + Self.measuredHeightSlack), Self.heightLimit(in: visibleFrame))
        guard abs(height - frame.height) > 8 else { return nil }
        return Self.clamped(CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), to: visibleFrame)
    }

    public mutating func finishLiveResize(_ frame: CGRect, isResult: Bool, settings: DeviceSettings) {
        mainWidth = max(Self.minimumMainWidth, frame.width - sidebarFootprint(in: frame.width, isResult: isResult, settings: settings))
    }

    public func savedFrame(from frame: CGRect) -> CGRect {
        CGRect(origin: frame.origin, size: CGSize(width: mainWidth, height: frame.height))
    }

    public static func clamped(_ frame: CGRect, to screen: CGRect) -> CGRect {
        CGRect(
            x: max(screen.minX + screenInset, min(frame.minX, screen.maxX - frame.width - screenInset)),
            y: max(screen.minY + screenInset, min(frame.minY, screen.maxY - frame.height - screenInset)),
            width: frame.width, height: frame.height
        )
    }

    private static func sidebarWidth(_ preferredWidth: CGFloat, in windowWidth: CGFloat) -> CGFloat {
        min(max(preferredWidth, minimumSidebarWidth), maximumSidebarWidth,
            max(0, windowWidth - minimumMainWidth - sidebarHandleWidth))
    }

    private static func heightLimit(in visibleFrame: CGRect) -> CGFloat { visibleFrame.height * 0.8 }

    private func sidebarFootprint(in width: CGFloat, isResult: Bool, settings: DeviceSettings) -> CGFloat {
        guard isResult, settings.showsTopicsInSidebar else { return 0 }
        return Self.sidebarWidth(CGFloat(settings.sidebarWidth), in: width) + Self.sidebarHandleWidth
    }

    private func windowWidths(in visibleFrame: CGRect, isResult: Bool, settings: DeviceSettings) -> (width: CGFloat, minimum: CGFloat) {
        let available = max(1, visibleFrame.width - 2 * Self.screenInset)
        let sidebar = sidebarFootprint(in: available, isResult: isResult, settings: settings)
        let minimumSidebar = sidebar == 0 ? 0 : Self.minimumSidebarWidth + Self.sidebarHandleWidth
        return (min(mainWidth + sidebar, available), min(Self.minimumMainWidth + minimumSidebar, available))
    }
}
