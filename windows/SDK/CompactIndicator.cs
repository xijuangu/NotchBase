using System.Windows;

namespace NotchBase.SDK;

/// <summary>Optional on the active UI-thread context. Requires minimumHostVersion 2.7.0.</summary>
public interface ICompactIndicatorHost
{
    /// <summary>Replace this module's entire status. Null restores its usual icon and title.</summary>
    void SetCompactIndicator(CompactIndicator? indicator);

    /// <summary>Re-read a changed layout preference when the displayed content is unchanged.</summary>
    void InvalidateCompactLayout();
}

public enum CompactAlignment { Center, Leading, Trailing }

/// <summary>One persistent button. The icon defaults to the module's symbol. Progress is in [0, 1].</summary>
public sealed record CompactIndicator(string? Text = null, string? Value = null, double? Progress = null,
    string? Icon = null, CompactAlignment Alignment = CompactAlignment.Center, CompactWidth Width = default);

/// <summary>Widths apply to the group inside the host's button padding, in DIP.</summary>
public readonly record struct CompactWidth
{
    private readonly double? minimum, maximum;
    private CompactWidth(double min, double max) => (minimum, maximum) = (min, max);

    /// <summary>Use the layout provider's width when supplied, or the measured content.</summary>
    public static CompactWidth Automatic => default;
    public static CompactWidth ContentFit => new(0, double.PositiveInfinity);
    public static CompactWidth Fixed(double width) => Flexible(width, width);
    public static CompactWidth Flexible(double minimum, double maximum) =>
        minimum >= 0 && maximum > 0 && minimum <= maximum && double.IsFinite(maximum)
            ? new(minimum, maximum) : Automatic;

    internal double Minimum => minimum ?? 0;
    internal double Resolve(double natural, double? preferred) =>
        minimum.HasValue ? Math.Clamp(natural, minimum.Value, maximum!.Value) : preferred ?? natural;
}

/// <summary>Host-measured content for one side, before the shared screen budget is applied.</summary>
public readonly record struct IndicatorMeasurement(Size Natural, IModuleLayoutProvider? Provider = null,
    CompactWidth Width = default);
