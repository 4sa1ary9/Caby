import CoreGraphics
import Foundation
import Testing
import CabyCore

@Test func sidebarOpenCloseAndLiveResizePreserveMainWidth() {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    var settings = DeviceSettings()
    var layout = TeachingPanelLayout()

    let opened = layout.openingFrame(
        anchor: nil, mouse: CGPoint(x: 300, y: 600), visibleFrame: screen,
        savedFrame: nil, isResult: true, settings: settings
    )
    #expect(opened.frame.width == TeachingPanelLayout.defaultMainWidth)
    #expect(opened.minSize.width == 380)

    settings.showsTopicsInSidebar = true
    let expanded = layout.reflowedFrame(
        opened.frame, in: screen, isResult: true, enteringResult: false, settings: settings
    )
    let expectedSidebar = CGFloat(DeviceSettings.defaultSidebarWidth) + TeachingPanelLayout.sidebarHandleWidth
    #expect(expanded.frame.width == TeachingPanelLayout.defaultMainWidth + expectedSidebar)
    #expect(expanded.minSize.width == 380 + 275 + TeachingPanelLayout.sidebarHandleWidth)

    var manuallyResized = expanded.frame
    manuallyResized.size.width += 60
    layout.finishLiveResize(manuallyResized, isResult: true, settings: settings)
    #expect(layout.savedFrame(from: manuallyResized).width == TeachingPanelLayout.defaultMainWidth + 60)

    settings.showsTopicsInSidebar = false
    let collapsed = layout.reflowedFrame(
        manuallyResized, in: screen, isResult: true, enteringResult: false, settings: settings
    )
    #expect(collapsed.frame.width == TeachingPanelLayout.defaultMainWidth + 60)
    #expect(collapsed.minSize.width == 380)
}

@Test func collapsingSidebarRestoresOnlyTheAutomaticShift() {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    var settings = DeviceSettings()
    var layout = TeachingPanelLayout()
    let original = CGRect(x: 880, y: 120, width: 500, height: 500)
    func reflow(_ frame: CGRect, expanded: Bool) -> CGRect {
        settings.showsTopicsInSidebar = expanded
        return layout.reflowedFrame(frame, in: screen, isResult: true, enteringResult: false, settings: settings).frame
    }

    let expanded = reflow(original, expanded: true)
    #expect(expanded.minX < original.minX)
    #expect(layout.savedFrame(from: expanded) == original)
    #expect(reflow(expanded, expanded: false) == original)

    let moved = reflow(original, expanded: true).offsetBy(dx: -40, dy: 0)
    layout.windowMoved()
    #expect(reflow(moved, expanded: false).minX == moved.minX)

    var resized = reflow(original, expanded: true)
    resized.size.width -= 40
    layout.finishLiveResize(resized, isResult: true, settings: settings)
    #expect(reflow(resized, expanded: false).minX == resized.minX)

    let beforeDrag = reflow(original, expanded: true)
    _ = layout.dragSidebar(by: 20, ended: true, preferredWidth: 325, in: beforeDrag.width)
    #expect(reflow(beforeDrag, expanded: false).minX == beforeDrag.minX)
}

@Test func sidebarDragClampsBoundsAndPersistsOnlyWhenChanged() {
    var layout = TeachingPanelLayout()
    let windowWidth: CGFloat = 900

    #expect(layout.displayedSidebarWidth(preferredWidth: 325, in: windowWidth) == 325)
    #expect(layout.dragSidebar(by: 200, ended: false, preferredWidth: 325, in: windowWidth) == nil)
    #expect(layout.displayedSidebarWidth(preferredWidth: 325, in: windowWidth) == 275)

    let persisted = layout.dragSidebar(by: -400, ended: true, preferredWidth: 325, in: windowWidth)
    #expect(persisted == 460)
    #expect(layout.displayedSidebarWidth(preferredWidth: 460, in: windowWidth) == 460)

    #expect(layout.dragSidebar(by: 0, ended: true, preferredWidth: 325, in: windowWidth) == nil)
    #expect(layout.displayedSidebarWidth(preferredWidth: 460, in: 680) == 680 - 380 - TeachingPanelLayout.sidebarHandleWidth)
}

@Test func heightPolicyRespectsCardsLayoutPreservationAndScreenCap() {
    let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let frame = CGRect(x: 100, y: 200, width: 500, height: 500)
    let first = UUID(), second = UUID()
    var layout = TeachingPanelLayout()
    func measure(
        _ bodyHeight: CGFloat, session: UUID, lessonLayout: DeviceSettings.LessonLayout = .overview,
        showsActionBar: Bool = false
    ) -> CGRect? {
        layout.measuredFrame(
            frame, in: screen, resultBodyHeight: bodyHeight, showsActionBar: showsActionBar, isResult: true,
            explanationID: session, mode: .logicAndSyntax, lessonLayout: lessonLayout
        )
    }

    let grown = measure(700, session: first)
    #expect(grown?.height == 640)
    #expect(grown?.maxY == frame.maxY)

    #expect(measure(260, session: first, lessonLayout: .cards) == nil)
    // Switching the lesson layout back within the same session keeps the height.
    #expect(measure(600, session: first) == nil)

    _ = layout.dragSidebar(by: 10, ended: false, preferredWidth: 325, in: 900)
    #expect(measure(600, session: second) == nil)

    layout.resetSidebarDrag()
    let resumed = measure(460, session: second, showsActionBar: true)
    #expect(resumed?.height == 536)
    #expect(measure(410, session: second)?.height == 450)
}

@Test func onlyManualResultHeightChangesAreRememberedAndAppliedToCards() {
    let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
    var layout = TeachingPanelLayout()
    var settings = DeviceSettings()
    func height(result: Bool = true) -> CGFloat {
        layout.openingFrame(anchor: nil, mouse: .zero, visibleFrame: screen, savedFrame: nil,
                            isResult: result, settings: settings).frame.height
    }
    func saved(_ initial: CGFloat?, _ height: CGFloat, result: Bool = true) -> Double? {
        TeachingPanelLayout.manualResultHeight(from: initial, to: height, isResult: result, in: screen)
    }
    #expect(height() == 560)
    #expect(saved(nil, 410) == nil)
    #expect(saved(560, 560) == nil)
    #expect(saved(340, 490, result: false) == nil)
    #expect(saved(560, 240) == 320)
    #expect(saved(560, 900) == 640)
    settings.resultHeight = saved(560, 450)
    #expect(height() == 450)
    #expect(height(result: false) == 340)
    let entered = layout.reflowedFrame(CGRect(x: 0, y: 0, width: 500, height: 340), in: screen,
                                       isResult: true, enteringResult: true, settings: settings)
    #expect(entered.frame.height == 450)
    settings.defaultMode = .logicOnly
    #expect(height() == 560)
    settings.defaultMode = .syntaxOnly
    settings.lessonLayout = .overview
    #expect(height() == 560)
    settings.lessonLayout = .cards
    settings.resultHeight = 780
    #expect(height() == 640 && settings.resultHeight == 780)
}

@Test func pinnedOpeningRestoresPositionAndClampsInsideScreen() {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 700)
    var settings = DeviceSettings()
    settings.panelPinned = true
    var layout = TeachingPanelLayout()

    let saved = CGRect(x: 900, y: -40, width: 520, height: 480)
    let opened = layout.openingFrame(
        anchor: CGRect(x: 100, y: 500, width: 40, height: 20),
        mouse: CGPoint(x: 120, y: 510),
        visibleFrame: screen, savedFrame: saved, isResult: true, settings: settings
    )
    #expect(opened.frame.width == 520)
    #expect(opened.frame.minX == screen.maxX - 520 - 6)
    #expect(opened.frame.minY == 6)
}
