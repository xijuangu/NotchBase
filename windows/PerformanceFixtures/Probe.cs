using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using NotchBase.SDK;

public sealed partial class Probe : INotchModule
{
    // Expose in-memory counters through the test card. Avoid disk writes on the measured path.
    private readonly Dictionary<string, int> counts = new()
    {
        ["views"] = 0, ["show"] = 0, ["hide"] = 0, ["duplicate"] = 0, ["stop"] = 0
    };
    private IModulePresentation? presentation;
    private bool visible;

    public void Activate(IModuleContext context)
    {
        presentation = (IModulePresentation)context;
        visible = presentation.IsVisible;
        presentation.VisibilityChanged += Present;
        presentation.SetCompactText("42%");
    }

    public FrameworkElement CreateView(IModuleContext context)
    {
        counts["views"]++;
        var panel = new StackPanel { Tag = counts };
        panel.Children.Add(ModuleUI.Metric("42%", "进度"));
        panel.Children.Add(ModuleUI.Progress(.42, "进度"));
        return panel;
    }

    private void Present(bool shown)
    {
        if (shown == visible) counts["duplicate"]++;
        visible = shown;
        counts[shown ? "show" : "hide"]++;
    }

    public void Deactivate()
    {
        counts["stop"]++;
        if (presentation != null) presentation.VisibilityChanged -= Present;
        presentation = null;
    }
}
