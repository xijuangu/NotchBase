using System;
using System.Runtime.InteropServices;

namespace NotchBase.Desktop;

internal sealed record Usage(double? Cpu, double[] Cores, ulong Total, ulong Available)
{
    public double Memory => Total == 0 ? 0 : (double)(Total - Available) / Total;
}

/// One delta per visible refresh. No background process or performance counter subscription.
internal sealed class Sampling
{
    private Counters lastTotal;
    private readonly Counters[] last = new Counters[Math.Max(1, Environment.ProcessorCount)];
    private readonly Counters[] current = new Counters[Math.Max(1, Environment.ProcessorCount)];
    private bool perProcessor = true;
    private bool fresh = true;
    public void Suspend() => fresh = true;

    public Usage Read(bool detailed)
    {
        var memory = new MemoryStatus { Length = (uint)Marshal.SizeOf<MemoryStatus>() };
        GlobalMemoryStatusEx(ref memory);
        double? cpu = null;
        if (GetSystemTimes(out var idle, out var kernel, out var user))
        {
            var total = new Counters { Idle = idle, Kernel = kernel, User = user };
            if (!fresh) cpu = Busy(total, lastTotal);
            lastTotal = total;
        }
        double[] cores = [];
        if (detailed && perProcessor)
        {
            try
            {
                int length = Marshal.SizeOf<Counters>() * current.Length;
                if (NtQuerySystemInformation(8, current, length, out int bytes) == 0 && bytes == length)
                {
                    if (!fresh && last[0].Kernel != 0)
                    {
                        cores = new double[current.Length];
                        for (int i = 0; i < current.Length; i++) cores[i] = Busy(current[i], last[i]);
                    }
                    current.CopyTo(last, 0);
                }
                else perProcessor = false;
            }
            catch (EntryPointNotFoundException) { perProcessor = false; }
        }
        else last[0] = default;
        fresh = false;
        return new Usage(cpu, cores, memory.TotalPhysical, Math.Min(memory.AvailablePhysical, memory.TotalPhysical));
    }

    private static double Busy(Counters sample, Counters prior)
    {
        long delta = sample.Kernel - prior.Kernel + sample.User - prior.User;
        return delta <= 0 ? 0 : Math.Clamp(1 - (sample.Idle - prior.Idle) / (double)delta, 0, 1);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MemoryStatus
    {
        public uint Length, Load;
        public ulong TotalPhysical, AvailablePhysical, TotalPage, AvailablePage, TotalVirtual, AvailableVirtual, Extended;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Counters
    {
        public long Idle, Kernel, User, Dpc, Interrupt;
        public uint InterruptCount;
    }

    [DllImport("kernel32.dll")] private static extern bool GlobalMemoryStatusEx(ref MemoryStatus memory);
    [DllImport("kernel32.dll")] private static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
    [DllImport("ntdll.dll")]
    private static extern int NtQuerySystemInformation(int infoClass, [Out] Counters[] info, int length, out int returned);
}
