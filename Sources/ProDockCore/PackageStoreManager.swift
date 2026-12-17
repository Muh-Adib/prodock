import Foundation

public final class PackageStoreManager: @unchecked Sendable {
    private let fm = FileManager.default
    private let shell: ShellRunning
    private let logger: DebugLogger
    private let homeDirectory: URL
    private let prodockDirectory: URL

    public init(
        shell: ShellRunning = ShellRunner.shared,
        logger: DebugLogger = DebugLogger(),
        homeDirectory: URL? = nil,
        prodockDirectory: URL? = nil
    ) {
        let home = homeDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        self.homeDirectory = home
        self.prodockDirectory = prodockDirectory ?? home.appendingPathComponent(".prodock", isDirectory: true)
        self.shell = shell
        self.logger = logger
    }

    // MARK: - Store Paths

    public func globalLegacyStorePath(for manager: PackageManagerKind) -> String {
        switch manager {
        case .bun:
            return homeDirectory.appendingPathComponent(".bun/install/cache", isDirectory: true).path
        case .pnpm:
            let macDefault = homeDirectory.appendingPathComponent("Library/pnpm/store", isDirectory: true).path
            if fm.fileExists(atPath: macDefault) { return macDefault }
            return homeDirectory.appendingPathComponent(".pnpm-store", isDirectory: true).path
        case .npm:
            return homeDirectory.appendingPathComponent(".npm", isDirectory: true).path
        }
    }

    public func coLocatedStorePath(for pool: StoragePool, manager: PackageManagerKind) -> String {
        if pool.kind == .internalPool {
            return prodockDirectory
                .appendingPathComponent("stores", isDirectory: true)
                .appendingPathComponent(manager.defaultStoreRelativePath, isDirectory: true)
                .path
        }
        return URL(fileURLWithPath: pool.mountPoint, isDirectory: true)
            .appendingPathComponent(".prodock-stores", isDirectory: true)
            .appendingPathComponent(manager.defaultStoreRelativePath, isDirectory: true)
            .path
    }

    public func poolProjectsRoot(for pool: StoragePool, config: ProDockConfig) -> String {
        if pool.kind == .internalPool {
            return config.workspaceRoot
        }
        let base = URL(fileURLWithPath: pool.mountPoint, isDirectory: true)
        if !pool.projectsSubpath.isEmpty {
            let sub = base.appendingPathComponent(pool.projectsSubpath, isDirectory: true)
            if fm.fileExists(atPath: sub.path) {
                return sub.path
            }
        }
        return base.path
    }

    // MARK: - Inspect All Stores

    public func inspectStores(config: ProDockConfig, poolSnapshots: [StoragePoolSnapshot]) -> [PackageStoreStatus] {
        var results: [PackageStoreStatus] = []

        if let internalSnap = poolSnapshots.first(where: { $0.pool.kind == .internalPool }) {
            for mgr in PackageManagerKind.allCases {
                let globalPath = globalLegacyStorePath(for: mgr)
                let exists = fm.fileExists(atPath: globalPath)
                let bytes = exists ? ArtifactCleaner.measureDirectoryBytesWithStatus(at: URL(fileURLWithPath: globalPath), shell: shell, timeout: 45.0).bytes : 0
                results.append(
                    PackageStoreStatus(
                        manager: mgr,
                        poolID: internalSnap.pool.id,
                        poolName: "\(internalSnap.pool.name) (Global Default)",
                        storePath: globalPath,
                        sizeBytes: bytes,
                        isCoLocatedConfigured: false,
                        isSameVolumeAsPool: true,
                        existsOnDisk: exists,
                        isGlobalLegacyStore: true
                    )
                )
            }
        }

        for snap in poolSnapshots where snap.pool.enabled && snap.targetMounted {
            let pool = snap.pool
            for mgr in PackageManagerKind.allCases {
                let storePath = coLocatedStorePath(for: pool, manager: mgr)
                let exists = fm.fileExists(atPath: storePath)
                let configured = verifyPerVolumeStore(pool: pool, manager: mgr, config: config)
                let bytes = exists ? ArtifactCleaner.measureDirectoryBytesWithStatus(at: URL(fileURLWithPath: storePath), shell: shell, timeout: 45.0).bytes : 0
                results.append(
                    PackageStoreStatus(
                        manager: mgr,
                        poolID: pool.id,
                        poolName: pool.name,
                        storePath: storePath,
                        sizeBytes: bytes,
                        isCoLocatedConfigured: configured,
                        isSameVolumeAsPool: true,
                        existsOnDisk: exists,
                        isGlobalLegacyStore: false
                    )
                )
            }
        }

        return results
    }

    public func cleanGlobalLegacyStore(
        manager: PackageManagerKind,
        processInspector: ProcessInspector = ProcessInspector()
    ) -> ActionOutcome {
        let path = globalLegacyStorePath(for: manager)
        guard fm.fileExists(atPath: path) else {
            return ActionOutcome(success: true, message: "Store global \(manager.displayName) sudah bersih (tidak ada di \(path)).")
        }

        let holders = processInspector.inspectActiveHolders(mountPoint: path)
        if !holders.isEmpty {
            let names = holders.map { "\($0.command) (PID \($0.pid))" }.joined(separator: ", ")
            return ActionOutcome(
                success: false,
                message: "Pembersihan store \(manager.displayName) dibatalkan: masih dipakai \(names).",
                blockingHolders: holders
            )
        }

        let bytes = ArtifactCleaner.measureDirectoryBytesWithStatus(
            at: URL(fileURLWithPath: path, isDirectory: true),
            shell: shell,
            timeout: 45.0
        ).bytes
        do {
            try fm.removeItem(atPath: path)
            let formatted = DiskSpaceInfo.formatBytes(bytes)
            logger.log(
                level: .info,
                category: .storage,
                action: "clean_global_legacy_store",
                message: "Membersihkan global store \(manager.displayName) (\(formatted)) di \(path)",
                metadata: ["manager": manager.rawValue, "reclaimed_bytes": "\(bytes)"]
            )
            return ActionOutcome(success: true, message: "Store global \(manager.displayName) dibersihkan (\(formatted) dibebaskan).")
        } catch {
            return ActionOutcome(success: false, message: "Gagal membersihkan store \(manager.displayName): \(error.localizedDescription)")
        }
    }

    // MARK: - Reversible Per-Volume Configuration

    @discardableResult
    public func applyPerVolumeStore(pool: StoragePool, manager: PackageManagerKind, config: ProDockConfig) -> ActionOutcome {
        let projectsRoot = poolProjectsRoot(for: pool, config: config)
        guard fm.fileExists(atPath: projectsRoot) else {
            return ActionOutcome(success: false, message: "Direktori proyek '\(projectsRoot)' belum tersedia.")
        }

        let storePath = coLocatedStorePath(for: pool, manager: manager)
        do {
            try fm.createDirectory(atPath: storePath, withIntermediateDirectories: true)
            switch manager {
            case .npm:
                let rcURL = URL(fileURLWithPath: projectsRoot).appendingPathComponent(".npmrc")
                try upsertManagedBlock(
                    in: rcURL,
                    markerKey: "npm-store",
                    blockBody: "cache=\(storePath)"
                )
            case .pnpm:
                let rcURL = URL(fileURLWithPath: projectsRoot).appendingPathComponent(".npmrc")
                try upsertManagedBlock(
                    in: rcURL,
                    markerKey: "pnpm-store",
                    blockBody: "store-dir=\(storePath)"
                )
            case .bun:
                let bunfigURL = URL(fileURLWithPath: projectsRoot).appendingPathComponent("bunfig.toml")
                try upsertManagedBlock(
                    in: bunfigURL,
                    markerKey: "bun-store",
                    blockBody: "[install.cache]\ndir = \"\(storePath)\""
                )
            }

            writeEnvHelperScript(config: config)
            logger.log(
                level: .info,
                category: .storage,
                action: "apply_colocated_store",
                message: "Mengaktifkan \(manager.displayName) co-located store di \(storePath)",
                poolID: pool.id.uuidString,
                poolName: pool.name,
                metadata: ["manager": manager.rawValue, "store_path": storePath]
            )
            return ActionOutcome(
                success: true,
                message: "\(manager.displayName) co-located store aktif di '\(pool.name)' (\(storePath))."
            )
        } catch {
            return ActionOutcome(success: false, message: "Gagal menerapkan konfigurasi store: \(error.localizedDescription)")
        }
    }

    @discardableResult
    public func revertPerVolumeStore(pool: StoragePool, manager: PackageManagerKind, config: ProDockConfig) -> ActionOutcome {
        let projectsRoot = poolProjectsRoot(for: pool, config: config)
        do {
            switch manager {
            case .npm:
                let rcURL = URL(fileURLWithPath: projectsRoot).appendingPathComponent(".npmrc")
                try removeManagedBlock(in: rcURL, markerKey: "npm-store")
            case .pnpm:
                let rcURL = URL(fileURLWithPath: projectsRoot).appendingPathComponent(".npmrc")
                try removeManagedBlock(in: rcURL, markerKey: "pnpm-store")
            case .bun:
                let bunfigURL = URL(fileURLWithPath: projectsRoot).appendingPathComponent("bunfig.toml")
                try removeManagedBlock(in: bunfigURL, markerKey: "bun-store")
            }

            logger.log(
                level: .info,
                category: .storage,
                action: "revert_colocated_store",
                message: "Mengembalikan konfigurasi \(manager.displayName) store pada '\(pool.name)'",
                poolID: pool.id.uuidString,
                poolName: pool.name,
                metadata: ["manager": manager.rawValue]
            )
            return ActionOutcome(
                success: true,
                message: "Konfigurasi \(manager.displayName) pada '\(pool.name)' dikembalikan ke standar."
            )
        } catch {
            return ActionOutcome(success: false, message: "Gagal mengembalikan konfigurasi store: \(error.localizedDescription)")
        }
    }

    public func verifyPerVolumeStore(pool: StoragePool, manager: PackageManagerKind, config: ProDockConfig) -> Bool {
        let projectsRoot = poolProjectsRoot(for: pool, config: config)
        let storePath = coLocatedStorePath(for: pool, manager: manager)
        guard fm.fileExists(atPath: storePath) else { return false }

        switch manager {
        case .npm:
            let rcURL = URL(fileURLWithPath: projectsRoot).appendingPathComponent(".npmrc")
            guard let text = try? String(contentsOf: rcURL, encoding: .utf8) else { return false }
            return text.contains("cache=\(storePath)")
        case .pnpm:
            let rcURL = URL(fileURLWithPath: projectsRoot).appendingPathComponent(".npmrc")
            guard let text = try? String(contentsOf: rcURL, encoding: .utf8) else { return false }
            return text.contains("store-dir=\(storePath)")
        case .bun:
            let bunfigURL = URL(fileURLWithPath: projectsRoot).appendingPathComponent("bunfig.toml")
            guard let text = try? String(contentsOf: bunfigURL, encoding: .utf8) else { return false }
            return text.contains(storePath)
        }
    }

    private func upsertManagedBlock(in fileURL: URL, markerKey: String, blockBody: String) throws {
        let beginTag = "# prodock:begin \(markerKey)"
        let endTag = "# prodock:end \(markerKey)"
        let managedBlock = "\(beginTag)\n\(blockBody)\n\(endTag)"

        var existing = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        existing = stripBlock(from: existing, beginTag: beginTag, endTag: endTag)

        let trimmed = existing.trimmingCharacters(in: .newlines)
        let finalContent = trimmed.isEmpty ? (managedBlock + "\n") : (trimmed + "\n\n" + managedBlock + "\n")
        try finalContent.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    private func removeManagedBlock(in fileURL: URL, markerKey: String) throws {
        guard fm.fileExists(atPath: fileURL.path),
              let existing = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return
        }
        let beginTag = "# prodock:begin \(markerKey)"
        let endTag = "# prodock:end \(markerKey)"
        let stripped = stripBlock(from: existing, beginTag: beginTag, endTag: endTag)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if stripped.isEmpty {
            try fm.removeItem(atPath: fileURL.path)
        } else {
            try (stripped + "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        }
    }

    private func stripBlock(from content: String, beginTag: String, endTag: String) -> String {
        var lines: [String] = []
        var skipping = false
        for line in content.components(separatedBy: .newlines) {
            if line.trimmingCharacters(in: .whitespaces) == beginTag {
                skipping = true
                continue
            }
            if line.trimmingCharacters(in: .whitespaces) == endTag {
                skipping = false
                continue
            }
            if !skipping {
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }

    private func writeEnvHelperScript(config: ProDockConfig) {
        let envDir = prodockDirectory.appendingPathComponent("env", isDirectory: true)
        try? fm.createDirectory(at: envDir, withIntermediateDirectories: true)
        let lines = [
            "# Dihasilkan oleh ProDock — opsional untuk di-source di shell lokal",
            "export PRODOCK_WORKSPACE_ROOT=\"\(config.workspaceRoot)\""
        ].joined(separator: "\n") + "\n"
        try? lines.write(to: envDir.appendingPathComponent("stores.zsh"), atomically: true, encoding: .utf8)
    }
}
