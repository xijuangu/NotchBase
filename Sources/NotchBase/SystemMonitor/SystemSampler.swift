import Foundation

/// 一个逻辑核心的累计 tick。每个 32 位计数器都可能独立回绕。
struct CPUTicks: Sendable {
    let user: UInt32
    let system: UInt32
    let idle: UInt32
    let nice: UInt32
}

struct CPULoad: Equatable, Sendable {
    let total: Double
    let cores: [Double]

    static func between(_ previous: [CPUTicks], _ current: [CPUTicks]) -> Self? {
        guard !previous.isEmpty, previous.count == current.count else { return nil }
        var busyTotal: UInt64 = 0
        var elapsedTotal: UInt64 = 0
        var cores: [Double] = []
        cores.reserveCapacity(current.count)
        for (a, b) in zip(previous, current) {
            let busy = UInt64(b.user &- a.user) + UInt64(b.system &- a.system) + UInt64(b.nice &- a.nice)
            let elapsed = busy + UInt64(b.idle &- a.idle)
            // 正常采样间隔内不可能累计数十亿 tick。计数器重置后从下一次重新计算。
            guard elapsed <= UInt64(UInt32.max / 2) else { return nil }
            cores.append(elapsed > 0 ? Double(busy) / Double(elapsed) : 0)
            busyTotal += busy
            elapsedTotal += elapsed
        }
        guard elapsedTotal > 0 else { return nil }
        return Self(total: Double(busyTotal) / Double(elapsedTotal), cores: cores)
    }
}

struct MemoryUsage: Equatable, Sendable {
    let app: UInt64
    let wired: UInt64
    let compressed: UInt64
    var used: UInt64 { app + wired + compressed }
}

/// 每轮采样合并成一个快照。nil 区分等待基线、系统暂不可读与实际为零。
struct SystemSample: Equatable, Sendable {
    var cpu: CPULoad?
    var memory: MemoryUsage?
}

/// 一个采样任务持有一份基线。停止、变更间隔后不使用旧的 tick 计算平均值。
struct SystemSampler: Sendable {
    private var previous: [CPUTicks] = []

    mutating func read() -> SystemSample {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let ticks = Self.readCPUTicks(host)
        defer { previous = ticks }
        return SystemSample(cpu: CPULoad.between(previous, ticks), memory: Self.readMemory(host))
    }

    private static func readCPUTicks(_ host: host_t) -> [CPUTicks] {
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        var coreCount: natural_t = 0
        let result = host_processor_info(
            host, processor_flavor_t(PROCESSOR_CPU_LOAD_INFO), &coreCount, &info, &infoCount
        )
        guard result == KERN_SUCCESS, let info else { return [] }
        defer {
            let size = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), size)
        }
        guard Int(coreCount) <= Int(infoCount) / Int(CPU_STATE_MAX) else { return [] }
        return (0..<Int(coreCount)).map { core in
            let base = core * Int(CPU_STATE_MAX)
            return CPUTicks(
                user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            )
        }
    }

    private static func readMemory(_ host: host_t) -> MemoryUsage? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, host_flavor_t(HOST_VM_INFO64), $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0 else { return nil }
        let bytesPerPage = UInt64(pageSize)
        return MemoryUsage(
            app: UInt64(stats.internal_page_count) * bytesPerPage,
            wired: UInt64(stats.wire_count) * bytesPerPage,
            compressed: UInt64(stats.compressor_page_count) * bytesPerPage
        )
    }
}
