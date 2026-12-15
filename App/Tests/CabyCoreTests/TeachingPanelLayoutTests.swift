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
    #expect(resumed?.height == 586)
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
