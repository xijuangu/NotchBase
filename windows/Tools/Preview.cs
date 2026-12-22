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
            var module = (INotchModule)Activator.CreateInstance(type)!;
            var context = new PreviewContext(package.Info.Title);
            bool tested = false;
            int status;
            try
            {
                module.Activate(context);
                foreach (var encoded in args.Skip(3))
                {
                    string id = System.Text.Encoding.UTF8.GetString(Convert.FromBase64String(encoded));
                    RunAction(module, id);
                    Console.WriteLine($"PASS action {id}");
                }
                var window = CreateWindow(module, context, package.Info.Title, args[1] == "test" ? () => tested = true : null);
                status = app.Run(window);
                context.Present(false);
            }
            finally
            {
                context.Dispose();
                module.Deactivate();
            }
            // A module may terminate the process with code zero before these checks run.
            if (tested && status == 0) File.WriteAllText(Path.ChangeExtension(packagePath, ".tested"), "");
            return status;
        }
        catch (Exception error)
        {
            Console.Error.WriteLine($"Module preview failed. {error.GetBaseException().Message}");
            return 1;
        }
    }

    private static void RunAction(INotchModule module, string id)
    {
        IReadOnlyList<ModuleAction> items = module is IModuleActionProvider provider
            ? ModuleAction.AvailableFrom(provider) : [];
        var entry = items.FirstOrDefault(a => a.Id == id);
        if (entry == null)
            throw new InvalidDataException($"找不到操作 {id}。当前可选操作为 {(items.Count == 0 ? "空" : string.Join("、", items.Select(a => a.Id)))}。");
        entry.Invoke();
    }

    private static Window CreateWindow(INotchModule module, PreviewContext context, string title, Action? completeTest)
    {
        bool test = completeTest != null;
        var content = new StackPanel { Margin = new Thickness(18) };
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
        var window = new Window
        {
            Title = title + " · 独立预览", Width = 434, SizeToContent = SizeToContent.Height,
            MaxHeight = SystemParameters.WorkArea.Height * .9, WindowStartupLocation = WindowStartupLocation.CenterScreen,
            Background = Brushes.Black, Foreground = Brushes.White, ShowActivated = !test, ShowInTaskbar = !test,
            Content = new ScrollViewer { Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }
        };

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
        if (module is IModuleActionProvider provider)
        {
            controls.Children.Add(ModuleUI.ActionButton("快捷操作", () =>
            {
                var menu = new ContextMenu();
                foreach (var entry in ModuleAction.AvailableFrom(provider))
                {
                    var item = new MenuItem { Header = entry.Title };
                    item.Click += (_, _) => RunAction(module, entry.Id);
                    menu.Items.Add(item);
                }
                if (menu.HasItems) menu.IsOpen = true;
                else context.Notify("当前没有可用的快捷操作。");
            }));
        }
        window.Loaded += (_, _) => ShowCard(true);
        if (completeTest != null) window.ContentRendered += (_, _) =>
        {
            ShowCard(false);
            context.Resume();
            ShowCard(true);
            window.UpdateLayout();
            completeTest();
            window.Close();
        };
        return window;
    }

    private static FrameworkElement CheckView(FrameworkElement view) => view is { Parent: null } and not Window ?
        view : throw new InvalidDataException("Create a fresh WPF element for each view.");
}

internal sealed class PreviewContext(string title) : IModuleContext, IModulePresentation, IDisposable
{
    private readonly Dictionary<string, string> values = [];
    private bool open = true;
    private bool visible;
    private bool Current => open && Compact.Dispatcher.CheckAccess();
    public TextBlock Compact { get; } = ModuleUI.Status(title);
    public TextBlock Message { get; } = ModuleUI.Status("临时设置会在关闭后清除。");
    public bool IsVisible => Current && visible;
    public event Action<bool>? VisibilityChanged;
    public event Action? Resumed;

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
    public void Dispose() { open = false; values.Clear(); VisibilityChanged = null; Resumed = null; }
}
