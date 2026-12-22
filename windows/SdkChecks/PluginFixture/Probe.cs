using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using NotchBase.SDK;

namespace PluginFixture;

[NotchModule("org.example.probe", "计数探针", Icon = "\uE916", Summary = "测试交互和模块生命周期")]
public sealed class Probe : IConfigurableModule
{
    private static string? Mode => Environment.GetEnvironmentVariable("NOTCHBASE_TEST_PLUGIN_MODE");

    public void Activate(IModuleContext context)
    {
        if (Mode is "activation" or "view") context.Write("count", "987");
        if (Mode == "activation") throw new InvalidOperationException();
        if (context is not IModulePresentation surface) return;
        surface.SetCompactText((context.Read("count") ?? "0") + " 次");
        surface.VisibilityChanged += shown => context.Write("visible", shown ? "yes" : "no");
        surface.Resumed += () =>
        {
            surface.SetCompactText("已更新");
            if (context.Read("count") == "1") context.Write("allowed", surface.RequestReveal() ? "yes" : "no");
        };
    }

    public FrameworkElement CreateView(IModuleContext context)
    {
        if (Mode == "view") throw new InvalidOperationException();
        var button = new Button { Content = context.Read("count") ?? "0" };
        AutomationProperties.SetName(button, "计数探针加一次");
        button.Click += (_, _) =>
        {
            string value = (int.Parse(context.Read("count") ?? "0") + 1).ToString();
            if (!context.Write("count", value)) return;
            button.Content = value;
            (context as IModulePresentation)?.SetCompactText(value + " 次");
        };
        return button;
    }

    public FrameworkElement CreateSettingsView(IModuleContext context) => new TextBlock { Text = "Settings" };
}
