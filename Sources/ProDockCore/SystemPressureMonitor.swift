import Foundation
import Darwin

public enum MemoryPressureLevel: String, Codable, Equatable, Sendable {
    case normal
    case elevated
    case critical

    public var badgeText: String {
        switch self {
        case .normal: return "NORMAL"
        case .elevated: return "TINGGI"
        case .critical: return "KRITIS"
        }
    }
}

public struct AppMemoryGroup: Codable, Identifiable, Equatable, Sendable {
    public var id: String { appName }
    public let appName: String
    public let processCount: Int
    public let totalRSSBytes: Int64
    public let pids: [Int32]
    public let isSuspendableCLI: Bool

    public init(
        appName: String,
        processCount: Int,
        totalRSSBytes: Int64,
        pids: [Int32],
        isSuspendableCLI: Bool
    ) {
        self.appName = appName
        self.processCount = processCount
        self.totalRSSBytes = totalRSSBytes
        self.pids = pids
        self.isSuspendableCLI = isSuspendableCLI
    }
}

public struct SystemPressureSnapshot: Codable, Equatable, Sendable {
    public let physicalMemoryBytes: Int64
    public let activeBytes: Int64
    public let wiredBytes: Int64
    public let compressedBytes: Int64
    public let freeBytes: Int64
    public let swapTotalBytes: Int64
    public let swapUsedBytes: Int64
    public let swapFreeBytes: Int64
    public let memoryPressureLevel: MemoryPressureLevel
    public let swapStarvationRisk: Bool
    public let internalFreeBytes: Int64
    public let topMemoryApps: [AppMemoryGroup]
    public let advisoryMessage: String
    public let measuredAt: Date

    public init(
        physicalMemoryBytes: Int64,
        activeBytes: Int64,
        wiredBytes: Int64,
        compressedBytes: Int64,
        freeBytes: Int64,
        swapTotalBytes: Int64,
        swapUsedBytes: Int64,
        swapFreeBytes: Int64,
        memoryPressureLevel: MemoryPressureLevel,
        swapStarvationRisk: Bool,
        internalFreeBytes: Int64,
        topMemoryApps: [AppMemoryGroup],
        advisoryMessage: String,
        measuredAt: Date = Date()
    ) {
        self.physicalMemoryBytes = physicalMemoryBytes
        self.activeBytes = activeBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.freeBytes = freeBytes
        self.swapTotalBytes = swapTotalBytes
        self.swapUsedBytes = swapUsedBytes
        self.swapFreeBytes = swapFreeBytes
        self.memoryPressureLevel = memoryPressureLevel
        self.swapStarvationRisk = swapStarvationRisk
        self.internalFreeBytes = internalFreeBytes
        self.topMemoryApps = topMemoryApps
        self.advisoryMessage = advisoryMessage
        self.measuredAt = measuredAt
    }
}

public final class SystemPressureMonitor: @unchecked Sendable {
    private let shell: ShellRunning

    public init(shell: ShellRunning = ShellRunner.shared) {
        self.shell = shell
    }

    public func inspect(internalFreeBytes: Int64, topLimit: Int = 6) -> SystemPressureSnapshot {
        let physical = Int64(ProcessInfo.processInfo.physicalMemory)
        let vm = readMachVMStats()
        let swap = readSwapUsage()

        let eval = Self.evaluatePressure(
            physicalBytes: physical,
            compressedBytes: vm.compressedBytes,
            freeBytes: vm.freeBytes,
            swapUsedBytes: swap.usedBytes,
            internalFreeBytes: internalFreeBytes
        )

        let psRes = shell.run(executable: "/bin/ps", arguments: ["-axo", "pid=,rss=,args="], timeout: 3.0)
        let topApps = Self.groupMemoryConsumers(from: psRes.stdout, selfPID: getpid(), limit: topLimit)

        return SystemPressureSnapshot(
            physicalMemoryBytes: physical,
            activeBytes: vm.activeBytes,
            wiredBytes: vm.wiredBytes,
            compressedBytes: vm.compressedBytes,
            freeBytes: vm.freeBytes,
            swapTotalBytes: swap.totalBytes,
            swapUsedBytes: swap.usedBytes,
            swapFreeBytes: swap.freeBytes,
            memoryPressureLevel: eval.level,
            swapStarvationRisk: eval.swapStarvationRisk,
            internalFreeBytes: internalFreeBytes,
            topMemoryApps: topApps,
            advisoryMessage: eval.advisory
        )
    }

    public static func evaluatePressure(
        physicalBytes: Int64,
        compressedBytes: Int64,
        freeBytes: Int64,
        swapUsedBytes: Int64,
        internalFreeBytes: Int64
    ) -> (level: MemoryPressureLevel, swapStarvationRisk: Bool, advisory: String) {
        let oneGB: Int64 = 1_073_741_824
        let halfGB: Int64 = 536_870_912
        let twoGB: Int64 = 2 * oneGB
        let fifteenGB: Int64 = 15 * oneGB

        let compressedRatio = physicalBytes > 0 ? Double(compressedBytes) / Double(physicalBytes) : 0.0
        let swapStarvation = (internalFreeBytes > 0 && internalFreeBytes < fifteenGB)
            && (swapUsedBytes >= halfGB || compressedRatio >= 0.25)

        let level: MemoryPressureLevel
        if swapUsedBytes >= twoGB || compressedRatio >= 0.45 || (swapUsedBytes >= oneGB && internalFreeBytes > 0 && internalFreeBytes < fifteenGB) {
            level = .critical
        } else if swapUsedBytes >= halfGB || compressedRatio >= 0.25 {
            level = .elevated
        } else {
            level = .normal
        }

        let advisory: String
        if swapStarvation {
            advisory = "Risiko Swap Starvation: Swap \(DiskSpaceInfo.formatBytes(swapUsedBytes)) & RAM terkompresi \(DiskSpaceInfo.formatBytes(compressedBytes)) sementara disk internal tersisa \(DiskSpaceInfo.formatBytes(internalFreeBytes)). Tutup/batasi aplikasi atau legakan SSD internal."
        } else if level == .critical {
            advisory = "Tekanan memori kritis: \(DiskSpaceInfo.formatBytes(compressedBytes)) terkompresi + swap \(DiskSpaceInfo.formatBytes(swapUsedBytes)). Kurangi tab browser atau sesi agen AI paralel."
        } else if level == .elevated {
            advisory = "Tekanan memori tinggi: \(DiskSpaceInfo.formatBytes(compressedBytes)) terkompresi, swap \(DiskSpaceInfo.formatBytes(swapUsedBytes))."
        } else {
            advisory = "Memori & swap sistem berada pada kondisi normal."
        }

        return (level, swapStarvation, advisory)
    }

    public static func groupMemoryConsumers(from psOutput: String, selfPID: Int32, limit: Int = 6) -> [AppMemoryGroup] {
        struct Acc {
            var count: Int = 0
            var totalRSS: Int64 = 0
            var pids: [Int32] = []
            var cliEligible: Bool = false
        }
        var grouped: [String: Acc] = [:]

        for line in psOutput.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count == 3,
                  let pid = Int32(parts[0]),
                  let rssKB = Int64(parts[1]),
                  rssKB > 0 else {
                continue
            }
            let args = String(parts[2]).trimmingCharacters(in: .whitespaces)
            let appName: String
            if let appRange = args.range(of: ".app/Contents/") {
                let beforeApp = String(args[..<appRange.lowerBound])
                appName = URL(fileURLWithPath: beforeApp).lastPathComponent
            } else {
                let firstTok = String(args.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace }).first ?? Substring(args))
                appName = URL(fileURLWithPath: firstTok).lastPathComponent
            }
            guard !appName.isEmpty else { continue }

            var acc = grouped[appName] ?? Acc()
            acc.count += 1
            acc.totalRSS += rssKB * 1024
            acc.pids.append(pid)
            if ProcessInspector.isSuspendableCLIProcess(pid: pid, command: appName, fullCommand: args, selfPID: selfPID) {
                acc.cliEligible = true
            }
            grouped[appName] = acc
        }

        return grouped.map { name, acc in
            AppMemoryGroup(
                appName: name,
                processCount: acc.count,
                totalRSSBytes: acc.totalRSS,
                pids: acc.pids,
                isSuspendableCLI: acc.cliEligible
            )
        }
        .sorted {
            if $0.totalRSSBytes != $1.totalRSSBytes {
                return $0.totalRSSBytes > $1.totalRSSBytes
            }
            return $0.appName < $1.appName
        }
        .prefix(max(1, limit))
        .map { $0 }
    }

    private func readMachVMStats() -> (activeBytes: Int64, wiredBytes: Int64, compressedBytes: Int64, freeBytes: Int64) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else {
            return (0, 0, 0, 0)
        }
        let pageSize = Int64(vm_kernel_page_size)
        return (
            Int64(stats.active_count) * pageSize,
            Int64(stats.wire_count) * pageSize,
            Int64(stats.compressor_page_count) * pageSize,
            Int64(stats.free_count) * pageSize
        )
    }

    private func readSwapUsage() -> (totalBytes: Int64, usedBytes: Int64, freeBytes: Int64) {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        let rc = sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        guard rc == 0 else {
            return (0, 0, 0)
        }
        return (Int64(swap.xsu_total), Int64(swap.xsu_used), Int64(swap.xsu_avail))
    }
}
