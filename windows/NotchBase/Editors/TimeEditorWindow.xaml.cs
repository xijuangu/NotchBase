using System;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using NotchBase.Core;
using static NotchBase.Desktop.SettingsUi;

namespace NotchBase.Desktop;

internal sealed partial class TimeEditorWindow : Window
{
    private readonly TextBox[] fields;
    private readonly int[] presets;
    private readonly Countdown timer;
    private readonly TimerStatus status;
    private readonly bool rest;
    public int Seconds { get; private set; }

    public TimeEditorWindow(Countdown timer)
    {
        this.timer = timer;
        status = timer.Status;
        rest = timer.Rest;
        if (status is not (TimerStatus.Ready or TimerStatus.Paused))
            throw new InvalidOperationException("请先暂停计时，再调整时长。");

        InitializeComponent();
        fields = [Hours, Minutes, SecondsBox];
        presets = rest ? [30, 60, 300, 600] : [300, 900, 1500, 2700];
        int initial = timer.Seconds;
        bool paused = status == TimerStatus.Paused;
        Heading.Text = timer.Phase + (paused ? "剩余时间" : "时长");
        Reset.Content = paused ? "还原剩余时间" : "恢复默认";
        Reset.Click += (_, _) => ShowDuration(paused ? initial : timer.Default);
        foreach (int preset in presets)
        {
            string name = preset < 60 ? $"{preset} 秒" : $"{preset / 60} 分钟";
            var button = ButtonFor(name, () => ShowDuration(preset));
            button.Margin = new Thickness(3, 0, 3, 0);
            button.Padding = new Thickness(7, 5, 7, 5);
            button.FontSize = 13;
            Presets.Children.Add(button);
        }
        foreach (var box in fields)
        {
            box.TextChanged += (_, _) => Validate();
            box.GotKeyboardFocus += (_, _) => box.SelectAll();
            box.PreviewMouseLeftButtonDown += (_, e) =>
            {
                if (box.IsKeyboardFocused) return;
                box.Focus();
                e.Handled = true;
            };
            box.LostKeyboardFocus += (_, _) =>
            {
                if (box.Text.Length == 1 && char.IsAsciiDigit(box.Text[0])) box.Text = "0" + box.Text;
            };
            box.PreviewKeyDown += Adjust;
            box.PreviewMouseWheel += (_, e) =>
            {
                if (!box.IsKeyboardFocused) return;
                Step(box, Math.Sign(e.Delta));
                e.Handled = true;
            };
        }

        ShowDuration(initial);
        Loaded += (_, _) => Minutes.Focus();
        Cancel.Click += (_, _) => Close();
        Save.Click += (_, _) =>
        {
            Validate();
            if (Save.IsEnabled) DialogResult = true;
        };
    }

    private void ShowDuration(int seconds)
    {
        Hours.Text = (seconds / 3600).ToString("00", CultureInfo.InvariantCulture);
        Minutes.Text = (seconds / 60 % 60).ToString("00", CultureInfo.InvariantCulture);
        SecondsBox.Text = (seconds % 60).ToString("00", CultureInfo.InvariantCulture);
        Validate();
    }

    private void Adjust(object sender, KeyEventArgs e)
    {
        var box = (TextBox)sender;
        int index = Array.IndexOf(fields, box);
        if (e.Key is Key.Up or Key.Down)
            Step(box, e.Key == Key.Up ? 1 : -1);
        else if (e.Key is Key.OemSemicolon or Key.Space ||
                 (e.Key == Key.Right && (box.SelectionLength > 0 || box.CaretIndex == box.Text.Length)))
            fields[(index + 1) % 3].Focus();
        else if (e.Key == Key.Left && (box.SelectionLength > 0 || box.CaretIndex == 0))
            fields[(index + 2) % 3].Focus();
        else return;
        e.Handled = true;
    }

    private void Step(TextBox box, int direction)
    {
        int max = box == Hours ? 99 : 59;
        int.TryParse(box.Text, NumberStyles.None, CultureInfo.InvariantCulture, out int value);
        box.Text = Math.Clamp(value + direction, 0, max).ToString("00", CultureInfo.InvariantCulture);
        box.SelectAll();
    }

    private void Validate()
    {
        static int Read(TextBox field) => int.TryParse(field.Text, NumberStyles.None,
            CultureInfo.InvariantCulture, out int value) ? value : -1;
        int h = Read(Hours), m = Read(Minutes), s = Read(SecondsBox);
        bool valid = h is >= 0 and <= 99 && m is >= 0 and <= 59 && s is >= 0 and <= 59;
        Seconds = valid ? h * 3600 + m * 60 + s : 0;
        bool current = timer.Status == status && timer.Rest == rest;
        Save.IsEnabled = current && Seconds > 0;
        Hint.Text = !current ? "计时状态已改变，请重新打开时间设置。" :
            !valid ? "小时范围为 0–99，分钟和秒为 0–59。" :
            Seconds == 0 ? "最短时长为 1 秒。" : "用 ↑ ↓ 微调，按 Tab 切换";
        Hint.Foreground = Save.IsEnabled ? (Brush)FindResource("Muted") : Brushes.Firebrick;
        for (int i = 0; i < presets.Length; i++)
        {
            var item = (Button)Presets.Children[i];
            item.SetResourceReference(BackgroundProperty, Seconds == presets[i] ? "Mint" : "Wash");
            item.FontWeight = Seconds == presets[i] ? FontWeights.SemiBold : FontWeights.Normal;
        }
    }
}
