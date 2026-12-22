using System.Windows;
using System.Windows.Controls;
using NotchBase.SDK;

namespace Fixtures;

[NotchModule("test.action", "动作甲")]
public sealed class ActionCard : IModuleActionProvider
{
    public static int Count { get; private set; }
    private int value = 1;
    public IReadOnlyList<ModuleAction> ModuleActions
    {
        get
        {
            int step = value;
            return step > 0 ? [new("add", "增加", () => Count += step)] : [];
        }
    }
    public FrameworkElement CreateView(IModuleContext context)
    {
        var button = new Button();
        button.Click += (_, _) => value = value == 1 ? 2 : 0;
        return button;
    }
}

[NotchModule("test.sibling", "动作乙")]
public sealed class SiblingCard : IModuleActionProvider
{
    public static int Count { get; private set; }
    public IReadOnlyList<ModuleAction> ModuleActions =>
        [new("add", "增加", () => Count++), new("fail", "抛错", () => throw new Exception("private"))];
    public FrameworkElement CreateView(IModuleContext context) => new TextBlock();
}

[NotchModule("test.broken-actions", "读取失败")]
public sealed class BrokenActions : IModuleActionProvider
{
    public IReadOnlyList<ModuleAction> ModuleActions => throw new Exception("private");
    public FrameworkElement CreateView(IModuleContext context) => new TextBlock();
}
