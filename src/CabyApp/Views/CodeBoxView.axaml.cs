using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Threading;
using CabyApp.Styling;
using CabyCore.Domain;

namespace CabyApp.Views;

public sealed partial class CodeBoxView : UserControl
{
    private readonly DispatcherTimer _copyTimer = new() { Interval = TimeSpan.FromSeconds(2.4) };
    private IReadOnlyList<TextRange> _ranges = [];
    private string? _language;
    private string _source = "";
    private string _display = "";
    private AnnotationOutput? _annotation;
    private Point? _press;

    public CodeBoxView()
    {
        InitializeComponent();
        LocalTextMenus.Attach(CodeText);
        ToggleCode.Click += (_, _) => SetExpanded(!CodeSurface.IsVisible);
        CopyCode.Click += async (_, _) => await CopyAsync();
        _copyTimer.Tick += (_, _) =>
        {
            _copyTimer.Stop();
            CopyStatus.IsVisible = false;
        };
        DetachedFromVisualTree += (_, _) => _copyTimer.Stop();
        ActualThemeVariantChanged += (_, _) => RefreshText();
        CodeText.AddHandler(PointerPressedEvent, OnTextPressed, RoutingStrategies.Tunnel);
        CodeText.AddHandler(PointerReleasedEvent, OnTextReleased, RoutingStrategies.Tunnel);
    }

    public event Action<int, Control>? SourcePressed;

    public void ResetView()
    {
        SetCode("", null, null, []);
        SetExpanded(true);
        CodeScroll.Offset = default;
        _copyTimer.Stop();
        CopyStatus.IsVisible = false;
    }

    public void SetCode(string source, string? language, AnnotationOutput? annotation, IReadOnlyList<TextRange> ranges)
    {
        bool changedSource = _source != source;
        string display = annotation?.Text ?? source;
        bool refresh = _display != display || _language != language || _annotation?.Warning != annotation?.Warning ||
            !Enumerable.SequenceEqual(_ranges, ranges) ||
            _annotation?.Insertions.Count != annotation?.Insertions.Count;
        _source = source;
        _annotation = annotation;
        _display = display;
        _language = language;
        _ranges = ranges;
        if (refresh)
            RefreshText();
        if (changedSource)
            CodeScroll.Offset = default;

        var format = annotation?.Insertions.Count > 0 ? "注释代码" : "原始代码";
        CodeStatus.Text = string.Join("  ·  ", new[] { language, format, annotation?.Warning }.Where(text => !string.IsNullOrEmpty(text)));
        ToolTip.SetTip(CodeStatus, annotation?.Warning);
        CopyCode.IsEnabled = display.Length > 0;
    }

    public void ScrollToHighlight()
    {
        if (_ranges.Count == 0)
            return;

        SetExpanded(true);
        Dispatcher.UIThread.Post(() =>
        {
            if (_ranges.Count == 0 || _display.Length == 0)
                return;
            int offset = Math.Clamp(_ranges.Min(range => range.Location), 0, _display.Length - 1);
            var mark = CodeText.TextLayout.HitTestTextPosition(offset);
            var scrollOffset = CodeScroll.Offset.Y;
            if (mark.Top + 7 < scrollOffset || mark.Bottom + 7 > scrollOffset + CodeScroll.Viewport.Height)
                CodeScroll.Offset = new Vector(0, Math.Max(0, mark.Top - 6));
            CodeText.BringIntoView(mark);
        }, DispatcherPriority.Loaded);
    }

    private void SetExpanded(bool expanded)
    {
        CodeSurface.IsVisible = expanded;
        ToggleCode.Content = expanded ? "⌄  代码" : "›  代码";
        AutomationProperties.SetName(ToggleCode, expanded ? "折叠代码" : "展开代码");
    }

    private void RefreshText()
    {
        CodeText.Inlines!.Clear();
        CodeText.Inlines.AddRange(CodeHighlighter.Highlight(_display, _language, ActualThemeVariant, _annotation, _ranges));
    }

    private async Task CopyAsync()
    {
        if (TopLevel.GetTopLevel(this)?.Clipboard is not { } clipboard || _display.Length == 0)
            return;

        try
        {
            await clipboard.SetTextAsync(_display);
            CopyStatus.Text = "已复制，请在编辑器中自行粘贴";
        }
        catch (Exception error) when (error is InvalidOperationException or System.Runtime.InteropServices.ExternalException)
        {
            CopyStatus.Text = "暂时无法访问剪贴板，请重试。";
        }
        CopyStatus.IsVisible = true;
        _copyTimer.Stop();
        _copyTimer.Start();
    }

    private void OnTextPressed(object? sender, PointerPressedEventArgs e)
    {
        _press = e.ClickCount == 1 && e.GetCurrentPoint(CodeText).Properties.IsLeftButtonPressed
            ? e.GetPosition(CodeText) : null;
    }

    private void OnTextReleased(object? sender, PointerReleasedEventArgs e)
    {
        var initial = _press;
        _press = null;
        if (initial is not { } start || e.InitialPressMouseButton != MouseButton.Left)
            return;
        var position = e.GetPosition(CodeText);
        if (Math.Abs(position.X - start.X) > 4 || Math.Abs(position.Y - start.Y) > 4)
            return;
        var hit = CodeText.TextLayout.HitTestPoint(position);
        if (!hit.IsInside)
            return;
        int offset = hit.CharacterHit.FirstCharacterIndex;
        if ((uint)offset < (uint)_display.Length && (_annotation is null || _annotation.SourceOffset(offset).HasValue))
            SourcePressed?.Invoke(offset, CodeText);
    }
}
