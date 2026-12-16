import Foundation

public final class SSDLongevityAdvisor: @unchecked Sendable {
    private let fm = FileManager.default
    private let shell: ShellRunning
    private let diskInspector: DiskInspector
    private let logger: DebugLogger

    public init(
        shell: ShellRunning = ShellRunner.shared,
        diskInspector: DiskInspector = DiskInspector(),
        logger: DebugLogger = DebugLogger()
    ) {
        self.shell = shell
        self.diskInspector = diskInspector
        self.logger = logger
    }

    public func inspectBackingImages(config: ProDockConfig, poolSnapshots: [StoragePoolSnapshot]) -> [BackingImageSlackInfo] {
        var list: [BackingImageSlackInfo] = []

        for snap in poolSnapshots where snap.pool.enabled && snap.pool.kind == .backingImage {
            guard snap.hostConnected,
                  let hostMP = snap.hostMountPoint,
                  let rel = snap.pool.backingImageRelativePath else {
                continue
            }

            let imagePath = URL(fileURLWithPath: hostMP).appendingPathComponent(rel).path
            guard fm.fileExists(atPath: imagePath) else { continue }

            let physicalBytes = ArtifactCleaner.measureDirectoryBytes(
                at: URL(fileURLWithPath: imagePath, isDirectory: true),
                shell: shell
            )
            let virtualUsedBytes = snap.targetSpace?.usedBytes ?? 0
            let slackBytes = snap.targetMounted ? max(0, physicalBytes - virtualUsedBytes) : 0
            let spotlightDisabled = snap.targetMounted
                ? fm.fileExists(atPath: URL(fileURLWithPath: snap.pool.mountPoint).appendingPathComponent(".metadata_never_index").path)
                : true
            let isCompactable = !snap.targetMounted && snap.hostConnected

            list.append(
                BackingImageSlackInfo(
                    poolID: snap.pool.id,
                    poolName: snap.pool.name,
                    imagePath: imagePath,
                    physicalSizeBytes: physicalBytes,
                    virtualUsedBytes: virtualUsedBytes,
                    reclaimableSlackBytes: slackBytes,
                    isDetachedAndCompactable: isCompactable,
                    spotlightDisabled: spotlightDisabled
                )
            )
        }

        return list
    }

    public func ensureSpotlightDisabled(pool: StoragePool) -> ActionOutcome {
        guard pool.kind != .internalPool else {
            return ActionOutcome(success: false, message: "Spotlight tidak dimatikan pada Internal Mac.")
        }
        guard fm.fileExists(atPath: pool.mountPoint) else {
            return ActionOutcome(success: false, message: "Storage Pool belum ter-mount.")
        }

        let marker = URL(fileURLWithPath: pool.mountPoint).appendingPathComponent(".metadata_never_index")
        if fm.fileExists(atPath: marker.path) {
            return ActionOutcome(success: true, message: "Spotlight sudah dimatikan di \(pool.name).")
        }

        if fm.createFile(atPath: marker.path, contents: Data()) {
            logger.log(
                level: .info,
                category: .storage,
                action: "disable_spotlight",
                message: "Membuat .metadata_never_index untuk mencegah I/O write Spotlight",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
            return ActionOutcome(success: true, message: "Spotlight dimatikan di \(pool.name).")
        }

        return ActionOutcome(success: false, message: "Gagal membuat .metadata_never_index di \(pool.name).")
    }

    public func compactBackingImage(pool: StoragePool, snapshot: StoragePoolSnapshot) -> ActionOutcome {
        guard pool.kind == .backingImage else {
            return ActionOutcome(success: false, message: "\(pool.name) bukan tipe Backing Image (.sparsebundle).")
        }
        guard !snapshot.targetMounted else {
            logger.log(
                level: .warn,
                category: .storage,
                action: "compact_refused_mounted",
                message: "Pemadatan Backing Image ditolak karena volume masih ter-mount (Eject Image Saja terlebih dahulu)",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
            return ActionOutcome(
                success: false,
                message: "Pemadatan ditolak: lepaskan volume dengan 'Eject Image Saja' (tanpa force) sebelum memadatkan."
            )
        }
        guard snapshot.hostConnected,
              let hostMP = snapshot.hostMountPoint,
              let rel = pool.backingImageRelativePath else {
            return ActionOutcome(success: false, message: "Physical Drive host belum terhubung.")
        }

        let imagePath = URL(fileURLWithPath: hostMP).appendingPathComponent(rel).path
        guard fm.fileExists(atPath: imagePath) else {
            return ActionOutcome(success: false, message: "Backing Image tidak ditemukan di \(imagePath).")
        }

        let beforeBytes = ArtifactCleaner.measureDirectoryBytes(at: URL(fileURLWithPath: imagePath), shell: shell)
        let res = shell.run(executable: "/usr/bin/hdiutil", arguments: ["compact", imagePath], timeout: 300.0)
        guard res.exitCode == 0 else {
            let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            logger.log(
                level: .error,
                category: .storage,
                action: "compact_failed",
                message: "hdiutil compact gagal: \(err)",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
            return ActionOutcome(success: false, message: "Pemadatan gagal: \(err)")
        }

        let afterBytes = ArtifactCleaner.measureDirectoryBytes(at: URL(fileURLWithPath: imagePath), shell: shell)
        let saved = max(0, beforeBytes - afterBytes)
        logger.log(
            level: .info,
            category: .storage,
            action: "compact_success",
            message: "Backing Image dipadatkan, menghemat \(DiskSpaceInfo.formatBytes(saved))",
            poolID: pool.id.uuidString,
            poolName: pool.name,
            metadata: ["before_bytes": "\(beforeBytes)", "after_bytes": "\(afterBytes)", "saved_bytes": "\(saved)"]
        )
        return ActionOutcome(
            success: true,
            message: "Pemadatan selesai: \(DiskSpaceInfo.formatBytes(saved)) ruang fisik berhasil dibebaskan."
        )
    }
}
