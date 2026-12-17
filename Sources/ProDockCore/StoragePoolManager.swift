import Foundation
import Darwin

public final class StoragePoolManager: @unchecked Sendable {
    public let store: StoragePoolStore
    public let diskInspector: DiskInspector
    public let processInspector: ProcessInspector
    public let shell: ShellRunning
    public let logger: DebugLogger

    private var previousConnectedByID: [UUID: Bool] = [:]
    private var needsVerificationByID: [UUID: Bool] = [:]
    private let stateLock = NSLock()

    public init(
        store: StoragePoolStore = StoragePoolStore(),
        diskInspector: DiskInspector = DiskInspector(),
        processInspector: ProcessInspector = ProcessInspector(),
        shell: ShellRunning = ShellRunner.shared,
        logger: DebugLogger? = nil
    ) {
        self.store = store
        self.diskInspector = diskInspector
        self.processInspector = processInspector
        self.shell = shell
        self.logger = logger ?? DebugLogger(
            logsDirectory: store.baseDirectory.appendingPathComponent("logs", isDirectory: true)
        )
    }

    // MARK: - Maintenance Freeze Helpers

    private func maintenanceURL(for pool: StoragePool) -> URL {
        if pool.legacyDevSSDAdaptor {
            return store.legacyDevSSDDirectory
                .appendingPathComponent("state", isDirectory: true)
                .appendingPathComponent("maintenance")
        }
        return store.stateDirectoryURL.appendingPathComponent("\(pool.id.uuidString).maintenance")
    }

    private func readMaintenance(for pool: StoragePool) -> (mode: String, reason: String, seenAbsent: Bool)? {
        let url = maintenanceURL(for: pool)
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var map: [String: String] = [:]
        for line in raw.components(separatedBy: .newlines) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq])
            let val = String(line[line.index(after: eq)...])
            map[key] = val
        }
        guard let mode = map["mode"], !mode.isEmpty else { return nil }
        return (mode, map["reason"] ?? "", map["seen_absent"] == "1")
    }

    private func writeMaintenance(for pool: StoragePool, mode: String, reason: String, seenAbsent: Bool) {
        store.ensureDirectories()
        let url = maintenanceURL(for: pool)
        let ts = ISO8601DateFormatter().string(from: Date())
        let body = [
            "mode=\(mode)",
            "reason=\(reason)",
            "since=\(ts)",
            "pid=\(getpid())",
            "seen_absent=\(seenAbsent ? "1" : "0")"
        ].joined(separator: "\n") + "\n"
        try? body.write(to: url, atomically: true, encoding: .utf8)
    }

    private func clearMaintenance(for pool: StoragePool) {
        try? FileManager.default.removeItem(at: maintenanceURL(for: pool))
    }

    private func legacyCLIPath() -> String {
        store.legacyDevSSDDirectory
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("devssd")
            .path
    }

    // MARK: - Inspect

    public func inspectAll(pools: [StoragePool], includeHolders: Bool = true) -> [StoragePoolSnapshot] {
        var holderTargets: [(mountPoint: String, onHostVolume: Bool, ignoreImageHolders: Bool)] = []
        var partial: [(pool: StoragePool, hostInfo: DiskInfoRecord?, hostConnected: Bool, hostMountPoint: String?, hostSpace: DiskSpaceInfo?, targetMounted: Bool, targetDevice: String?, targetSpace: DiskSpaceInfo?, collisionMessage: String?)] = []

        for pool in pools {
            if pool.kind == .internalPool {
                partial.append((pool, nil, true, "/", nil, true, "/", diskInspector.fileSystemSpace(at: "/"), nil))
                continue
            }

            let hostInfo = diskInspector.diskInfo(for: pool.hostVolumeUUID)
            let hostConnected = (hostInfo != nil && !(hostInfo?.mountPoint.isEmpty ?? true))
            let hostMountPoint = hostConnected ? hostInfo?.mountPoint : nil
            let hostSpace = hostMountPoint.flatMap { diskInspector.fileSystemSpace(at: $0) }

            var targetMounted = false
            var targetDevice: String?
            var targetSpace: DiskSpaceInfo?
            var collisionMessage: String?

            if pool.kind == .directExternal {
                if hostConnected, let mp = hostMountPoint {
                    targetMounted = true
                    targetDevice = hostInfo.map { "/dev/\($0.deviceIdentifier)" }
                    targetSpace = hostSpace ?? diskInspector.fileSystemSpace(at: mp)
                }
            } else {
                if let dev = diskInspector.mountedDevice(at: pool.mountPoint) {
                    if let devInfo = diskInspector.diskInfo(for: dev),
                       devInfo.volumeUUID == pool.targetVolumeUUID {
                        targetMounted = true
                        targetDevice = dev
                        targetSpace = diskInspector.fileSystemSpace(at: pool.mountPoint)
                    } else {
                        collisionMessage = "Mountpoint \(pool.mountPoint) dipakai volume lain (\(dev))"
                    }
                }
                if collisionMessage == nil, let col = diskInspector.detectMountCollision(for: pool.mountPoint) {
                    collisionMessage = "Terdeteksi mount collision di \(col)"
                }
            }

            if includeHolders {
                if targetMounted {
                    holderTargets.append((mountPoint: pool.mountPoint, onHostVolume: false, ignoreImageHolders: false))
                }
                if pool.kind == .backingImage, let hmp = hostMountPoint {
                    holderTargets.append((mountPoint: hmp, onHostVolume: true, ignoreImageHolders: true))
                }
            }

            partial.append((pool, hostInfo, hostConnected, hostMountPoint, hostSpace, targetMounted, targetDevice, targetSpace, collisionMessage))
        }

        let holdersByMount = includeHolders ? processInspector.inspectActiveHoldersBatch(targets: holderTargets) : [:]
        let locksDir = store.legacyDevSSDDirectory.appendingPathComponent("locks", isDirectory: true)

        return partial.map { item in
            let pool = item.pool
            if pool.kind == .internalPool {
                let space = item.targetSpace
                let low = space.map { $0.freePercent < Double(pool.minFreeSpacePercent) } ?? false
                let msg = low
                    ? "Peringatan: ruang bebas internal di bawah \(pool.minFreeSpacePercent)%"
                    : "Disk internal siap digunakan"
                return StoragePoolSnapshot(
                    pool: pool,
                    phase: .readyIdle,
                    hostConnected: true,
                    hostMountPoint: "/",
                    hostSpace: space,
                    targetMounted: true,
                    targetDevice: "/",
                    targetSpace: space,
                    statusMessage: msg
                )
            }

            let locksResult: (mountLockActive: Bool, writerLocks: [WriterLock]) = pool.legacyDevSSDAdaptor
                ? processInspector.readLocks(in: locksDir)
                : (mountLockActive: false, writerLocks: [])
            let maint = readMaintenance(for: pool)
            let targetHolders = item.targetMounted ? (holdersByMount[pool.mountPoint] ?? []) : []
            let hostHolders = (pool.kind == .backingImage && item.hostMountPoint != nil)
                ? (holdersByMount[item.hostMountPoint!] ?? [])
                : []

            return finalizeSnapshot(
                pool: pool,
                hostConnected: item.hostConnected,
                hostMountPoint: item.hostMountPoint,
                hostSpace: item.hostSpace,
                targetMounted: item.targetMounted,
                targetDevice: item.targetDevice,
                targetSpace: item.targetSpace,
                collisionMessage: item.collisionMessage,
                targetHolders: targetHolders,
                hostHolders: hostHolders,
                locksResult: locksResult,
                maint: maint
            )
        }
    }

    public func inspect(pool: StoragePool) -> StoragePoolSnapshot {
        inspectAll(pools: [pool], includeHolders: true).first!
    }

    private func finalizeSnapshot(
        pool: StoragePool,
        hostConnected: Bool,
        hostMountPoint: String?,
        hostSpace: DiskSpaceInfo?,
        targetMounted: Bool,
        targetDevice: String?,
        targetSpace: DiskSpaceInfo?,
        collisionMessage: String?,
        targetHolders: [ActiveHolder],
        hostHolders: [ActiveHolder],
        locksResult: (mountLockActive: Bool, writerLocks: [WriterLock]),
        maint: (mode: String, reason: String, seenAbsent: Bool)?
    ) -> StoragePoolSnapshot {

        stateLock.lock()
        let wasConnected = previousConnectedByID[pool.id] ?? hostConnected
        var needsVerify = needsVerificationByID[pool.id] ?? false
        if wasConnected && !hostConnected && maint?.mode != "eject-physical" {
            needsVerify = true
            needsVerificationByID[pool.id] = true
            logger.log(
                level: .warn,
                category: .storage,
                action: "unplanned_detach",
                message: "\(pool.name) terlepas tanpa Safe Eject!",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
        }
        previousConnectedByID[pool.id] = hostConnected
        stateLock.unlock()

        if !hostConnected, let m = maint, m.mode == "eject-physical", !m.seenAbsent {
            writeMaintenance(for: pool, mode: m.mode, reason: m.reason, seenAbsent: true)
        }

        let phase: PoolStatusPhase
        let statusMessage: String

        if let col = collisionMessage {
            phase = .collisionOrError
            statusMessage = col
        } else if needsVerify {
            phase = .needsVerification
            statusMessage = "SSD sempat terlepas tanpa Safe Eject — jalankan Verifikasi"
        } else if locksResult.mountLockActive {
            phase = .mounting
            statusMessage = "Sedang proses mount/attach — jangan cabut kabel"
        } else if targetMounted {
            let totalBusy = targetHolders.count + locksResult.writerLocks.filter(\.isAlive).count
            if totalBusy > 0 {
                phase = .readyBusy
                statusMessage = "\(targetHolders.count) Active Holder memegang volume"
            } else {
                phase = .readyIdle
                statusMessage = "Siap dipakai — aman untuk Safe Eject"
            }
        } else if !hostConnected {
            if maint?.mode == "eject-physical" {
                phase = .ejectedSafeToUnplug
                statusMessage = "Sudah Safe Eject — kabel aman dicabut"
            } else {
                phase = .disconnected
                statusMessage = "Physical Drive tidak terhubung"
            }
        } else if let m = maint {
            if m.mode == "eject-physical" {
                phase = .ejectedSafeToUnplug
                statusMessage = "Safe Eject aktif — cabut kabel atau klik Mount Aman"
            } else {
                phase = .maintenanceFreeze
                statusMessage = "Maintenance Freeze (\(m.mode)) aktif"
            }
        } else {
            phase = .disconnected
            statusMessage = "Physical Drive terhubung, Storage Pool belum ter-mount"
        }

        return StoragePoolSnapshot(
            pool: pool,
            phase: phase,
            hostConnected: hostConnected,
            hostMountPoint: hostMountPoint,
            hostSpace: hostSpace,
            targetMounted: targetMounted,
            targetDevice: targetDevice,
            targetSpace: targetSpace,
            activeHolders: targetHolders,
            hostHolders: hostHolders,
            writerLocks: locksResult.writerLocks,
            maintenanceMode: maint?.mode,
            maintenanceReason: maint?.reason,
            mountLockActive: locksResult.mountLockActive,
            statusMessage: statusMessage,
            lastError: collisionMessage,
            needsVerification: needsVerify
        )
    }

    // MARK: - Safe Eject (TANPA -force)

    public func safeEject(
        pool: StoragePool,
        imageOnly: Bool = false,
        reason: String = "safe eject via ProDock"
    ) -> ActionOutcome {
        diskInspector.invalidateCache()
        defer { diskInspector.invalidateCache() }
        if pool.kind == .internalPool {
            logger.log(
                level: .warn,
                category: .eject,
                action: "eject_rejected_internal",
                message: "Internal Mac Storage Pool tidak dapat di-eject",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
            return ActionOutcome(success: false, message: "Internal Mac Storage Pool tidak bisa di-eject.")
        }

        let snapshot = inspect(pool: pool)

        if !snapshot.activeHolders.isEmpty {
            let names = snapshot.activeHolders.map { "\($0.command) (PID \($0.pid))" }.joined(separator: ", ")
            logger.log(
                level: .warn,
                category: .eject,
                action: "eject_blocked_holders",
                message: "Safe Eject dibatalkan: \(snapshot.activeHolders.count) Active Holder aktif (\(names))",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
            return ActionOutcome(
                success: false,
                message: "Safe Eject dibatalkan: \(snapshot.activeHolders.count) Active Holder masih aktif (\(names)).",
                blockingHolders: snapshot.activeHolders
            )
        }

        let aliveLocks = snapshot.writerLocks.filter(\.isAlive)
        if !aliveLocks.isEmpty {
            let lockNames = aliveLocks.map { "\($0.name) (PID \($0.pid.map(String.init) ?? "?"))" }.joined(separator: ", ")
            logger.log(
                level: .warn,
                category: .eject,
                action: "eject_blocked_locks",
                message: "Safe Eject dibatalkan: Writer Lock aktif (\(lockNames))",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
            return ActionOutcome(success: false, message: "Safe Eject dibatalkan: Writer Lock aktif (\(lockNames)).")
        }

        if pool.legacyDevSSDAdaptor && FileManager.default.isExecutableFile(atPath: legacyCLIPath()) {
            var args = ["eject", "--reason", reason]
            if imageOnly { args.append("--image-only") }
            let res = shell.run(executable: legacyCLIPath(), arguments: args, timeout: 45.0)
            let combined = [res.stdout, res.stderr]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            if res.exitCode == 0 {
                clearVerificationFlag(for: pool.id)
                logger.log(
                    level: .info,
                    category: .eject,
                    action: "eject_success",
                    message: combined.isEmpty ? "Safe Eject selesai via adaptor devssd" : combined,
                    poolID: pool.id.uuidString,
                    poolName: pool.name
                )
                return ActionOutcome(
                    success: true,
                    message: imageOnly
                        ? "Backing Image \(pool.name) dilepas aman."
                        : "\(pool.name) sudah di-eject aman. Kabel SSD aman dicabut."
                )
            } else {
                let recheck = inspect(pool: pool)
                logger.log(
                    level: .error,
                    category: .eject,
                    action: "eject_failed",
                    message: "Safe Eject gagal (exit \(res.exitCode)): \(combined)",
                    poolID: pool.id.uuidString,
                    poolName: pool.name
                )
                return ActionOutcome(
                    success: false,
                    message: combined.isEmpty ? "Safe Eject gagal (kode \(res.exitCode))." : combined,
                    blockingHolders: recheck.activeHolders
                )
            }
        }

        let mode = (pool.ejectPhysicalOnEject && !imageOnly) ? "eject-physical" : "eject-image"
        writeMaintenance(for: pool, mode: mode, reason: reason, seenAbsent: false)
        _ = shell.run(executable: "/bin/sync", arguments: [], timeout: 15.0)

        if pool.kind == .backingImage {
            if let hmp = snapshot.hostMountPoint,
               let rel = pool.backingImageRelativePath {
                let imgPath = URL(fileURLWithPath: hmp).appendingPathComponent(rel).path
                if let attached = diskInspector.attachedImage(matching: imgPath),
                   let wholeDisk = attached.wholeDiskEntry {
                    let ejectRes = shell.run(executable: "/usr/sbin/diskutil", arguments: ["eject", wholeDisk], timeout: 30.0)
                    if ejectRes.exitCode != 0 {
                        let detachRes = shell.run(executable: "/usr/bin/hdiutil", arguments: ["detach", wholeDisk], timeout: 30.0)
                        if detachRes.exitCode != 0 {
                            clearMaintenance(for: pool)
                            let err = detachRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                            logger.log(
                                level: .error,
                                category: .eject,
                                action: "detach_failed",
                                message: "Gagal detach image \(wholeDisk): \(err)",
                                poolID: pool.id.uuidString,
                                poolName: pool.name
                            )
                            return ActionOutcome(success: false, message: "Gagal melepas Backing Image \(wholeDisk): \(err)")
                        }
                    }
                }
            }

            if pool.ejectPhysicalOnEject && !imageOnly, let hmp = snapshot.hostMountPoint {
                _ = shell.run(executable: "/bin/sync", arguments: [], timeout: 10.0)
                let physRes = shell.run(executable: "/usr/sbin/diskutil", arguments: ["eject", hmp], timeout: 30.0)
                if physRes.exitCode != 0 {
                    writeMaintenance(for: pool, mode: "eject-image", reason: reason, seenAbsent: false)
                    let err = physRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    logger.log(
                        level: .error,
                        category: .eject,
                        action: "physical_eject_failed",
                        message: "Image lepas tapi eject fisik gagal: \(err)",
                        poolID: pool.id.uuidString,
                        poolName: pool.name
                    )
                    return ActionOutcome(
                        success: false,
                        message: "Backing Image sudah dilepas, tetapi eject Physical Drive gagal (tanpa force): \(err)"
                    )
                }
                writeMaintenance(for: pool, mode: "eject-physical", reason: reason, seenAbsent: true)
            }
        } else {
            guard let mp = snapshot.hostMountPoint else {
                return ActionOutcome(success: true, message: "\(pool.name) sudah tidak ter-mount.")
            }
            let ejectRes = shell.run(executable: "/usr/sbin/diskutil", arguments: ["eject", mp], timeout: 30.0)
            if ejectRes.exitCode != 0 {
                clearMaintenance(for: pool)
                let err = ejectRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                logger.log(
                    level: .error,
                    category: .eject,
                    action: "eject_failed",
                    message: "Gagal eject \(pool.name): \(err)",
                    poolID: pool.id.uuidString,
                    poolName: pool.name
                )
                return ActionOutcome(success: false, message: "Gagal eject \(pool.name): \(err)")
            }
            writeMaintenance(for: pool, mode: "eject-physical", reason: reason, seenAbsent: true)
        }

        clearVerificationFlag(for: pool.id)
        logger.log(
            level: .info,
            category: .eject,
            action: "eject_success",
            message: imageOnly ? "Backing Image dilepas aman" : "Safe Eject selesai, kabel aman dicabut",
            poolID: pool.id.uuidString,
            poolName: pool.name
        )
        return ActionOutcome(
            success: true,
            message: imageOnly
                ? "Backing Image \(pool.name) dilepas aman."
                : "\(pool.name) sudah di-eject aman. Kabel SSD aman dicabut."
        )
    }

    public func gracefulStopAndEject(pool: StoragePool, pids: [Int32]) -> ActionOutcome {
        let snap = inspect(pool: pool)
        let allowedSet = Set(snap.allTerminableHolders.map(\.pid))
        let safePids = pids.filter { allowedSet.contains($0) }

        if safePids.isEmpty && !snap.activeHolders.isEmpty {
            return ActionOutcome(
                success: false,
                message: "Active Holder yang menahan SSD dilindungi sistem dan tidak bisa dihentikan otomatis.",
                blockingHolders: snap.activeHolders
            )
        }

        let signaled = processInspector.gracefulTerminate(pids: safePids)
        logger.log(
            level: .info,
            category: .eject,
            action: "sigterm_holders",
            message: "Kirim SIGTERM ke PID: \(signaled.map(String.init).joined(separator: ", "))",
            poolID: pool.id.uuidString,
            poolName: pool.name
        )

        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.5)
            let remaining = processInspector.inspectActiveHolders(mountPoint: pool.mountPoint)
            if remaining.isEmpty {
                return safeEject(pool: pool, reason: "stop Active Holder & safe eject")
            }
        }

        let stillBlocking = processInspector.inspectActiveHolders(mountPoint: pool.mountPoint)
        let names = stillBlocking.map { "\($0.command) (PID \($0.pid))" }.joined(separator: ", ")
        logger.log(
            level: .warn,
            category: .eject,
            action: "eject_aborted_after_sigterm",
            message: "Sebagian proses belum berhenti setelah 5 detik (\(names))",
            poolID: pool.id.uuidString,
            poolName: pool.name
        )
        return ActionOutcome(
            success: false,
            message: "Sebagian proses belum berhenti setelah 5 detik (\(names)). Safe Eject dibatalkan demi keamanan data.",
            blockingHolders: stillBlocking
        )
    }

    // MARK: - Safe Mount

    public func safeMount(pool: StoragePool, auto: Bool = false) -> ActionOutcome {
        if pool.kind == .internalPool {
            return ActionOutcome(success: true, message: "Internal Mac Storage Pool selalu ter-mount.")
        }
        diskInspector.invalidateCache()
        defer { diskInspector.invalidateCache() }

        if pool.legacyDevSSDAdaptor && FileManager.default.isExecutableFile(atPath: legacyCLIPath()) {
            var args = ["mount"]
            if auto { args.append("--auto") }
            let res = shell.run(executable: legacyCLIPath(), arguments: args, timeout: 60.0)
            let combined = [res.stdout, res.stderr]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            if res.exitCode == 0 {
                let check = inspect(pool: pool)
                if check.targetMounted {
                    logger.log(
                        level: .info,
                        category: .mount,
                        action: "mount_success",
                        message: "Mount sukses via adaptor devssd",
                        poolID: pool.id.uuidString,
                        poolName: pool.name
                    )
                    return ActionOutcome(success: true, message: "\(pool.name) ter-mount dan siap dipakai.")
                }
                if auto {
                    return ActionOutcome(success: true, message: "Auto-mount dilewati (sedang mode Maintenance Freeze).")
                }
            }
            logger.log(
                level: .error,
                category: .mount,
                action: "mount_failed",
                message: "Gagal mount (exit \(res.exitCode)): \(combined)",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
            return ActionOutcome(
                success: false,
                message: combined.isEmpty ? "Gagal mount \(pool.name) (kode \(res.exitCode))." : combined
            )
        }

        if auto, let maint = readMaintenance(for: pool) {
            diskInspector.invalidateCache()
            if maint.mode == "eject-physical" {
                let hostInfo = diskInspector.diskInfo(for: pool.hostVolumeUUID)
                let hostMounted = hostInfo != nil && !(hostInfo?.mountPoint.isEmpty ?? true)
                if !hostMounted {
                    writeMaintenance(for: pool, mode: maint.mode, reason: maint.reason, seenAbsent: true)
                    return ActionOutcome(success: true, message: "SSD dicabut setelah Safe Eject.")
                }
                if !maint.seenAbsent {
                    return ActionOutcome(success: true, message: "Auto-mount ditunda (SSD belum dicabut sejak Safe Eject).")
                }
            } else {
                return ActionOutcome(success: true, message: "Auto-mount dilewati (Maintenance Freeze aktif).")
            }
        }

        guard let hostInfo = diskInspector.diskInfo(for: pool.hostVolumeUUID),
              !hostInfo.mountPoint.isEmpty else {
            return ActionOutcome(success: false, message: "Physical Drive belum terhubung.")
        }

        if let expectedPart = pool.hostPartitionUUID, !expectedPart.isEmpty,
           hostInfo.partitionUUID != expectedPart {
            logger.log(
                level: .error,
                category: .mount,
                action: "identity_mismatch",
                message: "Partition UUID host tidak cocok — mount ditolak",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
            return ActionOutcome(success: false, message: "Partition UUID host tidak cocok — mount ditolak.")
        }

        if pool.kind == .directExternal {
            let res = shell.run(executable: "/usr/sbin/diskutil", arguments: ["mount", pool.targetVolumeUUID], timeout: 30.0)
            if res.exitCode == 0 {
                clearMaintenance(for: pool)
                applySpotlightGuard(at: hostInfo.mountPoint, enabled: pool.disableSpotlight)
                logger.log(
                    level: .info,
                    category: .mount,
                    action: "mount_success",
                    message: "Volume langsung berhasil di-mount",
                    poolID: pool.id.uuidString,
                    poolName: pool.name
                )
                return ActionOutcome(success: true, message: "\(pool.name) berhasil di-mount.")
            }
            return ActionOutcome(success: false, message: "Gagal mount volume: \(res.stderr)")
        }

        guard let rel = pool.backingImageRelativePath, !rel.isEmpty else {
            return ActionOutcome(success: false, message: "Path Backing Image belum diisi.")
        }

        let imagePath = URL(fileURLWithPath: hostInfo.mountPoint).appendingPathComponent(rel).path
        guard FileManager.default.fileExists(atPath: imagePath) else {
            return ActionOutcome(success: false, message: "Backing Image tidak ditemukan: \(imagePath)")
        }

        if diskInspector.mountedDevice(at: pool.mountPoint) != nil {
            if let existing = diskInspector.diskInfo(for: pool.mountPoint),
               existing.volumeUUID == pool.targetVolumeUUID {
                clearMaintenance(for: pool)
                return ActionOutcome(success: true, message: "\(pool.name) sudah ter-mount.")
            }
            return ActionOutcome(success: false, message: "Mountpoint \(pool.mountPoint) dipakai volume lain.")
        }

        if diskInspector.attachedImage(matching: imagePath) == nil {
            let attachRes = shell.run(
                executable: "/usr/sbin/diskutil",
                arguments: ["image", "attach", "--noMount", imagePath],
                timeout: 45.0
            )
            if attachRes.exitCode != 0 {
                let fallback = shell.run(
                    executable: "/usr/bin/hdiutil",
                    arguments: ["attach", "-nomount", imagePath],
                    timeout: 45.0
                )
                if fallback.exitCode != 0 {
                    return ActionOutcome(success: false, message: "Gagal attach Backing Image: \(fallback.stderr)")
                }
            }
        }

        guard let attached = diskInspector.attachedImage(matching: imagePath),
              let apfsDev = attached.apfsVolumeEntry,
              let apfsInfo = diskInspector.diskInfo(for: apfsDev),
              apfsInfo.volumeUUID == pool.targetVolumeUUID else {
            if let attached = diskInspector.attachedImage(matching: imagePath),
               let whole = attached.wholeDiskEntry {
                _ = shell.run(executable: "/usr/sbin/diskutil", arguments: ["eject", whole], timeout: 15.0)
            }
            return ActionOutcome(success: false, message: "Identity Marker Volume UUID tidak cocok — dibatalkan.")
        }

        let mountRes = shell.run(executable: "/usr/sbin/diskutil", arguments: ["mount", apfsDev], timeout: 30.0)
        if mountRes.exitCode == 0 {
            clearMaintenance(for: pool)
            applySpotlightGuard(at: pool.mountPoint, enabled: pool.disableSpotlight)
            logger.log(
                level: .info,
                category: .mount,
                action: "mount_success",
                message: "Backing Image berhasil di-mount",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
            return ActionOutcome(success: true, message: "\(pool.name) berhasil di-mount.")
        }

        return ActionOutcome(success: false, message: "Gagal mount APFS volume: \(mountRes.stderr)")
    }

    // MARK: - Maintenance Freeze, Verifikasi & Sleep Flush

    public func toggleMaintenanceFreeze(pool: StoragePool, enable: Bool, reason: String = "manual freeze via ProDock") {
        guard pool.kind != .internalPool else { return }
        if enable {
            writeMaintenance(for: pool, mode: "manual-freeze", reason: reason, seenAbsent: false)
            logger.log(
                level: .info,
                category: .storage,
                action: "maintenance_freeze_on",
                message: "Maintenance Freeze aktif: \(reason)",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
        } else {
            clearMaintenance(for: pool)
            logger.log(
                level: .info,
                category: .storage,
                action: "maintenance_freeze_off",
                message: "Maintenance Freeze dinonaktifkan",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
        }
    }

    public func runHealthCheck(pool: StoragePool) -> HealthCheckResult {
        clearVerificationFlag(for: pool.id)
        diskInspector.invalidateCache()

        if pool.kind == .internalPool {
            let space = diskInspector.fileSystemSpace(at: "/")
            let spaceStr = space.map {
                "Ruang bebas: \(DiskSpaceInfo.formatBytes($0.freeBytes)) dari \(DiskSpaceInfo.formatBytes($0.totalBytes)) (\(String(format: "%.1f", $0.freePercent))%)"
            } ?? "Tidak dapat membaca kapasitas"
            let ok = (space?.freePercent ?? 0) >= Double(pool.minFreeSpacePercent)
            logger.log(
                level: ok ? .info : .warn,
                category: .storage,
                action: "health_check_internal",
                message: spaceStr,
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
            return HealthCheckResult(
                success: ok,
                summary: ok ? "Internal Mac Storage Pool sehat" : "Peringatan: ruang bebas internal menipis",
                output: spaceStr
            )
        }

        if pool.legacyDevSSDAdaptor && FileManager.default.isExecutableFile(atPath: legacyCLIPath()) {
            let res = shell.run(executable: legacyCLIPath(), arguments: ["doctor"], timeout: 45.0)
            let output = [res.stdout, res.stderr]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            let ok = res.exitCode == 0
            logger.log(
                level: ok ? .info : .warn,
                category: .storage,
                action: "health_check_doctor",
                message: "devssd doctor selesai (exit=\(res.exitCode))",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
            return HealthCheckResult(
                success: ok,
                summary: ok ? "Verifikasi \(pool.name) lulus" : "Ditemukan peringatan/masalah pada \(pool.name)",
                output: output
            )
        }

        let targetPath = pool.kind == .backingImage
            ? pool.mountPoint
            : (diskInspector.diskInfo(for: pool.hostVolumeUUID)?.mountPoint ?? pool.mountPoint)
        guard FileManager.default.fileExists(atPath: targetPath) else {
            return HealthCheckResult(
                success: false,
                summary: "Storage Pool belum ter-mount untuk diverifikasi",
                output: "Mount Storage Pool terlebih dahulu sebelum menjalankan verifyVolume."
            )
        }

        let res = shell.run(executable: "/usr/sbin/diskutil", arguments: ["verifyVolume", targetPath], timeout: 120.0)
        let output = [res.stdout, res.stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let ok = res.exitCode == 0
        logger.log(
            level: ok ? .info : .warn,
            category: .storage,
            action: "health_check_verify_volume",
            message: "diskutil verifyVolume exit=\(res.exitCode)",
            poolID: pool.id.uuidString,
            poolName: pool.name
        )
        return HealthCheckResult(
            success: ok,
            summary: ok ? "Volume \(pool.name) sehat (verifyVolume lulus)" : "Verifikasi volume menemukan error",
            output: output
        )
    }

    public func flushBuffers(mountPoints: [String] = [], syncTimeout: TimeInterval = 1.5) {
        for mp in mountPoints where !mp.isEmpty {
            let fd = Darwin.open(mp, O_RDONLY)
            if fd >= 0 {
                _ = Darwin.fcntl(fd, F_FULLFSYNC)
                Darwin.close(fd)
            }
        }
        _ = shell.run(executable: "/bin/sync", arguments: [], timeout: syncTimeout)
        logger.log(
            level: .info,
            category: .sleepGuard,
            action: "flush_buffers_before_sleep",
            message: "Menjalankan F_FULLFSYNC (\(mountPoints.count) volume) & sync terbatas (\(Int(syncTimeout * 1000)) ms)"
        )
    }

    public func flushAllBuffers() {
        flushBuffers(mountPoints: [], syncTimeout: 1.5)
    }

    public func clearVerificationFlag(for id: UUID) {
        stateLock.lock()
        needsVerificationByID[id] = false
        stateLock.unlock()
    }

    private func applySpotlightGuard(at mountPoint: String, enabled: Bool) {
        guard enabled else { return }
        let marker = URL(fileURLWithPath: mountPoint).appendingPathComponent(".metadata_never_index")
        if !FileManager.default.fileExists(atPath: marker.path) {
            FileManager.default.createFile(atPath: marker.path, contents: Data())
        }
    }
}
