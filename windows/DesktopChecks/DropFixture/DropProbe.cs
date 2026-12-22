using System.IO;
using System.Windows;
using System.Windows.Controls;
using NotchBase.SDK;

namespace DropFixture;

[NotchModule("org.example.drop-probe", "投放检查")]
public sealed class DropProbe : IFileDropReceiver, ITextDropReceiver
{
    private int count;
    private string last = "等待投放";
    private TextBlock? status;

    public FrameworkElement CreateView(IModuleContext context) => status = ModuleUI.Status(last);

    public bool ReceiveText(string text) => text switch
    {
        "拒绝" => false,
        "抛错" => throw new InvalidOperationException("Private exception details"),
        _ => Accept(text)
    };

    public bool ReceiveFiles(IReadOnlyList<string> paths) =>
        Accept(string.Join("、", paths.Select(Path.GetFileName)));

    private bool Accept(string message)
    {
        status!.Text = last = $"{++count} · {message}";
        return true;
    }
}
