using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Platform.Storage;
using CabyCore.Persistence;

namespace CabyApp.Views;

public partial class SettingsWindow
{
    private static readonly FilePickerFileType KnowledgeJson = new("JSON 知识库") { Patterns = ["*.json"] };

    private StackPanel DataPage()
    {
        var history = Toggle("保存教学历史", controller.Settings.HistoryEnabled,
            () => Execute(() => controller.SaveDeviceSettings(controller.Settings with { HistoryEnabled = !controller.Settings.HistoryEnabled })));
        var historyLimit = new NumericUpDown
        {
            Value = controller.Settings.HistoryLimit, Minimum = 0, Maximum = int.MaxValue, Increment = 1, FormatString = "0"
        };
        var cache = Toggle("启用教学缓存", controller.Settings.CacheEnabled,
            () => Execute(() => controller.SaveDeviceSettings(controller.Settings with { CacheEnabled = !controller.Settings.CacheEnabled })));
        var backupList = new ComboBox { PlaceholderText = "选择备份", HorizontalAlignment = HorizontalAlignment.Stretch };
        string[] backups = [];
        var restore = AsyncButton("恢复所选备份…", RunDataAsync, "danger");
        backupList.SelectionChanged += (_, _) => restore.IsEnabled = backupList.SelectedIndex >= 0;
        var backupNow = ActionButton("立即备份", () => Execute(() =>
        {
            var path = controller.CreateBackup();
            ListBackups(path);
            Report($"已创建备份 {Path.GetFileName(path)}。");
        }));
        var clearHistory = AsyncButton("清除历史…",
            () => ClearDataAsync("历史记录", controller.ClearHistory), "danger");
        var clearCache = AsyncButton("清除缓存…",
            () => ClearDataAsync("教学缓存", controller.ClearCache), "danger");
        backupNow.IsEnabled = clearHistory.IsEnabled = clearCache.IsEnabled = controller.Store is not null;
        ListBackups();

        return Stack(
            Card("知识库迁移", Label("导出版本化 JSON，包含清单、掌握状态、规则和复习记录。文件不含 API Key。", "muted"),
                Row(AsyncButton("导出知识库…", ExportKnowledgeAsync), AsyncButton("导入知识库…", ImportKnowledgeAsync))),
            Card("数据库备份",
                Label("保留最近 5 份备份。恢复会覆盖当前数据库，其中的服务地址变化后需要重新填写 API Key。", "muted"),
                backupList, Row(backupNow, restore)),
            Card("历史记录与缓存", history, Field("历史记录上限", Inline(historyLimit, ActionButton("应用上限", () => Execute(() =>
            {
                int limit = decimal.ToInt32(historyLimit.Value ?? controller.Settings.HistoryLimit);
                controller.SaveDeviceSettings(controller.Settings with { HistoryLimit = limit });
                Report($"历史记录上限已设为 {limit} 条。");
            })))), cache),
            Card("清理本机数据", Row(clearHistory, clearCache)));

        void ListBackups(string? select = null)
        {
            if (controller.Store is not null)
                Execute(() => { backups = controller.ListBackups(); });
            backupList.ItemsSource = backups.Select(path => Path.GetFileName(path)).ToArray();
            backupList.SelectedIndex = select is null ? (backups.Length > 0 ? 0 : -1) : Array.IndexOf(backups, select);
            backupList.IsEnabled = backups.Length > 0;
            restore.IsEnabled = backupList.SelectedIndex >= 0;
        }

        async Task RunDataAsync()
        {
            if (backupList.SelectedIndex < 0)
                return;
            string backup = backups[backupList.SelectedIndex];
            string detail = $"从「{Path.GetFileName(backup)}」恢复会覆盖当前知识库、服务配置、历史和缓存。";
            if (hasUnsavedProfile?.Invoke() == true)
                detail += "\n未保存的服务修改也会丢弃。";
            if (!await ConfirmAsync("恢复数据库备份？", detail, "恢复备份"))
                return;

            Execute(() =>
            {
                var changed = controller.RestoreBackup(backup);
                servicePage = null;
                selectedProfile = null;
                hasUnsavedProfile = null;
                Report(changed.Length == 0 ? "数据库已恢复。"
                    : $"数据库已恢复。请重新填写这些服务的 API Key：{string.Join("、", changed)}。");
            });
        }
    }

    private async Task ExportKnowledgeAsync()
    {
        try
        {
            var document = controller.ExportKnowledge();
            using var file = await StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
            {
                Title = "导出知识库", SuggestedFileName = "Caby-知识库.json", DefaultExtension = "json",
                FileTypeChoices = [KnowledgeJson], ShowOverwritePrompt = true
            });
            if (file is null || lifetime.IsCancellationRequested)
                return;

            await using var stream = await file.OpenWriteAsync();
            if (stream.CanSeek)
                stream.SetLength(0);
            await stream.WriteAsync(document, lifetime.Token);
            Report("知识库已导出。文件不含 API Key。");
        }
        catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { }
        catch (Exception error) when (CanDisplayError(error)) { Report(error.Message); }
    }

    private async Task ImportKnowledgeAsync()
    {
        try
        {
            var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
            {
                Title = "导入知识库", AllowMultiple = false, FileTypeFilter = [KnowledgeJson]
            });
            if (files.Count == 0 || lifetime.IsCancellationRequested)
                return;

            using var file = files[0];
            using var buffer = new MemoryStream();
            await using (var stream = await file.OpenReadAsync())
                await stream.CopyToAsync(buffer, lifetime.Token);
            var document = buffer.ToArray();
            var preview = controller.PreviewKnowledgeImport(document);
            var details = Label($"新增清单 {preview.NewTracks} 个，新增知识点 {preview.NewTopics} 条，冲突 {preview.Conflicts.Length} 项。");
            var previewContent = Stack(details);
            if (preview.Conflicts.Length > 0)
            {
                var conflicts = new SelectableTextBlock { Text = string.Join("\n", preview.Conflicts) };
                LocalTextMenus.Attach(conflicts);
                var scroll = Scroll(conflicts);
                scroll.MaxHeight = 144;
                previewContent.Children.Add(scroll);
            }
            previewContent.Children.Add(Label("合并会保留只在本机存在的内容。整库替换会移除本机独有内容。", "muted"));
            var strategy = await ChooseAsync("导入知识库", previewContent,
                ("保留本地冲突", KnowledgeImportStrategy.PreferLocal, false),
                ("采用导入值", KnowledgeImportStrategy.PreferImported, false),
                ("整库替换", KnowledgeImportStrategy.Replace, true));
            if (strategy is null)
                return;
            if (strategy == KnowledgeImportStrategy.Replace && !await ConfirmAsync(
                "整库替换？", "现有知识库将被导入文件替换。本机独有的清单、熟悉度、规则和复习记录将被移除。", "确认替换"))
                return;
            controller.ImportKnowledge(document, strategy.Value);
            Report("知识库已导入。");
        }
        catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { }
        catch (Exception error) when (CanDisplayError(error)) { Report(error.Message); }
    }

    private async Task ClearDataAsync(string name, Action clear)
    {
        if (await ConfirmAsync($"清除{name}？", $"清除后，当前保存的{name}无法撤销。", "确认清除"))
            Execute(() =>
            {
                clear();
                Report($"已清除{name}。");
            });
    }

    private async Task<bool> ConfirmAsync(string title, string detail, string action) =>
        await ChooseAsync(title, Label(detail), (action, true, true)) == true;

    private Task<T?> ChooseAsync<T>(string title, Control content, params (string Label, T Value, bool Danger)[] choices)
        where T : struct
    {
        var dialog = new Window
        {
            Title = title, Width = 450, MaxHeight = 460, SizeToContent = SizeToContent.Height, CanResize = false,
            ShowInTaskbar = false, WindowStartupLocation = WindowStartupLocation.CenterOwner
        };
        var cancel = ActionButton("取消", dialog.Close);
        cancel.IsCancel = true;
        var actions = Row(cancel);
        actions.HorizontalAlignment = HorizontalAlignment.Right;
        foreach (var (label, value, danger) in choices)
            actions.Children.Add(ActionButton(label, () => dialog.Close(value), danger ? "danger" : "accent"));
        var card = Card(title, content, actions);
        card.Margin = new Thickness(12);
        dialog.Content = card;
        dialog.Opened += (_, _) => cancel.Focus();
        return dialog.ShowDialog<T?>(this);
    }
}
