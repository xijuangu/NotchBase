namespace NotchBase.Core;

/// <summary>Translate the monitor work area to DIP once. The frame includes page and card insets.</summary>
public readonly record struct PageMeasurement
{
    public const double PageInset = 15, CardInset = 13, Standard = 356;
    private const double Insets = 2 * (PageInset + CardInset);
    public double Scrollbar { get; }
    public double ContentLimit { get; }

    public PageMeasurement(PanelWidth tier, double workWidth, double scale, double scrollbar)
    {
        Scrollbar = scrollbar;
        double limit = tier switch { PanelWidth.Medium => 480, PanelWidth.Wide => 600, _ => Standard };
        double available = Math.Floor(workWidth / scale) - Insets - scrollbar;
        ContentLimit = Math.Clamp(available, 0, limit);
    }

    public double ContentWidth(double requested) =>
        Math.Min(ContentLimit, double.IsFinite(requested) ? Math.Max(Standard, Math.Ceiling(requested)) : Standard);

    public double FrameWidth(double requested) => ContentWidth(requested) + Insets + Scrollbar;
}
