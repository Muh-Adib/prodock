import Foundation

public final class StoragePoolStore: @unchecked Sendable {
    public let baseDirectory: URL
    public let configFileURL: URL
    public let stateDirectoryURL: URL
    public let legacyDevSSDDirectory: URL

    private let fm = FileManager.default
    private let lock = NSLock()
    private let logger: DebugLogger

    public init(
        baseDirectory: URL? = nil,
        legacyDevSSDDirectory: URL? = nil,
        logger: DebugLogger? = nil
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let prodockRoot = baseDirectory ?? home.appendingPathComponent(".prodock", isDirectory: true)
        let legacyRoot = legacyDevSSDDirectory ?? home.appendingPathComponent(".devssd", isDirectory: true)

        self.baseDirectory = prodockRoot
        self.configFileURL = prodockRoot
            .appendingPathComponent("config", isDirectory: true)
            .appendingPathComponent("prodock.json")
        self.stateDirectoryURL = prodockRoot.appendingPathComponent("state", isDirectory: true)
        self.legacyDevSSDDirectory = legacyRoot
        self.logger = logger ?? DebugLogger(
            logsDirectory: prodockRoot.appendingPathComponent("logs", isDirectory: true)
        )
    }

    public func ensureDirectories() {
        try? fm.createDirectory(at: configFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.createDirectory(at: stateDirectoryURL, withIntermediateDirectories: true)
    }

    public func loadConfig() -> ProDockConfig {
        lock.lock()
        defer { lock.unlock() }
        ensureDirectories()

        if fm.fileExists(atPath: configFileURL.path),
           let data = try? Data(contentsOf: configFileURL),
           var decoded = try? JSONDecoder().decode(ProDockConfig.self, from: data) {
            decoded = ensureInternalPoolPresent(in: decoded)
            return decoded
        }

        // Inisialisasi baru: selalu mulai dengan Internal Mac + impor adaptor ~/.devssd opsional
        var pools: [StoragePool] = [Self.makeDefaultInternalPool()]
        var migratedSource: String?

        let legacyProfilesURL = legacyDevSSDDirectory
            .appendingPathComponent("app", isDirectory: true)
            .appendingPathComponent("profiles.json")
        let legacyConfURL = legacyDevSSDDirectory
            .appendingPathComponent("config", isDirectory: true)
            .appendingPathComponent("devssd.conf")

        if let importedFromProfiles = Self.importLegacyProfilesJSON(from: legacyProfilesURL),
           !importedFromProfiles.isEmpty {
            pools.append(contentsOf: importedFromProfiles)
            migratedSource = legacyProfilesURL.path
        } else if let importedFromConf = Self.importLegacyDevSSDConfig(from: legacyConfURL) {
            pools.append(importedFromConf)
            migratedSource = legacyConfURL.path
        }

        let initial = ProDockConfig(storagePools: pools)
        saveUnlocked(initial)

        if let migratedSource {
            logger.log(
                level: .info,
                category: .storage,
                action: "migrate_legacy_devssd",
                message: "Mengimpor konfigurasi Storage Pool eksternal dari \(migratedSource)",
                metadata: ["pool_count": "\(pools.count)"]
            )
        } else {
            logger.log(
                level: .info,
                category: .storage,
                action: "init_default_config",
                message: "Membuat konfigurasi ProDock baru dengan Internal Mac Storage Pool"
            )
        }

        return initial
    }

    public func saveConfig(_ config: ProDockConfig) {
        lock.lock()
        defer { lock.unlock() }
        ensureDirectories()
        let normalized = ensureInternalPoolPresent(in: config)
        saveUnlocked(normalized)
    }

    public func upsertPool(_ pool: StoragePool) -> ProDockConfig {
        lock.lock()
        defer { lock.unlock() }
        ensureDirectories()

        var config = loadUnlocked()
        if let idx = config.storagePools.firstIndex(where: { $0.id == pool.id }) {
            config.storagePools[idx] = pool
        } else {
            config.storagePools.append(pool)
        }
        config = ensureInternalPoolPresent(in: config)
        saveUnlocked(config)

        logger.log(
            level: .info,
            category: .storage,
            action: "upsert_pool",
            message: "Menyimpan Storage Pool '\(pool.name)' (\(pool.kind.rawValue))",
            poolID: pool.id.uuidString,
            poolName: pool.name
        )
        return config
    }

    public func deletePool(id: UUID) -> ProDockConfig {
        lock.lock()
        defer { lock.unlock() }
        ensureDirectories()

        var config = loadUnlocked()
        if let target = config.storagePools.first(where: { $0.id == id }), target.kind == .internalPool {
            logger.log(
                level: .warn,
                category: .storage,
                action: "delete_pool_rejected",
                message: "Internal Storage Pool tidak dapat dihapus",
                poolID: id.uuidString,
                poolName: target.name
            )
            return config
        }

        config.storagePools.removeAll { $0.id == id }
        config = ensureInternalPoolPresent(in: config)
        saveUnlocked(config)

        logger.log(
            level: .info,
            category: .storage,
            action: "delete_pool",
            message: "Menghapus Storage Pool id=\(id.uuidString)",
            poolID: id.uuidString
        )
        return config
    }

    public func updateWorkspaceSettings(
        workspaceRoot: String,
        staleThresholdDays: Int,
        projectionMode: ProjectionMode? = nil
    ) -> ProDockConfig {
        lock.lock()
        defer { lock.unlock() }
        ensureDirectories()

        var config = loadUnlocked()
        let trimmedRoot = workspaceRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedRoot.isEmpty {
            config.workspaceRoot = (trimmedRoot as NSString).expandingTildeInPath
        }
        config.staleThresholdDays = max(1, staleThresholdDays)
        if let projectionMode {
            config.projectionMode = projectionMode
        }
        config = ensureInternalPoolPresent(in: config)
        saveUnlocked(config)

        logger.log(
            level: .info,
            category: .storage,
            action: "update_settings",
            message: "Memperbarui Workspace Root, ambang Stale=\(config.staleThresholdDays)h, mode=\(config.projectionMode.rawValue)",
            metadata: [
                "workspace_root": config.workspaceRoot,
                "stale_days": "\(config.staleThresholdDays)",
                "projection_mode": config.projectionMode.rawValue
            ]
        )
        return config
    }

    private func loadUnlocked() -> ProDockConfig {
        if fm.fileExists(atPath: configFileURL.path),
           let data = try? Data(contentsOf: configFileURL),
           let decoded = try? JSONDecoder().decode(ProDockConfig.self, from: data) {
            return ensureInternalPoolPresent(in: decoded)
        }
        return ProDockConfig(storagePools: [Self.makeDefaultInternalPool()])
    }

    private func saveUnlocked(_ config: ProDockConfig) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            try? data.write(to: configFileURL, options: .atomic)
        }
    }

    private func ensureInternalPoolPresent(in config: ProDockConfig) -> ProDockConfig {
        var copy = config
        if !copy.storagePools.contains(where: { $0.kind == .internalPool }) {
            copy.storagePools.insert(Self.makeDefaultInternalPool(), at: 0)
        }
        return copy
    }

    public static func makeDefaultInternalPool() -> StoragePool {
        StoragePool(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "Internal Mac",
            kind: .internalPool,
            hostVolumeUUID: "INTERNAL-ROOT",
            hostPartitionUUID: nil,
            backingImageRelativePath: nil,
            targetVolumeUUID: "INTERNAL-ROOT",
            mountPoint: "/",
            projectsSubpath: "Code",
            ejectPhysicalOnEject: false,
            autoMount: false,
            minFreeSpacePercent: 10,
            disableSpotlight: false,
            legacyDevSSDAdaptor: false,
            enabled: true
        )
    }

    public static func importLegacyDevSSDConfig(from url: URL) -> StoragePool? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var map: [String: String] = [:]

        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            var val = String(trimmed[trimmed.index(after: eq)...])
            if let hash = val.firstIndex(of: "#") {
                val = String(val[..<hash])
            }
            val = val.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            map[key] = val
        }

        guard let hostUUID = map["DEVSSD_HOST_VOLUME_UUID"], !hostUUID.isEmpty,
              let targetUUID = map["DEVSSD_VOLUME_UUID"], !targetUUID.isEmpty,
              let mountPoint = map["DEVSSD_MOUNTPOINT"], !mountPoint.isEmpty else {
            return nil
        }

        let imageRel = map["DEVSSD_IMAGE_REL"]
        let volName = map["DEVSSD_VOLUME_NAME"] ?? "DevSSD"
        let ejectPhysical = (map["DEVSSD_EJECT_PHYSICAL"] ?? "1") == "1"
        let kind: StoragePoolKind = (imageRel != nil && !imageRel!.isEmpty) ? .backingImage : .directExternal

        let hostLabel = map["DEVSSD_HOST_LABEL"].flatMap { $0.isEmpty ? nil : $0 } ?? "External"
        return StoragePool(
            name: "\(volName) (\(hostLabel))",
            kind: kind,
            hostVolumeUUID: hostUUID,
            hostPartitionUUID: map["DEVSSD_HOST_PARTITION_UUID"],
            backingImageRelativePath: imageRel,
            targetVolumeUUID: targetUUID,
            mountPoint: mountPoint,
            projectsSubpath: "Code",
            ejectPhysicalOnEject: ejectPhysical,
            autoMount: true,
            minFreeSpacePercent: 10,
            disableSpotlight: true,
            legacyDevSSDAdaptor: true,
            enabled: true
        )
    }

    private struct LegacyProfileDTO: Codable {
        let id: UUID
        let name: String
        let kind: String
        let hostVolumeUUID: String
        let hostPartitionUUID: String?
        let sparsebundleRelativePath: String?
        let targetVolumeUUID: String
        let targetMountPoint: String
        let ejectPhysicalOnEject: Bool
        let autoMount: Bool
        let minFreeSpacePercent: Int
        let disableSpotlight: Bool
        let useLegacyDevSSDCLI: Bool
        let enabled: Bool
    }

    private static func importLegacyProfilesJSON(from url: URL) -> [StoragePool]? {
        guard let data = try? Data(contentsOf: url),
              let legacy = try? JSONDecoder().decode([LegacyProfileDTO].self, from: data) else {
            return nil
        }
        return legacy.map { item in
            StoragePool(
                id: item.id,
                name: item.name,
                kind: item.kind == "sparsebundle" ? .backingImage : .directExternal,
                hostVolumeUUID: item.hostVolumeUUID,
                hostPartitionUUID: item.hostPartitionUUID,
                backingImageRelativePath: item.sparsebundleRelativePath,
                targetVolumeUUID: item.targetVolumeUUID,
                mountPoint: item.targetMountPoint,
                projectsSubpath: "Code",
                ejectPhysicalOnEject: item.ejectPhysicalOnEject,
                autoMount: item.autoMount,
                minFreeSpacePercent: item.minFreeSpacePercent,
                disableSpotlight: item.disableSpotlight,
                legacyDevSSDAdaptor: item.useLegacyDevSSDCLI,
                enabled: item.enabled
            )
        }
    }
}
