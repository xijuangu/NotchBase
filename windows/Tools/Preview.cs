global using System.IO;
using System.Reflection;
using System.Runtime.Loader;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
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
                throw new InvalidDataException($"请在 module.json 填写 minimumHostVersion 2.5.0 和 capabilities {features}，与 Module.cs 的接口保持一致。");
            }
            bool tested = false;
            int status = Run(app, type, package.Info.Title, args.Skip(3), args[1] == "test" ? () => tested = true : null);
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

    private static int Run(Application app, Type type, string title, IEnumerable<string> requested, Action? completeTest)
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
            Title = title + " · 独立预览", Width = 434, SizeToContent = SizeToContent.Height,
            MaxHeight = SystemParameters.WorkArea.Height * .9, WindowStartupLocation = WindowStartupLocation.CenterScreen,
            Background = Brushes.Black, Foreground = Brushes.White, ShowActivated = !test, ShowInTaskbar = !test,
            Content = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }
        };
        // Only saved options survive a restart within this preview process.
        var values = new Dictionary<string, string>();
        PreviewContext? active = null;
        Action<bool>? showCard = null;
        void Start(IEnumerable<string> actions)
        {
            var module = (INotchModule)Activator.CreateInstance(type)!;
            active = new PreviewContext(module, title, values);
            module.Activate(active);
            foreach (var encoded in actions)
            {
                string id = System.Text.Encoding.UTF8.GetString(Convert.FromBase64String(encoded));
                active.RunAction(id, required: true);
                Console.WriteLine($"PASS action {id}");
            }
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
        try
        {
            Start(requested);
            return app.Run(window);
        }
        finally { Stop(); }
    }

    private static Action<bool> BuildViews(StackPanel content, INotchModule module, PreviewContext context, bool test)
    {
        var indicator = new DockPanel { Margin = new Thickness(0, 0, 0, 14) };
        indicator.Children.Add(ModuleUI.Status("紧凑指示"));
        context.Compact.HorizontalAlignment = HorizontalAlignment.Right;
        indicator.Children.Add(context.Compact);
        content.Children.Add(indicator);
        var body = new Border
        {
            Background = new SolidColorBrush(Color.FromRgb(24, 24, 24)),
            Padding = new Thickness(14), CornerRadius = new CornerRadius(14)
        };
        if (module is IFileDropReceiver or ITextDropReceiver)
            ModuleDrop.Attach(body, () => context.IsVisible ? module : null, context.Notify);
        content.Children.Add(body);
        var controls = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 14, 0, 14) };
        content.Children.Add(controls);
        if (module is IConfigurableModule configurable)
        {
            content.Children.Add(new Expander
            {
                Header = "模块设置", IsExpanded = test, Padding = new Thickness(12),
                Content = CheckView(configurable.CreateSettingsView(context)),
                Background = Brushes.WhiteSmoke, Foreground = Brushes.Black
            });
        }
        content.Children.Add(context.Message);
        void ShowCard(bool show)
        {
            if (!show) context.Present(false);
            body.Child = show ? CheckView(module.CreateView(context)) : null;
            body.Visibility = indicator.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
            if (show) context.Present(true);
        }
        var toggle = new CheckBox { Content = "显示卡片", IsChecked = true, Foreground = Brushes.White,
            VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 16, 0) };
        toggle.Click += (_, _) => ShowCard(toggle.IsChecked == true);
        controls.Children.Add(toggle);
        controls.Children.Add(ModuleUI.ActionButton("模拟唤醒", context.Resume));
        if (module is IModuleActionProvider) controls.Children.Add(context.CreateActionButton());
        return ShowCard;
    }

    private static FrameworkElement CheckView(FrameworkElement view) => view is { Parent: null } and not Window ?
        view : throw new InvalidDataException("Create a fresh WPF element for each view.");
}

internal sealed class PreviewContext(INotchModule module, string title, Dictionary<string, string> values)
    : IModuleContext, IModulePresentation, IDisposable
{
    private INotchModule? instance = module;
    private ContextMenu? menu;
    private bool handlingActions;
    private bool visible;
    private bool Current => instance != null && Compact.Dispatcher.CheckAccess();
    public TextBlock Compact { get; } = ModuleUI.Status(title);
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
        if (Current) Compact.Text = PluginFile.CompactLabel(text) ?? title;
    }

    public bool RequestReveal()
    {
        Notify(IsVisible ? "已收到显示请求" : "已忽略隐藏期间的显示请求");
        return IsVisible;
    }

    internal void Present(bool shown)
    {
        if (shown == visible) return;
        visible = shown;
        VisibilityChanged?.Invoke(shown);
    }
    internal void Resume() => Resumed?.Invoke();
    public void Dispose()
    {
        var previous = instance;
        instance = null;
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
