using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using CabyCore.Models;

namespace CabyApp.Views;

public partial class SettingsWindow
{
    private ProviderPreset[]? servicePresets;
    private Grid? servicePage;
    private StackPanel? profileList;
    private ContentControl? profileEditor;
    private ContentControl? profileActions;
    private Button? deleteProfile;
    private ApiProfile? selectedProfile;
    private Func<bool>? hasUnsavedProfile;
    private CancellationTokenSource? serviceRequest;

    private Control ServicesPage()
    {
        if (servicePage is not null)
            return servicePage;

        servicePresets ??= ProviderPreset.LoadBundled();
        profileList = new StackPanel { Spacing = 4 };
        profileEditor = new ContentControl
        {
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalContentAlignment = VerticalAlignment.Stretch
        };
        profileActions = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch };
        var add = new Button { Content = "+ 添加厂商" };
        var presetsMenu = new MenuFlyout();
        foreach (var preset in servicePresets)
        {
            var item = new MenuItem { Header = preset.Name };
            item.Click += async (_, _) =>
            {
                if (await DiscardProfileEditsAsync())
                    SelectProfile(preset.CreateProfile());
            };
            presetsMenu.Items.Add(item);
        }
        add.Flyout = presetsMenu;
        deleteProfile = AsyncButton("删除", DeleteSelectedProfileAsync, "quiet");
        var listPane = new Grid { RowDefinitions = new RowDefinitions("*,Auto"), RowSpacing = 8 };
        var listActions = Row(add, deleteProfile);
        Grid.SetRow(listActions, 1);
        listPane.Children.AddRange([Scroll(profileList), listActions]);

        servicePage = new Grid
        {
            ColumnDefinitions = new ColumnDefinitions("156,*"),
            RowDefinitions = new RowDefinitions("*,Auto"),
            ColumnSpacing = 8,
            RowSpacing = 8
        };
        var listCard = new Border { Classes = { "card" }, Child = listPane, Padding = new Thickness(8) };
        Grid.SetRowSpan(listCard, 2);
        Grid.SetColumn(profileEditor, 1);
        Grid.SetColumn(profileActions, 1);
        Grid.SetRow(profileActions, 1);
        servicePage.Children.AddRange([listCard, profileEditor, profileActions]);
        SelectProfile(controller.ActiveProfile ?? controller.Profiles.FirstOrDefault());
        return servicePage;
    }

    private void SelectProfile(ApiProfile? profile)
    {
        serviceRequest?.Cancel();
        serviceRequest = null;
        selectedProfile = profile;
        hasUnsavedProfile = null;
        PopulateProfileList();
        if (profile is null)
        {
            profileEditor!.Content = Card(null, Label("从左侧添加厂商，或创建自定义服务。", "muted"));
            profileActions!.Content = null;
            return;
        }

        string? savedKey = null;
        bool keyAvailable = Execute(() => { savedKey = controller.LoadProfileKey(profile); });
        CreateProfileEditor(profile, savedKey, keyAvailable);
    }

    private void PopulateProfileList()
    {
        profileList!.Children.Clear();
        var profiles = controller.Profiles.AsEnumerable();
        if (selectedProfile is { } draft && !profiles.Any(profile => profile.Id == draft.Id))
            profiles = profiles.Append(draft);
        foreach (var profile in profiles)
        {
            bool active = controller.ActiveProfile?.Id == profile.Id;
            bool unsaved = !controller.Profiles.Any(item => item.Id == profile.Id);
            var name = ProfileListLabel(profile.Name);
            var model = ProfileListLabel(unsaved ? "尚未保存" : profile.ModelId, "muted");
            var labels = new StackPanel { Spacing = 2, Children = { name, model } };
            if (active)
                labels.Children.Add(new Border
                {
                    Classes = { "profileActive" }, HorizontalAlignment = HorizontalAlignment.Left,
                    Child = Label("活动")
                });
            var button = new Button
            {
                Content = labels, Padding = new Thickness(8, 5), HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Stretch, Classes = { "quiet" }
            };
            button.Classes.Set("selected", profile.Id == selectedProfile?.Id);
            AutomationProperties.SetName(button, active ? $"{profile.Name}，活动服务" : profile.Name);
            ToolTip.SetTip(button, string.IsNullOrWhiteSpace(profile.ModelId) ? profile.Name : $"{profile.Name}\n{profile.ModelId}");
            button.Click += async (_, _) =>
            {
                if (profile.Id != selectedProfile?.Id && await DiscardProfileEditsAsync())
                    SelectProfile(profile);
            };
            profileList.Children.Add(button);
        }
        deleteProfile!.IsVisible = selectedProfile is not null;
    }

    private static TextBlock ProfileListLabel(string text, params string[] classes)
    {
        var label = Label(text, classes);
        label.TextWrapping = TextWrapping.NoWrap;
        label.TextTrimming = TextTrimming.CharacterEllipsis;
        return label;
    }

    private void CreateProfileEditor(ApiProfile profile, string? savedKey, bool keyAvailable)
    {
        var preset = servicePresets!.FirstOrDefault(item => item.Id == profile.PresetId);
        var name = Editor(profile.Name, "服务名称");
        var model = Editor(profile.ModelId, "模型 ID");
        var address = Editor(profile.BaseUrl, "https://api.example.com/v1");
        var key = Editor(savedKey, "输入 API Key");
        key.PasswordChar = '●';
        key.IsUndoEnabled = false;
        AutomationProperties.SetName(key, "API Key");
        AutomationProperties.SetName(model, "模型");
        var reveal = new Button { Content = "显示", Classes = { "quiet" } };
        reveal.Click += (_, _) =>
        {
            key.RevealPassword = !key.RevealPassword;
            reveal.Content = key.RevealPassword ? "隐藏" : "显示";
        };
        var keyHint = Label("", "muted");
        var addressHint = Label("", "muted");
        var requiresKey = new CheckBox { Content = "需要 API Key", IsChecked = profile.RequiresKey };
        var timeout = new NumericUpDown
        {
            Value = profile.TimeoutSeconds, Minimum = 1, Maximum = 4_294_967, Increment = 1, FormatString = "0"
        };
        var protocol = new ComboBox
        {
            ItemsSource = new[] { "OpenAI 兼容", "Anthropic" },
            SelectedIndex = (int)profile.ProtocolKind
        };
        var effort = profile.ThinkingEffort;
        var effortHost = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch };
        UpdateEffort();
        var suggestedModels = preset?.SuggestedModels ?? [];
        var suggestions = new Button { Content = "推荐", Classes = { "quiet" }, IsVisible = suggestedModels.Length > 0 };
        if (suggestedModels.Length > 0)
            SetModelMenu(suggestions, suggestedModels, model);

        var discoveredModels = new Button { Content = "选择模型", Classes = { "quiet" }, IsVisible = false };
        var refreshModels = AsyncButton("刷新模型", () => TestServiceAsync(discover: true), "quiet");
        var modelField = Stack(model, Row(suggestions, refreshModels, discoveredModels));
        var keyField = Stack(Inline(key, reveal), keyHint);
        var advanced = new Expander
        {
            Header = "高级设置", HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = new Thickness(0), Content = Stack(
                Field("超时（秒）", timeout), Field("请求协议", protocol), requiresKey)
        };
        var card = Card(null, Field("配置名称", name), Field("API Key", keyField), Field("模型", modelField),
            Field("Base URL", Stack(address, addressHint)), Field("思考强度", effortHost), advanced);
        profileEditor!.Content = Scroll(card);

        var test = AsyncButton("测试连接", () => TestServiceAsync(discover: false));
        var save = ActionButton("保存", () => SaveProfile(activate: false), "accent");
        var activate = ActionButton("设为活动服务", () => SaveProfile(activate: true));
        var reset = ActionButton("恢复默认", ResetProfile);
        profileActions!.Content = Row(activate, reset, test, save);
        var lastAddress = address.Text?.Trim();
        address.TextChanging += (_, _) =>
        {
            var currentAddress = address.Text?.Trim();
            if (currentAddress != lastAddress)
            {
                lastAddress = currentAddress;
                ResetCredentialTarget();
            }
            UpdateHints();
        };
        requiresKey.IsCheckedChanged += (_, _) => UpdateHints();
        protocol.SelectionChanged += (_, _) =>
        {
            ResetCredentialTarget();
            UpdateHints();
        };
        key.TextChanged += (_, _) => UpdateHints();
        hasUnsavedProfile = () => ReadProfile() != profile || string.CompareOrdinal(ReadKey(), savedKey) != 0;
        UpdateHints();

        ApiProfile ReadProfile() => profile with
        {
            Name = name.Text?.Trim() ?? "",
            BaseUrl = address.Text?.Trim() ?? "",
            ModelId = model.Text?.Trim() ?? "",
            RequiresKey = requiresKey.IsChecked == true,
            TimeoutSeconds = decimal.ToInt32(timeout.Value ?? 0),
            ProtocolKind = (ProviderProtocol)protocol.SelectedIndex,
            ThinkingEffort = effort
        };

        string? ReadKey() => string.IsNullOrWhiteSpace(key.Text) ? null : key.Text.Trim();

        void UpdateEffort() => effortHost.Content = Segment(new[]
        {
            ("不思考", ThinkingEffort.Off), ("低", ThinkingEffort.Low), ("中", ThinkingEffort.Medium)
        }, effort, value => { effort = value; return true; });

        void UpdateHints()
        {
            bool local = Uri.TryCreate(address.Text?.Trim(), UriKind.Absolute, out var uri) && uri.IsLoopback;
            bool changedTarget = (address.Text?.Trim() ?? "") != profile.BaseUrl
                || protocol.SelectedIndex != (int)profile.ProtocolKind;
            bool canUseCredentials = keyAvailable || changedTarget || ReadKey() is not null;
            bool requestsAvailable = !controller.IsPreview && canUseCredentials;
            bool canDiscover = protocol.SelectedIndex == (int)ProviderProtocol.OpenAICompatible
                && (local || requiresKey.IsChecked != true);
            refreshModels.IsVisible = canDiscover;
            refreshModels.IsEnabled = requestsAvailable;
            test.IsEnabled = requestsAvailable;
            addressHint.Text = "服务地址或协议已修改。请确认凭据目标后，重新填写 API Key。";
            addressHint.IsVisible = changedTarget;
            string credentialMessage = controller.IsPreview ? "预览中暂停网络请求。"
                : !canUseCredentials ? "无法读取本机凭据。请重新填写 API Key 后保存。"
                : requiresKey.IsChecked == true && !local ? "" : "本地免 Key 服务可将此项留空。";
            keyHint.Text = credentialMessage;
            keyHint.IsVisible = credentialMessage.Length > 0;
            save.IsEnabled = activate.IsEnabled = canUseCredentials;
        }

        void ResetCredentialTarget()
        {
            if (serviceRequest is { IsCancellationRequested: false } request)
            {
                request.Cancel();
                Report("凭据目标已变更，已取消当前请求。");
            }
            key.Text = null;
            key.RevealPassword = false;
            reveal.Content = "显示";
            discoveredModels.IsVisible = false;
        }

        void ResetProfile()
        {
            var defaults = preset?.CreateProfile() ?? new ApiProfile();
            var defaultAddress = defaults.BaseUrl;
            lastAddress = defaultAddress;
            if (address.Text != defaultAddress)
            {
                ResetCredentialTarget();
            }
            name.Text = defaults.Name;
            model.Text = defaults.ModelId;
            address.Text = defaultAddress;
            requiresKey.IsChecked = defaults.RequiresKey;
            timeout.Value = defaults.TimeoutSeconds;
            protocol.SelectedIndex = (int)defaults.ProtocolKind;
            effort = defaults.ThinkingEffort;
            UpdateEffort();
            UpdateHints();
            Report("已恢复预设值。保存后生效。");
        }

        void SaveProfile(bool activate)
        {
            var updated = ReadProfile();
            if (Execute(() => controller.SaveProfile(updated, ReadKey(), activate)))
            {
                SelectProfile(controller.Profiles.First(item => item.Id == updated.Id));
                RefreshServiceStatus();
                Report(activate ? "已保存并设为活动服务。" : "已保存服务配置。");
            }
        }

        async Task TestServiceAsync(bool discover)
        {
            if (controller.IsPreview || serviceRequest is not null)
                return;

            using var request = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
            serviceRequest = request;
            try
            {
                var draft = ReadProfile();
                var apiKey = ReadKey();
                Report(discover ? "正在刷新模型列表…" : "正在测试连接…");
                if (discover)
                {
                    var models = await controller.Client.GetAvailableModelsAsync(draft, apiKey, request.Token);
                    if (request.IsCancellationRequested || draft.BaseUrl != ReadProfile().BaseUrl
                        || draft.ProtocolKind != ReadProfile().ProtocolKind)
                        return;
                    discoveredModels.IsVisible = models.Length > 0;
                    if (models.Length > 0)
                        SetModelMenu(discoveredModels, models, model);
                    Report(models.Length == 0 ? "服务未返回模型。请确认模型已安装，或手动输入。" : $"找到 {models.Length} 个模型。");
                }
                else
                {
                    controller.ValidateProfile(draft);
                    await controller.Client.TestConnectionAsync(draft, apiKey, request.Token);
                    if (!request.IsCancellationRequested)
                        Report("连接成功。");
                }
            }
            catch (OperationCanceledException) when (request.IsCancellationRequested) { }
            catch (Exception error) when (CanDisplayError(error))
            {
                if (!request.IsCancellationRequested)
                    Report(error.Message);
            }
            finally
            {
                if (serviceRequest == request)
                    serviceRequest = null;
            }
        }
    }

    private async Task<bool> DiscardProfileEditsAsync() =>
        hasUnsavedProfile?.Invoke() != true
        || await ConfirmAsync("放弃未保存的服务修改？", "继续后将关闭当前编辑内容。", "放弃修改");

    private async Task DeleteSelectedProfileAsync()
    {
        if (selectedProfile is not { } profile)
            return;
        if (!controller.Profiles.Any(item => item.Id == profile.Id))
        {
            if (await DiscardProfileEditsAsync())
                SelectProfile(controller.ActiveProfile ?? controller.Profiles.FirstOrDefault());
            return;
        }

        if (await ConfirmAsync("删除服务配置？", $"将删除「{profile.Name}」及其本机凭据。", "删除")
            && Execute(() => controller.DeleteProfile(profile.Id)))
        {
            SelectProfile(controller.ActiveProfile ?? controller.Profiles.FirstOrDefault());
            RefreshServiceStatus();
            Report("已删除服务配置。");
        }
    }

    private void RefreshServiceStatus()
    {
        if (controller.ActiveProfile is not { } active)
        {
            PageSubtitle.Text = "尚未设置活动服务。添加或选择一个服务后，点击「设为活动服务」。";
            return;
        }

        var status = $"当前活动服务 · {active.Name} / {active.ModelId}";
        if (active.RequiresKey && !controller.IsPreview)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(controller.LoadProfileKey(active)))
                    status += " · 请补填 API Key";
            }
            catch (Exception error) when (CanDisplayError(error))
            {
                status += " · 无法读取本机凭据";
            }
        }
        PageSubtitle.Text = status;
    }

    private static Grid Inline(Control field, Control action)
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto"), ColumnSpacing = 6 };
        Grid.SetColumn(action, 1);
        grid.Children.AddRange([field, action]);
        return grid;
    }

    private static void SetModelMenu(Button button, IEnumerable<string> models, TextBox modelInput)
    {
        var menu = new MenuFlyout();
        foreach (var model in models)
        {
            var item = new MenuItem { Header = model };
            item.Click += (_, _) => modelInput.Text = model;
            menu.Items.Add(item);
        }
        button.Flyout = menu;
    }
}
