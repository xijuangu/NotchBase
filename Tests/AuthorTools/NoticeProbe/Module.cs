using System.Windows;
using NotchBase.SDK;

[NotchModule("org.example.notice-probe", "构建进度", Icon = "\uE90F", Summary = "演练单侧消息、进度更新和结果提醒")]
public sealed class NoticeProbe : ICompactNoticeProvider, IModuleActionProvider
{
    private ICompactNoticeHost? notices;
    public void Activate(IModuleContext context) => notices = context as ICompactNoticeHost;
    public FrameworkElement CreateView(IModuleContext context) => ModuleUI.ActionButton("开始演练", Announce);
    public IReadOnlyList<ModuleAction> ModuleActions => [new("announce", "开始演练", Announce)];

    private void Announce()
    {
        if (notices is not { } host || host.Post(new(Right: new(Text: "构建完成"))) == null)
            throw new InvalidOperationException("compactNotices unavailable");
        host.Post(new(new(Text: "构建完成")));
        host.Post(new(new(Text: "已生成"), new(Text: "双端安装包")));
        var job = host.Post(new(new(NoticeIcon.Download, "下载"), new(Value: "68%", Progress: .68)));
        if (job?.Update(NoticeSide.Right, "100%", 1) != true) throw new InvalidOperationException("update failed");
        host.Post(new(new(NoticeIcon.Check, "下载完成"), new(Value: "182 MB")));
        host.Post(new(Right: new(Text: "🧑🏽‍💻 NotchBase 的 Windows 和 macOS 安装包已经构建完成，可以开始验收了。")));
    }
}
