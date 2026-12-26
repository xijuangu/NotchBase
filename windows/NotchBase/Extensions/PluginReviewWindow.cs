using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.Core;
using static NotchBase.Desktop.SettingsUi;
using static NotchBase.SDK.ModuleSettingsUI;

namespace NotchBase.Desktop;

internal static class ImportDestination
{
    internal static FrameworkElement Picker(int pages, int currentPage, Action<int> choose)
    {
        var picker = Choice("安装到", currentPage, Enumerable.Range(0, pages).Select(i => (i, $"第 {i + 1} 页")), choose, 112);
        AutomationProperties.SetAutomationId(picker, "ImportPage");
        picker.Margin = Gap;
        var row = Inline(Label("安装到"), picker);
        row.Margin = new Thickness(0, 0, 0, 14);
        return row;
    }
}

/// The code package stays inert while its manifest and fingerprints are displayed.
internal sealed class PluginReviewWindow : Window
{
    private readonly CheckBox trust = new() { Content = "我信任此模块的来源", IsChecked = false };
    internal bool Trusted => trust.IsChecked == true;
    internal int Page { get; private set; }

    internal PluginReviewWindow(PluginReview review, int pages = 1, int currentPage = 0, Action<string>? copy = null)
    {
        Page = Math.Clamp(currentPage, 0, pages - 1);
        bool readOnly = review.Installed || review.InstallFailed;
        bool update = review.PreviousVersion != null && !readOnly;
        bool repair = update && review.PreviousVersion == review.Version;
        string assembly = typeof(PluginReviewWindow).Assembly.GetName().Name!;
        Resources = new ResourceDictionary
        {
            Source = new Uri($"/{assembly};component/Settings/SettingsTheme.xaml", UriKind.Relative)
        };
        SetResourceReference(StyleProperty, "Surface");
        Title = review.InstallFailed ? "安装失败" : review.Installed ? "模块信息" :
            review.Restoring ? "恢复原版" : repair ? "重新安装模块" : update ? "更新模块" : "导入模块";
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        SizeToContent = SizeToContent.Height;
        Width = Math.Min(492, SystemParameters.WorkArea.Width - 24);
        MaxHeight = Math.Min(730, SystemParameters.WorkArea.Height - 36);
        ResizeMode = ResizeMode.NoResize;

        var layout = new DockPanel { Background = Brushes.White };
        var footer = new StackPanel { Margin = new Thickness(22, 10, 22, 20) };
        DockPanel.SetDock(footer, Dock.Bottom);
        layout.Children.Add(footer);
        var dismiss = ButtonFor(readOnly ? "关闭" : "取消", Close);
        dismiss.IsCancel = dismiss.IsDefault = true;
        AutomationProperties.SetAutomationId(dismiss, "DismissPlugin");
        Loaded += (_, _) => dismiss.Focus();
        var actions = Inline(dismiss);
        actions.HorizontalAlignment = HorizontalAlignment.Right;
        if (!readOnly)
        {
            var permission = Label("模块会在 NotchBase 内运行，拥有相同权限，可访问文件和网络。署名由分享者填写，请核对来源。", 13);
            permission.Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(110, 65, 10));
            footer.Children.Add(new Border
            {
                Child = permission, Background = new SolidColorBrush(System.Windows.Media.Color.FromRgb(255, 245, 226)),
                CornerRadius = new CornerRadius(9), Padding = new Thickness(13, 10, 13, 10)
            });
            trust.Margin = new Thickness(2, 14, 0, 18);
            trust.FontWeight = FontWeights.SemiBold;
            trust.VerticalContentAlignment = VerticalAlignment.Center;
            trust.HorizontalAlignment = HorizontalAlignment.Left;
            AutomationProperties.SetAutomationId(trust, "TrustPlugin");
            AutomationProperties.SetName(trust, (string)trust.Content);
            footer.Children.Add(trust);
            var confirm = ButtonFor(review.Restoring ? "恢复原版" : repair ? "重新安装" : update ? "确认更新" :
                review.RetainedPlacement is { Active: false } ? "安装并保持停用" : "安装并启用",
                () => { if (Trusted) DialogResult = true; }, style: ButtonStyle.Primary);
            AutomationProperties.SetAutomationId(confirm, "ConfirmPlugin");
            confirm.Margin = Gap;
            confirm.IsEnabled = false;
            trust.Checked += (_, _) =>
            {
                dismiss.IsDefault = false;
                confirm.IsEnabled = confirm.IsDefault = true;
            };
            trust.Unchecked += (_, _) =>
            {
                confirm.IsEnabled = confirm.IsDefault = false;
                dismiss.IsDefault = true;
            };
            actions.Children.Add(confirm);
        }
        footer.Children.Add(actions);

        var body = new StackPanel { Margin = new Thickness(22, 21, 22, 4) };
        var heading = new DockPanel();
        var icon = review.Snapshot?.Icon ?? review.Previous?.Descriptor.Icon ?? "\uE74C";
        var badge = Badge(icon);
        badge.Width = badge.Height = 44;
        heading.Children.Add(badge);
        var identity = new StackPanel();
        identity.Children.Add(Label(review.Title, 19, strong: true));
        string version = update && review.PreviousVersion != review.Version
            ? $"{review.PreviousVersion} → {review.Version}" : review.Version;
        string platform = review.Platform is "win-x64" or "windows-x64" ? "Windows x64" : review.Platform;
        identity.Children.Add(Label($"原生模块  ·  {platform}  ·  {version}" + (review.Installed ? "  ·  已安装" : ""), 13, Tone.Muted));
        heading.Children.Add(identity);
        body.Children.Add(heading);

        heading.Margin = new Thickness(0, 0, 0, 12);
        if (review.Summary.Length > 0)
        {
            var summary = Label(review.Summary, 14);
            summary.Margin = new Thickness(0, 0, 0, 8);
            body.Children.Add(summary);
        }
        var metadata = new List<FrameworkElement>();
        if (review.MinimumHostVersion is { } minimum)
        {
            metadata.Add(Detail("应用要求", $"NotchBase {minimum} 或更高版本"));
            var features = new List<string>();
            if (review.Capabilities.HasFlag(PluginCapabilities.Actions)) features.Add("快捷操作");
            if (review.Capabilities.HasFlag(PluginCapabilities.FileDrop)) features.Add("接收文件");
            if (review.Capabilities.HasFlag(PluginCapabilities.TextDrop)) features.Add("接收文字");
            if (review.Capabilities.HasFlag(PluginCapabilities.CompactNotices)) features.Add("紧凑通知");
            if (review.Capabilities.HasFlag(PluginCapabilities.ModuleLayout)) features.Add("自适应布局");
            if (features.Count > 0) metadata.Add(Detail("模块功能", string.Join("、", features)));
        }
        metadata.Add(Detail("作者署名", review.Author));
        metadata.Add(Detail("来源文件", review.FileName));
        body.Children.Add(Group(metadata));
        if (review.DiagnosticText is { } report)
        {
            var feedback = Label("", 12, Tone.Deep);
            var button = ButtonFor("复制诊断", () =>
            {
                try
                {
                    if (copy == null) Clipboard.SetText(report);
                    else copy(report);
                    feedback.Text = "已复制";
                }
                catch (Exception error) when (error is ExternalException or InvalidOperationException)
                {
                    feedback.Text = "剪贴板正忙，请重试";
                }
            });
            button.Margin = Gap;
            AutomationProperties.SetAutomationId(button, "CopyDiagnostic");
            body.Children.Add(Pair(Heading("模块诊断"), Inline(feedback, button)));
            var rows = new List<FrameworkElement>();
            if (review.Installed) rows.Add(Detail("最近一次正常加载", review.LastGood));
            if (review.Problem is { } issue) rows.Add(Detail("最近问题", issue));
            body.Children.Add(Group(rows));
            if (review.InstallFailed)
                body.Children.Add(Label(review.SaveHint ?? "请核对模块要求的版本，或将诊断发给作者。", 13, Tone.Muted));
        }
        if (!readOnly && review.RetainedPlacement is { } retained)
            body.Children.Add(Label($"重新确认来源后，沿用第 {retained.Page + 1} 页的位置和保留的设置。", 13, Tone.Deep));
        else if (review.PreviousVersion == null && !readOnly && pages > 1)
            body.Children.Add(ImportDestination.Picker(pages, Page, page => Page = page));
        if (update)
        {
            var note = Label(review.Restoring ? "恢复后保留原有设置、页码和顺序，模块保持停用。" :
                repair ? "将修复本机副本，保留所在页、顺序和启用状态。" : "更新后保留所在页、顺序和启用状态。", 13, Tone.Deep);
            note.Margin = new Thickness(0, 0, 0, 12);
            body.Children.Add(note);
        }
        var hashes = new StackPanel { Margin = new Thickness(0, 10, 0, 0) };
        hashes.Children.Add(Detail("模块标识", review.Id));
        hashes.Children.Add(Fingerprint("文件 SHA-256", review.PackageHash, "PackageHash"));
        hashes.Children.Add(Fingerprint("程序 SHA-256", review.Sha256, "AssemblyHash"));
        var details = new Expander { Header = "来源与校验", Content = hashes, FontSize = 13 };
        AutomationProperties.SetAutomationId(details, "PluginHashes");
        body.Children.Add(details);
        layout.Children.Add(new ScrollViewer
        {
            Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
        });
        Content = layout;
    }

    private static FrameworkElement Detail(string name, string text)
    {
        var row = new DockPanel();
        var label = Label(name, 13, Tone.Muted);
        label.Width = 120;
        row.Children.Add(label);
        row.Children.Add(Label(text));
        return row;
    }

    private static FrameworkElement Fingerprint(string name, string value, string id)
    {
        var box = new TextBox
        {
            Text = value, IsReadOnly = true, TextWrapping = TextWrapping.Wrap, BorderThickness = new Thickness(0),
            FontSize = 12, FontFamily = new FontFamily("Cascadia Mono, Consolas"), Background = Brushes.Transparent
        };
        AutomationProperties.SetName(box, name);
        AutomationProperties.SetAutomationId(box, id);
        var block = new StackPanel { Margin = new Thickness(0, 10, 0, 0) };
        block.Children.Add(Label(name, 12, Tone.Muted));
        block.Children.Add(box);
        return block;
    }
}
