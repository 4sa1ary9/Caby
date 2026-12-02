using CabyCore.Domain;
using CabyCore.Models;
using Xunit;

namespace CabyCore.Tests;

public sealed class TeachingPanelLayoutTests
{
    [Fact]
    public void SidebarToggleAndLiveResizeKeepMainWidth()
    {
        var screen = new RectD(0, 0, 1440, 900);
        var layout = new TeachingPanelLayout();
        var settings = new DeviceSettings();
        var opened = layout.OpeningFrame(null, new PointD(300, 150), screen, null, true, settings);
        Assert.Equal(500, opened.Frame.Width);
        Assert.Equal(380, opened.MinimumWidth);

        settings = settings with { ShowsTopicsInSidebar = true };
        var expanded = layout.ReflowedFrame(opened.Frame, screen, true, false, settings);
        Assert.Equal(831, expanded.Frame.Width);
        Assert.Equal(661, expanded.MinimumWidth);
        var manual = expanded.Frame with { Width = expanded.Frame.Width + 60 };
        layout.FinishLiveResize(manual, true, settings);
        Assert.Equal(560, layout.SavedFrame(manual).Width);
        var collapsed = layout.ReflowedFrame(manual, screen, true, false, settings with { ShowsTopicsInSidebar = false });
        Assert.Equal(560, collapsed.Frame.Width);
    }

    [Fact]
    public void SidebarDragAndNarrowWindowRespectBothMinimumWidths()
    {
        var layout = new TeachingPanelLayout();
        Assert.Null(layout.DragSidebar(200, false, 325, 900));
        Assert.Equal(275, layout.DisplayedSidebarWidth(325, 900));
        Assert.Equal(460, layout.DragSidebar(-400, true, 325, 900));
        Assert.Null(layout.DragSidebar(0, true, 325, 900));
        Assert.Equal(294, layout.DisplayedSidebarWidth(460, 680));
        Assert.Equal(0, layout.DisplayedSidebarWidth(325, 650));

        var settings = new DeviceSettings { ShowsTopicsInSidebar = true };
        var screen = new RectD(0, 0, 662, 800);
        var opened = layout.OpeningFrame(null, new PointD(50, 50), screen, null, true, settings);
        Assert.Equal(500, opened.Frame.Width);
        Assert.Equal(380, opened.MinimumWidth);
    }

    [Fact]
    public void AnchorsBelowOrAboveInWindowsCoordinatesAndClampsPinnedFrame()
    {
        var screen = new RectD(-1000, -100, 1000, 800);
        var layout = new TeachingPanelLayout();
        var settings = new DeviceSettings();
        var upperSelection = new RectD(-800, 0, 40, 20);
        var lowerSelection = upperSelection with { Y = 610 };
        Assert.Equal(upperSelection.Bottom + 8,
            layout.OpeningFrame(upperSelection, default, screen, null, true, settings).Frame.Y);
        Assert.Equal(lowerSelection.Y - 8,
            layout.OpeningFrame(lowerSelection, default, screen, null, true, settings).Frame.Bottom);

        var saved = new RectD(-100, -200, 520, 999);
        var pinned = layout.OpeningFrame(upperSelection, default, screen, null, true,
            settings with { PanelPinned = true, WindowBounds = saved });
        Assert.Equal(new RectD(-526, -94, 520, 640), pinned.Frame);
    }

    [Fact]
    public void AutoHeightCapsAtEightyPercentAndPausesForCardsAndManualResize()
    {
        var screen = new RectD(0, 0, 1200, 800);
        var frame = new RectD(100, 100, 500, 500);
        var layout = new TeachingPanelLayout();
        var grown = layout.MeasuredFrame(frame, screen, 700, true, TeachingMode.LogicAndSyntax, LessonLayout.Overview);
        Assert.Equal(frame with { Height = 640 }, grown);
        Assert.Null(layout.MeasuredFrame(frame, screen, 260, true, TeachingMode.LogicAndSyntax, LessonLayout.Cards));

        layout.PreserveResultHeight();
        Assert.Null(layout.MeasuredFrame(frame, screen, 600, true, TeachingMode.LogicAndSyntax, LessonLayout.Overview));
        layout.ResetHeightPolicy();
        layout.DragSidebar(10, false, 325, 900);
        Assert.Null(layout.MeasuredFrame(frame, screen, 600, true, TeachingMode.LogicAndSyntax, LessonLayout.Overview));
        layout.ResetSidebarDrag();
        Assert.Equal(frame with { Height = 586 },
            layout.MeasuredFrame(frame, screen, 500, true, TeachingMode.LogicAndSyntax, LessonLayout.Overview));
    }
}
