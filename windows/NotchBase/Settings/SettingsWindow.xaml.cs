using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using NotchBase.Core;
using RectPx = System.Drawing.Rectangle;
using static NotchBase.Desktop.SettingsUi;

namespace NotchBase.Desktop;

public sealed partial class SettingsWindow : Window
{
    private readonly ISettingsHost host;
    private readonly Dictionary<string, FrameworkElement> focusTargets = [];
    private Workspace Model => host.Workspace;
    private Preferences Options => Model.Settings;
    private int section;
    internal bool RecordingShortcut { get; private set; }
    private string OpenHint => Options.Hover
        ? "鼠标移到屏幕顶部中央即可展开面板。"
        : Options.Island ? "点击屏幕顶部的灵动岛展开面板。"
                         : "可点击任务栏通知区域的 NotchBase 图标展开面板。";
    private readonly string[] titles = ["模块与页面", "面板与交互", "通用"];
    private const string Repository = "https://github.com/xijuangu/NotchBase";
    private string previewTrigger = "PreviewPanel";

    internal RectPx? PreviewButton
    {
        get
        {
            if (!focusTargets.TryGetValue(previewTrigger, out var button) && !focusTargets.TryGetValue("PreviewPanel", out button))
                return null;
            if (PresentationSource.FromVisual(button) == null) return null;
            var start = button.PointToScreen(new Point());
            var end = button.PointToScreen(new Point(button.ActualWidth, button.ActualHeight));
            return RectPx.FromLTRB((int)Math.Floor(start.X), (int)Math.Floor(start.Y),
                (int)Math.Ceiling(end.X), (int)Math.Ceiling(end.Y));
        }
    }

    public SettingsWindow(ISettingsHost host)
    {
        this.host = host;
        InitializeComponent();
        var area = SystemParameters.WorkArea;
        Width = Math.Max(MinWidth, Math.Min(Width, area.Width - 24));
        Height = Math.Max(MinHeight, Math.Min(Height, area.Height - 24));
        var assembly = typeof(SettingsWindow).Assembly.GetName();
        VersionLabel.Text = $"v{assembly.Version?.ToString(3)}";
        var icon = new Uri($"pack://application:,,,/{assembly.Name};component/Assets/NotchBase.ico");
        BrandIcon.Source = BitmapDecoder.Create(icon, BitmapCreateOptions.None, BitmapCacheOption.OnLoad)
            .Frames.OrderByDescending(frame => frame.PixelWidth).First();
        Icon = BrandIcon.Source;

        string[] symbols = ["\uECA5", "\uE7F4", "\uE713"];
        for (int i = 0; i < titles.Length; i++)
        {
            int index = i;
            var link = ButtonFor(titles[i], () => SelectSection(index), symbols[i], "Nav");
            AutomationProperties.SetAcceleratorKey(link, $"Ctrl+{i + 1}");
            Navigation.Children.Add(link);
        }
        ExitButton.Click += (_, _) => host.Quit();
        PreviewKeyDown += KeyPressed;
        IsVisibleChanged += (_, _) =>
        {
            if (IsVisible && Body.Children.Count == 0) Refresh();
            else if (!IsVisible && host.PreviewPage != null) host.EndPreview();
        };
        Closed += (_, _) => { if (host.PreviewPage != null) host.EndPreview(); };
        PreviewDragEnter += DragUpdate;
        PreviewDragOver += DragUpdate;
        PreviewDragLeave += (_, _) => DropTarget.Visibility = Visibility.Collapsed;
        PreviewDrop += ImportDrop;
        SectionTitle.Text = titles[0];
        ((Button)Navigation.Children[0]).Tag = "current";
    }

    private void KeyPressed(object sender, KeyEventArgs e)
    {
        if (Keyboard.Modifiers == ModifierKeys.Control)
        {
            switch (e.Key)
            {
                case Key.D1: case Key.D2: case Key.D3: SelectSection(e.Key - Key.D1); break;
                case Key.K: host.OpenActions(); break;
                case Key.O: host.ImportModule(null); break;
                case Key.Q: host.Quit(); break;
                default: return;
            }
        }
        else if (e.Key == Key.Escape && Keyboard.Modifiers == ModifierKeys.None)
        {
            if (Keyboard.FocusedElement is ComboBox { IsDropDownOpen: true } or ComboBoxItem or MenuItem) return;
            if (host.PreviewPage != null) EndPreview();
            else Close();
        }
        else return;
        e.Handled = true;
    }

    private void SelectSection(int index)
    {
        section = index;
        SectionTitle.Text = titles[index];
        for (int i = 0; i < Navigation.Children.Count; ++i)
            ((Button)Navigation.Children[i]).Tag = section == i ? "current" : null;
        Refresh();
        Scroller.ScrollToTop();
    }

    private void Identify(FrameworkElement control, string id)
    {
        AutomationProperties.SetAutomationId(control, id);
        focusTargets[id] = control;
    }

    public void Refresh()
    {
        // The page buttons and switches are rebuilt after a change. Keep Tab and Space on the same control.
        string? focus = FocusManager.GetFocusedElement(this) is FrameworkElement current
            ? AutomationProperties.GetAutomationId(current) : null;
        focusTargets.Clear();
        Commands.Children.Clear();
        var shortcuts = ButtonFor("快捷操作", host.OpenActions, "\uE945");
        shortcuts.IsEnabled = Model.Modules.Any(m => m.Active);
        shortcuts.ToolTip = "快捷操作 (Ctrl+K)";
        Commands.Children.Add(shortcuts);
        bool previewing = host.PreviewPage != null;
        var preview = ButtonFor(previewing ? "结束预览" : "预览面板", () =>
        {
            if (host.PreviewPage != null) EndPreview();
            else Preview(Options.RememberPage ? Options.LastPage : 0);
        }, previewing ? "\uE70E" : "\uE8A7");
        preview.Margin = Gap;
        Identify(preview, "PreviewPanel");
        Commands.Children.Add(preview);

        AllowDrop = section == 0;
        Body.Children.Clear();
        switch (section)
        {
            case 0: Modules(); break;
            case 1: Interaction(); break;
            case 2: General(); break;
        }
        if (focus != null && focusTargets.TryGetValue(focus, out var next) && next.IsEnabled)
            FocusManager.SetFocusedElement(this, next);
    }

    private void Commit()
    {
        host.Commit();
        Refresh();
    }

    public void Configure(string id)
    {
        if (Model.Find(id) is { Removed: false }) host.Configure(id);
    }

    private void Preview(int page, string trigger = "PreviewPanel")
    {
        previewTrigger = trigger;
        if (host.PreviewPage == page) host.EndPreview();
        else host.TogglePreview(page);
        Refresh();
    }

    private void EndPreview()
    {
        host.EndPreview();
        Refresh();
    }

    private bool CanImport(DragEventArgs e)
    {
        if (section != 0 || !e.AllowedEffects.HasFlag(DragDropEffects.Copy)) return false;
        try { return e.Data.GetDataPresent(DataFormats.FileDrop, false); }
        catch (Exception ex) when (ex is System.Runtime.InteropServices.ExternalException or InvalidOperationException)
        { return false; }
    }

    private void DragUpdate(object sender, DragEventArgs e)
    {
        bool accept = CanImport(e);
        DropTarget.Visibility = accept ? Visibility.Visible : Visibility.Collapsed;
        e.Effects = accept ? DragDropEffects.Copy : DragDropEffects.None;
        e.Handled = true;
    }

    private void ImportDrop(object sender, DragEventArgs e)
    {
        DropTarget.Visibility = Visibility.Collapsed;
        e.Effects = DragDropEffects.None;
        e.Handled = true;
        if (!CanImport(e)) return;
        try
        {
            string path = DropFiles.Read(e.Data);
            e.Effects = DragDropEffects.Copy;
            Dispatcher.InvokeAsync(() => host.ImportModule(path));
        }
        catch (InvalidDataException)
        {
            Dispatcher.InvokeAsync(() =>
                host.Alert(ModuleFiles.Help));
        }
    }

    private void Interaction()
    {
        var screens = new List<(string Key, string Text)> { ("pointer", "跟随鼠标"), ("primary", "主显示器") };
        screens.AddRange(host.Displays.Select(display => (display.Key, display.Value)));
        if (!screens.Any(s => s.Key == Options.Display)) screens.Add((Options.Display, "已断开的显示器"));

        Body.Children.Add(Heading("面板位置"));
        var island = Switch("常驻灵动岛", Options.Island, value =>
        {
            Options.Island = value;
            if (!host.Commit()) Options.Island = !value;
            Refresh();
        });
        Identify(island, "Island");
        var position = new List<FrameworkElement>
        {
            Pair(Caption("常驻灵动岛", "面板收起后，在屏幕顶部显示模块摘要。"), island)
        };
        if (Options.Island)
        {
            position.Add(IslandModules());
            position.Add(IslandOpacity());
        }
        position.Add(Pair(Label("显示器"), Choice("显示器", Options.Display, screens,
            v => { Options.Display = v; host.Commit(); }, 220)));
        Body.Children.Add(Group(position));

        var hover = Switch("悬停展开", Options.Hover, v => { Options.Hover = v; Commit(); });
        Identify(hover, "Hover");
        var controls = new List<FrameworkElement>
        {
            Pair(Caption("悬停展开", Options.Island && !Options.Hover
                ? "点击摘要可查看对应模块。悬停时灵动岛完全不透明。" : OpenHint), hover)
        };
        if (Options.Hover)
            controls.Add(Delay("展开延迟", Options.OpenDelay, [0, 100, 180, 300, 500, 750, 1000], v => Options.OpenDelay = v));
        controls.Add(Delay("收起延迟", Options.CloseDelay, [100, 250, 500, 750, 1000, 1500, 2000], v => Options.CloseDelay = v));
        controls.Add(Pair(Label("减少动态效果"), Switch("减少动态效果", Options.ReduceMotion, v =>
        {
            Options.ReduceMotion = v;
            host.Commit();
        })));
        Body.Children.Add(Heading("鼠标与动画"));
        Body.Children.Add(Group(controls));
        Body.Children.Add(Label("点击图钉可固定面板。再次点击图钉或收起面板即可取消固定。", 13, "Muted"));
    }

    private FrameworkElement IslandModules()
    {
        var saved = Options.IslandModules;
        string first = saved.ElementAtOrDefault(0) ?? "";
        string second = saved.ElementAtOrDefault(1) ?? "";
        var active = Model.Modules.Where(module => module.Active).OrderBy(module => module.Page)
            .Select(module => (module.Id, Model.Info(module.Id).Title)).ToList();

        void Apply(string left, string right)
        {
            Options.IslandModules = left == "" ? [] : right == "" ? [left] : [left, right];
            if (!host.Commit()) Options.IslandModules = saved;
            Refresh();
        }

        ComboBox Picker(string selected, bool primary)
        {
            var choices = new List<(string Id, string Title)> { ("", primary ? "自动" : "仅显示第一项") };
            choices.AddRange(active.Where(item => primary || item.Id != first));
            if (selected != "" && !Model.Active(selected))
            {
                var state = Model.Find(selected) is { } module
                    ? (module.Removed ? "已移除" : "已停用") + " · " + Model.Info(selected).Title
                    : "暂不可用";
                choices.Add((selected, state));
            }

            var picker = Choice(primary ? "常驻灵动岛第一个模块" : "常驻灵动岛第二个模块", selected, choices, id =>
            {
                // Picking the right module on the left swaps their order.
                if (primary) Apply(id, id == second ? first : second);
                else Apply(first, id);
            }, first == "" ? 220 : 134);
            Identify(picker, primary ? "IslandModule1" : "IslandModule2");
            picker.ToolTip = first == "" ? "计时期间显示倒计时，空闲时显示 CPU 与内存" : picker.SelectedItem;
            return picker;
        }

        var row = Inline(Picker(first, true));
        if (first != "")
        {
            var next = Picker(second, false);
            next.Margin = Gap;
            row.Children.Add(next);
        }
        return Pair(Label("显示的模块"), row);
    }

    private FrameworkElement IslandOpacity()
    {
        int saved = Options.IslandOpacity;
        var value = Label($"{saved}%", 13, "Deep", strong: true);
        value.Width = 50;
        value.TextAlignment = TextAlignment.Right;
        var slider = new Slider
        {
            Minimum = 20, Maximum = 100, Value = saved, Width = 170,
            SmallChange = 5, LargeChange = 10, TickFrequency = 5,
            IsSnapToTickEnabled = true, IsMoveToPointEnabled = true
        };
        Identify(slider, "IslandOpacity");
        slider.SetResourceReference(StyleProperty, "OpacitySlider");
        AutomationProperties.SetName(slider, "常驻灵动岛不透明度");

        // Pointer capture and key repeat can produce many changes per gesture.
        // Update the compact surface in place and save once at the end.
        bool keyHeld = false;
        void SaveValue()
        {
            if (Options.IslandOpacity == saved) return;
            int previous = saved;
            saved = Options.IslandOpacity;
            if (!host.Save()) slider.Value = saved = previous;
        }
        slider.ValueChanged += (_, _) =>
        {
            Options.IslandOpacity = (int)Math.Round(slider.Value);
            value.Text = $"{Options.IslandOpacity}%";
            host.PreviewIslandOpacity();
            if (!slider.IsMouseCaptureWithin && !keyHeld) SaveValue();
        };
        slider.IsMouseCaptureWithinChanged += (_, _) => { if (!slider.IsMouseCaptureWithin) SaveValue(); };
        slider.PreviewKeyDown += (_, _) => keyHeld = true;
        slider.PreviewKeyUp += (_, _) => { keyHeld = false; SaveValue(); };
        slider.LostKeyboardFocus += (_, _) => { keyHeld = false; SaveValue(); };
        slider.Unloaded += (_, _) => SaveValue();
        return Pair(Label("灵动岛不透明度"), Inline(slider, value));
    }

    private FrameworkElement Delay(string title, int current, int[] values, Action<int> save)
    {
        var options = values.Append(current).Distinct().Order().Select(n => (n, n == 0 ? "立即" : $"{n / 1000d:0.###} 秒"));
        return Pair(Label(title), Choice(title, current, options, n => { save(n); host.Commit(); }));
    }

    private void General()
    {
        bool? launch = null;
        host.Guard(() => launch = host.LaunchAtLogin);
        var toggle = Switch("登录时启动", launch == true, v =>
        {
            host.Guard(() => host.LaunchAtLogin = v);
            Refresh();
        });
        toggle.IsEnabled = launch.HasValue;
        Identify(toggle, "LaunchAtLogin");
        Body.Children.Add(Heading("启动与访问"));
        var access = new List<FrameworkElement>
        {
            Pair(Label("登录时启动"), toggle),
            Pair(Caption("快捷操作", "在设置中按 Ctrl+K，或右键点击任务栏通知区域的 NotchBase 图标。"),
                ButtonFor("打开", host.OpenActions, "\uE945"))
        };
        if (host.HasLegacyRecords)
            access.Add(Pair(Caption("旧版暂存", "打开文件夹，查看旧版保存的文字和文件路径。"),
                ButtonFor("打开文件夹", host.ShowLegacyRecords, "\uE8B7", name: "打开旧版暂存文件夹")));
        Body.Children.Add(Group(access));
        Body.Children.Add(Heading("关于"));
        Body.Children.Add(Group([
            Pair(Caption("NotchBase", VersionLabel.Text),
                ButtonFor("查看发布版本", () => Open(Repository + "/releases"), "\uE8A7")),
            Pair(Label("使用与扩展"), Inline(
                ButtonFor("使用指南", () => Open(Repository + "/blob/main/docs/WINDOWS.md"), style: "Quiet"),
                ButtonFor("安装模块", () => Open(Repository + "/blob/main/docs/INSTALL-MODULES.md"), style: "Quiet"),
                ButtonFor("开发模块", () => Open(Repository + "/blob/main/docs/NATIVE-MODULES.md"), style: "Quiet")))
        ]));
    }

    private void Open(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
        catch (System.ComponentModel.Win32Exception)
        {
            MessageBox.Show(this, $"请在浏览器中打开 {url}", "访问 NotchBase", MessageBoxButton.OK);
        }
    }
}
