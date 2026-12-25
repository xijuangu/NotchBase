using System.Windows;

namespace NotchBase.SDK;

public enum ModuleSurface { Card, Indicator, Notice, Title }
public enum ModuleSide { Left, Right }

/// <summary>Content bounds in DIP. Both sides share Available on a continuous line.</summary>
public readonly record struct ModuleSpace(ModuleSurface Surface, Size Available, Size? Page = null,
    ModuleSide? Side = null, bool IsSplit = false, Guid? NoticeId = null)
{
    /// <summary>Full measured indicator group before clipping, excluding button padding.</summary>
    public Size? NaturalSize { get; init; }

    /// <summary>Keep ordinary content usable even if an optional layout callback fails.</summary>
    public ModuleSize Measure(IModuleLayoutProvider? provider)
    {
        try { return provider?.IdealSize(this).Validated ?? default; }
        catch (Exception) { return default; }
    }
}

/// <summary>Omit either dimension to keep the natural size.</summary>
public readonly record struct ModuleSize(double? Width = null, double? Height = null)
{
    private static double? Valid(double? size) => size is > 0 && double.IsFinite(size.Value) ? size : null;
    public ModuleSize Validated => new(Valid(Width), Valid(Height));
    public IReadOnlyList<string> InvalidFields
    {
        get
        {
            var fields = new List<string>(2);
            if (Width != null && Valid(Width) == null) fields.Add("width");
            if (Height != null && Valid(Height) == null) fields.Add("height");
            return fields;
        }
    }

    public override string ToString() => $"Width = {Width}, Height = {Height}";
}

public readonly record struct ModuleAllocation(ModuleSpace Space, Size Size)
{
    public void Deliver(IModuleLayoutProvider? provider)
    {
        try { provider?.LayoutDidChange(this); }
        catch (Exception) { /* Keep the host's measured fallback and other modules alive. */ }
    }
}

/// <summary>Declare moduleLayout. Read state when measuring and lay out only your own content when allocated.</summary>
public interface IModuleLayoutProvider : INotchModule
{
    ModuleSize IdealSize(ModuleSpace space);
    void LayoutDidChange(ModuleAllocation allocation);
}

/// <summary>Allocation shared by the Module Kit preview and desktop host.</summary>
public sealed record ModuleCompactLayout
{
    private ModuleAllocation? Leading { get; init; }
    private ModuleAllocation? Trailing { get; init; }
    public Size? Left => Leading?.Size;
    public Size? Right => Trailing?.Size;
    public Size Size { get; private init; }
    public double Spacing { get; private init; }
    public bool Sequential { get; private init; }

    public static ModuleCompactLayout Resolve(IModuleLayoutProvider? provider, ModuleSurface surface, Guid? noticeId,
        Size available, Size? left, Size? right, double spacing, double leftMinimum = 0, double rightMinimum = 0,
        bool split = false, Size? rightAvailable = null) =>
        Arrange(provider, provider, surface, noticeId, available, left, right, spacing,
                leftMinimum, rightMinimum, split, rightAvailable);

    public static ModuleCompactLayout Indicators(IModuleLayoutProvider? left, IModuleLayoutProvider? right,
        Size available, Size natural, double spacing, bool split = false) =>
        Indicators(available, new(natural, left), new(natural, right), spacing, split);

    /// <summary>Each indicator has its own measured content and shares only the available budget.</summary>
    public static ModuleCompactLayout Indicators(Size available, IndicatorMeasurement left,
        IndicatorMeasurement? right = null, double spacing = 0, bool split = false)
    {
        double minimum = right == null || split ? 16 : Math.Min(16, Math.Floor(available.Width / 2));
        double leftMinimum = Math.Max(minimum, left.Width.Minimum);
        double rightMinimum = right == null ? 0 : Math.Max(minimum, right.Value.Width.Minimum);
        // Reserve both requested minima while they fit. Under pressure keep both icons
        // usable and share the remaining space using the normal two-sided layout.
        if (!split && right != null && leftMinimum + rightMinimum > available.Width)
            leftMinimum = rightMinimum = minimum;
        return Arrange(left.Provider, right?.Provider, ModuleSurface.Indicator, null, available,
            left.Natural, right?.Natural, spacing, leftMinimum, rightMinimum, split, null,
            left.Width, right?.Width ?? default);
    }

    private static ModuleCompactLayout Arrange(IModuleLayoutProvider? first, IModuleLayoutProvider? second,
        ModuleSurface surface, Guid? noticeId, Size available, Size? left, Size? right, double spacing,
        double leftMinimum, double rightMinimum, bool split, Size? rightAvailable,
        CompactWidth leftWidth = default, CompactWidth rightWidth = default)
    {
        ModuleAllocation? Allocate(ModuleSide side, Size? natural, Size limit, double minimum)
        {
            if (natural is not { } size) return null;
            var space = new ModuleSpace(surface, limit, Side: side, IsSplit: split, NoticeId: noticeId)
            {
                NaturalSize = surface == ModuleSurface.Indicator ? size : null
            };
            var provider = side == ModuleSide.Left ? first : second;
            var ideal = space.Measure(provider);
            var height = Math.Max(ideal.Height ?? size.Height, surface == ModuleSurface.Indicator ? 0 : size.Height);
            var width = (side == ModuleSide.Left ? leftWidth : rightWidth).Resolve(size.Width, ideal.Width);
            return new(space, new Size(Math.Min(limit.Width, Math.Max(minimum, width)),
                                       Math.Min(limit.Height, height)));
        }

        var a = Allocate(ModuleSide.Left, left, available, leftMinimum);
        var b = Allocate(ModuleSide.Right, right, split ? rightAvailable ?? available : available, rightMinimum);
        bool paired = a != null && b != null && !split;
        double extra = available.Width - leftMinimum - rightMinimum;
        bool sequential = paired && extra < 0;
        double gap = paired ? Math.Max(0, Math.Min(spacing, extra)) : 0;
        if (paired && !sequential && a is { } l && b is { } r)
        {
            double room = available.Width - gap;
            // A fractional DIP need not be a fraction of a physical pixel. Keep
            // indicator allocations symmetric until the renderer rounds them.
            double half = surface == ModuleSurface.Indicator ? room / 2 : Math.Floor(room / 2);
            double share = Math.Min(l.Size.Width, Math.Max(leftMinimum, half));
            double w = Math.Min(r.Size.Width, Math.Max(rightMinimum, room - share));
            a = l with { Size = new Size(Math.Min(l.Size.Width, room - w), l.Size.Height) };
            b = r with { Size = new Size(w, r.Size.Height) };
        }
        var leading = a?.Size ?? default;
        var trailing = b?.Size ?? default;
        double width = sequential ? Math.Max(leading.Width, trailing.Width) : leading.Width + trailing.Width + gap;
        return new ModuleCompactLayout
        {
            Leading = a, Trailing = b, Spacing = gap, Sequential = sequential,
            Size = new Size(width, Math.Max(leading.Height, trailing.Height))
        };
    }

    public void Deliver(IModuleLayoutProvider? provider) => Deliver(provider, provider);

    public void Deliver(IModuleLayoutProvider? left, IModuleLayoutProvider? right)
    {
        Leading?.Deliver(left);
        Trailing?.Deliver(right);
    }
}
