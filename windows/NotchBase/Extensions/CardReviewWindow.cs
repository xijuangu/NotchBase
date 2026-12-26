using System;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.Core;
using static NotchBase.Desktop.SettingsUi;
using static NotchBase.SDK.ModuleSettingsUI;

namespace NotchBase.Desktop;

/// <summary>Display only the snapshot that the user can approve. No item actions run here.</summary>
internal sealed class CardReviewWindow : Window
{
    internal int Page { get; private set; }

    public CardReviewWindow(Workspace.Review review, int pages = 1, int currentPage = 0)
    {
        Page = Math.Clamp(currentPage, 0, pages - 1);
        var card = review.Card;
        var previous = review.Previous == null ? null : CardFile.Parse(Encoding.UTF8.GetBytes(review.Previous));
        bool update = previous != null && !review.Installed;
        string assembly = typeof(CardReviewWindow).Assembly.GetName().Name!;
        Resources = new ResourceDictionary
        {
            Source = new Uri($"/{assembly};component/Settings/SettingsTheme.xaml", UriKind.Relative)
        };
        SetResourceReference(StyleProperty, "Surface");
        NameScope.SetNameScope(this, new NameScope());
        Title = update ? "更新共享卡片" : "预览共享卡片";
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        SizeToContent = SizeToContent.Height;
        Width = Math.Min(480, SystemParameters.WorkArea.Width - 24);
        MaxHeight = Math.Min(680, SystemParameters.WorkArea.Height - 36);
        ResizeMode = ResizeMode.NoResize;

        var layout = new DockPanel { Background = Brushes.White };
        var controls = new StackPanel
        {
            Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(22, 12, 22, 20)
        };
        var dismiss = ButtonFor(review.Installed ? "关闭" : "取消", Close);
        dismiss.Name = "DismissCard";
        dismiss.IsCancel = true;
        RegisterName(dismiss.Name, dismiss);
        controls.Children.Add(dismiss);
        if (!review.Installed)
        {
            var confirm = ButtonFor(update ? "确认更新" : "安装并启用", () => DialogResult = true, style: ButtonStyle.Primary);
            confirm.Name = "ConfirmCard";
            confirm.Margin = Gap;
            RegisterName(confirm.Name, confirm);
            controls.Children.Add(confirm);
        }
        DockPanel.SetDock(controls, Dock.Bottom);
        layout.Children.Add(controls);

        var body = new StackPanel { Margin = new Thickness(22, 21, 22, 4) };
        var header = new DockPanel();
        var badge = Badge("\uE774");
        badge.Width = badge.Height = 44;
        DockPanel.SetDock(badge, Dock.Left);
        header.Children.Add(badge);
        var identity = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        identity.Children.Add(Label(card.Title, 19, strong: true));
        string version = update ? $"第 {previous!.Version} 版 → 第 {card.Version} 版" : $"第 {card.Version} 版";
        var detail = Label($"{card.Author}  ·  {version}", 13, Tone.Muted);
        detail.Margin = new Thickness(0, 3, 0, 0);
        identity.Children.Add(detail);
        header.Children.Add(identity);
        body.Children.Add(header);
        var scope = Label(review.Installed ? "已安装此版本" : $"请核对以下 {card.Items.Count} 项内容", 14, strong: true);
        scope.Margin = new Thickness(0, 22, 0, 4);
        body.Children.Add(scope);
        var items = Group(card.Items.Select(Item), 14);
        items.SetResourceReference(Border.BackgroundProperty, "Wash");
        body.Children.Add(items);
        if (previous == null && pages > 1)
            body.Children.Add(ImportDestination.Picker(pages, Page, page => Page = page));
        if (update)
        {
            var change = Label($"更新「{previous!.Title}」后保留所在页、顺序和启用状态。", 13, Tone.Deep);
            change.Margin = new Thickness(0, 0, 0, 8);
            body.Children.Add(change);
        }
        body.Children.Add(Label("署名由分享者填写，请核对来源。卡片内容以明文保存在本机。", 12.5, Tone.Muted));

        var scroll = new ScrollViewer
        {
            Name = "ReviewContent", Content = body, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        };
        RegisterName(scroll.Name, scroll);
        AutomationProperties.SetName(scroll, "共享卡片内容");
        layout.Children.Add(scroll);
        Content = layout;
    }

    private static FrameworkElement Item(CardItem item)
    {
        var (caption, symbol) = item.Kind switch
        {
            "clock" => ("时钟", "\uE917"),
            "copy" => ("复制文字", "\uE8C8"),
            "link" => ("打开网页", "\uE71B"),
            _ => throw new ArgumentException("请检查共享卡片的条目类型。")
        };
        var glyph = Glyph(symbol, 14);
        glyph.Margin = new Thickness(0, 0, 5, 0);
        var tag = Inline(glyph, Label(caption, 12.5, Tone.Deep, true));
        glyph.SetResourceReference(TextBlock.ForegroundProperty, "Deep");
        tag.VerticalAlignment = VerticalAlignment.Top;
        tag.Margin = new Thickness(0, 2, 0, 0);
        tag.Width = 70;
        DockPanel.SetDock(tag, Dock.Left);
        var row = new DockPanel();
        row.Children.Add(tag);
        var content = new StackPanel();
        content.Children.Add(Label(item.Title, strong: true));
        var value = Label(item.Value, 13, Tone.Muted);
        value.FontFamily = new FontFamily("Cascadia Mono, Consolas, Microsoft YaHei UI");
        value.Margin = new Thickness(0, 3, 0, 0);
        content.Children.Add(value);
        row.Children.Add(content);
        return row;
    }
}
