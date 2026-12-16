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

    /// Langkah sebelum Mac tidur: `sync` -> hidden Git Checkpoint -> perbarui Resume Point -> `SIGSTOP` HANYA proses CLI.
    @discardableResult
    public func prepareForSleep(
        pools: [StoragePool],
        projects: [IndexedProject],
        snapshots: [StoragePoolSnapshot]
    ) -> [SleepGuardPoolState] {
        storageManager.flushAllBuffers()

        var results: [SleepGuardPoolState] = []
        for pool in pools where pool.enabled && pool.kind != .internalPool {
            guard let snap = snapshots.first(where: { $0.pool.id == pool.id }), snap.targetMounted else {
                continue
            }

            let fp = MountInstanceFingerprint(
                deviceIdentifier: snap.targetDevice ?? "",
                volumeUUID: pool.targetVolumeUUID,
                mountPoint: pool.mountPoint,
                identityMarkerExists: fm.fileExists(atPath: pool.mountPoint)
            )

            var checkpointRefs: [String] = []
            for proj in projects where proj.storagePoolID == pool.id {
                if let rec = checkpointManager.createHiddenCheckpoint(project: proj, reason: "pre-sleep") {
                    checkpointRefs.append(rec.refName)
                }
                if proj.dirtyFileCount > 0 {
                    _ = resumeManager.buildDeterministicFallback(project: proj)
                }
            }

            let allHolders = snap.activeHolders + snap.hostHolders
            let suspResult = processInspector.suspendCLIProcesses(holders: allHolders, signalSender: signalSender)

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
                detailMessage: "Sleep Guard aktif: \(checkpointRefs.count) checkpoint dibuat, \(suspResult.suspended.count) proses CLI ditangguhkan (\(suspResult.skippedGUI.count) GUI dilewati)."
            )

            setState(state)
            results.append(state)

            logger.log(
                level: .info,
                category: .sleepGuard,
                action: "prepare_for_sleep",
                message: state.detailMessage,
                poolID: pool.id.uuidString,
                poolName: pool.name,
                metadata: [
                    "checkpoints": "\(checkpointRefs.count)",
                    "suspended": "\(suspResult.suspended.count)",
                    "skipped_gui": "\(suspResult.skippedGUI.count)"
                ]
            )
        }
        return results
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
