using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using NotchBase.SDK;

namespace SettingsFixture;

[NotchModule("org.example.settings", "阅读计划")]
public sealed class SettingsCard : IConfigurableModule
{
    public FrameworkElement CreateView(IModuleContext context)
    {
        var open = new Button { Content = "编辑计划" };
        AutomationProperties.SetName(open, "编辑计划");
        open.Click += (_, _) => open.Content = context is IModuleSettingsHost host && host.RequestSettings()
            ? "已打开" : "暂不可用";
        return open;
    }

    public FrameworkElement CreateSettingsView(IModuleContext context) => new TextBlock { Text = "每日阅读目标" };
}
