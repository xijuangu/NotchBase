using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using NotchBase.Core;
using static NotchBase.Desktop.SettingsUi;
using static NotchBase.SDK.ModuleSettingsUI;

namespace NotchBase.Desktop;

public sealed partial class SettingsWindow
{
    private void OfferLocalCopies()
    {
        IReadOnlyList<PluginCopy> copies;
        try { copies = host.UnregisteredCopies; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            Body.Children.Add(Label("暂时无法查看本机模块包，请检查数据文件夹的访问权限。", 13, Tone.Muted));
            return;
        }
        if (copies.Count == 0) return;
        var inspect = ButtonFor("查看副本");
        Identify(inspect, "InspectCopies");
        var list = new StackPanel();
        string message = $"发现 {copies.Count} 份未登记的模块包";
        var prompt = Caption(message, "核对来源后，可逐个重新安装。");
        list.Children.Add(Group([Pair(prompt, inspect)]));
        Body.Children.Add(list);

        inspect.Click += async (_, _) =>
        {
            inspect.IsEnabled = false;
            inspect.Content = "正在核对…";
            // A package can be 12 MiB. Read one at a time and retain only its public identity.
            var rows = new List<FrameworkElement>();
            foreach (var copy in copies.Take(Workspace.MaxPlugins))
            {
                if (!list.IsLoaded) return;
                PluginIdentity? info;
                try { info = await Task.Run(copy.Inspect); }
                catch (Exception e) when (e is InvalidDataException or IOException or UnauthorizedAccessException)
                {
                    info = null;
                }
                if (!list.IsLoaded) return;
                var show = ButtonFor("", () => host.ShowCopy(copy), "\uE8B7", ButtonStyle.Quiet,
                    $"在文件夹中显示{info?.Title ?? copy.Hash[..8]}");
                var actions = Inline(show);
                string detail = $"文件 {copy.Hash[..8]}…，请向作者获取原包。";
                if (info != null)
                {
                    bool registered = host.IsPlugin(info.Id);
                    detail = $"{info.Author}  ·  v{info.Version}" + (registered ? "  ·  已有安装记录" : "");
                    if (!registered)
                    {
                        var review = ButtonFor("核对来源", () => host.ReviewCopy(copy), name: $"核对{info.Title}的来源");
                        review.Margin = Gap;
                        Identify(review, "ReviewCopy-" + copy.Hash);
                        actions.Children.Add(review);
                    }
                }
                rows.Add(Pair(Caption(info?.Title ?? "副本无法验证", detail, brief: true), actions));
            }
            if (copies.Count > rows.Count)
                rows.Add(Pair(Label("更多副本可在文件夹中查看。"), ButtonFor("查看文件夹", () => host.ShowCopy(copies[Workspace.MaxPlugins]))));
            list.Children.Clear();
            list.Children.Add(Heading("本机副本"));
            list.Children.Add(Group(rows));
        };
    }
}
