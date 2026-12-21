using System.Drawing;

namespace NotchBase.Core;

/// Lay out a temporary settings preview in physical display pixels. The settings
/// window and the pointer stay in place across both clicks on a preview button.
public static class PreviewLayout
{
    public static Rectangle Place(Rectangle work, Rectangle panel, Rectangle settings, Rectangle trigger, double scale)
    {
        if (!panel.IntersectsWith(settings)) return panel;
        int gap = (int)Math.Ceiling(10 * scale);
        int west = settings.Left - gap - work.Left;
        int east = work.Right - settings.Right - gap;
        if (Math.Max(west, east) >= panel.Width)
            return panel with { X = west >= east ? settings.Left - gap - panel.Width : settings.Right + gap };

        // On a narrow desktop reserve both the original button and the upper-right
        // controls. Only reduce the preview if no full-width placement fits.
        int limit = Math.Min(work.Right, settings.Right - (int)Math.Ceiling(148 * scale) - gap);
        int left = work.Left, right = Math.Min(limit, trigger.Left - gap);
        void Consider(int start, int end)
        {
            start = Math.Max(start, work.Left);
            end = Math.Min(end, work.Right);
            if (end - start > right - left) (left, right) = (start, end);
        }
        Consider(trigger.Right + gap, limit);
        Consider(settings.Right + gap, work.Right);
        int width = Math.Min(panel.Width, right - left);
        if (width <= 0) return panel;
        return new Rectangle(Math.Clamp(panel.Left, left, right - width), panel.Top, width,
            (int)Math.Round(panel.Height * (double)width / panel.Width));
    }
}
