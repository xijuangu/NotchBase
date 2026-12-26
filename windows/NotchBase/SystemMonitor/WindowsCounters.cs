using System;
using System.Runtime.InteropServices;

namespace NotchBase.SystemMonitor;

internal sealed class WindowsCounters
{
    private const int SystemProcessorPerformanceInformation = 8;
    private bool perProcessor = true;

    public SystemReading Read(bool detailed)
    {
        var memory = new MemoryStatus { Length = (uint)Marshal.SizeOf<MemoryStatus>() };
        GlobalMemoryStatusEx(ref memory);
        ProcessorTimes? cpu = GetSystemTimes(out long idle, out long kernel, out long user)
            ? new(idle, kernel, user) : null;
        return new(cpu, detailed && perProcessor ? ReadCores() : [], memory.TotalPhysical, memory.AvailablePhysical);
    }

    // GetSystemTimes supplies the aggregate even on systems where this optional
    // per-processor table is missing or uses an unfamiliar record size.
    private ProcessorTimes[] ReadCores()
    {
        try
        {
            var count = GetActiveProcessorCount(ushort.MaxValue);
            if (count > 0)
            {
                var cores = new ProcessorTimes[count];
                int length = Marshal.SizeOf<ProcessorTimes>() * cores.Length;
                if (NtQuerySystemInformation(SystemProcessorPerformanceInformation, cores, length, out int bytes) == 0
                    && bytes == length) return cores;
            }
        }
        catch (Exception error) when (error is EntryPointNotFoundException or DllNotFoundException) { }
        perProcessor = false;
        return [];
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MemoryStatus
    {
        public uint Length, Load;
        public ulong TotalPhysical, AvailablePhysical, TotalPage, AvailablePage, TotalVirtual, AvailableVirtual, Extended;
    }

    [DllImport("kernel32.dll")] private static extern bool GlobalMemoryStatusEx(ref MemoryStatus memory);
    [DllImport("kernel32.dll")] private static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
    [DllImport("kernel32.dll")] private static extern uint GetActiveProcessorCount(ushort groupNumber);
    [DllImport("ntdll.dll")]
    private static extern int NtQuerySystemInformation(int informationClass, [Out] ProcessorTimes[] info,
        int length, out int returned);
}
