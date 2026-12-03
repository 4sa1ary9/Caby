using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using CabyCore.Domain;
using CabyCore.Models;
using CabyCore.Persistence;

namespace CabyApp.Views;

public sealed partial class KnowledgeLibraryWindow
{
    private HashSet<(string Source, string Target)>? builtInEdges;

    private void RefreshRules()
    {
        var knowledge = controller.Knowledge;
        builtInEdges ??= Curriculum.LoadBundled().InheritanceRules.Select(Edge).ToHashSet();
        RuleList.Children.Clear();
        var trackNames = knowledge.Catalog.Tracks.ToDictionary(track => track.Id, track => track.Name);
        var conceptNames = knowledge.Catalog.Concepts.ToDictionary(concept => concept.Id, concept => concept.Name);

        var sync = new StackPanel { Spacing = 7 };
        var enabled = new ToggleSwitch
        {
            Content = "双向通用同步", OnContent = "开启", OffContent = "关闭", IsChecked = knowledge.SyncEnabled
        };
        enabled.Click += (_, _) =>
        {
            Perform(() => controller.SaveKnowledge(controller.Knowledge with { SyncEnabled = enabled.IsChecked == true }));
            enabled.IsChecked = controller.Knowledge.SyncEnabled;
        };
        sync.Children.Add(enabled);
        sync.Children.Add(Label("在选定清单间同步同一概念。只有直接标记为已掌握的知识点会触发同步。", "muted"));
        foreach (var group in knowledge.SyncGroups.OrderBy(group => conceptNames[group.ConceptId]))
        {
            var actions = Actions();
            actions.Children.Add(AsyncButton("编辑同步组", () => EditSyncGroupAsync(group)));
            actions.Children.Add(Button("删除同步组", () => Perform(() =>
            {
                var current = controller.Knowledge;
                controller.SaveKnowledge(current with { SyncGroups = current.SyncGroups.Where(item => !SameGroup(item, group)).ToArray() });
            }, "已删除同步组。")));
            sync.Children.Add(new StackPanel { Spacing = 3, Children =
            {
                Label(conceptNames[group.ConceptId], "section"),
                Label(string.Join(" ↔ ", group.TrackIds.Select(id => trackNames[id])), "muted"), actions
            } });
        }
        sync.Children.Add(AsyncButton("+ 添加同步组", () => EditSyncGroupAsync(null)));
        RuleList.Children.Add(Card(sync));

        var inheritance = new StackPanel { Spacing = 8, Children =
        {
            Label("单向继承", "section"),
            Label("掌握状态沿箭头方向传播。只有白名单内且两端都映射的概念会生效。", "muted")
        } };
        foreach (var rule in knowledge.Catalog.InheritanceRules)
        {
            var title = $"{trackNames[rule.SourceTrackId]} → {trackNames[rule.TargetTrackId]}";
            var toggle = new CheckBox { Content = "启用", IsChecked = rule.IsEnabled };
            AutomationProperties.SetName(toggle, $"启用 {title}");
            toggle.Click += (_, _) =>
            {
                Perform(() =>
                {
                    var current = controller.Knowledge;
                    var saved = current.Catalog.InheritanceRules.First(item => Edge(item) == Edge(rule));
                    controller.SaveKnowledge(UpdateRule(current, saved, saved with { IsEnabled = toggle.IsChecked == true }));
                });
                toggle.IsChecked = controller.Knowledge.Catalog.InheritanceRules.FirstOrDefault(item => Edge(item) == Edge(rule))?.IsEnabled;
            };
            var actions = Actions();
            actions.Children.Add(toggle);
            actions.Children.Add(AsyncButton("编辑白名单", () => EditRuleAsync(rule)));
            if (!builtInEdges.Contains(Edge(rule)))
                actions.Children.Add(Button("删除规则", () => Perform(() =>
                {
                    var current = controller.Knowledge;
                    var remaining = current.Catalog.InheritanceRules.Where(item => Edge(item) != Edge(rule)).ToArray();
                    controller.SaveKnowledge(current with { Catalog = current.Catalog with { InheritanceRules = remaining } });
                }, "已删除单向继承规则。")));
            inheritance.Children.Add(new StackPanel { Spacing = 3, Children =
            {
                Label(title, "section"),
                Label(rule.AllowedConceptIds.Length == 0 ? "未选概念" :
                    string.Join("、", rule.AllowedConceptIds.Select(id => conceptNames[id])), "muted"), actions
            } });
        }
        inheritance.Children.Add(AsyncButton("+ 添加继承规则", () => EditRuleAsync(null)));
        RuleList.Children.Add(Card(inheritance));
    }

    private Task EditSyncGroupAsync(ConceptSyncGroup? previous)
    {
        var catalog = controller.Knowledge.Catalog;
        var concepts = catalog.Concepts.OrderByDescending(concept => catalog.DefaultSyncConceptIds.Contains(concept.Id))
            .ThenBy(concept => concept.Name, StringComparer.CurrentCulture).ToArray();
        var tracks = catalog.Tracks.Where(track => track.Kind != TrackKind.Framework).ToArray();
        var conceptSelector = new ComboBox
        {
            ItemsSource = concepts.Select(concept => concept.Name).ToArray(),
            SelectedIndex = previous is null ? -1 : Array.FindIndex(concepts, concept => concept.Id == previous.ConceptId),
            PlaceholderText = "选择通用概念"
        };
        AutomationProperties.SetName(conceptSelector, "同步概念");
        var choices = tracks.Select(track => new CheckBox { Content = track.Name, IsChecked = previous?.TrackIds.Contains(track.Id) == true }).ToArray();
        var fields = new StackPanel { Spacing = 5, Children =
        {
            Label("通用概念"), conceptSelector, Label("至少选择两个清单。同步仅影响含有该概念映射的知识点。", "muted")
        } };
        fields.Children.AddRange(choices);
        return ShowEditorAsync(previous is null ? "添加同步组" : "编辑同步组", fields, "保存", () =>
        {
            controller.SaveKnowledge(Draft());
            SetStatus("已保存双向同步组。");
        }, () => ValidateRuleDraft(Draft, checkDisabledSync: true), [conceptSelector, .. choices]);

        KnowledgeData Draft()
        {
            if (conceptSelector.SelectedIndex < 0)
                throw new ArgumentException("选择要同步的概念。");
            var ids = tracks.Where((_, i) => choices[i].IsChecked == true).Select(track => track.Id).ToArray();
            if (ids.Length < 2)
                throw new ArgumentException("同步组至少需要两个清单。");
            var current = controller.Knowledge;
            if (previous is not null && !current.SyncGroups.Any(item => SameGroup(item, previous)))
                throw new ArgumentException("同步组已变更。关闭窗口后重新打开编辑。");
            var group = new ConceptSyncGroup(concepts[conceptSelector.SelectedIndex].Id, ids);
            var groups = current.SyncGroups.Where(item => previous is null || !SameGroup(item, previous)).ToArray();
            if (groups.Any(item => SameGroup(item, group)))
                throw new ArgumentException("已存在相同概念和清单组合的同步组。");
            return current with { SyncGroups = [.. groups, group] };
        }
    }

    private Task EditRuleAsync(InheritanceRule? previous)
    {
        var catalog = controller.Knowledge.Catalog;
        var tracks = catalog.Tracks.Where(track => track.Kind != TrackKind.Framework).ToArray();
        var concepts = catalog.Concepts.OrderBy(concept => concept.Name, StringComparer.CurrentCulture).ToArray();
        var trackNames = tracks.Select(track => track.Name).ToArray();
        var source = new ComboBox { ItemsSource = trackNames, PlaceholderText = "选择来源清单" };
        var target = new ComboBox { ItemsSource = trackNames, PlaceholderText = "选择目标清单" };
        AutomationProperties.SetName(source, "来源清单");
        AutomationProperties.SetName(target, "目标清单");
        if (previous is not null)
        {
            source.SelectedIndex = Array.FindIndex(tracks, track => track.Id == previous.SourceTrackId);
            target.SelectedIndex = Array.FindIndex(tracks, track => track.Id == previous.TargetTrackId);
            source.IsEnabled = target.IsEnabled = false;
        }
        var active = new CheckBox { Content = "启用继承", IsChecked = previous?.IsEnabled ?? true };
        var choices = concepts.Select(concept => new CheckBox
        {
            Content = concept.Name, IsChecked = previous?.AllowedConceptIds.Contains(concept.Id) == true
        }).ToArray();
        var fields = new StackPanel { Spacing = 5, Children =
        {
            Label("来源清单"), source, Label("目标清单"), target, active, Label("概念白名单", "section"),
            Label("两端都含有同一概念映射时，该概念才会继承。", "muted")
        } };
        fields.Children.AddRange(choices);
        return ShowEditorAsync(previous is null ? "添加继承规则" : "编辑继承白名单", fields, "保存", () =>
        {
            controller.SaveKnowledge(Draft());
            SetStatus("已保存单向继承规则。");
        }, () => ValidateRuleDraft(Draft), [source, target, active, .. choices]);

        KnowledgeData Draft()
        {
            if (source.SelectedIndex < 0 || target.SelectedIndex < 0)
                throw new ArgumentException("选择继承的来源清单与目标清单。");
            if (source.SelectedIndex == target.SelectedIndex)
                throw new ArgumentException("来源清单与目标清单必须不同。");
            var current = controller.Knowledge;
            var rule = new InheritanceRule(tracks[source.SelectedIndex].Id, tracks[target.SelectedIndex].Id)
            {
                IsEnabled = active.IsChecked == true,
                AllowedConceptIds = concepts.Where((_, i) => choices[i].IsChecked == true).Select(concept => concept.Id).ToArray()
            };
            if (previous is null && current.Catalog.InheritanceRules.Any(item => Edge(item) == Edge(rule)))
                throw new ArgumentException("已存在同方向的继承规则。可在列表中编辑白名单。");
            if (previous is not null && !current.Catalog.InheritanceRules.Any(item => Edge(item) == Edge(previous)))
                throw new ArgumentException("规则已删除。关闭窗口后重新添加。");
            return UpdateRule(current, previous, rule);
        }
    }

    private static string? ValidateRuleDraft(Func<KnowledgeData> draft, bool checkDisabledSync = false)
    {
        try
        {
            var knowledge = draft();
            KnowledgeTransfer.Validate(checkDisabledSync ? knowledge with { SyncEnabled = true } : knowledge);
            return null;
        }
        catch (Exception error) when (IsKnowledgeError(error))
        {
            return error.Message;
        }
    }

    private static KnowledgeData UpdateRule(KnowledgeData current, InheritanceRule? previous, InheritanceRule rule)
    {
        var catalog = current.Catalog;
        InheritanceRule[] rules = previous is null ? [.. catalog.InheritanceRules, rule] :
            catalog.InheritanceRules.Select(item => Edge(item) == Edge(previous) ? rule : item).ToArray();
        return current with { Catalog = catalog with { InheritanceRules = rules } };
    }

    private static (string Source, string Target) Edge(InheritanceRule rule) => (rule.SourceTrackId, rule.TargetTrackId);

    private static bool SameGroup(ConceptSyncGroup left, ConceptSyncGroup right) => left.ConceptId == right.ConceptId &&
        left.TrackIds.Length == right.TrackIds.Length && left.TrackIds.All(right.TrackIds.Contains);
}
