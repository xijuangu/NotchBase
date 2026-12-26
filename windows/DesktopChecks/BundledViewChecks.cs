using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.FocusTimer;
using NotchBase.QuickAccess;
using NotchBase.SystemMonitor;
using NotchBase.SDK;

namespace NotchBase.Desktop;

// Exercise the same public context callbacks that an external module receives.
internal static class BundledViewChecks
{
    public static void Run()
    {
        SettingsControls();
        Shortcuts();
        Monitor();
        FocusTimer();
        Console.WriteLine("PASS Windows bundled module settings, actions and lifecycle");
    }

    private static void SettingsControls()
    {
        foreach (var tone in Enum.GetValues<ModuleSettingsUI.Tone>())
        {
            var label = ModuleSettingsUI.Label("说明", color: tone);
            Require(label.Foreground is SolidColorBrush { Color.A: 255 } brush &&
                ModuleSettingsUI.Color(tone) is SolidColorBrush paint && paint.Color == brush.Color,
                $"a module can use the {tone} color for a label and a custom control");
        }
        foreach (var style in Enum.GetValues<ModuleSettingsUI.ButtonStyle>())
        {
            int clicks = 0;
            var button = ModuleSettingsUI.ButtonFor("保存", () => clicks++, style: style);
            button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            Require(button.Style != null && AutomationProperties.GetName(button) == "保存" && clicks == 1,
                $"a {style} settings button has a name and invokes its action once");
        }
    }

    private static void Shortcuts()
    {
        const string first = @"C:\Project 1\README.md";
        const string second = @"D:\Project 2\README.md";
        string deep = @"C:\" + string.Concat(Enumerable.Repeat(@"项目文件夹\", 900)) + new string('文', 45) + ".md";
        string[] paths = [first, second, deep, @"C:\四", @"C:\五", @"C:\六"];
        string? opened = null;
        (string Path, string Shell)? terminal = null;
        var context = new TestContext();
        context.Write("Terminal", "cmd");
        var links = new QuickAccessModule(folder => folder ? null : paths, (path, _) =>
        {
            if (path == first) throw new FileNotFoundException("找不到入口");
            opened = path;
        }, (path, shell) => terminal = (path, shell));
        links.Activate(context);
        try
        {
            IReadOnlyList<ModuleAction> Actions() => ModuleAction.AvailableFrom(links);
            void More(int index, string title)
            {
                var view = links.CreateView(context);
                var button = Children(view).OfType<Button>()
                    .Where(button => AutomationProperties.GetName(button) == "更多操作").ElementAt(index);
                button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                var command = context.Menu!.Items.OfType<MenuItem>().Single(item => (string)item.Header == title);
                command.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent));
            }
            var add = Actions().Single(a => a.Title == "添加应用或文件…");
            add.Invoke();
            Require(Actions().Count == 8 && context.ReadList("Shortcuts").SequenceEqual(paths),
                "the external action menu includes six distinct paths and both pickers");
            Actions().Single(a => a.Title == "添加文件夹…").Invoke();
            Require(context.ReadList("Shortcuts").SequenceEqual(paths), "cancel preserves all selected files");
            var original = Actions()[1];
            More(1, "移到最前");
            Actions().Single(a => a.Id == original.Id).Invoke();
            Require(opened == second && context.ReadList("Shortcuts")[0] == second,
                "a menu opened before a reorder resolves the same-named file by path");
            More(0, "在终端中打开");
            Require(terminal == (second, "cmd"), "the terminal receives the original path and saved terminal choice");
            More(2, "在资源管理器中显示");
            Require(opened == deep, "Explorer gets the full path even when its label was shortened");
            Actions()[1].Invoke();
            Require(context.Warning == "找不到入口", "missing paths show the reason and remain editable");
            context.AllowSave = false;
            More(0, "移除入口");
            Require(Actions().Any(a => a.Id == original.Id), "failed removal keeps the original shortcut");
            context.AllowSave = true;
            More(0, "移除入口");
            original.Invoke();
            Require(Actions().All(a => a.Id != original.Id) && opened == deep,
                "a removed shortcut cannot be launched from an old menu");
            add.Invoke();
            More(1, "移到最前");
            Require(Actions()[0].Id == original.Id, "re-adding the same file preserves its identity");
            context.Write("ShortcutActions", "False");
            context.Save();
            Require(Actions().Count == 2, "hiding links keeps both add commands available");
            context.RestoringDefaults = true;
            links.CreateSettingsView(context);
            context.Save();
            Require(Actions().Count == 8 && context.ReadList("Shortcuts")[0] == second &&
                context.Read("Terminal") == "auto", "restoring settings never discards the selected paths");
        }
        finally { links.Deactivate(); }
    }

    private static void Monitor()
    {
        var context = new TestContext();
        context.Write("SampleSeconds", "10");
        context.Write("ShowCores", "False");
        var monitor = new SystemMonitorModule(_ => new(new(5, 10, 10), [], 4_000, 500));
        monitor.Activate(context);
        try
        {
            Require(context.Priority == CompactPriority.Background, "idle metrics offer the automatic fallback");
            var settings = monitor.CreateSettingsView(context);
            Require(Named<ComboBox>(settings, "刷新间隔").SelectedItem is "10 秒" &&
                Named<CheckBox>(settings, "显示各核心负载").IsChecked == false, "monitor settings survive activation");
            context.RestoringDefaults = true;
            monitor.CreateSettingsView(context);
            Require(context.Read("SampleSeconds") == "2" && context.Read("ShowCores") == "True",
                "restoring default monitor settings writes only draft values");
            context.Show(true);
            var paired = monitor.CreateCompactView(true);
            var values = Children(paired).OfType<TextBlock>().Select(item => item.Text).ToArray();
            Require(paired.Width == 88 && values.Contains("—") && values.Contains("88%") &&
                values.Contains("\uE950") && values.Contains("\uE977"),
                "the first paired read includes both glyphs and defers CPU until a second visible sample");
            var memory = Children(paired).OfType<TextBlock>().Single(t => t.Text == "\uE977");
            Require(memory.Foreground is SolidColorBrush { Color: { R: 255, G: 182, B: 99 } },
                "memory above 85 percent highlights only the affected icon");
            context.Show(false);
            Require(!Children(monitor.CreateCompactView(false)).OfType<TextBlock>().Any(t => t.Text.EndsWith('%')),
                "hidden metrics discard stale readings");
        }
        finally { monitor.Deactivate(); }
    }

    private static void FocusTimer()
    {
        var context = new TestContext();
        context.Write("FocusSeconds", "30");
        context.Write("RestSeconds", "47");
        var timer = new FocusTimerModule();
        timer.Activate(context);
        try
        {
            var stale = ModuleAction.AvailableFrom(timer).Single();
            Named<Button>(timer.CreateView(context), "休息").RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            stale.Invoke();
            Require(timer.PendingWorkWarning == null && ModuleAction.AvailableFrom(timer).Single().Title == "开始休息",
                "an action for a previous phase cannot start the newly selected phase");
            Named<Button>(timer.CreateView(context), "专注").RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            var settings = timer.CreateSettingsView(context);
            var seconds = Named<TextBox>(settings, "专注秒");
            Require(seconds.Text == "30" && Named<TextBox>(settings, "休息秒").Text == "47",
                "the default duration fields read the saved module settings");
            seconds.Text = "60";
            Require(!context.CanSave && context.Read("FocusSeconds") == "30", "an invalid draft cannot be committed");
            seconds.Text = "45";
            Require(context.CanSave && context.Read("FocusSeconds") == "45", "edits are written to the supplied draft");
            context.Save();
            ModuleAction.AvailableFrom(timer).Single().Invoke();
            Require(context.Priority == CompactPriority.Active && timer.PendingWorkWarning != null,
                "a started timer requests the automatic indicator and warns before data loss");
            context.Milliseconds = 1_501;
            ModuleAction.AvailableFrom(timer).Single().Invoke();
            context.Milliseconds += 60_000;
            context.Return();
            Require(context.Results.Count == 0 && timer.PendingWorkWarning != null,
                "a paused timer stays pending on return");
            ModuleAction.AvailableFrom(timer).Single().Invoke();
            context.Milliseconds += 43_498;
            context.Resume();
            Require(context.Results.Count == 0, "pause carries a fractional second across sleep");
            context.Milliseconds++;
            context.Return();
            context.Resume();
            Require(context.Results is [{ Left.Text: "专注结束", Right.Value: "45 秒" }] &&
                context.Reminders is ["专注完成  ·  00:45"] && timer.PendingWorkWarning == null,
                "unlock followed by resume delivers the actual round once through each channel");
            var again = ModuleAction.AvailableFrom(timer).Single();
            Require(again.Title == "再来一轮专注", "the tray action repeats the completed phase");
            again.Invoke();
            context.RestoringDefaults = true;
            timer.CreateSettingsView(context);
            context.Save();
            context.Milliseconds += 45_000;
            context.Resume();
            Require(context.Results.Count == 2 && context.Read("FocusSeconds") == "1500" &&
                context.Read("RestSeconds") == "300", "resetting defaults keeps the active round unchanged");
        }
        finally { timer.Deactivate(); }
    }

    private static T Named<T>(DependencyObject view, string name) where T : FrameworkElement =>
        Children(view).OfType<T>().Single(control => AutomationProperties.GetName(control) == name);

    private static IEnumerable<DependencyObject> Children(DependencyObject view)
    {
        yield return view;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(view); i++)
            foreach (var child in Children(VisualTreeHelper.GetChild(view, i))) yield return child;
    }

    private static void Require(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private sealed class TestContext : IModuleContext, IModuleActivity, IModulePresentation,
        IModuleSettingsDraft, ISystemNotificationHost, ICompactNoticeDelivery, IModuleInteraction, IModuleListStorage
    {
        private readonly Dictionary<string, string> values = [];
        public List<CompactNotice> Results { get; } = [];
        public List<string> Reminders { get; } = [];
        public string? Read(string key) => values.GetValueOrDefault(key);
        public bool Write(string key, string? value)
        {
            if (value == null) values.Remove(key);
            else values[key] = value;
            return true;
        }
        private string[] paths = [];
        public string? Warning { get; private set; }
        public bool AllowSave { get; set; } = true;
        public ContextMenu? Menu { get; private set; }
        public bool ShowMenu(ContextMenu menu) { Menu = menu; return true; }
        public bool RunModal(Action action) { action(); return true; }
        public void Alert(string message) => Warning = message;
        public void RefreshCard() { }
        public IReadOnlyList<string> ReadList(string key) => key == "Shortcuts" ? paths : [];
        public bool WriteList(string key, IReadOnlyList<string> values)
        {
            if (key != "Shortcuts" || !AllowSave) return false;
            paths = values.ToArray();
            return true;
        }
        public void Notify(string message) => Warning = message;
        public bool CanSave { get; set; } = true;
        public bool RestoringDefaults { get; set; }
        public long Milliseconds { get; set; }
        public bool ReduceMotion => true;
        public CompactPriority Priority { get; private set; }
        public void SetCompactPriority(CompactPriority priority) => Priority = priority;
        public event Action? Returning;
        public event Action? SettingsChanged;
        public bool IsVisible { get; private set; }
        public event Action<bool>? VisibilityChanged;
        public event Action? Resumed;
        public void SetCompactText(string? text) { }
        public bool RequestReveal() => false;
        public void Show(bool visible) { IsVisible = visible; VisibilityChanged?.Invoke(visible); }
        public void Return() => Returning?.Invoke();
        public void Resume() => Resumed?.Invoke();
        public void Save() => SettingsChanged?.Invoke();

        public bool PostSystemNotification(string message) { Reminders.Add(message); return true; }
        public ICompactNoticeTicket? Post(CompactNotice notice) => Post(notice, NoticeKind.Result);
        public ICompactNoticeTicket? Post(CompactNotice notice, NoticeKind kind)
        {
            if (notice.IsValid && kind == NoticeKind.Result) Results.Add(notice);
            return null;
        }
    }
}
