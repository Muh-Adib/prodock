import Foundation
import Testing
@testable import ProDockCore

@Suite("ProDock System Pressure & Cache Relief Tests")
struct SystemPressureAndReliefTests {

    @Test("SystemPressureMonitor mendeteksi Risiko Swap Starvation saat swap tinggi dan disk internal < 15 GB")
    func systemPressureFlagsSwapStarvationWhenLowDiskAndHighSwap() {
        let oneGB: Int64 = 1_073_741_824
        let criticalEval = SystemPressureMonitor.evaluatePressure(
            physicalBytes: 16 * oneGB,
            compressedBytes: 7 * oneGB,
            freeBytes: 1 * oneGB,
            swapUsedBytes: Int64(1.7 * Double(oneGB)),
            internalFreeBytes: 11 * oneGB
        )
        #expect(criticalEval.level == .critical)
        #expect(criticalEval.swapStarvationRisk == true)
        #expect(criticalEval.advisory.contains("Swap Starvation"))

        let calmEval = SystemPressureMonitor.evaluatePressure(
            physicalBytes: 16 * oneGB,
            compressedBytes: oneGB,
            freeBytes: 6 * oneGB,
            swapUsedBytes: 64 * 1024 * 1024,
            internalFreeBytes: 45 * oneGB
        )
        #expect(calmEval.level == .normal)
        #expect(calmEval.swapStarvationRisk == false)
    }

    @Test("SystemPressureMonitor mengelompokkan konsumsi RAM per keluarga aplikasi tanpa terpotong")
    func systemPressureGroupsAppMemoryFamiliesAccurately() {
        let samplePS = """
          101   659408 /Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Helpers/Codex.app/Contents/MacOS/Codex
          102   200000 /Applications/ChatGPT.app/Contents/MacOS/ChatGPT
          201   400000 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
          202   300000 /Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Helper.app/Contents/MacOS/Helper
          301   150000 /usr/local/bin/claude --resume
        """
        let groups = SystemPressureMonitor.groupMemoryConsumers(from: samplePS, selfPID: 999, limit: 5)
        #expect(groups.count == 3)
        #expect(groups[0].appName == "ChatGPT")
        #expect(groups[0].processCount == 2)
        #expect(groups[0].totalRSSBytes == Int64(659408 + 200000) * 1024)
        #expect(groups[1].appName == "Google Chrome")
        #expect(groups[2].appName == "claude")
        #expect(groups[2].isSuspendableCLI == true)
    }

    @Test("InternalDiskAdvisor menolak penghapusan developer cache non-regeneratable")
    func developerCacheRadarRefusesNonRegeneratableItemsDuringClean() throws {
        let fm = FileManager.default
        let tmpRoot = fm.temporaryDirectory.appendingPathComponent("prodock-devcache-\(UUID().uuidString)", isDirectory: true)
        let safeDir = tmpRoot.appendingPathComponent("uv-cache", isDirectory: true)
        let agentDir = tmpRoot.appendingPathComponent("agent-brain", isDirectory: true)
        try fm.createDirectory(at: safeDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: agentDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpRoot) }

        try Data(repeating: 0x11, count: 4096).write(to: safeDir.appendingPathComponent("wheel.whl"))
        try Data(repeating: 0x22, count: 4096).write(to: agentDir.appendingPathComponent("session.json"))

        let items = [
            DeveloperCacheItem(
                name: "uv Cache",
                path: safeDir.path,
                sizeBytes: 4096,
                category: .regeneratableCache,
                safeToCleanDirectly: true,
                hint: "safe"
            ),
            DeveloperCacheItem(
                name: "Agent Brain",
                path: agentDir.path,
                sizeBytes: 4096,
                category: .agentArchiveCandidate,
                safeToCleanDirectly: false,
                hint: "archive"
            )
        ]

        let advisor = InternalDiskAdvisor(logger: DebugLogger(logsDirectory: tmpRoot.appendingPathComponent("logs")))
        let outcome = advisor.cleanRegeneratableCaches(items: items)
        #expect(outcome.deletedCount == 1)
        #expect(outcome.skippedCount == 1)
        #expect(!fm.fileExists(atPath: safeDir.path))
        #expect(fm.fileExists(atPath: agentDir.path))
    }

    @Test("PackageStoreManager.cleanGlobalLegacyStore membersihkan global cache internal dengan aman")
    func cleanGlobalLegacyStoreReclaimsSpaceSafely() throws {
        let fm = FileManager.default
        let tmpRoot = fm.temporaryDirectory.appendingPathComponent("prodock-pkgclean-\(UUID().uuidString)", isDirectory: true)
        let npmCache = tmpRoot.appendingPathComponent(".npm", isDirectory: true)
        try fm.createDirectory(at: npmCache, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpRoot) }

        try Data(repeating: 0x33, count: 16 * 1024).write(to: npmCache.appendingPathComponent("tarball.tgz"))

        let pkgMgr = PackageStoreManager(
            logger: DebugLogger(logsDirectory: tmpRoot.appendingPathComponent("logs")),
            homeDirectory: tmpRoot,
            prodockDirectory: tmpRoot.appendingPathComponent(".prodock", isDirectory: true)
        )
        let outcome = pkgMgr.cleanGlobalLegacyStore(manager: .npm)
        #expect(outcome.success == true)
        #expect(!fm.fileExists(atPath: npmCache.path))
    }
}
