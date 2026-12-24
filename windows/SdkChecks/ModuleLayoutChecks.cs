using System.Windows;
using NotchBase.SDK;

internal static class ModuleLayoutChecks
{
    private sealed class Transfer : IModuleLayoutProvider
    {
        public ModuleSize Requested { get; set; } = new(180, 36);
        public bool Fails { get; set; }
        public List<ModuleAllocation> Allocations { get; } = [];
        public FrameworkElement CreateView(IModuleContext context) => new();
        public ModuleSize IdealSize(ModuleSpace space) => Fails ? throw new InvalidOperationException() : Requested;
        public void LayoutDidChange(ModuleAllocation allocation)
        {
            if (Fails) throw new InvalidOperationException();
            Allocations.Add(allocation);
        }
    }

    public static void Run(Action<bool, string> check)
    {
        var sample = new Transfer();
        var id = Guid.NewGuid();
        var available = new Size(101, 21);
        var text = new Size(48, 16);
        var row = ModuleCompactLayout.Resolve(sample, ModuleSurface.Notice, id, available, null, text, 12);
        row.Deliver(sample);
        var slot = new ModuleSpace(ModuleSurface.Notice, available, Side: ModuleSide.Right, NoticeId: id);
        check(row.Left == null && row.Right == available && row.Size == available &&
              sample.Allocations.SequenceEqual([new ModuleAllocation(slot, available)]),
              "one-sided notice keeps its identity, receives the whole line, and adds no gap");

        sample.Requested = new(double.NaN, double.NegativeInfinity);
        var invalid = ModuleCompactLayout.Resolve(sample, ModuleSurface.Notice, id, available, text, null, 12);
        check(sample.Requested.InvalidFields.SequenceEqual(["width", "height"]) && invalid.Size == text &&
              new ModuleSize(0, 18).Validated == new ModuleSize(Height: 18) &&
              new ModuleSize(68, -1).Validated == new ModuleSize(68),
              "invalid preferences report each field and preserve any valid dimension");

        sample.Requested = new(180);
        var title = ModuleCompactLayout.Resolve(sample, ModuleSurface.Title, id, available, text, text, 12, 46, 50);
        var narrow = ModuleCompactLayout.Resolve(sample, ModuleSurface.Title, id, available, text, text, 12, 52, 50);
        check(title.Left?.Width == 46 && title.Right?.Width == 50 && title.Spacing == 5 &&
              !title.Sequential && title.Size == new Size(101, 16) &&
              narrow.Sequential && narrow.Spacing == 0 && narrow.Left?.Width == 101 &&
              narrow.Right?.Width == 101 && narrow.Size.Width == 101,
              "the title first compresses the gap and then shows segments one by one");

        var sibling = new Transfer { Requested = new ModuleSize(42, 18) };
        sample.Allocations.Clear();
        var indicators = ModuleCompactLayout.Indicators(sample, sibling, available, new Size(16, 16), 17);
        indicators.Deliver(sample, sibling);
        check(sample.Allocations.Single().Space.Surface == ModuleSurface.Indicator &&
              sample.Allocations.Single().Size == new Size(42, 16) &&
              sibling.Allocations.Single().Size == new Size(42, 18) &&
              sibling.Allocations.Single().Space.Side == ModuleSide.Right,
              "each indicator receives only its own final allocation");

        sample.Fails = true;
        sibling.Allocations.Clear();
        var fallback = ModuleCompactLayout.Indicators(sample, sibling, available, new Size(16, 16), 17);
        fallback.Deliver(sample, sibling);
        check(fallback.Left == new Size(16, 16) && sibling.Allocations.Single().Size == new Size(42, 18) &&
              new ModuleSpace(ModuleSurface.Card, available).Measure(sample) == default,
              "a broken provider falls back to natural content and cannot suppress its sibling");

        var natural = new Size(62, 17);
        var fixedWidth = new IndicatorMeasurement(natural, sibling, CompactWidth.Fixed(127));
        var fit = new IndicatorMeasurement(natural, sibling, CompactWidth.ContentFit);
        var pair = ModuleCompactLayout.Indicators(new Size(260, 21), fixedWidth, fit);
        sibling.Allocations.Clear();
        pair.Deliver(sibling, sibling);
        check(pair.Left == new Size(127, 18) && pair.Right == new Size(62, 18) &&
              sibling.Allocations.All(a => a.Space.NaturalSize == natural),
              "an explicit width overrides the preferred width only, exposing the real content measurement");
        var range = CompactWidth.Flexible(72, 120);
        Size Allocate(double width) => ModuleCompactLayout.Indicators(new Size(200, 21),
            new IndicatorMeasurement(new Size(width, 17), Width: range)).Size;
        check(Allocate(23).Width == 72 && Allocate(91).Width == 91 && Allocate(140).Width == 120,
            "ranged indicators grow between the requested bounds");
        check(ModuleCompactLayout.Indicators(available, fixedWidth, fit).Size.Width == 101 &&
              ModuleCompactLayout.Indicators(available, new IndicatorMeasurement(natural, sibling)).Size.Width == 42,
            "the shared budget wins and automatic layout respects a legacy provider");

        var wide = new Size(380, 21);
        var other = new IndicatorMeasurement(new Size(220, 18));
        var fractional = ModuleCompactLayout.Indicators(new Size(167.25, 21), other, other);
        check(fractional.Left == fractional.Right && fractional.Size.Width == 167.25,
              "equal content shares fractional DIP budgets before WPF rounds to device pixels");
        foreach (var width in new[] { CompactWidth.Fixed(240), CompactWidth.Flexible(240, 260) })
        {
            var reserved = new IndicatorMeasurement(natural, Width: width);
            var left = ModuleCompactLayout.Indicators(wide, reserved, other);
            var right = ModuleCompactLayout.Indicators(wide, other, reserved);
            check(left.Left?.Width == 240 && left.Right?.Width == 140 &&
                  right.Right == left.Left && right.Left == left.Right,
                  "preserve a requested minimum on either side when the other indicator grows");
            var limited = ModuleCompactLayout.Indicators(wide, reserved, reserved);
            check(!limited.Sequential && limited.Left?.Width == 190 && limited.Right?.Width == 190,
                  "keep both controls usable when their minimums cannot fit together");
        }
    }
}
