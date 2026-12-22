using System.Windows;
using System.Windows.Controls;
using Fixtures;
using NotchBase.Core;
using NotchBase.Desktop;
using NotchBase.SDK;

internal static class ModuleActionChecks
{
    public static void Run(Action<bool, string> check)
    {
        check(PluginFile.CapabilityNames(PluginCapabilities.TextDrop | PluginCapabilities.Actions)
                .SequenceEqual(["actions", "textDrop"]) &&
            PluginFile.CapabilityNames(PluginCapabilities.FileDrop).SequenceEqual(["fileDrop"]) &&
            PluginFile.CapabilityNames(PluginCapabilities.None).Length == 0,
            "declared capabilities have a canonical order independent of manifest order");
        check(ModuleCapabilities.ImplementedBy(typeof(InteractiveCard)).SequenceEqual(["actions", "fileDrop", "textDrop"]) &&
            ModuleCapabilities.ImplementedBy(typeof(TestCard)).Count == 0,
            "authors can inspect all optional entry points without constructing either module");
        int count = 0;
        void Unexpected() => throw new InvalidOperationException();
        var card = new InteractiveCard([
            null!, new("", "空标识", Unexpected), new(" ", "空白", Unexpected),
            new("line", "多行\n文字", Unexpected), new("hidden", "隐藏\u202e文字", Unexpected),
            new("bad", "\ud800", Unexpected), new("hidden", "\u034f", Unexpected),
            new(new string('x', 81), "标识过长", Unexpected), new("long", new string('x', 41), Unexpected),
            new("add", " ", Unexpected), new("add", "增加", null!), new("add", "增加", () => count++),
            new("add", "重复标识", Unexpected), new("copy", "增加", Unexpected),
            new("copy", "复制", Unexpected), new("3", "第三", Unexpected), new("4", "第四", Unexpected),
            new("5", "第五", Unexpected), new("6", "第六", Unexpected), new("7", "第七", Unexpected)
        ]);
        var choices = ModuleAction.AvailableFrom(card);
        check(count == 0 && choices.Select(a => a.Title).SequenceEqual(["增加", "复制", "第三", "第四", "第五", "第六"]),
            "each menu keeps the first six usable choices without running callbacks while listing them");
        choices[0].Invoke();
        check(count == 1, "a duplicate ID never replaces the first valid callback");
        var longList = new ModuleAction[65];
        longList[^1] = new("late", "多余", Unexpected);
        check(ModuleAction.AvailableFrom(new InteractiveCard(longList)).Count == 0,
            "a malformed list cannot make the host scan beyond the first 64 candidates");
        PersonalMenu(check);
    }

    private static void PersonalMenu(Action<bool, string> check)
    {
        var settings = new Preferences();
        var notices = new List<string>();
        using var host = new ExtensionCatalog(settings, () => { }, notices.Add);
        var model = new Workspace(settings, host.Descriptors);
        foreach (var card in host.Descriptors)
            model.SetEnabled(card.Id, card.Id is "test.action" or "test.sibling" or "test.broken-actions");
        host.Sync(model);
        var menu = host.ActionGroups();
        check(menu.Select(g => g.Source).SequenceEqual(["动作甲", "动作乙"]) &&
            notices.Any(n => n.Contains("读取失败")) && notices.All(n => !n.Contains("private")),
            "a faulty provider cannot hide a sibling or disclose exception text");
        model.Move("test.sibling", -1);
        model.Move("test.sibling", -1);
        check(host.ActionGroups().Select(g => g.Source).SequenceEqual(["动作乙", "动作甲"]),
            "moving a card changes its menu position without restarting the module");
        var old = menu[0].Choices.Single();
        var button = (Button)host.CreateView("test.action");
        button.RaiseEvent(new(Button.ClickEvent));
        old.Invoke();
        check(ActionCard.Count == 2 && SiblingCard.Count == 0,
            "selected ID resolves the latest callback in the correct module");
        button.RaiseEvent(new(Button.ClickEvent));
        old.Invoke();
        check(ActionCard.Count == 2 && host.ActionGroups().Single().Source == "动作乙",
            "a retired action disappears and cannot run through a stale menu");
        menu[1].Choices[1].Invoke();
        menu[1].Choices[0].Invoke();
        check(SiblingCard.Count == 1 && notices.Any(n => n.Contains("动作乙")) && notices.All(n => !n.Contains("private")),
            "a callback failure stays local and leaves other actions usable");
        model.SetEnabled("test.action", false);
        host.Sync(model);
        model.SetEnabled("test.action", true);
        host.Sync(model);
        old.Invoke();
        var current = host.ActionGroups().Single(g => g.Source == "动作甲").Choices.Single();
        current.Invoke();
        host.Dispose();
        current.Invoke();
        check(ActionCard.Count == 3 && host.ActionGroups().Count == 0,
            "old choices never cross activation or shutdown boundaries");
    }

    private sealed class InteractiveCard(IReadOnlyList<ModuleAction> actions)
        : IModuleActionProvider, IFileDropReceiver, ITextDropReceiver
    {
        public IReadOnlyList<ModuleAction> ModuleActions => actions;
        public bool ReceiveFiles(IReadOnlyList<string> paths) => throw new InvalidOperationException();
        public bool ReceiveText(string text) => throw new InvalidOperationException();
        public FrameworkElement CreateView(IModuleContext context) => throw new InvalidOperationException();
    }
}
