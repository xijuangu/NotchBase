using System;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Threading;
using NotchBase.SDK;
using static NotchBase.SDK.ModuleCardUI;

namespace NotchBase.SystemMonitor;

[NotchModule("dev.notchbase.system-monitor", "CPU 与内存", Icon = "\uE950", Summary = "查看各核心负载与内存用量")]
public sealed partial class SystemMonitorModule : IDraftSettingsModule, IModuleLayoutProvider, ICompactViewProvider
{
    private readonly Sampling sampler;
    private readonly DispatcherTimer samples = new(DispatcherPriority.Background);
    private event Action<Usage>? changed;
    private IModuleContext? owner;
    private Usage? latest;
    private int cards;
    private bool detailed;
    private bool Motion => owner is IModuleActivity { ReduceMotion: false };
    private Options options = new();
    internal bool SamplingActive => samples.IsEnabled;

    public SystemMonitorModule() : this(new WindowsCounters().Read) { }

    internal SystemMonitorModule(Func<bool, SystemReading> read)
    {
        sampler = new Sampling(read);
        samples.Tick += (_, _) => Sample();
    }

    public ModuleSize IdealSize(ModuleSpace space) =>
        space.Surface == ModuleSurface.Card ? new(Width: space.Available.Width) : default;
    public void LayoutDidChange(ModuleAllocation allocation) { }

    public void Activate(IModuleContext context)
    {
        owner = context;
        options = Options.Load(context);
        var presentation = (IModulePresentation)context;
        presentation.VisibilityChanged += Visibility;
        presentation.Resumed += Restart;
        var activity = (IModuleActivity)context;
        activity.SettingsChanged += Reload;
        activity.SetCompactPriority(CompactPriority.Background);
        Visibility(presentation.IsVisible);
    }

    public void Deactivate()
    {
        if (owner is IModulePresentation presentation)
        {
            presentation.VisibilityChanged -= Visibility;
            presentation.Resumed -= Restart;
        }
        if (owner is IModuleActivity activity) activity.SettingsChanged -= Reload;
        owner = null;
        changed = null;
        Visibility(false);
    }

    private void Reload()
    {
        if (owner == null) return;
        options = Options.Load(owner);
        Restart();
    }

    private void Restart()
    {
        Visibility(false);
        if (owner is IModulePresentation { IsVisible: true }) Visibility(true);
    }

    private void Visibility(bool visible)
    {
        if (visible)
        {
            if (!samples.IsEnabled) Sample();
            return;
        }
        samples.Stop();
        sampler.Suspend();
        latest = null;
        detailed = false;
    }

    private void Sample()
    {
        if (owner is not IModulePresentation { IsVisible: true }) { Visibility(false); return; }
        bool needCores = cards > 0 && options.ShowCores;
        bool warming = needCores && !detailed;
        detailed = needCores;
        latest = sampler.Read(detailed);
        changed?.Invoke(latest);
        // Rates need two samples. A compact redraw must not postpone that second read.
        samples.Interval = TimeSpan.FromMilliseconds(warming || latest.Cpu == null ? 600 : options.Seconds * 1000);
        samples.Start();
    }

    private void Observe(FrameworkElement view, bool card, Action<Usage> draw)
    {
        if (latest != null) draw(latest);
        view.Loaded += (_, _) =>
        {
            changed += draw;
            if (card) cards++;
            if (card && options.ShowCores && !detailed && samples.IsEnabled) Sample();
            else if (latest != null) draw(latest);
        };
        view.Unloaded += (_, _) =>
        {
            changed -= draw;
            if (card) cards--;
        };
    }

    public FrameworkElement CreateCompactView(bool paired)
    {
        var cpu = Caption("—", paired ? 11 : 12, Ink, true);
        var memory = Caption("—", paired ? 11 : 12, Ink, true);
        Typography.SetNumeralAlignment(cpu, FontNumeralAlignment.Tabular);
        Typography.SetNumeralAlignment(memory, FontNumeralAlignment.Tabular);
        var divider = Block(Edge, .5);
        divider.Height = 12;
        divider.Width = paired ? 0 : 1;
        int gap = paired ? 2 : 5;
        var normalMemory = Paint(0x47C9FC);
        var high = Paint(0xFFB663);
        var processor = Gap(Glyph("\uE950", 12, Accent), 0, 0, gap);
        var chip = Gap(Glyph("\uE977", 12, normalMemory), 0, 0, gap);
        var row = Line(divider, Inline(processor, cpu), Inline(chip, memory));
        row.Width = paired ? 88 : 126;
        row.ClipToBounds = true;
        Observe(row, false, data =>
        {
            cpu.Text = data.Cpu is { } rate ? $"{rate * 100:0}%" : "—";
            memory.Text = $"{data.Memory * 100:0}%";
            processor.Foreground = data.Cpu > .85 ? high : Accent;
            chip.Foreground = data.Memory > .85 ? high : normalMemory;
            AutomationProperties.SetName(row, $"CPU {cpu.Text}，内存 {memory.Text}");
        });
        return row;
    }

    private sealed record Options(int Seconds = 2, bool ShowCores = true)
    {
        public static Options Load(IModuleContext context) => new(context.Read("SampleSeconds") switch
        {
            "1" => 1, "5" => 5, "10" => 10, _ => 2
        }, !bool.TryParse(context.Read("ShowCores"), out var show) || show);
    }

    public FrameworkElement CreateSettingsView(IModuleContext context)
    {
        var draft = (IModuleSettingsDraft)context;
        var current = draft.RestoringDefaults ? new Options() : Options.Load(context);
        void Apply(Options next)
        {
            current = next;
            draft.CanSave = context.Write("SampleSeconds", next.Seconds.ToString(CultureInfo.InvariantCulture))
                && context.Write("ShowCores", next.ShowCores.ToString());
        }
        if (draft.RestoringDefaults) Apply(current);
        var choice = ModuleSettingsUI.Choice("刷新间隔", current.Seconds,
            new[] { 1, 2, 5, 10 }.Select(n => (n, $"{n} 秒")), n => Apply(current with { Seconds = n }));
        var toggle = ModuleSettingsUI.Switch("显示各核心负载", current.ShowCores, v => Apply(current with { ShowCores = v }));
        return Stack(ModuleSettingsUI.Group([
            ModuleSettingsUI.Pair(ModuleSettingsUI.Label("刷新间隔"), choice),
            ModuleSettingsUI.Pair(ModuleSettingsUI.Label("显示各核心负载"), toggle)
        ]), ModuleSettingsUI.Label("面板和灵动岛都未显示此模块时，暂停采样。", 13, ModuleSettingsUI.Tone.Muted));
    }
}
