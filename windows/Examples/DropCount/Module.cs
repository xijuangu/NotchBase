using System.ComponentModel;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using NotchBase.SDK;

[NotchModule("org.example.drop-count", "投放计数", Icon = "\uE8B7", Summary = "拖入文件或文字查看数量")]
public sealed class DropCountModule : IModuleActionProvider, IFileDropReceiver, ITextDropReceiver, INotifyPropertyChanged
{
    private const string Empty = "拖入文件或文字";
    public string Result { get; private set; } = Empty;
    public event PropertyChangedEventHandler? PropertyChanged;

    public FrameworkElement CreateView(IModuleContext context)
    {
        var label = ModuleUI.Status(Result);
        label.SetBinding(TextBlock.TextProperty, new Binding(nameof(Result)) { Source = this });
        return label;
    }

    // 只保留计数，不打开文件，也不保存路径或原文。
    public bool ReceiveFiles(IReadOnlyList<string> paths)
    {
        Show($"{paths.Count} 个文件或文件夹");
        return true;
    }

    public bool ReceiveText(string text)
    {
        Show($"{new StringInfo(text).LengthInTextElements} 个字符");
        return true;
    }

    public IReadOnlyList<ModuleAction> ModuleActions =>
        [new("clear", "清除结果", () => Show(Empty))];

    private void Show(string result)
    {
        Result = result;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Result)));
    }
}
