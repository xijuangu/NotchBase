using System;
using System.ComponentModel;
using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Media;
using NotchBase.SDK;

namespace Examples;

[NotchModule("org.example.counter", "随手计数", Icon = "\uE8EF", Summary = "给今天的小目标记一笔")]
public sealed class Counter : IConfigurableModule, INotifyPropertyChanged
{
    private static readonly int[] Goals = [4, 8, 12, 20];
    private static readonly ControlTemplate ActionStyle = RoundButton();
    private int count;
    private int goal;
    public string Label => $"{count} / {goal} 次";
    public double Progress => Math.Min(1.0, (double)count / goal);
    public bool CanDecrease => count > 0;
    public event PropertyChangedEventHandler? PropertyChanged;

    private static ControlTemplate RoundButton()
    {
        var frame = new FrameworkElementFactory(typeof(Border));
        frame.SetValue(Border.CornerRadiusProperty, new CornerRadius(15));
        frame.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
        frame.SetValue(Border.PaddingProperty, new TemplateBindingExtension(Control.PaddingProperty));
        var label = new FrameworkElementFactory(typeof(ContentPresenter));
        label.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        label.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        frame.AppendChild(label);
        var template = new ControlTemplate(typeof(Button)) { VisualTree = frame };
        foreach (var (property, state, opacity) in new[]
        {
            (UIElement.IsMouseOverProperty, true, .85),
            (Button.IsPressedProperty, true, .65),
            (UIElement.IsEnabledProperty, false, .45)
        })
        {
            var trigger = new Trigger { Property = property, Value = state };
            trigger.Setters.Add(new Setter(UIElement.OpacityProperty, opacity));
            template.Triggers.Add(trigger);
        }
        return template;
    }

    private void Load(IModuleContext context)
    {
        count = int.TryParse(context.Read("count"), out int n) ? Math.Clamp(n, 0, 9999) : 0;
        goal = int.TryParse(context.Read("goal"), out int g) && Array.IndexOf(Goals, g) >= 0 ? g : 8;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(string.Empty));
    }

    public FrameworkElement CreateView(IModuleContext context)
    {
        Load(context);
        var card = new StackPanel();
        var row = new DockPanel();
        card.Children.Add(row);
        var accent = new SolidColorBrush(Color.FromRgb(0, 215, 194));
        var secondary = new SolidColorBrush(Color.FromRgb(45, 45, 45));
        var actions = new StackPanel { Orientation = Orientation.Horizontal };
        DockPanel.SetDock(actions, Dock.Right);
        row.Children.Add(actions);
        var text = new TextBlock
        {
            Foreground = Brushes.White, FontSize = 18, FontWeight = FontWeights.SemiBold,
            VerticalAlignment = VerticalAlignment.Center
        };
        text.SetBinding(TextBlock.TextProperty, new Binding(nameof(Label)) { Source = this });
        row.Children.Add(text);

        void Add(string name, string title, string help, Func<int> next)
        {
            var button = new Button
            {
                Name = name, Content = title, ToolTip = help, Height = 30, MinWidth = 36,
                Margin = new Thickness(6, 0, 0, 0), Padding = new Thickness(10, 0, 10, 0),
                Background = name == "Increment" ? accent : secondary,
                Foreground = name == "Increment" ? Brushes.Black : Brushes.White,
                FontSize = title.Length == 1 ? 18 : 13, Template = ActionStyle
            };
            if (name != "Increment")
                button.SetBinding(UIElement.IsEnabledProperty, new Binding(nameof(CanDecrease)) { Source = this });
            AutomationProperties.SetName(button, help);
            button.Click += (_, _) =>
            {
                int value = Math.Clamp(next(), 0, 9999);
                bool reached = count < goal && value == goal;
                if (value == count || !context.Write("count", value.ToString(CultureInfo.InvariantCulture))) return;
                Load(context);
                if (reached) context.Notify("目标达成");
            };
            actions.Children.Add(button);
        }

        Add("ResetCount", "清零", "重新计数", () => 0);
        Add("Decrement", "−", "减一次", () => count - 1);
        Add("Increment", "+", "加一次", () => count + 1);
        var progress = new ProgressBar
        {
            Height = 4, Margin = new Thickness(0, 12, 0, 0), Maximum = 1,
            Background = Brushes.DimGray, Foreground = accent, BorderThickness = new Thickness(0)
        };
        progress.SetBinding(ProgressBar.ValueProperty, new Binding(nameof(Progress)) { Source = this, Mode = BindingMode.OneWay });
        card.Children.Add(progress);
        return card;
    }

    public FrameworkElement CreateSettingsView(IModuleContext context)
    {
        Load(context);
        var row = new DockPanel();
        var choice = new ComboBox { Name = "Goal", ItemsSource = Goals, SelectedItem = goal, Width = 100 };
        AutomationProperties.SetName(choice, "目标次数");
        choice.SelectionChanged += (_, _) =>
        {
            if (choice.SelectedItem is not int value || value == goal) return;
            if (context.Write("goal", value.ToString(CultureInfo.InvariantCulture))) Load(context);
            else choice.SelectedItem = goal;
        };
        DockPanel.SetDock(choice, Dock.Right);
        row.Children.Add(choice);
        row.Children.Add(new TextBlock { Text = "目标次数", VerticalAlignment = VerticalAlignment.Center });
        return row;
    }
}
