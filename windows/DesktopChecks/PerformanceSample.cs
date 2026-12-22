using System;
using System.Diagnostics;

namespace NotchBase.Desktop;

internal readonly record struct Latency(double P50, double P95)
{
    // Median and nearest-rank p95. Call after the timing interval.
    public static Latency From(double[] milliseconds)
    {
        Array.Sort(milliseconds);
        int count = milliseconds.Length;
        double median = (milliseconds[(count - 1) / 2] + milliseconds[count / 2]) / 2;
        return new(Math.Round(median, 3), Math.Round(milliseconds[(int)Math.Ceiling(count * .95) - 1], 3));
    }
}

internal readonly record struct PerformanceSample(long At, TimeSpan Cpu, long WorkingSet, long Private,
    long Managed, long Allocated)
{
    public static PerformanceSample Take()
    {
        using var current = Process.GetCurrentProcess();
        return new(Stopwatch.GetTimestamp(), current.TotalProcessorTime, current.WorkingSet64,
            current.PrivateMemorySize64, GC.GetTotalMemory(false), GC.GetTotalAllocatedBytes(true));
    }

    public object Since(PerformanceSample start)
    {
        static double MiB(long bytes) => Math.Round(bytes / 1048576d, 3);
        return new
        {
            elapsedMs = Math.Round(Stopwatch.GetElapsedTime(start.At, At).TotalMilliseconds, 2),
            cpuMs = Math.Round((Cpu - start.Cpu).TotalMilliseconds, 2),
            workingSetMiB = new[] { MiB(start.WorkingSet), MiB(WorkingSet) },
            privateMiB = new[] { MiB(start.Private), MiB(Private) },
            managedMiB = new[] { MiB(start.Managed), MiB(Managed) },
            allocatedMiB = MiB(Allocated - start.Allocated)
        };
    }
}
