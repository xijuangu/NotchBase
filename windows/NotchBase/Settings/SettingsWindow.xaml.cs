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
using static NotchBase.SDK.ModuleSettingsUI;

namespace NotchBase.Desktop;

public sealed partial class SettingsWindow : Window
{
    private readonly ISettingsHost host;
    private readonly Dictionary<string, FrameworkElement> focusTargets = [];
    private Workspace Model => host.Workspace;
    private Preferences Options => Model.Settings;
    private int section;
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
            var link = ButtonFor(titles[i], () => SelectSection(index), symbols[i]);
            link.SetResourceReference(FrameworkElement.StyleProperty, "Nav");
            AutomationProperties.SetAcceleratorKey(link, $"Ctrl+{i + 1}");
            Navigation.Children.Add(link);
        }
        ExitButton.Click += (_, _) => host.Quit();
        PreviewKeyDown += KeyPressed;
        Deactivated += (_, _) => StopRecording();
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
        if (RecordingShortcut) { RecordKey(e); return; }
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
        StopRecording();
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
                ButtonFor("使用指南", () => Open(Repository + "/blob/main/docs/WINDOWS.md"), style: ButtonStyle.Quiet),
                ButtonFor("安装模块", () => Open(Repository + "/blob/main/docs/INSTALL-MODULES.md"), style: ButtonStyle.Quiet),
                ButtonFor("开发模块", () => Open(Repository + "/blob/main/docs/NATIVE-MODULES.md"), style: ButtonStyle.Quiet)))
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
