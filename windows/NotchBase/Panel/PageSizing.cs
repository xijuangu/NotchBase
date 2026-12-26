using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using NotchBase.Core;
using NotchBase.SDK;

namespace NotchBase.Desktop;

internal sealed partial class IslandWindow
{
    private sealed class SizedCard(string id, IModuleLayoutProvider? provider, FrameworkElement view)
    {
        public string Id { get; } = id;
        public IModuleLayoutProvider? Provider { get; } = provider;
        public Border Content { get; } = new() { Child = view, ClipToBounds = true };
        public ModuleAllocation? Delivered { get; set; }
    }

    private readonly List<SizedCard> sizedCards = [];
    private PanelWidth widthTier;
    private double pageWidth = 412, scrollbar;
    private ModuleSpace cardSpace;

    private FrameworkElement FitCard(string id, FrameworkElement view)
    {
        var provider = host.LayoutProvider(id);
        if (provider == null && id is not (Workspace.Monitor or Workspace.Timer or Workspace.Links)) return view;
        var card = new SizedCard(id, provider, view);
        sizedCards.Add(card);
        // Built-in controls reflow in place on WPF SizeChanged. SDK modules receive the allocation.
        if (provider == null) return card.Content;
        card.Content.Loaded += (_, _) => Deliver(card);
        card.Content.SizeChanged += (_, _) => Deliver(card);
        return card.Content;
    }

    private void Deliver(SizedCard card)
    {
        if (card.Provider == null || disposed || !Session.Expanded || !card.Content.IsLoaded || !sizedCards.Contains(card) ||
            host.LayoutProvider(card.Id) != card.Provider) return;
        var next = new ModuleAllocation(cardSpace, card.Content.RenderSize);
        if (card.Delivered == next) return;
        card.Delivered = next;
        next.Deliver(card.Provider);
    }

    private void MeasurePage(double bar)
    {
        scrollbar = bar;
        widthTier = Options.PanelWidth;
        pageWidth = CompactWidthLimit;
        if (sizedCards.Count == 0) return;
        var page = new PageMeasurement(widthTier, current.Work.Width, current.Scale, bar);
        var viewport = Math.Max(0, MaxHeightDip - HeaderHeight - PageMeasurement.PageInset);
        // The card reserves a 22 DIP header, a 7 DIP gap, 20 DIP padding and two borders.
        cardSpace = new(ModuleSurface.Card, new(page.ContentLimit, Math.Max(0, viewport - 51)),
                        new(page.ContentLimit + 2 * PageMeasurement.CardInset, viewport));
        double requested = 0;
        foreach (var card in sizedCards)
        {
            var ideal = card.Provider == null ? BuiltInSize(card.Id, cardSpace) : cardSpace.Measure(card.Provider);
            requested = Math.Max(requested, ideal.Width ?? 0);
            card.Content.MinHeight = Math.Min(cardSpace.Available.Height, ideal.Height ?? 0);
        }
        pageWidth = Math.Min(current.Width, page.FrameWidth(requested));
    }

    // Keep the same ScrollViewer, card controls, keyboard focus and drop handlers on a width change.
    private bool ResizePage()
    {
        if (disposed || host.Busy || !Session.Expanded || Session.Page != lastPage || scroller == null ||
            layer.Children.Count != 1 || layer.Children[0] is not FrameworkElement view) return false;
        var viewport = scroller;
        viewport.MaxHeight = MaxHeightDip - HeaderExtent;
        MeasurePage(ScrollbarWidth(viewport));
        double old = Surface.ActualWidth;
        if (Wide < old) Session.ProtectResize(Native.Now);
        view.Width = Wide;
        Surface.Width = Wide;
        Surface.BeginAnimation(WidthProperty, Motion && Math.Abs(Wide - old) > .9 ? PanelUi.Ease(old, Wide, 220) : null);
        PositionPanel();
        // New limits can leave a card's actual dimensions unchanged.
        Dispatcher.InvokeAsync(() =>
        {
            if (viewport == scroller) foreach (var card in sizedCards) Deliver(card);
        }, DispatcherPriority.Loaded);
        return true;
    }

    private static double ScrollbarWidth(ScrollViewer viewport) =>
        viewport.ComputedVerticalScrollBarVisibility == Visibility.Visible
            ? Math.Max(0, viewport.ActualWidth - viewport.ViewportWidth) : 0;

    private void ScrollbarChanged(object sender, ScrollChangedEventArgs args)
    {
        if (sizedCards.Count == 0 || sender != scroller || args.OriginalSource != scroller || scroller == null ||
            Math.Abs(ScrollbarWidth(scroller) - scrollbar) < .5) return;
        // WPF can settle the viewport and the scrollbar in different passes.
        Dispatcher.InvokeAsync(() =>
        {
            if (sender == scroller && scroller != null && Math.Abs(ScrollbarWidth(scroller) - scrollbar) >= .5)
                ResizePage();
        }, DispatcherPriority.Loaded);
    }
}
