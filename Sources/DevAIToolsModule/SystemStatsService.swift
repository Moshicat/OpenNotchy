import Foundation
import Darwin
import SwiftUI
import OpenNotchyCore

/// Memory pressure classification derived from RAM utilization.
public enum MemoryPressureLevel: String, Codable, Equatable, Sendable {
    case nominal
    case warning
    case critical

    public var label: String {
        switch self {
        case .nominal: return "Nominal"
        case .warning: return "Elevated"
        case .critical: return "High"
        }
    }

    public var color: Color {
        switch self {
        case .nominal: return NotchTheme.accentGreen
        case .warning: return NotchTheme.accentOrange
        case .critical: return NotchTheme.accentRed
        }
    }
}

/// Thermal state wrapper matching `ProcessInfo.ThermalState`.
public enum SystemThermalLevel: String, Codable, Equatable, Sendable {
    case nominal
    case fair
    case serious
    case critical

    public init(thermalState: ProcessInfo.ThermalState) {
        switch thermalState {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }

    public var label: String {
        switch self {
        case .nominal: return "Nominal"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Critical"
        }
    }

    public var color: Color {
        switch self {
        case .nominal: return NotchTheme.accentGreen
        case .fair: return NotchTheme.accentBlue
        case .serious: return NotchTheme.accentOrange
        case .critical: return NotchTheme.accentRed
        }
    }
}

/// Raw Mach CPU load tick counters.
public struct CPUTicksSample: Equatable, Sendable {
    public let user: UInt32
    public let system: UInt32
    public let idle: UInt32
    public let nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

/// Point-in-time snapshot of macOS CPU, memory, network, and thermal telemetry.
public struct SystemStatsSnapshot: Equatable, Sendable {
    public let timestamp: Date
    public let cpuUsagePercent: Double
    public let memoryUsedBytes: UInt64
    public let memoryTotalBytes: UInt64
    public let memoryUsagePercent: Double
    public let memoryPressure: MemoryPressureLevel
    public let networkRxBytesPerSec: Double
    public let networkTxBytesPerSec: Double
    public let thermalLevel: SystemThermalLevel

    public init(
        timestamp: Date = Date(),
        cpuUsagePercent: Double = 0,
        memoryUsedBytes: UInt64 = 0,
        memoryTotalBytes: UInt64 = 0,
        memoryUsagePercent: Double = 0,
        memoryPressure: MemoryPressureLevel = .nominal,
        networkRxBytesPerSec: Double = 0,
        networkTxBytesPerSec: Double = 0,
        thermalLevel: SystemThermalLevel = .nominal
    ) {
        self.timestamp = timestamp
        self.cpuUsagePercent = cpuUsagePercent
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.memoryUsagePercent = memoryUsagePercent
        self.memoryPressure = memoryPressure
        self.networkRxBytesPerSec = networkRxBytesPerSec
        self.networkTxBytesPerSec = networkTxBytesPerSec
        self.thermalLevel = thermalLevel
    }
}

/// Pure formatting and delta-calculation helpers for system stats.
public enum SystemStatsFormatter {
    public static func formatBytes(_ bytes: UInt64) -> String {
        let value = Double(bytes)
        let gb = 1_073_741_824.0
        let mb = 1_048_576.0
        let kb = 1_024.0

        if value >= gb {
            return String(format: "%.1f GB", value / gb)
        }
        if value >= mb {
            return String(format: "%.0f MB", value / mb)
        }
        if value >= kb {
            return String(format: "%.0f KB", value / kb)
        }
        return "\(bytes) B"
    }

    public static func formatRate(_ bytesPerSec: Double) -> String {
        let safe = max(0, bytesPerSec)
        let mb = 1_048_576.0
        let kb = 1_024.0

        if safe >= mb {
            return String(format: "%.1f MB/s", safe / mb)
        }
        if safe >= kb {
            return String(format: "%.0f KB/s", safe / kb)
        }
        return String(format: "%.0f B/s", safe)
    }

    public static func formatPercent(_ value: Double) -> String {
        let clamped = min(100.0, max(0.0, value))
        return String(format: "%.0f%%", clamped)
    }

    public static func computeCPUPercent(previous: CPUTicksSample, current: CPUTicksSample) -> Double {
        let userDelta = Double(current.user &- previous.user)
        let systemDelta = Double(current.system &- previous.system)
        let idleDelta = Double(current.idle &- previous.idle)
        let niceDelta = Double(current.nice &- previous.nice)

        let total = userDelta + systemDelta + idleDelta + niceDelta
        guard total > 0 else { return 0 }
        let busy = userDelta + systemDelta + niceDelta
        return min(100.0, max(0.0, (busy / total) * 100.0))
    }

    public static func computeMemoryPressure(usedBytes: UInt64, totalBytes: UInt64) -> MemoryPressureLevel {
        guard totalBytes > 0 else { return .nominal }
        let ratio = Double(usedBytes) / Double(totalBytes)
        if ratio >= 0.85 {
            return .critical
        }
        if ratio >= 0.70 {
            return .warning
        }
        return .nominal
    }
}

/// Reads real macOS CPU, RAM, Network RX/TX, and Thermal telemetry with rolling sparkline histories.
@MainActor
public final class SystemStatsService: ObservableObject {
    @Published public private(set) var current: SystemStatsSnapshot
    @Published public private(set) var cpuHistory: [Double] = []
    @Published public private(set) var memoryHistory: [Double] = []
    @Published public private(set) var networkRxHistory: [Double] = []
    @Published public private(set) var networkTxHistory: [Double] = []
    @Published public private(set) var isMonitoring: Bool = false

    private let maxHistoryPoints: Int
    private var previousCPUTicks: CPUTicksSample?
    private var previousNetworkTotals: (rx: UInt64, tx: UInt64, timestamp: Date)?
    private var monitorTask: Task<Void, Never>?

    public init(maxHistoryPoints: Int = 30) {
        self.maxHistoryPoints = max(5, maxHistoryPoints)
        self.current = SystemStatsSnapshot(
            memoryTotalBytes: ProcessInfo.processInfo.physicalMemory,
            thermalLevel: SystemThermalLevel(thermalState: ProcessInfo.processInfo.thermalState)
        )
    }

    deinit {
        monitorTask?.cancel()
    }

    public func startMonitoring(interval: TimeInterval = 2.0) {
        stopMonitoring()
        let safeInterval = max(0.5, interval)
        isMonitoring = true
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.sampleNow()
                try? await Task.sleep(nanoseconds: UInt64(safeInterval * 1_000_000_000))
            }
        }
    }

    public func stopMonitoring() {
        monitorTask?.cancel()
        monitorTask = nil
        isMonitoring = false
    }

    public func sampleNow() {
        let now = Date()

        // 1. CPU usage via Mach HOST_CPU_LOAD_INFO delta
        let cpuPercent: Double
        if let ticks = Self.readCPUTicks() {
            if let prev = previousCPUTicks {
                cpuPercent = SystemStatsFormatter.computeCPUPercent(previous: prev, current: ticks)
            } else {
                cpuPercent = 0
            }
            previousCPUTicks = ticks
        } else {
            cpuPercent = current.cpuUsagePercent
        }

        // 2. Memory usage via vm_statistics64 + physicalMemory
        let totalRAM = ProcessInfo.processInfo.physicalMemory
        let usedRAM = Self.readUsedMemoryBytes() ?? current.memoryUsedBytes
        let memPercent = totalRAM > 0 ? min(100.0, (Double(usedRAM) / Double(totalRAM)) * 100.0) : 0
        let pressure = SystemStatsFormatter.computeMemoryPressure(usedBytes: usedRAM, totalBytes: totalRAM)

        // 3. Network RX/TX rates via getifaddrs
        var rxRate: Double = 0
        var txRate: Double = 0
        let totals = Self.readNetworkByteTotals()
        if let prev = previousNetworkTotals {
            let elapsed = now.timeIntervalSince(prev.timestamp)
            if elapsed > 0.05 {
                let rxDelta = totals.rx >= prev.rx ? totals.rx - prev.rx : 0
                let txDelta = totals.tx >= prev.tx ? totals.tx - prev.tx : 0
                rxRate = Double(rxDelta) / elapsed
                txRate = Double(txDelta) / elapsed
            }
        }
        previousNetworkTotals = (totals.rx, totals.tx, now)

        // 4. Thermal state
        let thermal = SystemThermalLevel(thermalState: ProcessInfo.processInfo.thermalState)

        let snapshot = SystemStatsSnapshot(
            timestamp: now,
            cpuUsagePercent: cpuPercent,
            memoryUsedBytes: usedRAM,
            memoryTotalBytes: totalRAM,
            memoryUsagePercent: memPercent,
            memoryPressure: pressure,
            networkRxBytesPerSec: rxRate,
            networkTxBytesPerSec: txRate,
            thermalLevel: thermal
        )
        current = snapshot

        appendHistory(&cpuHistory, value: cpuPercent)
        appendHistory(&memoryHistory, value: memPercent)
        appendHistory(&networkRxHistory, value: rxRate)
        appendHistory(&networkTxHistory, value: txRate)
    }

    private func appendHistory(_ array: inout [Double], value: Double) {
        array.append(value)
        if array.count > maxHistoryPoints {
            array.removeFirst(array.count - maxHistoryPoints)
        }
    }

    private static func readCPUTicks() -> CPUTicksSample? {
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        var cpuInfo = host_cpu_load_info_data_t()
        let result = withUnsafeMutablePointer(to: &cpuInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPUTicksSample(
            user: cpuInfo.cpu_ticks.0,
            system: cpuInfo.cpu_ticks.1,
            idle: cpuInfo.cpu_ticks.2,
            nice: cpuInfo.cpu_ticks.3
        )
    }

    private static func readUsedMemoryBytes() -> UInt64? {
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else {
            return nil
        }

        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        var vmStats = vm_statistics64_data_t()
        let result = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let active = UInt64(vmStats.active_count)
        let wired = UInt64(vmStats.wire_count)
        let compressed = UInt64(vmStats.compressor_page_count)
        return (active + wired + compressed) * UInt64(pageSize)
    }

    private static func readNetworkByteTotals() -> (rx: UInt64, tx: UInt64) {
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return (0, 0)
        }
        defer { freeifaddrs(firstAddr) }

        var totalRx: UInt64 = 0
        var totalTx: UInt64 = 0

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let ptr = cursor {
            let interface = ptr.pointee
            let flags = Int32(interface.ifa_flags)
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            let isUp = (flags & IFF_UP) != 0

            if isUp && !isLoopback,
               let addr = interface.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               let dataPtr = interface.ifa_data {
                let networkData = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                totalRx &+= UInt64(networkData.ifi_ibytes)
                totalTx &+= UInt64(networkData.ifi_obytes)
            }
            cursor = interface.ifa_next
        }

        return (totalRx, totalTx)
    }
}
