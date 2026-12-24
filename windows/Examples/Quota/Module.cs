using System.Windows;
using System.Windows.Controls;
using NotchBase.SDK;

// All values are local examples. Pick this module under 常驻灵动岛 to see the result.
[NotchModule("org.example.quota", "额度示例", Icon = "\uE9D9", Summary = "用示例数据比较常驻指示的内容和宽度")]
public sealed class QuotaModule : IModuleLayoutProvider
{
    private ICompactIndicatorHost? host;
    private int item;
    private bool fixedWidth;

    public void Activate(IModuleContext context)
    {
        host = (ICompactIndicatorHost)context;
        Publish();
    }

    public void Deactivate() => host = null;

    private void Publish() => host?.SetCompactIndicator(item switch
    {
        0 => new(Text: "Kimi", Value: "8%", Progress: .08),
        1 => new(Text: "Kimi", Value: "100%", Progress: 1),
        _ => new(Text: "示例账户", Value: "¥32.60", Icon: "\uE8C7")
    });

    public ModuleSize IdealSize(ModuleSpace space) =>
        space.Surface == ModuleSurface.Indicator && fixedWidth ? new(127, 18) : default;

    public void LayoutDidChange(ModuleAllocation allocation) { }

    public FrameworkElement CreateView(IModuleContext context)
    {
        var label = ModuleUI.Status("");
        void Refresh() => label.Text = new[] { "Kimi 8%", "Kimi 100%", "示例账户 ¥32.60" }[item]
            + (fixedWidth ? "  ·  固定 127 DIP" : "  ·  随内容调整");
        Refresh();
        var next = ModuleUI.ActionButton("切换示例", () =>
        {
            item = (item + 1) % 3;
            Publish();
            Refresh();
        }, true);
        var toggle = ModuleUI.ActionButton("切换宽度", () =>
        {
            fixedWidth = !fixedWidth;
            host?.InvalidateCompactLayout();
            Refresh();
        });
        toggle.Margin = new Thickness(8, 0, 0, 0);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 10, 0, 0) };
        buttons.Children.Add(next);
        buttons.Children.Add(toggle);
        return new StackPanel { Children = { label, buttons } };
    }
}
