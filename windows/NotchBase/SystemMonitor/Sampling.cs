using System;
using System.Runtime.InteropServices;

namespace NotchBase.SystemMonitor;

internal readonly record struct SystemReading(ProcessorTimes? Cpu, ProcessorTimes[] Cores, ulong Total, ulong Available);

[StructLayout(LayoutKind.Sequential)]
internal struct ProcessorTimes(long idle, long kernel, long user)
{
    public long Idle = idle, Kernel = kernel, User = user;
    // Reserved tail of SYSTEM_PROCESSOR_PERFORMANCE_INFORMATION. Never interpret it.
    private long reserved1, reserved2;
    private uint reserved3;
}

internal sealed record Usage(double? Cpu, double[] Cores, ulong Total, ulong Available)
{
    public double[] BarValues(bool showCores) =>
        showCores && Cores.Length > 0 ? Cores : Cpu is double value ? [value] : [];
    public double Memory => Total == 0 ? 0 : (double)(Total - Available) / Total;
}

internal sealed class Sampling(Func<bool, SystemReading> read)
{
    private SystemReading? previous;
    public void Suspend() => previous = null;

    public Usage Read(bool detailed)
    {
        var prior = previous;
        var current = read(detailed);
        previous = current;
        double? cpu = current.Cpu is { } now && prior?.Cpu is { } then ? Busy(now, then) : null;
        double[] cores = [];
        if (detailed && prior?.Cores is { Length: > 0 } last && last.Length == current.Cores.Length)
        {
            cores = new double[last.Length];
            for (int i = 0; i < last.Length; i++)
            {
                if (Busy(current.Cores[i], last[i]) is not { } load) { cores = []; break; }
                cores[i] = load;
            }
        }
        return new Usage(cpu, cores, current.Total, Math.Min(current.Available, current.Total));
    }

    private static double? Busy(ProcessorTimes sample, ProcessorTimes prior)
    {
        long delta = sample.Kernel - prior.Kernel + sample.User - prior.User;
        return delta <= 0 ? null : Math.Clamp(1 - (sample.Idle - prior.Idle) / (double)delta, 0, 1);
    }
}
