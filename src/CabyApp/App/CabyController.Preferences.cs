using CabyApp.Platform;
using CabyCore.Domain;
using CabyCore.Models;
using CabyCore.Network;
using CabyCore.Persistence;

namespace CabyApp;

public sealed partial class CabyController
{
    private readonly Dictionary<HotKeyAction, HotKeySpec> registeredKeys = [];
    private readonly Dictionary<HotKeyAction, string> hotKeyErrors = [];

    public event Action? KnowledgeChanged;
    public event Action? HistoryChanged;
    public IReadOnlyDictionary<HotKeyAction, string> HotKeyErrors => hotKeyErrors;
    public Func<HotKeyAction, bool>? InterceptHotKey { get; set; }

    public void SaveDeviceSettings(DeviceSettings settings)
    {
        WriteDeviceSettings(settings);
        Notify();
    }

    private void WriteDeviceSettings(DeviceSettings settings)
    {
        if (!IsPreview)
        {
            if (!settingsWritable)
                throw new DataStoreException("本机设置无法写入。请检查数据目录。");
            RequireStore().SaveDeviceSettings(settings);
        }
        bool themeChanged = Settings.Theme != settings.Theme;
        Settings = settings;
        if (themeChanged)
            ApplyTheme();
    }

    public void ChangeAutoStart(bool enabled)
    {
        var previous = Platform.IsAutoStartEnabled();
        Platform.SetAutoStartEnabled(enabled);
        try { WriteDeviceSettings(Settings with { LaunchAtLogin = enabled }); }
        catch
        {
            Platform.SetAutoStartEnabled(previous);
            throw;
        }
        Notify();
    }

    public void ChangeSelectionIcon(bool enabled)
    {
        if (Platform.SetSelectionBubbleEnabled(enabled) is { } error)
            throw new InvalidOperationException(error);
        try { WriteDeviceSettings(Settings with { ShowsSelectionIcon = enabled }); }
        catch
        {
            if (Platform.SetSelectionBubbleEnabled(Settings.ShowsSelectionIcon) is { } rollback)
                throw new DataStoreException($"保存划词小图标设置失败，且无法恢复原状态。{rollback}");
            throw;
        }
        Notify();
    }

    private static string ShortcutSetting(HotKeyAction action) => action switch
    {
        HotKeyAction.ExplainSelection => "selection",
        HotKeyAction.ManualInput => "manual",
        HotKeyAction.ScreenshotOcr => "ocr",
        _ => throw new ArgumentOutOfRangeException(nameof(action))
    };

    public HotKeySpec GetHotKey(HotKeyAction action)
    {
        if (Settings.Shortcuts.TryGetValue(ShortcutSetting(action), out var text))
            return HotKeySpec.TryParse(text, out var parsed) ? parsed : default;
        return action switch
        {
            HotKeyAction.ExplainSelection => HotKeySpec.DefaultExplainSelection,
            HotKeyAction.ManualInput => HotKeySpec.DefaultManualInput,
            _ => HotKeySpec.DefaultScreenshotOcr
        };
    }

    public string? ChangeHotKey(HotKeyAction action, HotKeySpec key)
    {
        if (Enum.GetValues<HotKeyAction>().Any(other => other != action && key.ConflictsWith(GetHotKey(other))))
            return $"快捷键 {key} 已分配给 Caby 的其他操作。";
        if (!Platform.Capabilities.GlobalHotKeys && !IsPreview)
            return "当前系统不支持注册全局快捷键。";

        var previous = registeredKeys.GetValueOrDefault(action);
        if (Platform.Capabilities.GlobalHotKeys && Platform.SetHotKey(action, key) is { } conflict)
            return conflict;

        try
        {
            var shortcuts = new Dictionary<string, string>(Settings.Shortcuts)
            {
                [ShortcutSetting(action)] = key.ToString()
            };
            WriteDeviceSettings(Settings with { Shortcuts = shortcuts });
        }
        catch (Exception error) when (IsStorageError(error))
        {
            if (Platform.Capabilities.GlobalHotKeys && Platform.SetHotKey(action, previous) is { } rollback)
            {
                registeredKeys[action] = key;
                hotKeyErrors[action] = rollback;
                return $"无法保存快捷键，也无法恢复原注册。{rollback}";
            }
            return $"无法保存快捷键。{error.Message}";
        }

        registeredKeys[action] = key;
        hotKeyErrors.Remove(action);
        Notify();
        return null;
    }

    public void ValidateProfile(ApiProfile profile)
    {
        if (profile.Id == Guid.Empty || string.IsNullOrWhiteSpace(profile.Name))
            throw new DataStoreException("请填写服务名称。");
        if (profile.TimeoutSeconds is <= 0 or > 4_294_967 || !Enum.IsDefined(profile.ThinkingEffort))
            throw new LlmClientException(LlmErrorKind.InvalidParameters);
        LlmClient.ValidateProfile(profile);
    }

    public string? LoadProfileKey(ApiProfile profile)
    {
        var saved = Profiles.FirstOrDefault(item => item.Id == profile.Id);
        return !IsPreview && saved is not null && saved.BaseUrl == profile.BaseUrl && saved.ProtocolKind == profile.ProtocolKind
            ? RequireSecrets().GetKey(saved.Id) : null;
    }

    public bool IsActiveProfileConfigured()
    {
        if (ActiveProfile is not { } profile)
            return false;
        try
        {
            ValidateProfile(profile);
            return !profile.RequiresKey || IsPreview || !string.IsNullOrWhiteSpace(LoadProfileKey(profile));
        }
        catch (Exception error) when (IsStorageError(error) || error is LlmClientException)
        {
            return false;
        }
    }

    public void SaveProfile(ApiProfile profile, string? key, bool activate = false)
    {
        profile = profile with { Name = profile.Name.Trim(), BaseUrl = profile.BaseUrl.Trim(), ModelId = profile.ModelId.Trim() };
        ValidateProfile(profile);
        key = string.IsNullOrWhiteSpace(key) ? null : key.Trim();
        if (key is not null && key.Any(character => character is <= ' ' or > '~'))
            throw new LlmClientException(LlmErrorKind.InvalidParameters);
        if (activate && profile.RequiresKey && key is null && !IsPreview)
            throw new LlmClientException(LlmErrorKind.MissingKey);

        var previous = Profiles.FirstOrDefault(item => item.Id == profile.Id);
        var nextSettings = Settings with { ActiveProfileId = profile.Id };
        if (!IsPreview)
        {
            var store = RequireStore();
            var secrets = RequireSecrets();
            var previousKey = secrets.GetKey(profile.Id);
            bool profileWritten = false;
            if (key != previousKey)
                secrets.SetKey(profile.Id, key);
            try
            {
                store.SaveProfile(profile);
                profileWritten = true;
                if (activate)
                    WriteDeviceSettings(nextSettings);
            }
            catch (Exception error)
            {
                try
                {
                    if (profileWritten)
                    {
                        if (previous is null)
                            store.DeleteProfile(profile.Id);
                        else
                            store.SaveProfile(previous);
                    }
                    if (key != previousKey)
                        secrets.SetKey(profile.Id, previousKey);
                }
                catch (Exception rollback)
                {
                    throw new DataStoreException("保存服务失败，无法完整恢复原配置。请重新打开设置检查服务和凭据。",
                        new AggregateException(error, rollback));
                }
                throw;
            }
        }
        else if (activate)
            WriteDeviceSettings(nextSettings);

        Profiles = previous is null ? [.. Profiles, profile]
            : Profiles.Select(item => item.Id == profile.Id ? profile : item).ToArray();
        Notify();
    }

    public void DeleteProfile(Guid id)
    {
        var previousSettings = Settings;
        var wasActive = Settings.ActiveProfileId == id;
        var store = IsPreview ? null : RequireStore();
        var secrets = IsPreview ? null : RequireSecrets();
        var previousKey = secrets?.GetKey(id);
        if (wasActive)
            WriteDeviceSettings(Settings with { ActiveProfileId = null });
        try
        {
            if (previousKey is not null)
                secrets!.SetKey(id, null);
            store?.DeleteProfile(id);
        }
        catch (Exception error)
        {
            try
            {
                if (previousKey is not null)
                    secrets!.SetKey(id, previousKey);
                if (wasActive)
                    WriteDeviceSettings(previousSettings);
            }
            catch (Exception rollback)
            {
                throw new DataStoreException("删除服务失败，无法完整恢复原配置。请重新打开设置检查服务和凭据。",
                    new AggregateException(error, rollback));
            }
            throw;
        }

        Profiles = Profiles.Where(item => item.Id != id).ToArray();
        Notify();
    }

    public void SaveKnowledge(KnowledgeData next)
    {
        WriteKnowledge(next);
        UpdateKnowledge(next);
    }

    private void WriteKnowledge(KnowledgeData next)
    {
        if (IsPreview)
            KnowledgeTransfer.Validate(next);
        else
            RequireStore().SaveKnowledge(next);
    }

    public void ChangeMastery(string topicId, MasteryState clicked)
    {
        if (!Mastery.TryGetValue(topicId, out var resolved) ||
            clicked is not (MasteryState.Understood or MasteryState.Familiar or MasteryState.DirectMastered))
            return;

        var current = resolved.SelectedFamiliarity(Knowledge.InheritancePolicy);
        var next = MasteryRecord.AfterClick(clicked, current,
            clicked == MasteryState.Understood && current == clicked && Knowledge.CreateResolver().HasAutomaticMastery(topicId));
        SetMastery([topicId], next);
    }

    public void SetMastery(IEnumerable<string> topicIds, MasteryState? state)
    {
        var ids = topicIds.ToHashSet(StringComparer.Ordinal);
        if (ids.Any(id => !Mastery.ContainsKey(id)) || (state is { } value && !Enum.IsDefined(value)))
            throw new DataStoreException("知识点已不存在或熟悉度无效。");
        var records = Knowledge.Mastery.Where(record => !ids.Contains(record.TopicId));
        if (state is { } explicitState)
            records = records.Concat(ids.Select(id => new MasteryRecord(id, explicitState)));
        if (!IsPreview)
            RequireStore().SetMastery(ids, state);
        UpdateKnowledge(Knowledge with { Mastery = records.ToArray() });
    }

    public void RecordReview(string topicId)
    {
        if (!Mastery.ContainsKey(topicId))
            throw new DataStoreException("此知识点已不存在。");
        var review = new ReviewRecord { TopicId = topicId };
        if (!IsPreview)
            RequireStore().RecordReview(review);
        Knowledge = Knowledge with { Reviews = [.. Knowledge.Reviews, review] };
        KnowledgeChanged?.Invoke();
    }

    public bool CompleteOnboarding(LearnerProfile choices, IEnumerable<string> mastered, KnowledgeData initial,
        IReadOnlyDictionary<(string Source, string Target), bool> ruleChanges)
    {
        var next = Knowledge.ApplyOnboardingChoices(choices, mastered, initial);
        if (ruleChanges.Count > 0)
        {
            var catalog = next.Catalog;
            next = next with
            {
                Catalog = catalog with
                {
                    InheritanceRules = catalog.InheritanceRules.Select(rule =>
                        ruleChanges.TryGetValue((rule.SourceTrackId, rule.TargetTrackId), out var enabled)
                            ? rule with { IsEnabled = enabled } : rule).ToArray()
                }
            };
        }

        try
        {
            WriteKnowledge(next);
            try { WriteDeviceSettings(Settings with { OnboardingCompleted = true }); }
            catch
            {
                WriteKnowledge(Knowledge);
                throw;
            }
        }
        catch (Exception error) when (IsStorageError(error) || error is MasteryRuleException)
        {
            Message = $"无法保存引导选择。{error.Message}";
            return false;
        }

        UpdateKnowledge(next);
        return true;
    }

    public byte[] ExportKnowledge() => KnowledgeTransfer.Export(Knowledge);

    public KnowledgeImportPreview PreviewKnowledgeImport(byte[] document) =>
        KnowledgeTransfer.Preview(KnowledgeTransfer.Read(document), Knowledge);

    public void ImportKnowledge(byte[] document, KnowledgeImportStrategy strategy) =>
        UpdateKnowledge(IsPreview ? KnowledgeTransfer.Apply(KnowledgeTransfer.Read(document), Knowledge, strategy)
            : RequireStore().ImportKnowledge(document, strategy));

    public string[] ListBackups() => IsPreview ? [] : RequireStore().Backups();
    public string CreateBackup() => RequireStore().Backup();

    public string[] RestoreBackup(string path)
    {
        var store = RequireStore();
        var affected = store.Restore(path, RequireSecrets());
        Profiles = store.LoadProfiles();
        UpdateKnowledge(store.LoadKnowledge());
        HistoryChanged?.Invoke();
        return affected;
    }

    public TeachingHistoryEntry[] LoadHistory() => IsPreview ? [] : RequireStore().LoadHistory();

    public void DeleteHistory(Guid id)
    {
        RequireStore().DeleteHistory(id);
        if (historyId == id)
            historyId = Guid.NewGuid();
        HistoryChanged?.Invoke();
    }

    public void ClearHistory()
    {
        RequireStore().ClearHistory();
        historyId = Guid.NewGuid();
        HistoryChanged?.Invoke();
    }

    public void ClearCache() => RequireStore().ClearCache();

    private void UpdateKnowledge(KnowledgeData next)
    {
        var mastery = next.CreateResolver().Resolve();
        Knowledge = next;
        Mastery = mastery;
        foreach (var id in collectedCandidates.Where(item => !Mastery.ContainsKey(item.Value.Id)).Select(item => item.Key).ToArray())
            collectedCandidates.Remove(id);
        KnowledgeChanged?.Invoke();
        Notify();
    }

    private DataStore RequireStore() => Store ?? throw new DataStoreException("本地数据库不可用。");
    private ISecretStore RequireSecrets() => Secrets ?? throw new DataStoreException("本机凭据存储不可用。");
}
