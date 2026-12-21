using System.Windows;
using System.Windows.Controls;
using NotchBase.SDK;

namespace Fixtures;

[NotchModule("test.roundtrip", "临时模块")]
public sealed class TestCard : INotchModule
{
    public static int Started { get; private set; }
    public static int Stopped { get; private set; }
    public static IModuleContext? Current { get; private set; }

    public void Activate(IModuleContext context)
    {
        Current = context;
        Started++;
    }

    public FrameworkElement CreateView(IModuleContext context) =>
        new TextBlock { Text = context.Read("count") ?? "empty" };

    public void Deactivate() => Stopped++;
}

[NotchModule("test.roundtrip", "重复标识")]
public sealed class WrongDuplicate : INotchModule
{
    public FrameworkElement CreateView(IModuleContext context) => new TextBlock();
}

[NotchModule("shared.module", "保留标识")]
public sealed class ReservedName : INotchModule
{
    public FrameworkElement CreateView(IModuleContext context) => new TextBlock();
}

[NotchModule("test.faulted", "启动失败")]
public sealed class FailsDuringStartup : INotchModule
{
    public void Activate(IModuleContext context) => throw new InvalidOperationException();
    public FrameworkElement CreateView(IModuleContext context) => new TextBlock();
}

[NotchModule("test.bad-view", "显示失败")]
public sealed class FailsDuringRender : INotchModule
{
    public FrameworkElement CreateView(IModuleContext context) => throw new InvalidOperationException();
    public void Deactivate() => throw new InvalidOperationException();
}
