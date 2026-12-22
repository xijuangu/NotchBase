using System.IO;
using System.Windows;
using System.Windows.Controls;
using NotchBase.SDK;

namespace ActionFixture;

[NotchModule("org.example.action", "随手记")]
public sealed class ActionCard : IModuleActionProvider
{
    public ActionCard()
    {
        if (Environment.GetEnvironmentVariable("NOTCHBASE_ACTION_TRACE") is { } path)
            File.AppendAllText(path, "started\n");
    }

    private IModuleContext context = null!;
    public void Activate(IModuleContext context) => this.context = context;
    public IReadOnlyList<ModuleAction> ModuleActions =>
    [
        new("add", "记一次", () => context.Write("count", (int.Parse(context.Read("count") ?? "0") + 1).ToString())),
        new("add", "重复", () => throw new InvalidOperationException()),
        new("fail", "模拟失败", () => throw new Exception("private"))
    ];
    public FrameworkElement CreateView(IModuleContext context) => new TextBlock { Text = context.Read("count") ?? "就绪" };
}
