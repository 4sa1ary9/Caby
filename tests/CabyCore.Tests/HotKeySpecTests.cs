using CabyCore.Domain;
using CabyCore.Models;
using Xunit;

namespace CabyCore.Tests;

public sealed class HotKeySpecTests
{
    [Theory]
    [InlineData("Alt+C", "Alt+C", 1u, 0x43u)]
    [InlineData("Shift+Alt+c", "Alt+Shift+C", 5u, 0x43u)]
    [InlineData("alt + SHIFT + s", "Alt+Shift+S", 5u, 0x53u)]
    [InlineData("alt + control + f24", "Ctrl+Alt+F24", 3u, 0x87u)]
    [InlineData("Ctrl+Alt+0", "Ctrl+Alt+0", 3u, 0x30u)]
    [InlineData("win+escape", "Win+Esc", 8u, 0x1Bu)]
    public void RoundTripsCanonicalTextAndWindowsValues(string input, string output, uint modifiers, uint key)
    {
        Assert.True(HotKeySpec.TryParse(input, out var spec));
        Assert.Equal(output, spec.ToString());
        Assert.Equal(modifiers, spec.Modifiers);
        Assert.Equal(key, spec.VirtualKey);
        Assert.True(HotKeySpec.TryFromWin32(modifiers, key, out var fromNative));
        Assert.True(spec.ConflictsWith(fromNative));
    }

    [Theory]
    [InlineData("Alt++C")]
    [InlineData("Alt+Alt+C")]
    [InlineData("Ctrl+")]
    [InlineData("Ctrl+F25")]
    [InlineData("Shift")]
    [InlineData("C")]
    public void RejectsMalformedOrUnmodifiedHotkeys(string input) =>
        Assert.False(HotKeySpec.TryParse(input, out _));

    [Fact]
    public void ClearDoesNotConflictAndDefaultsAgreeWithDeviceSettings()
    {
        Assert.True(HotKeySpec.TryParse("", out var cleared));
        Assert.True(cleared.IsEmpty);
        Assert.Equal("", cleared.ToString());
        Assert.False(cleared.ConflictsWith(default));
        Assert.False(cleared.ConflictsWith(HotKeySpec.DefaultExplainSelection));
        Assert.False(HotKeySpec.DefaultExplainSelection.ConflictsWith(HotKeySpec.DefaultManualInput));
        var shortcuts = new DeviceSettings().Shortcuts;
        Assert.Equal(shortcuts["selection"], HotKeySpec.DefaultExplainSelection.ToString());
        Assert.Equal(shortcuts["manual"], HotKeySpec.DefaultManualInput.ToString());
        Assert.Equal(shortcuts["ocr"], HotKeySpec.DefaultScreenshotOcr.ToString());
    }
}
