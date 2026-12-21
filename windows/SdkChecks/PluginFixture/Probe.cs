using System.Windows;
using System.Windows.Controls;
using NotchBase.SDK;

namespace PluginFixture;

[NotchModule("org.example.probe", "计数探针", Summary = "测试交互和模块生命周期")]
public sealed class Probe : IConfigurableModule
{
    private static string? Mode => Environment.GetEnvironmentVariable("NOTCHBASE_TEST_PLUGIN_MODE");

    public void Activate(IModuleContext context)
    {
        if (Mode is "activation" or "view") context.Write("count", "987");
        if (Mode == "activation") throw new InvalidOperationException();
    }

    public FrameworkElement CreateView(IModuleContext context)
    {
        if (Mode == "view") throw new InvalidOperationException();
        var button = new Button { Content = context.Read("count") ?? "0" };
        button.Click += (_, _) =>
        {
            string value = (int.Parse(context.Read("count") ?? "0") + 1).ToString();
            if (context.Write("count", value)) button.Content = value;
        };
        return button;
    }

    public FrameworkElement CreateSettingsView(IModuleContext context) => new TextBlock { Text = "Settings" };
}
