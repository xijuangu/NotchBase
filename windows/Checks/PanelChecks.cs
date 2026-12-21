using System.Drawing;
using NotchBase.Core;

internal static class PanelChecks
{
    public static void Run(Action<bool, string> check)
    {
        var hold = new EdgeInput(true, true, false, false, false, true, false, false);
        check(EdgePolicy.Decide(hold with { Captured = true }) == EdgeAction.None, "compact press keeps its capture");
        check(EdgePolicy.Decide(hold with { Captured = true, Holding = false, Dwelled = true }) == EdgeAction.None,
            "pending mouse-up cannot trigger a hover instead of the button");
        check(EdgePolicy.Decide(hold with { Dwelled = true }) == EdgeAction.None, "drag over compact island stays native after dwell");
        check(EdgePolicy.Decide(hold with { MovingWindow = true }) == EdgeAction.None, "window drag remains native");

        var screen = new Rectangle(2560, 0, 1920, 1040);
        var settings = new Rectangle(2869, 3, 868, 684);
        var button = new Rectangle(3640, 177, 68, 32);
        var normal = new Rectangle(3314, 0, 412, 648);
        var visible = PreviewLayout.Place(screen, normal, settings, button, 1);
        check(screen.Contains(visible) && !settings.IntersectsWith(visible) && visible.Size == normal.Size,
            "long preview leaves settings and its trigger clear on a second screen");
        check(PreviewLayout.Place(screen, normal, settings with { Y = 700 }, button, 1) == normal,
            "preview stays centered when the window is below it");
        foreach (var scale in new[] { 1d, 1.25, 1.5, 1.75, 2 })
        foreach (int width in new[] { 672, 1024, 1280, 1920 })
        {
            int Px(int dip) => (int)Math.Round(dip * scale);
            var work = new Rectangle(-Px(width), -240, Px(width), Px(900));
            var frame = new Rectangle(work.Left + Px((width - Math.Min(868, width)) / 2), -210,
                Px(Math.Min(868, width)), Px(684));
            var panel = new Rectangle(work.Left + (work.Width - Px(412)) / 2, work.Top, Px(412), Px(648));
            foreach (var trigger in new[] { new Rectangle(frame.Left + Px(205), -35, Px(72), Px(32)),
                         new Rectangle(frame.Right - Px(144), -35, Px(116), Px(32)) })
            {
                var slot = PreviewLayout.Place(work, panel, frame, trigger, scale);
                var chrome = new Rectangle(frame.Right - Px(144), frame.Top, Px(144), Px(110));
                check(work.Contains(slot) && slot.Width > 0 && slot.Width <= panel.Width &&
                    !trigger.IntersectsWith(slot) && !chrome.IntersectsWith(slot),
                    $"preview leaves trigger and upper-right commands reachable at {width} DIP and {scale:P0}");
            }
        }
    }
}
