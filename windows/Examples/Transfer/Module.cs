using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.SDK;

// 所有数据均为示例。按按钮推进一次，无需网络或后台计时器。
[NotchModule("org.example.transfer", "传输助手", Icon = "\uE896", Summary = "演示传输进度、紧凑通知和自适应排版")]
public sealed class TransferModule : IConfigurableModule, IModuleLayoutProvider, ICompactNoticeProvider
{
    private int percent = 68;
    private double width = 356, indicatorWidth;
    private IModuleContext? owner;
    private ICompactNoticeTicket? ticket;
    private Action? render;

    public void Activate(IModuleContext context) => owner = context;

    public void Deactivate()
    {
        owner = null;
        ticket = null;
        render = null;
    }

    public ModuleSize IdealSize(ModuleSpace space) => space.Surface switch
    {
        ModuleSurface.Card => new(560, 128),
        ModuleSurface.Indicator => new(98, 18),
        ModuleSurface.Notice => new(Width: space.Side == ModuleSide.Left ? 120 : 96),
        _ => default
    };

    public void LayoutDidChange(ModuleAllocation allocation)
    {
        if (allocation.Space.Surface == ModuleSurface.Indicator)
        {
            indicatorWidth = allocation.Size.Width;
            UpdateIndicator();
        }
        if (allocation.Space.Surface == ModuleSurface.Card && width != allocation.Size.Width)
        {
            width = allocation.Size.Width;
            render?.Invoke();
        }
    }

    private void UpdateIndicator()
    {
        if (owner is not IModulePresentation presentation) return;
        var value = $"{percent}%";
        if (indicatorWidth >= 92)
        {
            int bars = percent * 4 / 100;
            value = new string('▰', bars) + new string('▱', 4 - bars) + " " + value;
        }
        presentation.SetCompactText(value);
    }

    private void Change(int value)
    {
        percent = value;
        render?.Invoke();
        UpdateIndicator();
        var notices = owner as ICompactNoticeDelivery;
        if (value == 68)
        {
            ticket?.Cancel();
            ticket = notices?.Post(new(Left: new(Icon: NoticeIcon.Download, Text: "下载中"),
                                       Right: new(Value: "68%", Progress: 0.68)), NoticeKind.Progress);
            return;
        }
        ticket?.Update(NoticeSide.Right, $"{value}%", value / 100d);
        if (value != 100) return;
        ticket = null;
        notices?.Post(new(Left: new(Icon: NoticeIcon.Check, Text: "下载完成"),
                          Right: owner?.Read("showSize") == "false" ? null : new(Value: "182 MB")), NoticeKind.Result);
    }

    public FrameworkElement CreateSettingsView(IModuleContext context)
    {
        var size = new CheckBox { Content = "完成提醒显示文件大小", IsChecked = context.Read("showSize") != "false" };
        size.Click += (_, _) =>
        {
            if (!context.Write("showSize", size.IsChecked == true ? null : "false"))
                size.IsChecked = context.Read("showSize") != "false";
        };
        return size;
    }

    public FrameworkElement CreateView(IModuleContext context)
    {
        var card = new StackPanel();
        var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        Button Step(string label, int value)
        {
            var button = ModuleUI.ActionButton(label, () => { if (context == owner) Change(value); }, value == 68);
            button.Margin = new Thickness(6, 0, 0, 0);
            actions.Children.Add(button);
            return button;
        }
        Step("模拟下载", 68);
        var advance = Step("推进至 90%", 90);
        var finish = Step("完成下载", 100);
        var clip = new TaskRow("演示片段.mov", "182 MB");
        var cover = new TaskRow("封面插图.png", "8.4 MB");
        card.Children.Add(clip);
        card.Children.Add(cover);
        var settings = ModuleUI.ActionButton("传输设置", () =>
        {
            if (context == owner && context is IModuleSettingsHost host) host.RequestSettings();
        });
        card.Children.Add(new DockPanel { Children = { settings, actions } });
        void Draw()
        {
            card.MinHeight = width < 440 ? 145 : 128;
            clip.ArrangeTask(width, percent);
            cover.ArrangeTask(width, 100);
            advance.IsEnabled = percent < 90;
            finish.IsEnabled = percent < 100;
        }
        Draw();
        card.Loaded += (_, _) => { if (context == owner) { render = Draw; Draw(); } };
        card.Unloaded += (_, _) => { if (render == Draw) render = null; };
        return card;
    }

    private sealed class TaskRow : Grid
    {
        private readonly ProgressBar bar;
        private readonly TextBlock speed = ModuleUI.Status("");
        private readonly TextBlock remaining = ModuleUI.Status("");
        private readonly TextBlock complete = ModuleUI.Status("");

        public TaskRow(string name, string size)
        {
            Margin = new Thickness(0, 0, 0, 10);
            RowDefinitions.Add(new RowDefinition());
            RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var title = ModuleUI.Status(name);
            title.Foreground = Brushes.White;
            title.TextWrapping = TextWrapping.NoWrap;
            title.TextTrimming = TextTrimming.CharacterEllipsis;
            bar = ModuleUI.Progress(1, name);
            complete.HorizontalAlignment = HorizontalAlignment.Right;
            foreach (var item in new FrameworkElement[] { title, ModuleUI.Status(size), bar, speed, remaining, complete })
            {
                ColumnDefinitions.Add(new ColumnDefinition { Width = Children.Count == 0 ? new(1, GridUnitType.Star) : GridLength.Auto });
                SetColumn(item, Children.Count);
                Children.Add(item);
            }
        }

        public void ArrangeTask(double width, int percent)
        {
            bool narrow = width < 440;
            MinHeight = narrow ? 46 : 36;
            SetRow(bar, narrow ? 1 : 0);
            SetColumn(bar, narrow ? 0 : 2);
            SetColumnSpan(bar, narrow ? 6 : 1);
            bar.Width = narrow ? double.NaN : 82;
            bar.Margin = narrow ? new Thickness(0, 3, 0, 5) : new Thickness(12, 0, 0, 0);
            bar.Value = percent / 100d;
            speed.Width = 76;
            speed.TextAlignment = TextAlignment.Center;
            speed.Visibility = narrow ? Visibility.Collapsed : Visibility.Visible;
            speed.Text = percent == 100 ? "已完成" : "2.4 MB/s";
            remaining.Width = 76;
            remaining.Visibility = width < 530 ? Visibility.Collapsed : Visibility.Visible;
            remaining.Text = percent == 100 ? "—" : $"剩余 {Math.Ceiling(182d * (100 - percent) / 240)} 秒";
            complete.Width = 44;
            complete.TextAlignment = TextAlignment.Right;
            complete.Text = $"{percent}%";
        }
    }
}
