using System.ComponentModel;
using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Data;
using NotchBase.SDK;

[NotchModule("org.example.hydration", "喝水计数", Icon = "\U0001F4A7", Summary = "记录喝水杯数，重启后继续")]
public sealed class HydrationModule : IConfigurableModule, INotifyPropertyChanged
{
    // 升级练习：改为 true，再将 module.json 中的版本改为 1.1.0。
    private static readonly bool SupportsUndo = false;
    private static readonly int[] Goals = [4, 8, 12];
    private IModulePresentation? presentation;
    private int count;
    private int goal = 8;
    public bool CanUndo { get; private set; }
    public bool CanAdd => count < 9999;
    public string Label => $"{count} / {goal} 杯";
    public double Progress => Math.Min(1, (double)count / goal);
    public event PropertyChangedEventHandler? PropertyChanged;

    public void Activate(IModuleContext context)
    {
        presentation = context as IModulePresentation;
        count = int.TryParse(context.Read("count"), out var n) ? Math.Clamp(n, 0, 9999) : 0;
        goal = int.TryParse(context.Read("goal"), out var g) && Goals.Contains(g) ? g : 8;
        CanUndo = false;
        Refresh();
    }

    public void Deactivate() => presentation = null;

    private void Refresh()
    {
        presentation?.SetCompactText($"{count}/{goal}");
        PropertyChanged?.Invoke(this, new(string.Empty));
    }

    public FrameworkElement CreateView(IModuleContext context)
    {
        var card = new StackPanel();
        var row = new DockPanel();
        card.Children.Add(row);

        void AddButton(string title, string enabled, int delta)
        {
            var button = ModuleUI.ActionButton(title, () =>
            {
                if (delta > 0 ? !CanAdd : !CanUndo) return;
                int next = count + delta;
                if (!context.Write("count", next.ToString(CultureInfo.InvariantCulture))) return;
                count = next;
                CanUndo = delta > 0;
                Refresh();
            }, primary: delta > 0);
            button.Margin = new Thickness(6, 0, 0, 0);
            button.SetBinding(UIElement.IsEnabledProperty, new Binding(enabled) { Source = this });
            DockPanel.SetDock(button, Dock.Right);
            row.Children.Add(button);
        }

        AddButton("+1 杯", nameof(CanAdd), 1);
        if (SupportsUndo) AddButton("撤销上一杯", nameof(CanUndo), -1);
        var label = ModuleUI.Metric(Label, "喝水杯数");
        label.SetBinding(TextBlock.TextProperty, new Binding(nameof(Label)) { Source = this });
        row.Children.Add(label);
        var progress = ModuleUI.Progress(Progress, "喝水进度");
        progress.Margin = new Thickness(0, 12, 0, 0);
        progress.SetBinding(ProgressBar.ValueProperty, new Binding(nameof(Progress)) { Source = this, Mode = BindingMode.OneWay });
        card.Children.Add(progress);
        return card;
    }

    public FrameworkElement CreateSettingsView(IModuleContext context)
    {
        var row = new DockPanel();
        var choice = new ComboBox { ItemsSource = Goals, SelectedItem = goal, Width = 96 };
        AutomationProperties.SetName(choice, "目标杯数");
        choice.SelectionChanged += (_, _) =>
        {
            if (choice.SelectedItem is not int next || next == goal) return;
            if (!context.Write("goal", next.ToString(CultureInfo.InvariantCulture))) { choice.SelectedItem = goal; return; }
            goal = next;
            Refresh();
        };
        DockPanel.SetDock(choice, Dock.Right);
        row.Children.Add(choice);
        row.Children.Add(new TextBlock { Text = "目标杯数", VerticalAlignment = VerticalAlignment.Center });
        return row;
    }
}
