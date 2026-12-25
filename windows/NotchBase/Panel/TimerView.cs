using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using NotchBase.Core;
using static NotchBase.Desktop.PanelUi;

namespace NotchBase.Desktop;

internal sealed partial class IslandWindow
{
    private Border? timerCard;

    private FrameworkElement TimerView() => timerCard = new Border { Child = TimerControls() };

    public void TimerChanged()
    {
        if (disposed || host.Busy) return;
        if (!Session.Expanded)
        {
            if (VisibleNotice == null) Refresh();
            return;
        }
        // A timer completing on another page must leave the user's editor
        // untouched. Only replace the controls on the timer card itself.
        if (timerCard == null) return;
        updateTimer = null;
        timerCard.Child = TimerControls();
        UpdateClocks();
    }

    private FrameworkElement TimerControls()
    {
        bool ready = Clock.Status == TimerStatus.Ready;
        bool running = Clock.Status == TimerStatus.Running;
        bool finished = Clock.Status == TimerStatus.Finished;
        var row = new Grid { MinHeight = 65 };
        row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto, MinHeight = 65 });
        row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        void Change(Action action)
        {
            action();
            host.RefreshTimer();
        }

        FrameworkElement Modes()
        {
            Button Tab(bool rest)
            {
                string name = rest ? "休息" : "专注";
                bool selected = rest == Clock.Rest;
                return Tap(Caption(name, 12, selected ? Accent : Soft, true), name, () =>
                    Change(() => Clock.Select(rest)), 42, 26, selected ? Paint(0x243D39) : Brushes.Transparent);
            }
            var tabs = Block(Row, 15, Inline(Tab(false), Tab(true)));
            tabs.Padding = new Thickness(2);
            tabs.VerticalAlignment = VerticalAlignment.Center;
            return tabs;
        }

        var left = ready ? Modes() : Inline(Glyph(running ? "\uE916" : finished ? "\uE73E" : "\uE769", 13, Accent).Gap(0, 0, 6),
            Caption(Clock.Phase + (finished ? "完成" : running ? "中" : "暂停"), 12, Soft, true));
        left.HorizontalAlignment = HorizontalAlignment.Left;
        row.Children.Add(left);

        var digits = new[] { Caption("00", 25, Ink, true), Caption("00", 25, Ink, true), Caption("00", 25, Ink, true) };
        void Update()
        {
            int value = Clock.Seconds;
            digits[0].Text = (value / 3600).ToString("00");
            digits[1].Text = (value / 60 % 60).ToString("00");
            digits[2].Text = (value % 60).ToString("00");
        }
        Update();
        if (running) updateTimer = Update;
        var display = Inline();
        display.HorizontalAlignment = HorizontalAlignment.Center;
        var parts = new StackPanel[3];
        string[] names = ["小时", "分钟", "秒"];
        for (int i = 0; i < 3; i++)
        {
            int index = i;
            if (i > 0) display.Children.Add(Caption(":", 23, Muted, true).Gap(0, -3));
            var part = parts[i] = Stack();
            void Step(bool up)
            {
                int delta = (index == 0 ? 3600 : index == 1 ? 60 : 1) * (up ? 1 : -1);
                Change(() => Clock.Adjust(delta));
            }
            Button Adjust(bool up) => Tap(Glyph(up ? "\uE70E" : "\uE70D", 10, Muted),
                (up ? "增加" : "减少") + names[index], () => Step(up), 37, 17, Brushes.Transparent);
            if (!finished) part.Children.Add(Adjust(true));
            digits[index].TextAlignment = TextAlignment.Center;
            Typography.SetNumeralAlignment(digits[index], FontNumeralAlignment.Tabular);
            if (running || finished)
            {
                digits[index].Width = 37;
                part.Children.Add(digits[index]);
            }
            else
                part.Children.Add(Tap(digits[index], "设置" + names[index], host.EditTime, 37, 31, Brushes.Transparent, 7));
            if (!finished) part.Children.Add(Adjust(false));
            display.Children.Add(part);
        }
        row.Children.Add(display);
        var right = Inline();
        right.HorizontalAlignment = HorizontalAlignment.Right;
        if (ready && Clock.Seconds != Clock.Default || !running && !ready)
            right.Children.Add(Tool("\uE72C", ready ? "恢复默认时长" : "恢复本轮时长",
                () => Change(Clock.Reset), false, 23).Gap(0, 0, 4));
        if (finished)
            right.Children.Add(Tool("\uE70F", "设置下一轮时长", () => Change(Clock.NextPhase), false, 23).Gap(0, 0, 4));
        var primary = finished ? Clock.Rest ? "专注" : "休息" : running ? "暂停" : ready ? "开始" : "继续";
        var go = Tap(Caption(primary, 12, running ? Soft : Accent, true), finished ? "开始" + primary : primary, () => Change(() =>
        {
            if (running) Clock.Pause();
            else
            {
                if (finished) Clock.NextPhase();
                Clock.Start();
            }
        }), 52, 28, running ? Edge : Active);
        go.IsEnabled = !ready || Clock.Seconds > 0;
        right.Children.Add(go);
        row.Children.Add(right);
        row.SizeChanged += (_, e) =>
        {
            if (!e.WidthChanged) return;
            bool narrow = e.NewSize.Width < (finished ? 350 : 320);
            bool wide = e.NewSize.Width >= 440;
            Grid.SetRow(left, narrow ? 1 : 0);
            Grid.SetRow(right, narrow ? 1 : 0);
            for (int i = 0; i < parts.Length; i++)
            {
                digits[i].FontSize = wide ? 31 : 25;
                foreach (FrameworkElement element in parts[i].Children)
                {
                    element.Width = wide ? 54 : 37;
                    if (element is Button button && button.Content == digits[i])
                        element.Height = wide ? 40 : 31;
                }
            }
        };
        return row;
    }
}
