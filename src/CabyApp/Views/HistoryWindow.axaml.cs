using System.Text.Json;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Templates;
using Avalonia.Layout;
using Avalonia.Markup.Xaml.MarkupExtensions;
using Avalonia.Media;
using CabyCore.Models;
using CabyCore.Persistence;
using Microsoft.Data.Sqlite;

namespace CabyApp.Views;

public sealed partial class HistoryWindow : Window
{
    private readonly CabyController controller = null!;

    public HistoryWindow() => InitializeComponent();

    public HistoryWindow(CabyController controller) : this()
    {
        this.controller = controller;
        Entries.ItemTemplate = new FuncDataTemplate<TeachingHistoryEntry>((entry, _) => BuildEntry(entry), supportsRecycling: false);
        ClearButton.Click += (_, _) =>
        {
            ClearConfirmation.IsVisible = true;
            CancelClearButton.Focus();
        };
        CancelClearButton.Click += (_, _) =>
        {
            ClearConfirmation.IsVisible = false;
            ClearButton.Focus();
        };
        ConfirmClearButton.Click += (_, _) => Attempt(() =>
        {
            controller.ClearHistory();
            ClearConfirmation.IsVisible = false;
        });

        controller.HistoryChanged += Refresh;
        Closed += (_, _) => controller.HistoryChanged -= Refresh;
        Refresh();
    }

    private void Refresh()
    {
        Attempt(() =>
        {
            var history = controller.LoadHistory();
            Entries.ItemsSource = history;
            ClearButton.IsEnabled = history.Length > 0;
            if (history.Length == 0)
                ClearConfirmation.IsVisible = false;
            CountText.Text = history.Length == 0 ? "还没有保存的教学会话。" : $"共 {history.Length} 条 · 打开可继续查看当时的教学。";
        });
    }

    private Control BuildEntry(TeachingHistoryEntry entry)
    {
        string time = entry.SavedAt.ToLocalTime().ToString("yyyy-MM-dd HH:mm");
        var info = new TextBlock
        {
            Text = $"{time} · {entry.Language ?? "未识别语言"}", Classes = { "muted" },
            TextTrimming = TextTrimming.CharacterEllipsis
        };
        var code = new TextBlock { Text = Summarize(entry.Source), TextTrimming = TextTrimming.CharacterEllipsis };
        code.Bind(TextBlock.FontFamilyProperty, new DynamicResourceExtension("CodeFont"));

        var open = new Button { Content = "打开", Classes = { "capsule", "selected" } };
        AutomationProperties.SetName(open, $"打开 {time} 的会话");
        open.Click += (_, _) =>
        {
            Close();
            controller.OpenHistory(entry);
        };
        var delete = new Button { Content = "删除", Classes = { "capsule" } };
        AutomationProperties.SetName(delete, $"删除 {time} 的会话");
        delete.Click += (_, _) => Attempt(() => controller.DeleteHistory(entry.Id));

        var actions = new StackPanel
        {
            Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center,
            Children = { open, delete }
        };
        Grid.SetColumn(actions, 1);
        var row = new Grid
        {
            ColumnDefinitions = new ColumnDefinitions("*,Auto"), ColumnSpacing = 8,
            Children = { new StackPanel { Spacing = 4, Children = { info, code } }, actions }
        };
        return new Border { Classes = { "card" }, Padding = new Thickness(10, 7), Child = row };
    }

    private void Attempt(Action action)
    {
        StatusText.IsVisible = false;
        try { action(); }
        catch (Exception error) when (error is DataStoreException or SqliteException or IOException or UnauthorizedAccessException or JsonException)
        {
            StatusText.Text = error.Message;
            StatusText.IsVisible = true;
        }
    }

    private static string Summarize(string source)
    {
        var text = source.AsSpan().TrimStart();
        if (text.IsEmpty)
            return "（空白源码）";

        int lineEnd = text.IndexOfAny('\r', '\n');
        int length = Math.Min(lineEnd >= 0 ? lineEnd : text.Length, 160);
        if (length < text.Length && length > 0 && char.IsHighSurrogate(text[length - 1]))
            length--;
        return text[..length].TrimEnd().ToString() + (length < text.Length ? "…" : "");
    }
}
