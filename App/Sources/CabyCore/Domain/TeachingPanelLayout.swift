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
    private static let defaultResultHeight: CGFloat = 560
    private static let minimumResultHeight: CGFloat = 320
    private static let minimumHeight: CGFloat = 180
    private static let screenInset: CGFloat = 6
    /// 工具栏，加上它和模式栏下方的分隔线。
    private static let toolbarHeight: CGFloat = 42
    /// 底部操作栏（含分隔线）收起时的高度。
    private static let actionBarHeight: CGFloat = 40
    private static let measuredHeightSlack: CGFloat = 4

    private var mainWidth = defaultMainWidth
    private var sidebarShift: CGFloat = 0
    private var draggedSidebarWidth: CGFloat?
    private var keepsResultHeight = false
    private var measuredExplanationID: UUID?
    private var measuredLessonLayout: DeviceSettings.LessonLayout?
    private var measuredReadingSize: DeviceSettings.ReadingSize = .standard

    public init() {}

    public mutating func resetSidebarDrag() { draggedSidebarWidth = nil }
    public mutating func windowMoved() { sidebarShift = 0 }

    public func displayedSidebarWidth(preferredWidth: CGFloat, in windowWidth: CGFloat) -> CGFloat {
        draggedSidebarWidth ?? Self.sidebarWidth(preferredWidth, in: windowWidth)
    }

    public mutating func dragSidebar(
        by translation: CGFloat, ended: Bool, preferredWidth: CGFloat, in windowWidth: CGFloat
    ) -> CGFloat? {
        let savedWidth = Self.sidebarWidth(preferredWidth, in: windowWidth)
        let width = Self.sidebarWidth(savedWidth - translation, in: windowWidth)
        if width != savedWidth { sidebarShift = 0 }
        draggedSidebarWidth = ended ? nil : width
        return ended && width != savedWidth ? width : nil
    }

    public mutating func openingFrame(
        anchor: CGRect?, mouse: CGPoint, visibleFrame: CGRect, savedFrame: CGRect?,
        isResult: Bool, settings: DeviceSettings
    ) -> (frame: CGRect, minSize: CGSize) {
        mainWidth = max(Self.minimumMainWidth, savedFrame?.width ?? Self.defaultMainWidth)
        sidebarShift = 0
        let height = isResult ? Self.resultHeight(settings, in: visibleFrame)
            : min(Self.defaultInputHeight, Self.heightLimit(in: visibleFrame))
        let below = (anchor?.minY ?? mouse.y) - height - 8
        let x = settings.panelPinned ? (savedFrame?.minX ?? anchor?.midX ?? mouse.x) : (anchor?.minX ?? mouse.x)
        let y = settings.panelPinned ? (savedFrame?.minY ?? below)
            : (below >= visibleFrame.minY ? below : (anchor?.maxY ?? mouse.y) + 8)
        let frame = CGRect(x: x, y: y, width: mainWidth, height: height)
        return reflowedFrame(Self.clamped(frame, to: visibleFrame), in: visibleFrame,
                             isResult: isResult, enteringResult: false, settings: settings)
    }

    public mutating func reflowedFrame(
        _ frame: CGRect, in visibleFrame: CGRect, isResult: Bool, enteringResult: Bool, settings: DeviceSettings
    ) -> (frame: CGRect, minSize: CGSize) {
        let size = windowWidths(in: visibleFrame, isResult: isResult, settings: settings)
        var resized = frame
        let expanded = isResult && settings.showsTopicsInSidebar
        if !expanded {
            resized.origin.x += sidebarShift
            sidebarShift = 0
        }
        resized.size.width = size.width
        if enteringResult {
            let height = Self.resultHeight(settings, in: visibleFrame)
            resized.origin.y = frame.maxY - height
            resized.size.height = height
        }
        let clamped = Self.clamped(resized, to: visibleFrame)
        if expanded, size.width > frame.width { sidebarShift = max(0, frame.minX - clamped.minX) }
        return (clamped, CGSize(width: size.minimum, height: Self.minimumHeight))
    }

    /// 由 `explanationID` 和 `lessonLayout` 决定高度策略：新的讲解恢复自动调整高度，同一讲解内切换卡片布局则保持当前高度。
    public mutating func measuredFrame(
        _ frame: CGRect, in visibleFrame: CGRect, resultBodyHeight: CGFloat?, showsActionBar: Bool, isResult: Bool,
        explanationID: UUID?, mode: TeachingMode, lessonLayout: DeviceSettings.LessonLayout,
        readingSize: DeviceSettings.ReadingSize = .standard
    ) -> CGRect? {
        let sizeChanged = readingSize != measuredReadingSize
        measuredReadingSize = readingSize
        if explanationID != measuredExplanationID || sizeChanged || mode == .logicOnly {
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
        let preferredHeight = resultBodyHeight.map { $0 + chrome + Self.measuredHeightSlack } ?? Self.defaultInputHeight
        let height = min(max(Self.minimumHeight, preferredHeight), Self.heightLimit(in: visibleFrame))
        guard abs(height - frame.height) > (sizeChanged ? 0 : 8) else { return nil }
        return Self.clamped(CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), to: visibleFrame)
    }

    public mutating func finishLiveResize(_ frame: CGRect, isResult: Bool, settings: DeviceSettings) {
        let width = max(Self.minimumMainWidth, frame.width - sidebarFootprint(in: frame.width, isResult: isResult, settings: settings))
        if width != mainWidth { sidebarShift = 0 }
        mainWidth = width
    }

    public func savedFrame(from frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + sidebarShift, y: frame.minY, width: mainWidth, height: frame.height)
    }

    public static func manualResultHeight(
        from initial: CGFloat?, to height: CGFloat, isResult: Bool, in screen: CGRect
    ) -> Double? {
        guard isResult, let initial, initial != height else { return nil }
        return min(max(minimumResultHeight, height), heightLimit(in: screen))
    }

    private static func resultHeight(_ settings: DeviceSettings, in screen: CGRect) -> CGFloat {
        let cards = settings.lessonLayout == .cards && settings.defaultMode.sections.contains(.syntax)
        let height = cards ? settings.resultHeight ?? defaultResultHeight : defaultResultHeight
        return min(max(minimumResultHeight, height), heightLimit(in: screen))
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

    public static func heightLimit(in visibleFrame: CGRect) -> CGFloat { visibleFrame.height * 0.8 }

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
