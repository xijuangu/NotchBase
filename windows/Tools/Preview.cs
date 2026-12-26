global using System.IO;
using System.Reflection;
using System.Runtime.Loader;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using NotchBase.Core;
using NotchBase.SDK;
using NotchBase.Desktop;

// A disposable developer process. Modules run with the current user's permissions.
internal static class Preview
{
    [STAThread]
    public static int Main(string[] args)
    {
        if (args is not ["--trust", "dev" or "test", var path, ..] || (args[1] == "dev" && args.Length != 3)) return 2;
        try
        {
            var packagePath = Path.GetFullPath(path);
            var package = PluginFile.Read(packagePath);
            var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
            using var stream = package.OpenPayload();
            var assembly = AssemblyLoadContext.Default.LoadFromStream(stream);
            var type = assembly.ExportedTypes.Single(t => t.GetCustomAttribute<NotchModuleAttribute>() != null);
            var implemented = ModuleCapabilities.ImplementedBy(type);
            if (!implemented.SequenceEqual(PluginFile.CapabilityNames(package.Info.Capabilities)))
            {
                string features = System.Text.Json.JsonSerializer.Serialize(implemented);
                var minimum = implemented.Any(item => item is "compactNotices" or "moduleLayout") ? "2.6.0" : "2.5.0";
                string version = package.Info.MinimumHostVersion is { } declared && Version.Parse(declared) >= Version.Parse(minimum)
                    ? "" : $"将 minimumHostVersion 设为 {minimum} 或更高版本，并";
                throw new InvalidDataException($"请在 module.json 中{version}把 capabilities 改为 {features}。");
            }
            bool tested = false;
            int status = Run(app, type, package.Info.Title, package.Icon, packagePath, args.Skip(3),
                args[1] == "test" ? () => tested = true : null);
            // A module may terminate the process with code zero before these checks run.
            if (tested && status == 0)
            {
                File.WriteAllText(Path.ChangeExtension(packagePath, ".tested"), "");
                Console.WriteLine("PASS views, visibility, resume and module restart");
            }
            return status;
        }
        catch (Exception error)
        {
            Console.Error.WriteLine($"Module preview failed. {error.GetBaseException().Message}");
            return 1;
        }
    }

    // The trusted test process owns the temporary working directory. Exercise the
    // receiver and the same validation as the desktop, without reading user data.
    private static void CheckDrop(INotchModule module, string sample)
    {
        bool accepted;
        switch (sample)
        {
            case "files" when module is IFileDropReceiver files:
                var paths = new[] { Path.Join(AppContext.BaseDirectory, "示例 1.txt"),
                                    Path.Join(AppContext.BaseDirectory, "示例 2.txt") };
                foreach (var path in paths)
                {
                    using var stream = new FileStream(path, FileMode.CreateNew);
                    stream.Write(System.Text.Encoding.UTF8.GetBytes(Path.GetFileName(path)));
                }
                accepted = files.ReceiveFiles(LocalPaths.DroppedFiles(paths));
                break;
            case "text" when module is ITextDropReceiver text:
                const string value = "整理资料\n发送报告";
                accepted = DropText.IsAccepted(value) && text.ReceiveText(value);
                break;
            default: throw new InvalidOperationException($"此模块未实现 {(sample == "files" ? "fileDrop" : "textDrop")}。");
        }
        if (!accepted) throw new InvalidOperationException($"模块拒绝了 {sample} 投放样例。请检查接收回调和支持的格式。");
        Console.WriteLine($"PASS drop {sample}");
    }

    private static int Run(Application app, Type type, string title, string icon, string packagePath,
        IEnumerable<string> requested, Action? completeTest)
    {
        bool test = completeTest != null;
        var panel = new StackPanel { Margin = new Thickness(18) };
        var enable = new CheckBox { Content = "启用模块", IsChecked = true, Foreground = Brushes.White,
            Margin = new Thickness(0, 0, 0, 14) };
        panel.Children.Add(enable);
        var content = new StackPanel();
        panel.Children.Add(content);
        var window = new Window
        {
            Title = title + " · 独立预览", Width = typeof(IModuleLayoutProvider).IsAssignableFrom(type) ? 700 : 490,
            UseLayoutRounding = true, SnapsToDevicePixels = true,
            SizeToContent = SizeToContent.Height,
            MaxHeight = SystemParameters.WorkArea.Height * .9, WindowStartupLocation = WindowStartupLocation.CenterScreen,
            Background = Brushes.Black, Foreground = Brushes.White, ShowActivated = !test, ShowInTaskbar = !test,
            Content = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }
        };
        // Only saved options survive a restart within this preview process.
        var values = new Dictionary<string, string>();
        var lists = new Dictionary<string, string[]>();
        PreviewContext? active = null;
        Action<bool>? showCard = null;
        void Start(IEnumerable<string> actions)
        {
            var module = (INotchModule)Activator.CreateInstance(type)!;
            active = new PreviewContext(module, title, icon, values, lists);
            module.Activate(active);
            foreach (var encoded in actions)
            {
                if (encoded.StartsWith("--drop=", StringComparison.Ordinal))
                {
                    CheckDrop(module, encoded["--drop=".Length..]);
                    continue;
                }
                string id = System.Text.Encoding.UTF8.GetString(Convert.FromBase64String(encoded));
                active.RunAction(id, required: true);
                Console.WriteLine($"PASS action {id}");
            }
            if (test) active.CheckNotices();
            showCard = BuildViews(content, module, active, test);
        }
        void Stop()
        {
            var previous = active;
            active = null;
            showCard = null;
            previous?.Dispose();
            content.Children.Clear();
        }
        enable.Unchecked += (_, _) =>
        {
            Stop();
            content.Children.Add(ModuleUI.Status("模块已停用。重新启用会保留本次预览的设置。"));
        };
        enable.Checked += (_, _) =>
        {
            content.Children.Clear();
            Start([]);
            showCard!(true);
        };
        window.Loaded += (_, _) => showCard?.Invoke(true);
        window.DpiChanged += (_, _) => active?.InvalidateCompactLayout();
        if (completeTest != null) window.ContentRendered += (_, _) =>
        {
            showCard!(false);
            active!.Resume();
            showCard(true);
            enable.IsChecked = false;
            enable.IsChecked = true;
            window.UpdateLayout();
            completeTest();
            window.Close();
        };
        else window.ContentRendered += (_, _) =>
        {
            if (window.IsVisible) File.WriteAllText(Path.ChangeExtension(packagePath, ".shown"), "");
        };
        try
        {
            Start(requested);
            return app.Run(window);
        }
        finally { Stop(); }
    }

    private static Action<bool> BuildViews(StackPanel content, INotchModule module, PreviewContext context, bool test)
    {
        if (module is ICompactNoticeProvider) context.AttachNotifications(content);
        var indicator = context.IndicatorPreview(test);
        content.Children.Add(indicator);
        var body = new Border
        {
            Background = new SolidColorBrush(Color.FromRgb(24, 24, 24)),
            Padding = new Thickness(module is IModuleLayoutProvider ? PageMeasurement.CardInset : 14),
            CornerRadius = new CornerRadius(14)
        };
        if (module is IFileDropReceiver or ITextDropReceiver)
            ModuleDrop.Attach(body, () => context.IsVisible ? module : null, context.Notify);
        content.Children.Add(body);
        var controls = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 14, 0, 14) };
        content.Children.Add(controls);
        if (module is IConfigurableModule configurable)
        {
            var settings = new Expander
            {
                Header = "模块设置", IsExpanded = test, Padding = new Thickness(12),
                Content = configurable is IDraftSettingsModule form ? context.EditSettings(form) :
                    CheckView(configurable.CreateSettingsView(context)),
                Background = Brushes.WhiteSmoke, Foreground = Brushes.Black
            };
            content.Children.Add(settings);
            context.Settings = settings;
        }
        content.Children.Add(context.Message);
        var sizes = context.Layout is { } provider ? new PreviewSizes(provider, body) : null;
        if (sizes != null) content.Children.Insert(0, sizes.Controls);
        void ShowCard(bool show)
        {
            if (!show) context.Present(false);
            body.Child = show ? CheckView(module.CreateView(context)) : null;
            if (show) sizes?.Apply(test);
            body.Visibility = indicator.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
            if (show) context.Present(true);
        }
        context.Rebuild = () => ShowCard(true);
        var toggle = new CheckBox { Content = "显示卡片", IsChecked = true, Foreground = Brushes.White,
            VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 16, 0) };
        toggle.Click += (_, _) => ShowCard(toggle.IsChecked == true);
        controls.Children.Add(toggle);
        controls.Children.Add(ModuleUI.ActionButton("模拟唤醒", context.Resume));
        if (module is IModuleActionProvider) controls.Children.Add(context.CreateActionButton());
        if (module is IModuleWithPendingWork work)
            controls.Children.Add(ModuleUI.ActionButton("检查未完成工作", () => context.Notify(work.PendingWorkWarning ?? "无未完成工作")));
        return ShowCard;
    }

    private static FrameworkElement CheckView(FrameworkElement view) => view is { Parent: null } and not Window ?
        view : throw new InvalidDataException("Create a fresh WPF element for each view.");
}

internal sealed class PreviewContext(INotchModule module, string title, string icon, Dictionary<string, string> values,
    Dictionary<string, string[]> lists)
    : IModuleContext, IModulePresentation, ICompactNoticeDelivery, ICompactIndicatorHost, IModuleSettingsHost,
      IModuleActivity, IModuleInteraction, ISystemNotificationHost, IModuleListStorage, IDisposable
{
    // Inspect the exact space, side and ticket measured by the renderer, including in dev mode.
    private sealed class PreviewLayout(IModuleLayoutProvider provider, PreviewContext context) : IModuleLayoutProvider
    {
        public FrameworkElement CreateView(IModuleContext owner) => provider.CreateView(owner);
        public void LayoutDidChange(ModuleAllocation allocation) => provider.LayoutDidChange(allocation);
        public ModuleSize IdealSize(ModuleSpace space)
        {
            var size = provider.IdealSize(space);
            var invalid = size.InvalidFields;
            if (invalid.Count > 0)
            {
                string fields = string.Join("、", invalid.Select(field => $"{space.Surface}.{field}"));
                string warning = $"{fields} 需要大于零的有限值，已采用默认尺寸。";
                if (context.Message.Text != warning) Console.WriteLine(warning);
                context.Notify(warning);
            }
            return size.Validated;
        }
    }

    private PreviewLayout? layout;
    internal IModuleLayoutProvider? Layout => instance is IModuleLayoutProvider provider
        ? layout ??= new PreviewLayout(provider, this) : null;

    private readonly NoticeQueue queue = new();
    private readonly DispatcherTimer alarm = new(DispatcherPriority.Background);
    private NoticeLine? line;
    public ICompactNoticeTicket? Post(CompactNotice notice) =>
        Current && instance is ICompactNoticeProvider ? queue.Post(notice, title) : null;

    public ICompactNoticeTicket? Post(CompactNotice notice, NoticeKind kind) =>
        Current && instance is ICompactNoticeProvider ? queue.Post(notice, title, kind) : null;

    // A result uses the strip below the title. Progress fits in the space beside the page controls.
    private static Size NoticeSpace(NoticeQueue.Item item, bool header) =>
        header ? new Size(item.Kind == NoticeKind.Result ? 356 : 120, 21) : new Size(276, 21);

    internal void CheckNotices()
    {
        int count = 0;
        while (queue.Current is { } item)
        {
            foreach (bool reduced in new[] { false, true })
            foreach (bool header in new[] { false, true })
            {
                var space = NoticeSpace(item, header);
                var sample = new NoticeLine(item, Layout, title,
                    header ? ModuleSurface.Title : ModuleSurface.Notice, space, new DpiScale(1, 1), reduced);
                if (sample.Duration < item.MinimumDuration || sample.Layout.Size.Width > space.Width ||
                    sample.Layout.Size.Height > space.Height ||
                    (sample.Layout.Left != null) != (item.Notice.Left != null) ||
                    (sample.Layout.Right != null) != (item.Notice.Right != null))
                    throw new InvalidDataException("请检查紧凑通知尺寸。");
                sample.Layout.Deliver(Layout);
                sample.Show(sample.Duration);
                sample.Stop();
            }
            queue.Consume(item.Id);
            count++;
        }
        if (count > 0) Console.WriteLine($"PASS compactNotices · {count} · 连续、标题与减弱动态效果");
    }

    internal void AttachNotifications(StackPanel content)
    {
        var header = new CheckBox { Content = "模拟标题", Foreground = Brushes.White };
        var reduced = new CheckBox { Content = "减弱动态效果", IsChecked = !SystemParameters.ClientAreaAnimation,
            Foreground = Brushes.White, Margin = new Thickness(20, 0, 0, 0) };
        var options = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 12) };
        options.Children.Add(header);
        options.Children.Add(reduced);
        content.Children.Add(options);
        var row = new Border { Height = 32, Margin = new Thickness(0, 0, 0, 8), Visibility = Visibility.Collapsed };
        content.Children.Add(row);
        bool pending = false;
        void Present(bool reflow)
        {
            alarm.Stop();
            if (!Current || queue.Current is not { } item)
            {
                line?.Stop();
                line = null;
                row.Child = null;
                row.Visibility = Visibility.Collapsed;
                return;
            }
            if (reflow || line?.Id != item.Id || !line.Update(item.Notice))
            {
                line?.Stop();
                bool titleArea = header.IsChecked == true;
                var provider = Layout;
                line = new NoticeLine(item, provider, title, titleArea ? ModuleSurface.Title : ModuleSurface.Notice,
                    NoticeSpace(item, titleArea), VisualTreeHelper.GetDpi(content), reduced.IsChecked == true,
                    queue.Elapsed, line?.State);
                row.Child = line.Body;
                row.Height = Math.Max(32, line.Body.Height + 10);
                row.Visibility = Visibility.Visible;
                line.Layout.Deliver(provider);
            }
            queue.Readable(item.Id, line.Duration);
            long? next = line.Show(queue.Elapsed);
            long delay = Math.Min(queue.Remaining ?? 3000, next - queue.Elapsed ?? long.MaxValue);
            alarm.Interval = TimeSpan.FromMilliseconds(Math.Max(1, delay));
            alarm.Start();
        }
        void Render()
        {
            if (pending || !Current) return;
            pending = true;
            content.Dispatcher.InvokeAsync(() => { pending = false; Present(false); }, DispatcherPriority.Render);
        }
        queue.Changed += Render;
        header.Click += (_, _) => Present(true);
        reduced.Click += (_, _) => Present(true);
        alarm.Tick += (_, _) => { alarm.Stop(); queue.Tick(); Render(); };
        row.MouseLeftButtonUp += (_, _) => { if (line != null) queue.Consume(line.Id); };
        if (queue.Current != null) Render();
    }
    private INotchModule? instance = module;
    private ContextMenu? menu;
    private bool handlingActions;
    private bool visible;
    private bool Current => instance != null && Message.Dispatcher.CheckAccess();
    private readonly IndicatorState indicator = new();
    private Action? refreshIndicator;
    public TextBlock Message { get; } = ModuleUI.Status("临时设置会在关闭后清除。");
    public bool IsVisible => Current && visible;
    public event Action<bool>? VisibilityChanged;
    public event Action? Resumed;

    // Resolve the ID again on selection, but only within the activation that built the menu.
    private IReadOnlyList<ModuleAction>? Actions(bool required = false)
    {
        if (!Current || handlingActions) return null;
        handlingActions = true;
        try
        {
            IReadOnlyList<ModuleAction> items = instance is IModuleActionProvider provider
                ? ModuleAction.AvailableFrom(provider) : [];
            return Current ? items : null;
        }
        catch (Exception) when (!required) { Notify("无法读取快捷操作，请检查 ModuleActions。"); return null; }
        finally { handlingActions = false; }
    }

    internal void RunAction(string id, bool required = false)
    {
        if (Actions(required) is not { } items) return;
        handlingActions = true;
        try
        {
            var entry = items.FirstOrDefault(a => a.Id == id);
            if (entry != null) entry.Invoke();
            else if (required)
                throw new InvalidDataException($"找不到操作 {id}。当前可选操作为 {(items.Count == 0 ? "空" : string.Join("、", items.Select(a => a.Id)))}。");
            else Notify("此操作已不可用。");
        }
        catch (Exception) when (!required) { Notify("快捷操作未能完成，请检查操作回调。"); }
        finally { handlingActions = false; }
    }

    internal Button CreateActionButton()
    {
        Button button = null!;
        button = ModuleUI.ActionButton("快捷操作", () =>
        {
            if (Actions() is not { } items) return;
            if (items.Count == 0) { Notify("当前没有可用的快捷操作。"); return; }
            menu = button.ContextMenu = new ContextMenu();
            foreach (var entry in items)
            {
                string id = entry.Id;
                var item = new MenuItem { Header = entry.Title.Replace("_", "__") };
                item.Click += (_, _) => RunAction(id);
                menu.Items.Add(item);
            }
            menu.Closed += (sender, _) =>
            {
                if (ReferenceEquals(sender, menu)) menu = button.ContextMenu = null;
            };
            menu.IsOpen = true;
        });
        return button;
    }

    public string? Read(string key) => Current ? values.GetValueOrDefault(key) : null;
    public bool Write(string key, string? value)
    {
        if (!Current || string.IsNullOrWhiteSpace(key) || key.Length > 64 || value?.Length > 4096) return false;
        if (value == null) values.Remove(key);
        else
        {
            if (values.Count >= 32 && !values.ContainsKey(key)) return false;
            values[key] = value;
        }
        return true;
    }

    public void Notify(string message)
    {
        if (Current && !string.IsNullOrWhiteSpace(message)) Message.Text = message;
    }

    public void SetCompactText(string? text)
    {
        if (Current) indicator.SetText(text);
    }

    public void SetCompactIndicator(CompactIndicator? status)
    {
        if (Current) indicator.Set(status);
    }

    public void InvalidateCompactLayout()
    {
        if (Current) indicator.Changed?.Invoke();
    }

    public long Milliseconds => Environment.TickCount64;
    public bool ReduceMotion => !SystemParameters.ClientAreaAnimation;
    public event Action? Returning;
    public event Action? SettingsChanged;
    internal Action? Rebuild { private get; set; }
    private ModuleDraft? draft;
    private int generation;
    private bool queued;

    internal FrameworkElement EditSettings(IDraftSettingsModule form)
    {
        var panel = new StackPanel();
        var content = new Border();
        var save = new Button { Content = "保存" };
        var cancel = new Button { Content = "取消" };
        var reset = new Button { Content = "恢复默认设置" };
        void Draw(bool defaults)
        {
            draft?.Dispose();
            save.IsEnabled = true;
            draft = new ModuleDraft(() => values, Notify, valid => save.IsEnabled = valid, defaults);
            content.Child = form.CreateSettingsView(draft);
        }
        save.Click += (_, _) =>
        {
            if (draft?.CanSave != true || !Current) return;
            var next = draft.Merged();
            if (next.Count > 32) return;
            values.Clear();
            foreach (var item in next) values.Add(item.Key, item.Value);
            SettingsChanged?.Invoke();
            Draw(false);
            RefreshCard();
        };
        cancel.Click += (_, _) => Draw(false);
        reset.Click += (_, _) => Draw(true);
        panel.Children.Add(content);
        panel.Children.Add(PanelUi.Inline(reset, cancel, save));
        Draw(false);
        return panel;
    }

    public void SetCompactPriority(CompactPriority priority)
    {
        if (Current) Notify($"自动显示优先级 · {priority}");
    }

    public bool PostSystemNotification(string message)
    {
        if (!Current || instance?.GetType().GetCustomAttribute<SystemNotificationAttribute>() == null ||
            string.IsNullOrWhiteSpace(message) || message.Length > 255) return false;
        Notify("模拟系统通知 · " + message);
        return true;
    }

    public void RefreshCard()
    {
        if (queued || !IsVisible) return;
        queued = true;
        Message.Dispatcher.InvokeAsync(() =>
        {
            queued = false;
            if (!IsVisible) return;
            generation++;
            Rebuild?.Invoke();
            refreshIndicator?.Invoke();
        }, DispatcherPriority.Render);
    }

    public bool ShowMenu(ContextMenu value)
    {
        if (!IsVisible || value == null || value.IsOpen || !value.HasItems) return false;
        menu = value;
        value.IsOpen = true;
        return true;
    }

    public bool RunModal(Action action)
    {
        if (!Current || !IsVisible && !handlingActions) return false;
        action();
        return true;
    }

    public void Alert(string message) => Notify(message);
    public IReadOnlyList<string> ReadList(string key) =>
        Current && lists.TryGetValue(key, out var saved) ? Array.AsReadOnly(saved) : [];

    public bool WriteList(string key, IReadOnlyList<string> items)
    {
        if (!Current || ModuleListInput.Snapshot(key, items) is not { } snapshot) return false;
        if (snapshot.Length == 0) lists.Remove(key);
        else if (lists.Count >= IModuleListStorage.MaxLists && !lists.ContainsKey(key)) return false;
        else lists[key] = snapshot;
        return true;
    }

    private enum IndicatorPosition { Single, Left, Right }

    internal FrameworkElement IndicatorPreview(bool test)
    {
        var side = new ComboBox { ItemsSource = new[] { "单个", "并排左侧", "并排右侧" }, SelectedIndex = 0, MinWidth = 96 };
        var dimensions = ModuleUI.Status("");
        var header = PanelUi.Inline(ModuleUI.Status("紧凑指示   "), side, dimensions);
        var frame = new Border
        {
            Background = Brushes.Black, CornerRadius = new CornerRadius(0, 0, 15, 15),
            Height = IndicatorLine.Height, HorizontalAlignment = HorizontalAlignment.Center
        };
        var backdrop = PanelUi.Block(PanelUi.Row, 9, frame);
        backdrop.Padding = new Thickness(0, 0, 0, 9);
        backdrop.Margin = new Thickness(0, 6, 0, 14);
        var strip = new IndicatorStrip(IndicatorLine.Height);
        frame.Child = strip;
        var slot = new Border();
        var companion = new Border { Child = IndicatorLine.Label(88, "常用入口", "\uE734") };
        IndicatorLine? sample = null;
        var bounds = new Size(IndicatorLine.MaxWidth, IndicatorLine.Height);
        ModuleCompactLayout? layout = null;
        IndicatorPosition? mode = null;
        int drawn = -1;
        double Draw(IndicatorPosition position)
        {
            bool paired = position != IndicatorPosition.Single, right = position == IndicatorPosition.Right;
            if (sample == null || drawn != generation || mode != position && instance is ICompactViewProvider)
            {
                drawn = generation;
                var custom = (instance as ICompactViewProvider)?.CreateCompactView(paired);
                sample = new IndicatorLine(title, icon, VisualTreeHelper.GetDpi(frame), Layout, () => indicator.Value, custom);
                slot.Child = sample.Body;
            }
            if (mode != position)
            {
                mode = position;
                double inset = IndicatorLine.Inset(paired);
                slot.Padding = companion.Padding = new Thickness(inset, 0, inset, 0);
                strip.SetItems(right ? companion : slot, right ? slot : paired ? companion : null);
            }
            layout = IndicatorLine.Arrange(bounds, right ? null : sample, right ? sample : null, paired, layout);
            strip.Resize(layout, bounds.Width);
            var size = (right ? layout.Right : layout.Left)!.Value;
            dimensions.Text = $"   {size.Width:0.#} × {size.Height:0.#} DIP";
            return size.Width;
        }

        bool pending = false;
        refreshIndicator = () =>
        {
            if (!IsVisible) return;
            if (test && mode == null)
                Console.WriteLine($"PASS indicator · single {Draw(IndicatorPosition.Single)} · left {Draw(IndicatorPosition.Left)} · right {Draw(IndicatorPosition.Right)}");
            Draw((IndicatorPosition)side.SelectedIndex);
        };
        indicator.Changed = () =>
        {
            if (pending || !IsVisible || sample?.Measuring == true) return;
            pending = true;
            frame.Dispatcher.InvokeAsync(() => { pending = false; refreshIndicator?.Invoke(); }, DispatcherPriority.Render);
        };
        side.SelectionChanged += (_, _) => InvalidateCompactLayout();
        return PanelUi.Stack(header, backdrop);
    }

    public bool RequestReveal()
    {
        Notify(IsVisible ? "已收到显示请求" : "已忽略隐藏期间的显示请求");
        return IsVisible;
    }

    internal Expander? Settings { private get; set; }
    public bool RequestSettings()
    {
        if (!IsVisible || Settings == null) return false;
        Settings.IsExpanded = true;
        Settings.BringIntoView();
        return true;
    }

    internal void Present(bool shown)
    {
        if (shown == visible) return;
        visible = shown;
        VisibilityChanged?.Invoke(shown);
        if (shown) refreshIndicator?.Invoke();
    }
    internal void Resume()
    {
        Returning?.Invoke();
        Resumed?.Invoke();
    }
    public void Dispose()
    {
        var previous = instance;
        instance = null;
        Settings = null;
        draft?.Dispose();
        Rebuild = null;
        Returning = null;
        SettingsChanged = null;
        indicator.Changed = refreshIndicator = null;
        layout = null;
        alarm.Stop();
        line?.Stop();
        queue.Clear();
        if (menu != null) menu.IsOpen = false;
        try { Present(false); }
        finally
        {
            VisibilityChanged = null;
            Resumed = null;
            previous?.Deactivate();
        }
    }
}

internal sealed class PreviewSizes
{
    internal readonly StackPanel Controls = new() { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 12) };
    private readonly ComboBox sizes = new() { ItemsSource = new[] { "标准", "适中", "宽敞" }, SelectedIndex = 0, MinWidth = 84 };
    private readonly TextBlock label = ModuleUI.Status("");
    private readonly Border body;
    private readonly IModuleLayoutProvider provider;

    public PreviewSizes(IModuleLayoutProvider provider, Border body)
    {
        this.provider = provider;
        this.body = body;
        Controls.Children.Add(ModuleUI.Status("宽度上限   "));
        Controls.Children.Add(sizes);
        Controls.Children.Add(label);
        sizes.SelectionChanged += (_, _) => Apply(false);
    }

    private double Reflow(PageMeasurement page)
    {
        const double inset = 2 * PageMeasurement.CardInset;
        var space = new ModuleSpace(ModuleSurface.Card, new Size(page.ContentLimit, 460),
            new Size(page.ContentLimit + inset, 510));
        var ideal = provider.IdealSize(space);
        var width = page.ContentWidth(ideal.Width ?? 0);
        var height = Math.Min(460, ideal.Height ?? 0);
        body.Width = width + inset;
        body.MinHeight = height + inset;
        provider.LayoutDidChange(new(space, new Size(width, height)));
        body.Measure(new Size(body.Width, double.PositiveInfinity));
        var measured = body.DesiredSize.Height - inset;
        if (measured > height) provider.LayoutDidChange(new(space, new Size(width, measured)));
        label.Text = $"   {width} DIP";
        return width;
    }

    internal void Apply(bool test)
    {
        if (test)
        {
            PageMeasurement[] pages = [new(PanelWidth.Standard), new(PanelWidth.Medium),
                new(PanelWidth.Wide), new(PanelWidth.Wide, 420)];
            Console.WriteLine($"PASS moduleLayout · {string.Join(" / ", pages.Select(Reflow))}");
            foreach (var surface in new[] { ModuleSurface.Notice, ModuleSurface.Title })
            foreach (var side in new[] { ModuleSide.Left, ModuleSide.Right })
                provider.IdealSize(new(surface, new Size(120, 22), Side: side, NoticeId: Guid.NewGuid()));
        }
        Reflow(new((PanelWidth)sizes.SelectedIndex));
    }
}
