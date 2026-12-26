using System.Windows;
using System.Windows.Controls;
using NotchBase.SDK;

namespace NoticeFixture;

[NotchModule("org.example.build", "构建状态")]
public sealed class BuildStatus : ICompactNoticeProvider
{
    public void Activate(IModuleContext context)
    {
        if (context.Read("startup") is not { } mode) return;
        (context as ICompactNoticeHost)?.Post(new(Right: new(Text: "已启动")));
        if (mode == "fail") throw new System.InvalidOperationException();
        context.Write("startup", null);
    }

    public FrameworkElement CreateView(IModuleContext context)
    {
        var action = new Button { Content = "报告完成" };
        action.Click += (_, _) => action.Tag = (context as ICompactNoticeDelivery)?.Post(
            new(Right: new(Text: "构建完成")), NoticeKind.Result);
        var progress = new Button { Content = "报告进度" };
        progress.Click += (_, _) => progress.Tag = (context as ICompactNoticeDelivery)?.Post(
            new(Right: new(Text: "正在构建")), NoticeKind.Progress);
        return new StackPanel { Children = { new TextBox { Text = "版本说明" }, action, progress } };
    }
}
