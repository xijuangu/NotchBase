using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Windows;
using NotchBase.SDK;
using static NotchBase.SDK.ModuleCardUI;

namespace NotchBase.QuickAccess;

[NotchModule("dev.notchbase.quick-access", "常用入口", Icon = "\uE734", Summary = "一键打开应用、文件或文件夹")]
public sealed partial class QuickAccessModule : IDraftSettingsModule, IModuleLayoutProvider,
    ICompactViewProvider, IExtendedModuleActions
{
    private readonly Func<bool, IReadOnlyList<string>?> pick;
    private readonly Action<string, bool> launch;
    private readonly Action<string, string> terminal;
    private IModuleContext? owner;
    private IModuleInteraction? Interaction => owner as IModuleInteraction;
    private ShortcutList shortcuts = new([], _ => false);
    private int page;
    private Options options = new();

    public QuickAccessModule() : this(WindowsShortcuts.Pick, WindowsShortcuts.Launch, WindowsShortcuts.Terminal) { }

    internal QuickAccessModule(Func<bool, IReadOnlyList<string>?> pick, Action<string, bool> launch,
        Action<string, string> terminal) => (this.pick, this.launch, this.terminal) = (pick, launch, terminal);

    public void Activate(IModuleContext context)
    {
        owner = context;
        options = Options.Load(context);
        var store = (IModuleListStorage)context;
        shortcuts = new(store.ReadList("Shortcuts"), paths => store.WriteList("Shortcuts", paths));
        ((IModuleActivity)context).SettingsChanged += Reload;
    }

    public void Deactivate()
    {
        if (owner is IModuleActivity activity) activity.SettingsChanged -= Reload;
        owner = null;
        shortcuts = new([], _ => false);
        page = 0;
    }

    private void Reload()
    {
        if (owner == null) return;
        options = Options.Load(owner);
        Interaction?.RefreshCard();
    }

    public ModuleSize IdealSize(ModuleSpace space) => space.Surface == ModuleSurface.Card && shortcuts.Items.Count > 0
        ? new(Width: space.Available.Width) : default;
    public void LayoutDidChange(ModuleAllocation allocation) { }

    public FrameworkElement CreateCompactView(bool paired)
    {
        int count = shortcuts.Items.Count;
        var row = Line(Caption("常用入口", 12, Ink, true), Gap(Glyph("\uE734", 13, Accent), 0, 0, 6),
            count == 0 ? null : Gap(Caption(count.ToString(CultureInfo.CurrentCulture), 11, Soft), 4));
        row.HorizontalAlignment = HorizontalAlignment.Center;
        return new System.Windows.Controls.Border { Width = paired ? 88 : 126, Child = row, ClipToBounds = true };
    }

    public bool SingleAction => false;
    public IReadOnlyList<ModuleAction> ModuleActions
    {
        get
        {
            if (owner == null) return [];
            var result = new List<ModuleAction>(8);
            if (options.ShowActions)
                foreach (var (id, label, path) in shortcuts.Actions())
                    result.Add(new(id, label, () => WithShortcut(path, () => launch(path, false))));
            result.Add(new("add-files", ShortcutList.AddFiles, () => Choose(false)));
            result.Add(new("add-folders", ShortcutList.AddFolders, () => Choose(true)));
            return result;
        }
    }

    private void WithShortcut(string path, Action action)
    {
        if (owner == null || !shortcuts.Items.Contains(path, StringComparer.OrdinalIgnoreCase)) return;
        Try(action);
    }

    private void Try(Action operation)
    {
        try { operation(); }
        catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException or
            ArgumentException or InvalidOperationException or System.Runtime.InteropServices.ExternalException or
            NotSupportedException or System.Security.SecurityException)
        {
            Interaction?.Alert(error.Message);
        }
    }

    private void Choose(bool folder)
    {
        Try(() => Interaction?.RunModal(() =>
        {
            if (pick(folder) is { Count: > 0 } paths) Apply(shortcuts.Add(paths), 0);
        }));
    }

    private void Apply(bool saved, int target)
    {
        if (!saved)
        {
            owner?.Notify("入口列表保存失败，已保留原来的顺序。");
            return;
        }
        page = target;
        Interaction?.RefreshCard();
    }

    private sealed record Options(int Count = 3, bool ShowFolders = true, bool ShowActions = true, string Terminal = "auto")
    {
        public static Options Load(IModuleContext context) => new(
            int.TryParse(context.Read("ShortcutCount"), NumberStyles.Integer, CultureInfo.InvariantCulture, out int count)
                ? Math.Clamp(count, 1, 10) : 3,
            !bool.TryParse(context.Read("ShortcutFolders"), out bool folders) || folders,
            !bool.TryParse(context.Read("ShortcutActions"), out bool actions) || actions,
            context.Read("Terminal") is { } terminal && terminal is "wt" or "powershell" or "cmd" ? terminal : "auto");
    }

    public FrameworkElement CreateSettingsView(IModuleContext context)
    {
        var draft = (IModuleSettingsDraft)context;
        var current = draft.RestoringDefaults ? new Options() : Options.Load(context);
        void ApplyOptions(Options next)
        {
            current = next;
            draft.CanSave = context.Write("ShortcutCount", next.Count.ToString(CultureInfo.InvariantCulture)) &&
                context.Write("ShortcutFolders", next.ShowFolders.ToString()) &&
                context.Write("ShortcutActions", next.ShowActions.ToString()) && context.Write("Terminal", next.Terminal);
        }
        if (draft.RestoringDefaults) ApplyOptions(current);

        static FrameworkElement Row(string label, FrameworkElement control) =>
            ModuleSettingsUI.Pair(ModuleSettingsUI.Label(label), control);
        static FrameworkElement Toggle(string label, bool value, Action<bool> change) =>
            Row(label, ModuleSettingsUI.Switch(label, value, change));
        return Stack(ModuleSettingsUI.Group([
            Row("每页最多显示", ModuleSettingsUI.Choice("每页最多显示", current.Count,
                Enumerable.Range(1, 10).Select(n => (n, $"{n} 项")), n => ApplyOptions(current with { Count = n }))),
            Toggle("显示所在文件夹", current.ShowFolders, v => ApplyOptions(current with { ShowFolders = v })),
            Toggle("在「快捷操作」中显示前 6 个入口", current.ShowActions, v => ApplyOptions(current with { ShowActions = v })),
            Row("首选终端", ModuleSettingsUI.Choice("首选终端", current.Terminal,
                [("auto", "自动选择"), ("wt", "Windows Terminal"), ("powershell", "PowerShell"), ("cmd", "命令提示符")],
                t => ApplyOptions(current with { Terminal = t }), 185))
        ]), ModuleSettingsUI.Label("用「… → 在终端中打开」进入文件夹或文件所在目录。", 13, ModuleSettingsUI.Tone.Muted));
    }
}
