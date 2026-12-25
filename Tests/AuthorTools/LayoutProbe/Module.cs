using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using NotchBase.SDK;

[NotchModule("org.example.layout-probe", "尺寸诊断", Summary = "检查真实连续区域的字段提示")]
public sealed class LayoutProbe : IModuleLayoutProvider, ICompactNoticeProvider
{
    private Guid? id;
    private bool fallback;
    public void Activate(IModuleContext context)
    {
        id = ((ICompactNoticeHost)context).Post(new(Right: new(Text: "完成")))?.Id
            ?? throw new InvalidOperationException("Missing preview notice.");
        if (!Environment.GetCommandLineArgs().Contains("dev")) return;
        _ = Task.Run(async () => { await Task.Delay(12000); Environment.Exit(3); });
        Application.Current.Dispatcher.InvokeAsync(() =>
        {
            var window = Application.Current.MainWindow;
            if (!HasWarning(window)) throw new InvalidOperationException("The preview window lacks field diagnostics.");
            window.Close();
        }, DispatcherPriority.ApplicationIdle);
    }

    private static bool HasWarning(DependencyObject item) =>
        item is TextBlock label && label.Text.Contains("Notice.width、Notice.height") ||
        LogicalTreeHelper.GetChildren(item).OfType<DependencyObject>().Any(HasWarning);

    public FrameworkElement CreateView(IModuleContext context) => ModuleUI.Status("尺寸诊断");
    public ModuleSize IdealSize(ModuleSpace space)
    {
        if (space.Surface == ModuleSurface.Indicator)
            return new(space.Side == ModuleSide.Right ? 79 : space.Available.Width > 380 ? 113 : 61, 18);
        if (space.Surface == ModuleSurface.Card)
        {
            if (space.Page?.Width != space.Available.Width + 26)
                throw new InvalidOperationException("The preview and app must reserve the same card insets.");
            return new(560, 128);
        }
        return space.Surface == ModuleSurface.Notice && !space.IsSplit && space.NoticeId == id
            ? new(double.NaN, double.NegativeInfinity) : default;
    }

    public void LayoutDidChange(ModuleAllocation allocation)
    {
        if (allocation.Space.Surface == ModuleSurface.Indicator)
            Console.WriteLine($"PROBE {allocation.Space.Side} {allocation.Size.Width}x{allocation.Size.Height}");
        if (allocation.Space.Surface == ModuleSurface.Notice && allocation.Space.NoticeId == id)
            fallback = allocation.Size.Width > 0 && allocation.Size.Width < allocation.Space.Available.Width &&
                       allocation.Size.Height > 0 && allocation.Size.Height <= allocation.Space.Available.Height;
    }

    public void Deactivate()
    {
        if (!fallback) throw new InvalidOperationException("Expected a natural size for the real notice.");
    }
}
