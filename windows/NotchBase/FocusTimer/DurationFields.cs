using System;
using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using NotchBase.SDK;
using Tone = NotchBase.SDK.ModuleSettingsUI.Tone;
using static NotchBase.SDK.ModuleCardUI;

namespace NotchBase.FocusTimer;

// Both the one-round editor and the defaults editor validate the same three units.
internal sealed class DurationFields
{
    private readonly TextBox[] fields = new TextBox[3];
    public TextBox Hours => fields[0];
    public TextBox Minutes => fields[1];
    public TextBox SecondsBox => fields[2];
    public FrameworkElement View { get; }
    public event Action? Changed;

    public int? Seconds => Read(0) is int h && Read(1) is int m && Read(2) is int s ? h * 3600 + m * 60 + s : null;

    private static int Limit(int index) => index == 0 ? 99 : 59;
    private int? Read(int index) => int.TryParse(fields[index].Text, NumberStyles.None, CultureInfo.InvariantCulture,
        out var number) && number >= 0 && number <= Limit(index) ? number : null;

    public DurationFields(int initial, string? phase = null)
    {
        bool editor = phase == null;
        string[] units = editor ? ["小时", "分钟", "秒"] : ["时", "分", "秒"];
        var grid = new Grid();
        for (int index = 0; index < fields.Length; index++)
        {
            var unit = ModuleSettingsUI.Label(units[index], editor ? 12.5 : 13, Tone.Muted);
            unit.HorizontalAlignment = HorizontalAlignment.Center;
            var number = fields[index] = new TextBox
            {
                MaxLength = 2, FontSize = editor ? 34 : 16, FontWeight = FontWeights.SemiBold,
                VerticalContentAlignment = VerticalAlignment.Center, TextAlignment = TextAlignment.Center,
                Width = editor ? double.NaN : 44, Height = editor ? 46 : 32,
                Foreground = ModuleSettingsUI.Color(Tone.Ink), Background = Brushes.Transparent, BorderThickness = new(0),
                CaretBrush = ModuleSettingsUI.Color(Tone.Accent), SelectionBrush = ModuleSettingsUI.Color(Tone.Accent)
            };
            InputMethod.SetIsInputMethodEnabled(number, false);
            Typography.SetNumeralAlignment(number, FontNumeralAlignment.Tabular);
            AutomationProperties.SetName(number, phase + units[index]);
            if (editor && index > 0)
            {
                var colon = ModuleSettingsUI.Label(":", 28, Tone.Muted, true);
                colon.HorizontalAlignment = HorizontalAlignment.Center;
                Add(Gap(colon, 0, 0, 0, 20), new GridLength(25));
            }
            var frame = new Border
            {
                CornerRadius = new(editor ? 13 : 7), BorderThickness = new(editor ? 1.5 : 1),
                Padding = editor ? new(4, 7, 4, 9) : new(0), Height = editor ? 86 : double.NaN,
                Child = editor ? Stack(number, unit) : number
            };
            Add(frame, editor ? new GridLength(1, GridUnitType.Star) : GridLength.Auto);
            if (!editor) Add(Gap(unit, 5, 0, 10), GridLength.Auto);
            Wire(index, frame, editor);
        }
        View = grid;
        Show(initial);

        void Add(FrameworkElement child, GridLength width)
        {
            Grid.SetColumn(child, grid.ColumnDefinitions.Count);
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
            grid.Children.Add(child);
        }
    }

    public void Show(int seconds)
    {
        Hours.Text = (seconds / 3600).ToString("00", CultureInfo.InvariantCulture);
        Minutes.Text = (seconds / 60 % 60).ToString("00", CultureInfo.InvariantCulture);
        SecondsBox.Text = (seconds % 60).ToString("00", CultureInfo.InvariantCulture);
    }

    private void Wire(int index, Border frame, bool editor)
    {
        var number = fields[index];
        void Highlight()
        {
            frame.Background = editor && number.IsKeyboardFocused ? Brushes.White :
                ModuleSettingsUI.Color(editor && frame.IsMouseOver ? Tone.Mint : Tone.Wash);
            frame.BorderBrush = number.IsKeyboardFocused ? ModuleSettingsUI.Color(Tone.Accent) :
                Read(index) == null ? Brushes.Firebrick : Brushes.Transparent;
        }
        void Step(int direction)
        {
            int value = Math.Clamp((Read(index) ?? 0) + direction, 0, Limit(index));
            number.Text = value.ToString("00", CultureInfo.InvariantCulture);
            number.SelectAll();
        }
        number.TextChanged += (_, _) => { Highlight(); Changed?.Invoke(); };
        number.GotKeyboardFocus += (_, _) => { Highlight(); number.SelectAll(); };
        number.LostKeyboardFocus += (_, _) =>
        {
            if (Read(index) is int n) number.Text = n.ToString("00", CultureInfo.InvariantCulture);
            Highlight();
        };
        frame.MouseEnter += (_, _) => Highlight();
        frame.MouseLeave += (_, _) => Highlight();
        frame.PreviewMouseLeftButtonDown += (_, e) =>
        {
            if (number.IsKeyboardFocused) return;
            number.Focus();
            e.Handled = true;
        };
        number.PreviewKeyDown += (_, e) =>
        {
            if (e.Key is Key.Up or Key.Down)
                Step(e.Key == Key.Up ? 1 : -1);
            else if (editor && (e.Key is Key.OemSemicolon or Key.Space ||
                     e.Key == Key.Right && (number.SelectionLength > 0 || number.CaretIndex == number.Text.Length)))
                fields[(index + 1) % 3].Focus();
            else if (editor && e.Key == Key.Left && (number.SelectionLength > 0 || number.CaretIndex == 0))
                fields[(index + 2) % 3].Focus();
            else return;
            e.Handled = true;
        };
        number.PreviewMouseWheel += (_, e) =>
        {
            if (!editor || !number.IsKeyboardFocused) return;
            Step(Math.Sign(e.Delta));
            e.Handled = true;
        };
    }
}
