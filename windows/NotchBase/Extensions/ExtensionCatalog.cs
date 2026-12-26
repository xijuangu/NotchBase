using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Runtime.Loader;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.Core;
using NotchBase.SDK;

namespace NotchBase.Desktop;

/// <summary>Owns module lifetimes. A page can freely discard and recreate a module's views.</summary>
internal sealed partial class ExtensionCatalog : IDisposable
{
    private readonly Preferences settings;
    private readonly Action commit;
    private readonly Action<string> notify;
    private readonly List<ModuleInfo> descriptors = [];
    private readonly Dictionary<string, Entry> entries = [];
    private readonly Dictionary<string, (Type Type, ModuleInfo Info, bool Local)> bundles = [];
    private bool disposed;

    public IReadOnlyList<ModuleInfo> Descriptors => descriptors;
    public bool Contains(string id) => entries.ContainsKey(id);
    public IEnumerable<ModuleInfo> Bundles => bundles.Values.Select(item => item.Info);
    public Func<string, bool>? OpenSettings { private get; set; }
    public NoticeQueue? Notices { private get; set; }

    public ExtensionCatalog(Preferences settings, Action commit, Action<string> notify,
        StateStore? store = null, bool safeMode = false)
    {
        this.settings = settings;
        this.commit = commit;
        this.notify = notify;
        this.store = store;
        SafeMode = safeMode;
#if NOTCHBASE_PERSONAL
        if (!safeMode) RegisterCompiledModules();
#endif
        RegisterPlugins();
    }

    // The application chooses which SDK modules it ships. Previously approved
    // imports keep their loader, trust proof and activation state on upgrade.
    public void Bundle<T>(bool availableInSafeMode = false) where T : INotchModule, new()
    {
        var type = typeof(T);
        var info = type.GetCustomAttribute<NotchModuleAttribute>() ?? throw new InvalidOperationException();
        if (entries.TryGetValue(info.Id, out var existing) && existing.Plugin == null) return;
        bundles.Add(info.Id, (type, new(info.Id, info.Title, info.Summary, PluginFile.DisplayIcon(info.Icon)), availableInSafeMode));
        entries.TryAdd(info.Id, new Entry(type, info.Title));
    }

#if NOTCHBASE_PERSONAL
    private void RegisterCompiledModules()
    {
        foreach (var type in Personal.CompiledModules.Types)
        {
            var info = type.GetCustomAttribute<NotchModuleAttribute>();
            if (info == null) continue;
            if (type.IsAbstract || type.ContainsGenericParameters || type.GetConstructor(Type.EmptyTypes) == null ||
                !typeof(INotchModule).IsAssignableFrom(type) || string.IsNullOrWhiteSpace(info.Title) ||
                string.IsNullOrEmpty(info.Id) || !CardFile.ValidId(info.Id) ||
                info.Id.StartsWith("shared.", StringComparison.Ordinal) ||
                !entries.TryAdd(info.Id, new Entry(type, info.Title)))
            {
                notify($"已跳过个人模块 {type.Name}，请检查标识和类型。");
                continue;
            }
            descriptors.Add(new ModuleInfo(info.Id, info.Title, info.Summary, PluginFile.DisplayIcon(info.Icon)));
        }
    }
#endif

    // A package cannot inherit the safe-mode status of a bundled namesake.
    private bool CanStart(string id, Entry entry) => !SafeMode || entry.Plugin == null &&
        bundles.TryGetValue(id, out var bundle) && bundle.Local && bundle.Type == entry.Type;

    public void Sync(Workspace workspace)
    {
        if (disposed) return;
        foreach (var (id, entry) in entries.ToArray())
        {
            bool active = workspace.Active(id) && CanStart(id, entry);
            if (entry.Active == active) continue;
            if (!active)
            {
                Stop(entry);
                continue;
            }

            if (entry.Plugin != null)
            {
                try { StartInstalled(workspace, entry.Plugin, enabling: false); }
                catch (Exception)
                {
                    entry.Active = true; // Retry only when explicitly re-enabled.
                    notify($"「{entry.Title}」启动失败，请重新启用或导入原模块包。");
                }
                continue;
            }
            entry.Active = true;
            entry.Context = new Context(id, settings, commit, notify) { Catalog = this };
            try
            {
                entry.Instance = entry.Construct();
                entry.Context.Activate(entry.Instance, Notices != null);
                AttachContext(id, entry);
            }
            catch (Exception)
            {
                Stop(entry);
                entry.Active = true; // Retry only after an explicit disable/enable cycle.
                notify($"「{entry.Title}」启动失败，请检查模块后重新启用。");
            }
        }
    }

    public FrameworkElement CreateView(string id) => CreateView(id, out _);

    public IModuleLayoutProvider? LayoutProvider(string id) =>
        entries.GetValueOrDefault(id)?.Context is { } context && CurrentOwner(id, context)
            ? entries[id].Instance as IModuleLayoutProvider : null;

    public FrameworkElement CreateView(string id, out Func<INotchModule?>? receiver)
    {
        receiver = null;
        if (!disposed && entries.TryGetValue(id, out var entry) &&
            entry.Instance != null && entry.Context != null)
        {
            try
            {
                var view = entry.Instance.CreateView(entry.Context);
                if (view is { Parent: null } && view is not Window)
                {
                    if (entry.Instance is IFileDropReceiver or ITextDropReceiver)
                    {
                        // A cached card cannot pass a drop to a replacement with the same ID.
                        var activation = entry.Context;
                        receiver = () => activation.IsVisible && CurrentOwner(id, activation)
                            ? entries[id].Instance : null;
                    }
                    return view;
                }
            }
            catch (Exception) { /* Surface one inline error for this card. */ }
            if (entry.Plugin != null) RememberProblem(id, PluginStage.View, PluginRecovery.Retry);
        }
        return new TextBlock
        {
            Text = SafeMode ? "安全模式下，此模块已暂停。" : "暂时无法显示此模块，请在设置中重新启用。",
            Foreground = Brushes.LightGray, TextWrapping = TextWrapping.Wrap
        };
    }

    public bool HasSettings(string id) => !disposed && entries.TryGetValue(id, out var entry) && CanStart(id, entry) &&
        typeof(IConfigurableModule).IsAssignableFrom(entry.Type);

    public bool SupportsCompactNotices(string id) => entries.TryGetValue(id, out var entry) &&
        (entry.Plugin is { } plugin ? plugin.Info.Capabilities.HasFlag(PluginCapabilities.CompactNotices) :
            typeof(ICompactNoticeProvider).IsAssignableFrom(entry.Type));

    public void Configure(string id, Action<Window> present, FrameworkElement? header = null)
    {
        if (!HasSettings(id)) return;
        var entry = entries[id];
        using var context = new Context(id, settings, commit, notify);
        try
        {
            // An inactive module can edit preferences without activating its background work.
            var module = (IConfigurableModule)(entry.Instance ?? entry.Construct());
            var body = module.CreateSettingsView(context);
            if (header != null) body = new StackPanel { Children = { header, body } };
            var dialog = new Window
            {
                Title = entry.Title + "设置", Width = 400, SizeToContent = SizeToContent.Height,
                MaxHeight = Math.Max(160, SystemParameters.WorkArea.Height * .85),
                ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false,
                WindowStartupLocation = WindowStartupLocation.CenterScreen,
                Background = Brushes.White, Foreground = Brushes.Black, FontSize = 14,
                Content = new ScrollViewer
                {
                    Content = body, Padding = new Thickness(22),
                    VerticalScrollBarVisibility = ScrollBarVisibility.Auto
                }
            };
            present(dialog);
        }
        catch (Exception) { notify($"暂时无法打开「{entry.Title}」的设置，请重试。"); }
    }

    private void AttachContext(string id, Entry entry)
    {
        if (entry.Context is not { } context) return;
        context.Attach(TryReveal, entry.Instance is IConfigurableModule
            ? () => !presenting && CurrentOwner(id, context) && OpenSettings?.Invoke(id) == true
            : null);
        if (entry.Instance is ICompactNoticeProvider && Notices is { } queue)
            context.AttachNotices(queue, () => CurrentOwner(id, context));
    }

    private bool CurrentOwner(string id, Context owner) =>
        !disposed && entries.GetValueOrDefault(id) is { Active: true } entry && CanStart(id, entry) &&
        entry.Context == owner && settings.Order.Exists(p => p.Id == id && p.Active);

    private void Stop(Entry entry)
    {
        entry.Active = false;
        if (entry.Instance is IModuleActionProvider && entries.ContainsValue(entry)) ActionsRetired?.Invoke();
        entry.Context?.Dispose();
        entry.Context = null;
        var instance = entry.Instance;
        entry.Instance = null;
        try { instance?.Deactivate(); }
        catch (Exception) { notify($"「{entry.Title}」清理时遇到问题。"); }
        if (entry.Loader != null)
        {
            entry.Type = null;
            try { entry.Loader.Unload(); }
            catch (Exception) { notify($"请退出 NotchBase 以完全停止「{entry.Title}」。"); }
            entry.Loader = null;
        }
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        foreach (var entry in entries.Values) Stop(entry);
    }

    private sealed class Entry(Type? type, string title)
    {
        public Type? Type { get; set; } = type;
        public PluginReceipt? Plugin { get; set; }
        public AssemblyLoadContext? Loader { get; set; }
        public string Title { get; } = title;
        public INotchModule Construct() => (INotchModule)Activator.CreateInstance(Type!)!;
        public bool Active { get; set; }
        public Context? Context { get; set; }
        public INotchModule? Instance { get; set; }
    }

    private sealed partial class Context(string id, Preferences settings, Action commit, Action<string> notify)
        : IModuleContext, ICompactNoticeDelivery, IModuleSettingsHost, IDisposable
    {
        private readonly int thread = Environment.CurrentManagedThreadId;
        private bool open = true;
        private bool Current => open && Environment.CurrentManagedThreadId == thread;

        // An update can write during Activate. Publish those writes only with the
        // matching version, after its activation and first view both succeed.
        public Dictionary<string, string>? Draft { get; private set; }
        public bool Modified { get; private set; }
        public void Stage()
        {
            if (settings.PendingImports.TryGetValue(id, out var pending))
            {
                Draft = pending.Values ?? [];
                DraftLists = pending.Lists ?? [];
                return;
            }
            Draft = settings.ExtensionData.GetValueOrDefault(id) ?? [];
            DraftLists = settings.ExtensionLists.GetValueOrDefault(id) ?? [];
        }
        private Func<bool>? openSettings;
        public void Attach(Func<string, bool> request, Func<bool>? configure)
        {
            Draft = null;
            DraftLists = null;
            reveal = request;
            openSettings = configure;
        }
        public bool RequestSettings() => IsVisible && openSettings?.Invoke() == true;
        private Dictionary<string, string>? Values => Draft ?? settings.ExtensionData.GetValueOrDefault(id);
        public string? Read(string key) => Current ? Values?.GetValueOrDefault(key) : null;

        public bool Write(string key, string? value)
        {
            if (!Current || string.IsNullOrWhiteSpace(key) || key.Length > 64 || value?.Length > 4096) return false;
            var data = Values;
            if (data?.GetValueOrDefault(key) == value) return true;
            var next = data == null ? new Dictionary<string, string>() : new Dictionary<string, string>(data);
            if (value == null) next.Remove(key);
            else next[key] = value;
            if (next.Count > 32) return false;
            if (Draft != null) { Draft = next; Modified = true; return true; }
            if (next.Count == 0) settings.ExtensionData.Remove(id);
            else settings.ExtensionData[id] = next;
            try { commit(); return true; }
            catch (Exception)
            {
                if (data == null) settings.ExtensionData.Remove(id);
                else settings.ExtensionData[id] = data;
                notify("模块设置保存失败，请重试。");
                return false;
            }
        }

        private bool providesNotices;
        private NoticeQueue? notices;
        private Func<bool>? ownsSource;
        private bool Allowed => Current && providesNotices && settings.CompactNotices && settings.NoticeEnabled(id) &&
            (ownsSource == null || ownsSource());

        public void Activate(INotchModule instance, bool available)
        {
            providesNotices = available && instance is ICompactNoticeProvider;
            instance.Activate(this);
        }

        public ICompactNoticeTicket? Post(CompactNotice notice) =>
            Allowed ? (notices ??= new NoticeQueue()).Post(notice, id) : null;

        public ICompactNoticeTicket? Post(CompactNotice notice, NoticeKind kind) =>
            Allowed ? (notices ??= new NoticeQueue()).Post(notice, id, kind) : null;

        public void AttachNotices(NoticeQueue target, Func<bool> current)
        {
            var pending = notices;
            notices = target;
            ownsSource = current;
            if (Allowed) pending?.CommitTo(target);
            else pending?.Clear();
        }

        public void Notify(string message)
        {
            if (Current && Draft == null && !string.IsNullOrWhiteSpace(message)) notify(message);
        }

        public void Dispose()
        {
            open = false;
            RetireActivity();
            reveal = null;
            openSettings = null;
            if (ownsSource == null) notices?.Clear();
            else notices?.Remove(id);
            notices = null;
            ownsSource = null;
            Present(false, null);
            Resumed = null;
            VisibilityChanged = null;
        }
    }
}
