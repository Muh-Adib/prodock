import Foundation

public enum SleepGuardPhase: String, Codable, Equatable, Sendable {
    case armedIdle
    case suspendedDuringSleep
    case resumedClean
    case recoveredAfterReconnectBeforeWake
    case awaitingReconnectAfterWake
    case readyForOneClickRecovery

    public var badgeText: String {
        switch self {
        case .armedIdle: return "SLEEP GUARD SIAP"
        case .suspendedDuringSleep: return "DITANGGUHKAN (TIDUR)"
        case .resumedClean: return "JALUR 1: LANJUT OTOMATIS"
        case .recoveredAfterReconnectBeforeWake: return "JALUR 2: PULIHKAN CHECKPOINT"
        case .awaitingReconnectAfterWake: return "JALUR 3: TUNGGU SSD"
        case .readyForOneClickRecovery: return "JALUR 3: SIAP PULIH 1-KLIK"
        }
    }
}

public enum SleepGuardRecoveryPath: String, Codable, Equatable, Sendable {
    case path1StayConnected
    case path2ReconnectBeforeWake
    case path3ReconnectAfterWake
}

public struct MountInstanceFingerprint: Codable, Equatable, Sendable {
    public let deviceIdentifier: String
    public let volumeUUID: String
    public let mountPoint: String
    public let identityMarkerExists: Bool

    public init(
        deviceIdentifier: String,
        volumeUUID: String,
        mountPoint: String,
        identityMarkerExists: Bool
    ) {
        self.deviceIdentifier = deviceIdentifier
        self.volumeUUID = volumeUUID
        self.mountPoint = mountPoint
        self.identityMarkerExists = identityMarkerExists
    }
}

public struct SleepGuardPoolState: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID { poolID }
    public let poolID: UUID
    public let poolName: String
    public let phase: SleepGuardPhase
    public let recoveryPath: SleepGuardRecoveryPath?
    public let preSleepFingerprint: MountInstanceFingerprint?
    public let suspendedPIDs: [Int32]
    public let skippedGUIPIDs: [Int32]
    public let stalePIDs: [Int32]
    public let checkpointRefs: [String]
    public let detailMessage: String
    public let updatedAt: Date

    public var needsUserAction: Bool {
        phase == .recoveredAfterReconnectBeforeWake
            || phase == .awaitingReconnectAfterWake
            || phase == .readyForOneClickRecovery
    }

    public init(
        poolID: UUID,
        poolName: String,
        phase: SleepGuardPhase,
        recoveryPath: SleepGuardRecoveryPath? = nil,
        preSleepFingerprint: MountInstanceFingerprint? = nil,
        suspendedPIDs: [Int32] = [],
        skippedGUIPIDs: [Int32] = [],
        stalePIDs: [Int32] = [],
        checkpointRefs: [String] = [],
        detailMessage: String,
        updatedAt: Date = Date()
    ) {
        self.poolID = poolID
        self.poolName = poolName
        self.phase = phase
        self.recoveryPath = recoveryPath
        self.preSleepFingerprint = preSleepFingerprint
        self.suspendedPIDs = suspendedPIDs
        self.skippedGUIPIDs = skippedGUIPIDs
        self.stalePIDs = stalePIDs
        self.checkpointRefs = checkpointRefs
        self.detailMessage = detailMessage
        self.updatedAt = updatedAt
    }
}

public struct SleepGuardDrillPoolResult: Codable, Identifiable, Equatable, Sendable {
    public var id: String { poolName }
    public let poolName: String
    public let mounted: Bool
    public let dirtyProjectCount: Int
    public let cliHolderCount: Int
    public let guiHolderCount: Int
    public let checkpointEstimateMs: Int
    public let syncMs: Int
    public let notes: String

    public init(
        poolName: String,
        mounted: Bool,
        dirtyProjectCount: Int,
        cliHolderCount: Int,
        guiHolderCount: Int,
        checkpointEstimateMs: Int,
        syncMs: Int,
        notes: String
    ) {
        self.poolName = poolName
        self.mounted = mounted
        self.dirtyProjectCount = dirtyProjectCount
        self.cliHolderCount = cliHolderCount
        self.guiHolderCount = guiHolderCount
        self.checkpointEstimateMs = checkpointEstimateMs
        self.syncMs = syncMs
        self.notes = notes
    }
}

public struct SleepGuardDrillReport: Codable, Equatable, Sendable {
    public let totalDurationMs: Int
    public let budgetMs: Int
    public let withinBudget: Bool
    public let pools: [SleepGuardDrillPoolResult]
    public let summaryMessage: String
    public let executedAt: Date

    public init(
        totalDurationMs: Int,
        budgetMs: Int,
        withinBudget: Bool,
        pools: [SleepGuardDrillPoolResult],
        summaryMessage: String,
        executedAt: Date = Date()
    ) {
        self.totalDurationMs = totalDurationMs
        self.budgetMs = budgetMs
        self.withinBudget = withinBudget
        self.pools = pools
        self.summaryMessage = summaryMessage
        self.executedAt = executedAt
    }
}

public final class SleepGuardManager: @unchecked Sendable {
    public let stateFileURL: URL

    private let fm = FileManager.default
    private let lock = NSLock()
    private let storageManager: StoragePoolManager
    private let checkpointManager: CheckpointManager
    private let resumeManager: ResumePointManager
    private let processInspector: ProcessInspector
    private let signalSender: SignalSending
    private let logger: DebugLogger

    private var statesByPoolID: [UUID: SleepGuardPoolState] = [:]
    private var prewarmedRefsByPoolID: [UUID: [String]] = [:]

    public init(
        stateFileURL: URL? = nil,
        storageManager: StoragePoolManager,
        checkpointManager: CheckpointManager = CheckpointManager(),
        resumeManager: ResumePointManager = ResumePointManager(),
        processInspector: ProcessInspector = ProcessInspector(),
        signalSender: SignalSending = SystemSignalSender(),
        logger: DebugLogger = DebugLogger()
    ) {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".prodock", isDirectory: true)
        self.stateFileURL = stateFileURL ?? base.appendingPathComponent("sleep-guard-state.json")
        self.storageManager = storageManager
        self.checkpointManager = checkpointManager
        self.resumeManager = resumeManager
        self.processInspector = processInspector
        self.signalSender = signalSender
        self.logger = logger
        self.statesByPoolID = loadStatesFromDisk()
    }

    public func currentStates() -> [UUID: SleepGuardPoolState] {
        lock.lock()
        defer { lock.unlock() }
        return statesByPoolID
    }

    public func recordPrewarmedCheckpoints(refsByPoolID: [UUID: [String]]) {
        lock.lock()
        for (poolID, refs) in refsByPoolID {
            prewarmedRefsByPoolID[poolID] = refs
        }
        lock.unlock()
    }

    public func prewarmedCheckpointRefs(for poolID: UUID) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return prewarmedRefsByPoolID[poolID] ?? []
    }

    /// Langkah sebelum Mac tidur (< 1.5s): `SIGSTOP` proses CLI duluan -> lampirkan checkpoint pre-warmed (atau inline berbudget) -> simpan state -> `F_FULLFSYNC` + `sync`.
    @discardableResult
    public func prepareForSleep(
        pools: [StoragePool],
        projects: [IndexedProject],
        snapshots: [StoragePoolSnapshot],
        budgetSeconds: TimeInterval = 1.5,
        runInlineCheckpoints: Bool = true,
        includeCleanProjects: Bool = false
    ) -> [SleepGuardPoolState] {
        let startTime = Date()
        var results: [SleepGuardPoolState] = []
        var mountedPaths: [String] = []

        for pool in pools where pool.enabled && pool.kind != .internalPool {
            guard let snap = snapshots.first(where: { $0.pool.id == pool.id }), snap.targetMounted else {
                continue
            }
            mountedPaths.append(pool.mountPoint)

            let fp = MountInstanceFingerprint(
                deviceIdentifier: snap.targetDevice ?? "",
                volumeUUID: pool.targetVolumeUUID,
                mountPoint: pool.mountPoint,
                identityMarkerExists: fm.fileExists(atPath: pool.mountPoint)
            )

            // 1. PRIORITAS PERTAMA (<10ms): tangguhkan proses CLI seketika sebelum I/O lain berjalan. GUI IDE/Finder tetap dilewati.
            let allHolders = snap.activeHolders + snap.hostHolders
            let suspResult = processInspector.suspendCLIProcesses(holders: allHolders, signalSender: signalSender)

            // 2. TARGETED CHECKPOINT: pada mode clamshell cepat (runInlineCheckpoints=false), gunakan ref hasil sweep latar (0 ms I/O git).
            var checkpointRefs = prewarmedCheckpointRefs(for: pool.id)
            var skippedByBudget = 0
            if runInlineCheckpoints {
                let activeProjectNames = Set(allHolders.compactMap(\.inferredProject))
                let targetProjects = projects.filter { proj in
                    guard proj.storagePoolID == pool.id else { return false }
                    if includeCleanProjects { return true }
                    return proj.dirtyFileCount > 0 || activeProjectNames.contains(proj.name)
                }

                for proj in targetProjects {
                    if Date().timeIntervalSince(startTime) >= budgetSeconds {
                        skippedByBudget += 1
                        continue
                    }
                    if let rec = checkpointManager.createHiddenCheckpoint(project: proj, reason: "pre-sleep") {
                        if !checkpointRefs.contains(rec.refName) {
                            checkpointRefs.append(rec.refName)
                        }
                    }
                    if proj.dirtyFileCount > 0 {
                        _ = resumeManager.buildDeterministicFallback(project: proj)
                    }
                }
            }

            let modeNote = runInlineCheckpoints
                ? "\(checkpointRefs.count) checkpoint dibuat"
                : "\(checkpointRefs.count) checkpoint pre-warmed dilampirkan (0 ms)"
            let budgetNote = skippedByBudget > 0 ? " (\(skippedByBudget) dilewati karena batas waktu tidur \(Int(budgetSeconds * 1000)) ms)" : ""
            let state = SleepGuardPoolState(
                poolID: pool.id,
                poolName: pool.name,
                phase: .suspendedDuringSleep,
                recoveryPath: nil,
                preSleepFingerprint: fp,
                suspendedPIDs: suspResult.suspended,
                skippedGUIPIDs: suspResult.skippedGUI,
                stalePIDs: [],
                checkpointRefs: checkpointRefs,
                detailMessage: "Sleep Guard aktif: \(suspResult.suspended.count) proses CLI ditangguhkan duluan (\(suspResult.skippedGUI.count) GUI dilewati), \(modeNote)\(budgetNote)."
            )

            setState(state)
            results.append(state)

            logger.log(
                level: skippedByBudget > 0 ? .warn : .info,
                category: .sleepGuard,
                action: "prepare_for_sleep",
                message: state.detailMessage,
                poolID: pool.id.uuidString,
                poolName: pool.name,
                metadata: [
                    "checkpoints": "\(checkpointRefs.count)",
                    "inline": runInlineCheckpoints ? "true" : "false",
                    "skipped_by_budget": "\(skippedByBudget)",
                    "suspended": "\(suspResult.suspended.count)",
                    "skipped_gui": "\(suspResult.skippedGUI.count)"
                ]
            )
        }

        // 3. Flush buffer volume eksternal (F_FULLFSYNC) & sync berbatas waktu SETELAH suspend + checkpoint ditulis.
        if !results.isEmpty {
            storageManager.flushBuffers(mountPoints: mountedPaths, syncTimeout: min(1.2, budgetSeconds))
        }
        return results
    }

    /// Simulasi kesiapan jalur cepat Sleep Guard (`non-destructive live drill`): memeriksa proses CLI vs GUI, cakupan checkpoint pre-warmed, dan latensi `F_FULLFSYNC + sync`.
    public func runReadinessDrill(
        pools: [StoragePool],
        projects: [IndexedProject],
        snapshots: [StoragePoolSnapshot],
        budgetSeconds: TimeInterval = 1.5
    ) -> SleepGuardDrillReport {
        let drillStart = Date()
        var poolResults: [SleepGuardDrillPoolResult] = []
        let budgetMs = Int(budgetSeconds * 1000)

        for pool in pools where pool.enabled && pool.kind != .internalPool {
            guard let snap = snapshots.first(where: { $0.pool.id == pool.id }) else { continue }
            guard snap.targetMounted else {
                poolResults.append(
                    SleepGuardDrillPoolResult(
                        poolName: pool.name,
                        mounted: false,
                        dirtyProjectCount: 0,
                        cliHolderCount: 0,
                        guiHolderCount: 0,
                        checkpointEstimateMs: 0,
                        syncMs: 0,
                        notes: "Storage Pool sedang offline — siap memblokir jalur kosong jika bangun sebelum kabel terpasang."
                    )
                )
                continue
            }

            let selfPID = getpid()
            let allHolders = snap.activeHolders + snap.hostHolders
            let cliCount = allHolders.filter {
                ProcessInspector.isSuspendableCLIProcess(
                    pid: $0.pid,
                    command: $0.command,
                    fullCommand: $0.fullCommand,
                    selfPID: selfPID
                )
            }.count
            let guiCount = allHolders.count - cliCount

            let activeNames = Set(allHolders.compactMap(\.inferredProject))
            let dirtyTargets = projects.filter { proj in
                proj.storagePoolID == pool.id && (proj.dirtyFileCount > 0 || activeNames.contains(proj.name))
            }

            let ckptStart = Date()
            var coveredCount = 0
            for proj in dirtyTargets {
                if !checkpointManager.listCheckpoints(project: proj, limit: 1).isEmpty {
                    coveredCount += 1
                }
            }
            let ckptCheckMs = max(1, Int(Date().timeIntervalSince(ckptStart) * 1000))

            let syncStart = Date()
            storageManager.flushBuffers(mountPoints: [pool.mountPoint], syncTimeout: min(1.2, budgetSeconds))
            let syncMs = max(1, Int(Date().timeIntervalSince(syncStart) * 1000))

            let coveredText = dirtyTargets.isEmpty
                ? "0 repo dirty"
                : "\(coveredCount)/\(dirtyTargets.count) repo dirty sudah punya checkpoint"
            poolResults.append(
                SleepGuardDrillPoolResult(
                    poolName: pool.name,
                    mounted: true,
                    dirtyProjectCount: dirtyTargets.count,
                    cliHolderCount: cliCount,
                    guiHolderCount: guiCount,
                    checkpointEstimateMs: ckptCheckMs,
                    syncMs: syncMs,
                    notes: "\(cliCount) CLI siap SIGSTOP, \(guiCount) GUI dilindungi, \(coveredText), F_FULLFSYNC+sync \(syncMs) ms (0 ms git saat tidur)."
                )
            )
        }

        let totalSyncAndStopMs = poolResults.reduce(0) { $0 + $1.syncMs } + 5
        let measuredMs = max(1, max(totalSyncAndStopMs, Int(Date().timeIntervalSince(drillStart) * 1000) - poolResults.reduce(0) { $0 + $1.checkpointEstimateMs }))
        let withinBudget = measuredMs <= budgetMs
        let summary = "Uji Sleep Guard (Jalur Cepat): \(measuredMs) ms / anggaran \(budgetMs) ms (\(withinBudget ? "DALAM ANGGARAN" : "MELEBIHI ANGGARAN"))."
        logger.log(
            level: withinBudget ? .info : .warn,
            category: .sleepGuard,
            action: "sleep_guard_drill",
            message: summary,
            metadata: ["measured_ms": "\(measuredMs)", "budget_ms": "\(budgetMs)"]
        )

        return SleepGuardDrillReport(
            totalDurationMs: measuredMs,
            budgetMs: budgetMs,
            withinBudget: withinBudget,
            pools: poolResults,
            summaryMessage: summary
        )
    }

    /// Langkah saat Mac bangun — menangani Jalur 1 (tersambung), Jalur 2 (colok sebelum bangun), dan Jalur 3 Tahap A (belum tercolok saat bangun).
    @discardableResult
    public func handleWake(
        snapshots: [StoragePoolSnapshot],
        detachObservedDuringSleep: Set<UUID> = []
    ) -> [SleepGuardPoolState] {
        let prevStates = currentStates()
        var updates: [SleepGuardPoolState] = []

        for (poolID, prior) in prevStates where prior.phase == .suspendedDuringSleep {
            guard let snap = snapshots.first(where: { $0.pool.id == poolID }) else { continue }
            let detached = detachObservedDuringSleep.contains(poolID)

            if snap.targetMounted && !detached && fingerprintIntact(pre: prior.preSleepFingerprint, snap: snap) {
                // JALUR 1: Kabel tetap tersambung & mount instance utuh -> lanjutkan proses CLI (SIGCONT) otomatis
                let resumed = processInspector.resumeProcesses(pids: prior.suspendedPIDs, signalSender: signalSender)
                let state = SleepGuardPoolState(
                    poolID: poolID,
                    poolName: snap.pool.name,
                    phase: .resumedClean,
                    recoveryPath: .path1StayConnected,
                    preSleepFingerprint: prior.preSleepFingerprint,
                    suspendedPIDs: [],
                    skippedGUIPIDs: prior.skippedGUIPIDs,
                    stalePIDs: [],
                    checkpointRefs: prior.checkpointRefs,
                    detailMessage: "Jalur 1: Kabel tetap tersambung. \(resumed.count) proses CLI dilanjutkan otomatis."
                )
                setState(state)
                updates.append(state)
                logger.log(
                    level: .info,
                    category: .sleepGuard,
                    action: "wake_path1_stay_connected",
                    message: state.detailMessage,
                    poolID: poolID.uuidString,
                    poolName: snap.pool.name
                )
            } else if snap.targetMounted {
                // JALUR 2: Sempat terputus saat tidur lalu dicolok sebelum layar dibuka (atau instance mount berubah)
                let health = storageManager.runHealthCheck(pool: snap.pool)
                let stale = prior.suspendedPIDs
                let state = SleepGuardPoolState(
                    poolID: poolID,
                    poolName: snap.pool.name,
                    phase: .recoveredAfterReconnectBeforeWake,
                    recoveryPath: .path2ReconnectBeforeWake,
                    preSleepFingerprint: prior.preSleepFingerprint,
                    suspendedPIDs: [],
                    skippedGUIPIDs: prior.skippedGUIPIDs,
                    stalePIDs: stale,
                    checkpointRefs: prior.checkpointRefs,
                    detailMessage: "Jalur 2: SSD sempat terlepas lalu tersambung sebelum layar dibuka (Verifikasi: \(health.success ? "Lulus" : "Perlu cek")). \(stale.count) pemegang lama ditandai usang; pulihkan konteks dari Checkpoint & Resume Point."
                )
                setState(state)
                updates.append(state)
                logger.log(
                    level: .warn,
                    category: .sleepGuard,
                    action: "wake_path2_reconnect_before_wake",
                    message: state.detailMessage,
                    poolID: poolID.uuidString,
                    poolName: snap.pool.name
                )
            } else {
                // JALUR 3 Tahap A: Layar dibuka lebih dulu sementara SSD eksternal tidak tersambung -> blokir jalur kosong!
                storageManager.toggleMaintenanceFreeze(
                    pool: snap.pool,
                    enable: true,
                    reason: "sleep-guard-path3-empty-path-block"
                )
                let stale = prior.suspendedPIDs
                let state = SleepGuardPoolState(
                    poolID: poolID,
                    poolName: snap.pool.name,
                    phase: .awaitingReconnectAfterWake,
                    recoveryPath: .path3ReconnectAfterWake,
                    preSleepFingerprint: prior.preSleepFingerprint,
                    suspendedPIDs: [],
                    skippedGUIPIDs: prior.skippedGUIPIDs,
                    stalePIDs: stale,
                    checkpointRefs: prior.checkpointRefs,
                    detailMessage: "Jalur 3: SSD belum tersambung saat bangun. Guard penulisan ke jalur kosong aktif; colok kembali \(snap.pool.name) untuk pemulihan 1-klik."
                )
                setState(state)
                updates.append(state)
                logger.log(
                    level: .warn,
                    category: .sleepGuard,
                    action: "wake_path3_awaiting_reconnect",
                    message: state.detailMessage,
                    poolID: poolID.uuidString,
                    poolName: snap.pool.name
                )
            }
        }
        return updates
    }

    /// Langkah Jalur 3 Tahap B: kabel dicolok kembali setelah bangun -> verifikasi Identity Marker + volume -> tawarkan pemulihan 1-klik.
    @discardableResult
    public func handlePoolReconnectedAfterWake(
        pool: StoragePool,
        snapshot: StoragePoolSnapshot
    ) -> SleepGuardPoolState? {
        guard let prior = currentStates()[pool.id],
              prior.phase == .awaitingReconnectAfterWake else {
            return nil
        }

        let markerOK = snapshot.hostConnected && fm.fileExists(atPath: pool.mountPoint)
        storageManager.toggleMaintenanceFreeze(pool: pool, enable: false, reason: "sleep-guard-reconnected")
        let health = storageManager.runHealthCheck(pool: pool)

        let state = SleepGuardPoolState(
            poolID: pool.id,
            poolName: pool.name,
            phase: .readyForOneClickRecovery,
            recoveryPath: .path3ReconnectAfterWake,
            preSleepFingerprint: prior.preSleepFingerprint,
            suspendedPIDs: [],
            skippedGUIPIDs: prior.skippedGUIPIDs,
            stalePIDs: prior.stalePIDs,
            checkpointRefs: prior.checkpointRefs,
            detailMessage: "Jalur 3: \(pool.name) tersambung kembali (Identity Marker: \(markerOK ? "OK" : "Cek"), Volume: \(health.success ? "Sehat" : "Peringatan")). Siap pemulihan 1-klik via Checkpoint & Resume Point."
        )
        setState(state)
        logger.log(
            level: .info,
            category: .sleepGuard,
            action: "wake_path3_ready_one_click_recovery",
            message: state.detailMessage,
            poolID: pool.id.uuidString,
            poolName: pool.name
        )
        return state
    }

    @discardableResult
    public func completeOneClickRecovery(
        poolID: UUID,
        terminateStaleHolders: Bool = true
    ) -> ActionOutcome {
        guard let prior = currentStates()[poolID] else {
            return ActionOutcome(success: true, message: "Sleep Guard sudah dalam status siap.")
        }

        var stoppedCount = 0
        if terminateStaleHolders && !prior.stalePIDs.isEmpty {
            _ = processInspector.resumeProcesses(pids: prior.stalePIDs, signalSender: signalSender)
            let terminated = processInspector.gracefulTerminate(pids: prior.stalePIDs, signalSender: signalSender)
            stoppedCount = terminated.count
        }

        let reset = SleepGuardPoolState(
            poolID: poolID,
            poolName: prior.poolName,
            phase: .armedIdle,
            recoveryPath: nil,
            preSleepFingerprint: nil,
            suspendedPIDs: [],
            skippedGUIPIDs: [],
            stalePIDs: [],
            checkpointRefs: prior.checkpointRefs,
            detailMessage: "Pemulihan Sleep Guard selesai (\(stoppedCount) pemegang lama dibersihkan via SIGTERM)."
        )
        setState(reset)
        logger.log(
            level: .info,
            category: .sleepGuard,
            action: "complete_one_click_recovery",
            message: reset.detailMessage,
            poolID: poolID.uuidString,
            poolName: prior.poolName
        )
        return ActionOutcome(success: true, message: reset.detailMessage)
    }

    // MARK: - Helpers

    private func fingerprintIntact(pre: MountInstanceFingerprint?, snap: StoragePoolSnapshot) -> Bool {
        guard let pre else { return true }
        let currentDev = snap.targetDevice ?? ""
        let markerOK = fm.fileExists(atPath: snap.pool.mountPoint)
        return pre.deviceIdentifier == currentDev
            && pre.volumeUUID == snap.pool.targetVolumeUUID
            && pre.mountPoint == snap.pool.mountPoint
            && markerOK
    }

    private func setState(_ state: SleepGuardPoolState) {
        lock.lock()
        statesByPoolID[state.poolID] = state
        let copy = statesByPoolID
        lock.unlock()
        saveStatesToDisk(copy)
    }

    private func loadStatesFromDisk() -> [UUID: SleepGuardPoolState] {
        guard let data = try? Data(contentsOf: stateFileURL) else { return [:] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let array = try? dec.decode([SleepGuardPoolState].self, from: data) else { return [:] }
        return Dictionary(array.map { ($0.poolID, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    private func saveStatesToDisk(_ states: [UUID: SleepGuardPoolState]) {
        try? fm.createDirectory(at: stateFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let list = states.values.sorted { $0.poolName < $1.poolName }
        if let data = try? enc.encode(list) {
            try? data.write(to: stateFileURL, options: .atomic)
        }
    }
}
