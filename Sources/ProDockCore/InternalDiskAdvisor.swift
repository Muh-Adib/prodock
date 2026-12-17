import Foundation

public struct InternalRepoOffloadCandidate: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let project: IndexedProject
    public let totalBytes: Int64
    public let buildArtifactBytes: Int64
    public let codeBytes: Int64
    public let isBlockedByWorktrees: Bool
    public let activeHolderCount: Int
    public let blockReason: String?
    public let recommendedAction: String

    public var isReadyToOffload: Bool {
        blockReason == nil
    }

    public init(
        project: IndexedProject,
        totalBytes: Int64,
        buildArtifactBytes: Int64,
        isBlockedByWorktrees: Bool,
        activeHolderCount: Int,
        blockReason: String?,
        recommendedAction: String
    ) {
        self.id = project.id
        self.project = project
        self.totalBytes = totalBytes
        self.buildArtifactBytes = buildArtifactBytes
        self.codeBytes = max(0, totalBytes - buildArtifactBytes)
        self.isBlockedByWorktrees = isBlockedByWorktrees
        self.activeHolderCount = activeHolderCount
        self.blockReason = blockReason
        self.recommendedAction = recommendedAction
    }
}

public enum DeveloperCacheCategory: String, Codable, Equatable, Sendable {
    case regeneratableCache
    case agentArchiveCandidate
    case reviewManual

    public var badgeText: String {
        switch self {
        case .regeneratableCache: return "AMAN DIBERSIHKAN"
        case .agentArchiveCandidate: return "ARSIP KE SSD"
        case .reviewManual: return "TINJAU MANUAL"
        }
    }
}

public struct DeveloperCacheItem: Codable, Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let sizeBytes: Int64
    public let category: DeveloperCacheCategory
    public let safeToCleanDirectly: Bool
    public let hint: String

    public init(
        name: String,
        path: String,
        sizeBytes: Int64,
        category: DeveloperCacheCategory,
        safeToCleanDirectly: Bool,
        hint: String
    ) {
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.category = category
        self.safeToCleanDirectly = safeToCleanDirectly
        self.hint = hint
    }
}

public struct InternalDiskReliefReport: Codable, Equatable, Sendable {
    public let internalFreeBytes: Int64
    public let internalTotalBytes: Int64
    public let internalFreePercent: Double
    public let minFreeSpacePercent: Int
    public let isLowSpace: Bool
    public let internalRepoCandidates: [InternalRepoOffloadCandidate]
    public let totalOffloadableRepoBytes: Int64
    public let internalArtifactBytes: Int64
    public let internalPackageStoreBytes: Int64
    public let internalAgentSessionBytes: Int64
    public let developerCaches: [DeveloperCacheItem]
    public let totalRegeneratableCacheBytes: Int64
    public let recommendedTargetPoolID: UUID?
    public let recommendedTargetPoolName: String?
    public let recommendedTargetFreeBytes: Int64
    public let projectedFreeBytesAfterRepoOffload: Int64
    public let projectedFreePercentAfterRepoOffload: Double
    public let summaryMessage: String
    public let analyzedAt: Date

    public init(
        internalFreeBytes: Int64,
        internalTotalBytes: Int64,
        internalFreePercent: Double,
        minFreeSpacePercent: Int,
        isLowSpace: Bool,
        internalRepoCandidates: [InternalRepoOffloadCandidate],
        totalOffloadableRepoBytes: Int64,
        internalArtifactBytes: Int64,
        internalPackageStoreBytes: Int64,
        internalAgentSessionBytes: Int64,
        developerCaches: [DeveloperCacheItem] = [],
        totalRegeneratableCacheBytes: Int64 = 0,
        recommendedTargetPoolID: UUID?,
        recommendedTargetPoolName: String?,
        recommendedTargetFreeBytes: Int64,
        projectedFreeBytesAfterRepoOffload: Int64,
        projectedFreePercentAfterRepoOffload: Double,
        summaryMessage: String,
        analyzedAt: Date = Date()
    ) {
        self.internalFreeBytes = internalFreeBytes
        self.internalTotalBytes = internalTotalBytes
        self.internalFreePercent = internalFreePercent
        self.minFreeSpacePercent = minFreeSpacePercent
        self.isLowSpace = isLowSpace
        self.internalRepoCandidates = internalRepoCandidates
        self.totalOffloadableRepoBytes = totalOffloadableRepoBytes
        self.internalArtifactBytes = internalArtifactBytes
        self.internalPackageStoreBytes = internalPackageStoreBytes
        self.internalAgentSessionBytes = internalAgentSessionBytes
        self.developerCaches = developerCaches
        self.totalRegeneratableCacheBytes = totalRegeneratableCacheBytes
        self.recommendedTargetPoolID = recommendedTargetPoolID
        self.recommendedTargetPoolName = recommendedTargetPoolName
        self.recommendedTargetFreeBytes = recommendedTargetFreeBytes
        self.projectedFreeBytesAfterRepoOffload = projectedFreeBytesAfterRepoOffload
        self.projectedFreePercentAfterRepoOffload = projectedFreePercentAfterRepoOffload
        self.summaryMessage = summaryMessage
        self.analyzedAt = analyzedAt
    }
}

public struct RepoOffloadItemResult: Codable, Identifiable, Equatable, Sendable {
    public var id: String { projectName }
    public let projectName: String
    public let success: Bool
    public let reclaimedBytes: Int64
    public let message: String

    public init(projectName: String, success: Bool, reclaimedBytes: Int64, message: String) {
        self.projectName = projectName
        self.success = success
        self.reclaimedBytes = reclaimedBytes
        self.message = message
    }
}

public struct BatchOffloadOutcome: Codable, Equatable, Sendable {
    public let dryRun: Bool
    public let targetPoolName: String
    public let results: [RepoOffloadItemResult]
    public let totalReclaimedBytes: Int64
    public let summaryMessage: String

    public init(
        dryRun: Bool,
        targetPoolName: String,
        results: [RepoOffloadItemResult],
        totalReclaimedBytes: Int64,
        summaryMessage: String
    ) {
        self.dryRun = dryRun
        self.targetPoolName = targetPoolName
        self.results = results
        self.totalReclaimedBytes = totalReclaimedBytes
        self.summaryMessage = summaryMessage
    }
}

public final class InternalDiskAdvisor: @unchecked Sendable {
    private let fm = FileManager.default
    private let shell: ShellRunning
    private let repoIndexer: RepoIndexer
    private let processInspector: ProcessInspector
    private let diskInspector: DiskInspector
    private let logger: DebugLogger

    private static let artifactDirNames: Set<String> = [
        ".next", ".nuxt", "dist", "build", ".turbo", ".cache", "target", ".build", "node_modules"
    ]

    public init(
        repoIndexer: RepoIndexer = RepoIndexer(),
        processInspector: ProcessInspector = ProcessInspector(),
        shell: ShellRunning = ShellRunner.shared,
        logger: DebugLogger = DebugLogger()
    ) {
        self.repoIndexer = repoIndexer
        self.processInspector = processInspector
        self.shell = shell
        self.diskInspector = DiskInspector(shell: shell)
        self.logger = logger
    }

    public func analyze(
        config: ProDockConfig,
        poolSnapshots: [StoragePoolSnapshot],
        repoIndex: RepoIndexSnapshot,
        cacheSnapshot: CacheScanSnapshot,
        sessionIndex: SessionIndexSnapshot
    ) -> InternalDiskReliefReport {
        let internalSnap = poolSnapshots.first(where: { $0.pool.kind == .internalPool })
        let fallbackSpace = diskInspector.fileSystemSpace(at: config.workspaceRoot) ?? diskInspector.fileSystemSpace(at: "/")
        let space = internalSnap?.targetSpace ?? fallbackSpace

        let internalFree = space?.freeBytes ?? 0
        let internalTotal = space?.totalBytes ?? 0
        let internalFreePct = space?.freePercent ?? 0.0
        let minPct = internalSnap?.pool.minFreeSpacePercent ?? 10
        let isLow = internalSnap?.isLowSpace ?? (internalFreePct < Double(minPct))

        let internalProjects = repoIndex.projects.filter { !$0.isExternal }
        var candidates: [InternalRepoOffloadCandidate] = []
        candidates.reserveCapacity(internalProjects.count)

        for project in internalProjects {
            guard fm.fileExists(atPath: project.physicalPath) else { continue }
            let projectURL = URL(fileURLWithPath: project.physicalPath, isDirectory: true)
            let measured = ArtifactCleaner.measureDirectoryBytesWithStatus(at: projectURL, shell: shell, timeout: 45.0).bytes

            let cacheMatched = cacheSnapshot.artifacts.filter { art in
                art.projectID == project.id || art.path.hasPrefix(project.physicalPath + "/")
            }
            var artifactBytes: Int64
            if !cacheMatched.isEmpty {
                artifactBytes = cacheMatched.reduce(0) { $0 + $1.sizeBytes }
            } else {
                artifactBytes = measureDirectArtifacts(in: projectURL)
            }
            let totalBytes = max(measured, artifactBytes)
            artifactBytes = min(totalBytes, artifactBytes)

            let holders = processInspector.inspectActiveHolders(mountPoint: project.physicalPath)
            let blockedByWorktrees = project.worktrees.count > 1

            let blockReason: String?
            let recommendedAction: String
            if blockedByWorktrees {
                blockReason = "Memiliki \(project.worktrees.count) linked Git worktree — rapikan worktree sebelum pindah."
                recommendedAction = "Rapikan linked worktree terlebih dahulu"
            } else if !holders.isEmpty {
                let cmds = holders.map(\.command).prefix(2).joined(separator: ", ")
                blockReason = "Sedang dipakai \(holders.count) proses (\(cmds)) — tutup/hentikan sementara sebelum pindah."
                recommendedAction = "Hentikan proses pemegang lalu pindahkan ke SSD"
            } else {
                blockReason = nil
                recommendedAction = "Siap dipindahkan aman ke SSD (symlink otomatis tetap aktif di Workspace Root)"
            }

            candidates.append(
                InternalRepoOffloadCandidate(
                    project: project,
                    totalBytes: totalBytes,
                    buildArtifactBytes: artifactBytes,
                    isBlockedByWorktrees: blockedByWorktrees,
                    activeHolderCount: holders.count,
                    blockReason: blockReason,
                    recommendedAction: recommendedAction
                )
            )
        }

        candidates.sort { lhs, rhs in
            if lhs.totalBytes != rhs.totalBytes {
                return lhs.totalBytes > rhs.totalBytes
            }
            return lhs.project.name.localizedCaseInsensitiveCompare(rhs.project.name) == .orderedAscending
        }

        let offloadableRepoBytes = candidates.reduce(0) { $0 + $1.totalBytes }
        let internalArtifactBytes = cacheSnapshot.artifacts.filter { !$0.isExternal }.reduce(0) { $0 + $1.sizeBytes }
        let internalPackageStoreBytes = cacheSnapshot.packageStores
            .filter { $0.isGlobalLegacyStore || $0.storePath.hasPrefix("/Users/") }
            .reduce(0) { $0 + $1.sizeBytes }
        let internalAgentSessionBytes = sessionIndex.activeInternalBytes

        let mountedExternalPools = poolSnapshots.filter { $0.pool.kind != .internalPool && $0.targetMounted }
        let bestTarget = mountedExternalPools.max {
            ($0.targetSpace?.freeBytes ?? 0) < ($1.targetSpace?.freeBytes ?? 0)
        }
        let targetFree = bestTarget?.targetSpace?.freeBytes ?? 0

        let projectedFree = internalFree + offloadableRepoBytes
        let projectedPct = internalTotal > 0 ? (Double(projectedFree) / Double(internalTotal)) * 100.0 : internalFreePct

        let devCaches = scanDeveloperAndAgentCaches()
        let totalRegeneratable = devCaches.filter(\.safeToCleanDirectly).reduce(Int64(0)) { $0 + $1.sizeBytes }

        let summary: String
        if candidates.isEmpty {
            summary = "Tidak ada repo lokal tersimpan di disk internal."
        } else if let targetName = bestTarget?.pool.name {
            summary = "\(candidates.count) repo internal memakai \(DiskSpaceInfo.formatBytes(offloadableRepoBytes)). Memindahkannya ke \(targetName) menaikkan ruang bebas internal dari \(DiskSpaceInfo.formatBytes(internalFree)) ke \(DiskSpaceInfo.formatBytes(projectedFree)) (\(String(format: "%.1f", projectedPct))%)."
        } else {
            summary = "\(candidates.count) repo internal memakai \(DiskSpaceInfo.formatBytes(offloadableRepoBytes)). Hubungkan & mount SSD eksternal untuk memindahkannya secara aman."
        }

        logger.log(
            level: isLow ? .warn : .info,
            category: .storage,
            action: "internal_disk_relief_analyze",
            message: summary,
            metadata: [
                "internal_free_bytes": "\(internalFree)",
                "internal_repos": "\(candidates.count)",
                "offloadable_repo_bytes": "\(offloadableRepoBytes)",
                "regeneratable_dev_cache_bytes": "\(totalRegeneratable)"
            ]
        )

        return InternalDiskReliefReport(
            internalFreeBytes: internalFree,
            internalTotalBytes: internalTotal,
            internalFreePercent: internalFreePct,
            minFreeSpacePercent: minPct,
            isLowSpace: isLow,
            internalRepoCandidates: candidates,
            totalOffloadableRepoBytes: offloadableRepoBytes,
            internalArtifactBytes: internalArtifactBytes,
            internalPackageStoreBytes: internalPackageStoreBytes,
            internalAgentSessionBytes: internalAgentSessionBytes,
            developerCaches: devCaches,
            totalRegeneratableCacheBytes: totalRegeneratable,
            recommendedTargetPoolID: bestTarget?.pool.id,
            recommendedTargetPoolName: bestTarget?.pool.name,
            recommendedTargetFreeBytes: targetFree,
            projectedFreeBytesAfterRepoOffload: projectedFree,
            projectedFreePercentAfterRepoOffload: projectedPct,
            summaryMessage: summary
        )
    }

    public func scanDeveloperAndAgentCaches(
        homeDirectory: URL? = nil,
        minimumBytes: Int64 = 50 * 1024 * 1024
    ) -> [DeveloperCacheItem] {
        let home = homeDirectory ?? fm.homeDirectoryForCurrentUser
        let specs: [(name: String, relPath: String, category: DeveloperCacheCategory, safeDirect: Bool, hint: String)] = [
            ("uv Python Cache", ".cache/uv", .regeneratableCache, true, "Cache wheel/paket uv — otomatis diunduh ulang jika dibutuhkan"),
            ("Playwright Browsers Cache", "Library/Caches/ms-playwright", .regeneratableCache, true, "Binary browser uji Playwright — aman dipasang ulang via playwright install"),
            ("pnpm Cache", "Library/Caches/pnpm", .regeneratableCache, true, "Cache HTTP pnpm — aman dibersihkan"),
            ("Bun Caches", "Library/Caches/bun", .regeneratableCache, true, "Cache runtime Bun — aman dibersihkan"),
            ("Homebrew Download Cache", "Library/Caches/Homebrew", .regeneratableCache, true, "Arsip unduhan formula/cask Homebrew yang sudah terpasang"),
            ("Prisma Engine Cache", ".cache/prisma", .regeneratableCache, true, "Binary engine Prisma — otomatis diunduh ulang saat generate"),
            ("Antigravity Worktrees", ".gemini/antigravity/worktrees", .agentArchiveCandidate, false, "Worktree agen lokal — tinjau atau pindahkan/bersihkan manual sebelum hapus"),
            ("Antigravity Brain Artifacts", ".gemini/antigravity/brain", .agentArchiveCandidate, false, "Artifak/snapshot percakapan agen — arsipkan atau tinjau manual"),
            ("Antigravity IDE Brain", ".gemini/antigravity-ide/brain", .agentArchiveCandidate, false, "Artifak sesi IDE agen — tinjau manual"),
            ("Codex Runtimes Cache", ".cache/codex-runtimes", .reviewManual, false, "Runtime tool Codex — tinjau sebelum menghapus saat sesi aktif"),
            ("macOS Trash (~/.Trash)", ".Trash", .reviewManual, false, "Berkas yang sudah masuk Trash — kosongkan secara sadar di Finder bila tidak perlu dipulihkan")
        ]

        var items: [DeveloperCacheItem] = []
        for spec in specs {
            let url = home.appendingPathComponent(spec.relPath)
            guard fm.fileExists(atPath: url.path) else { continue }
            let size = ArtifactCleaner.measureDirectoryBytesWithStatus(at: url, shell: shell, timeout: 12.0).bytes
            guard size >= minimumBytes else { continue }
            items.append(
                DeveloperCacheItem(
                    name: spec.name,
                    path: url.path,
                    sizeBytes: size,
                    category: spec.category,
                    safeToCleanDirectly: spec.safeDirect,
                    hint: spec.hint
                )
            )
        }
        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    public func cleanRegeneratableCaches(items: [DeveloperCacheItem]) -> ArtifactCleanOutcome {
        var deleted = 0
        var skipped = 0
        var reclaimed: Int64 = 0
        var errors: [String] = []

        for item in items {
            guard item.safeToCleanDirectly, item.category == .regeneratableCache else {
                skipped += 1
                errors.append("\(item.name): ditolak (bukan regeneratable cache).")
                continue
            }
            guard fm.fileExists(atPath: item.path) else {
                skipped += 1
                continue
            }
            let holders = processInspector.inspectActiveHolders(mountPoint: item.path)
            if !holders.isEmpty {
                skipped += 1
                let cmds = holders.map { "\($0.command) (PID \($0.pid))" }.joined(separator: ", ")
                errors.append("\(item.name): sedang dipakai proses \(cmds).")
                continue
            }
            do {
                try fm.removeItem(atPath: item.path)
                deleted += 1
                reclaimed += item.sizeBytes
            } catch {
                skipped += 1
                errors.append("\(item.name): \(error.localizedDescription)")
            }
        }

        logger.log(
            level: errors.isEmpty ? .info : .warn,
            category: .storage,
            action: "clean_regeneratable_dev_caches",
            message: "Membersihkan \(deleted) developer cache (\(DiskSpaceInfo.formatBytes(reclaimed)) dibebaskan)",
            metadata: ["reclaimed_bytes": "\(reclaimed)", "deleted": "\(deleted)", "skipped": "\(skipped)"]
        )
        return ArtifactCleanOutcome(deletedCount: deleted, skippedCount: skipped, reclaimedBytes: reclaimed, errors: errors)
    }

    public func cleanInternalProjectBuildArtifacts(project: IndexedProject) -> ArtifactCleanOutcome {
        let projectURL = URL(fileURLWithPath: project.physicalPath, isDirectory: true)
        let regeneratableDirs = [".next", ".nuxt", "dist", "build", ".turbo", ".cache", ".build"]
        var deleted = 0
        var skipped = 0
        var reclaimed: Int64 = 0
        var errors: [String] = []

        for rel in regeneratableDirs {
            let dirURL = projectURL.appendingPathComponent(rel, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let holders = processInspector.inspectActiveHolders(mountPoint: dirURL.path)
            if !holders.isEmpty {
                skipped += 1
                let cmds = holders.map { "\($0.command) (PID \($0.pid))" }.joined(separator: ", ")
                errors.append("\(project.name)/\(rel): masih dipakai \(cmds).")
                continue
            }
            let size = ArtifactCleaner.measureDirectoryBytesWithStatus(at: dirURL, shell: shell, timeout: 15.0).bytes
            do {
                try fm.removeItem(at: dirURL)
                deleted += 1
                reclaimed += size
            } catch {
                skipped += 1
                errors.append("\(project.name)/\(rel): \(error.localizedDescription)")
            }
        }

        logger.log(
            level: errors.isEmpty ? .info : .warn,
            category: .storage,
            action: "clean_internal_project_artifacts",
            message: "Membersihkan \(deleted) build artifact di \(project.name) (\(DiskSpaceInfo.formatBytes(reclaimed)) dibebaskan)",
            projectName: project.name,
            metadata: ["reclaimed_bytes": "\(reclaimed)", "deleted": "\(deleted)"]
        )
        return ArtifactCleanOutcome(deletedCount: deleted, skippedCount: skipped, reclaimedBytes: reclaimed, errors: errors)
    }

    public func offloadRepos(
        projects: [IndexedProject],
        toPool targetPool: StoragePool,
        config: ProDockConfig,
        excludeBuildArtifacts: Bool = true,
        dryRun: Bool = true,
        requiredSafetyMarginBytes: Int64 = 512 * 1024 * 1024,
        destinationFreeBytesOverride: Int64? = nil
    ) -> BatchOffloadOutcome {
        guard !projects.isEmpty else {
            return BatchOffloadOutcome(
                dryRun: dryRun,
                targetPoolName: targetPool.name,
                results: [],
                totalReclaimedBytes: 0,
                summaryMessage: "Tidak ada repo internal yang dipilih."
            )
        }

        if dryRun {
            let poolRoot = targetPool.kind == .internalPool
                ? config.workspaceRoot
                : repoIndexer.resolvePoolProjectsDirectory(pool: targetPool)
            var remainingDestFree = destinationFreeBytesOverride ?? diskInspector.fileSystemSpace(at: poolRoot)?.freeBytes
            var results: [RepoOffloadItemResult] = []
            var totalEstimated: Int64 = 0

            for project in projects {
                guard !project.isExternal else {
                    results.append(RepoOffloadItemResult(projectName: project.name, success: false, reclaimedBytes: 0, message: "Sudah berada di Storage Pool eksternal."))
                    continue
                }
                guard project.worktrees.count <= 1 else {
                    results.append(RepoOffloadItemResult(projectName: project.name, success: false, reclaimedBytes: 0, message: "Diblokir: memiliki \(project.worktrees.count) linked worktree."))
                    continue
                }
                let holders = processInspector.inspectActiveHolders(mountPoint: project.physicalPath)
                if !holders.isEmpty {
                    let cmds = holders.map { "\($0.command) (PID \($0.pid))" }.joined(separator: ", ")
                    results.append(RepoOffloadItemResult(projectName: project.name, success: false, reclaimedBytes: 0, message: "Masih dipakai proses aktif: \(cmds)."))
                    continue
                }
                let sourceURL = URL(fileURLWithPath: project.physicalPath, isDirectory: true)
                let size = ArtifactCleaner.measureDirectoryBytes(at: sourceURL, shell: shell)
                let copyEstimate = excludeBuildArtifacts ? max(0, size - measureDirectArtifacts(in: sourceURL)) : size

                if let free = remainingDestFree {
                    if free < copyEstimate + requiredSafetyMarginBytes {
                        results.append(RepoOffloadItemResult(projectName: project.name, success: false, reclaimedBytes: 0, message: "Ruang tujuan tersisa (\(DiskSpaceInfo.formatBytes(free))) tidak cukup untuk \(DiskSpaceInfo.formatBytes(copyEstimate))."))
                        continue
                    }
                    remainingDestFree = free - copyEstimate
                }

                totalEstimated += size
                results.append(
                    RepoOffloadItemResult(
                        projectName: project.name,
                        success: true,
                        reclaimedBytes: size,
                        message: "Siap dipindah ke \(targetPool.name) — membebaskan ~\(DiskSpaceInfo.formatBytes(size)) internal (estimasi salin \(DiskSpaceInfo.formatBytes(copyEstimate)))."
                    )
                )
            }

            let okCount = results.filter(\.success).count
            let summary = "[DRY-RUN] \(okCount)/\(results.count) repo siap dipindah ke \(targetPool.name) (~estimasi bebas \(DiskSpaceInfo.formatBytes(totalEstimated)))."
            return BatchOffloadOutcome(
                dryRun: true,
                targetPoolName: targetPool.name,
                results: results,
                totalReclaimedBytes: totalEstimated,
                summaryMessage: summary
            )
        }

        var results: [RepoOffloadItemResult] = []
        var totalReclaimed: Int64 = 0

        for project in projects {
            let sourceURL = URL(fileURLWithPath: project.physicalPath, isDirectory: true)
            let preSize = fm.fileExists(atPath: sourceURL.path) ? ArtifactCleaner.measureDirectoryBytes(at: sourceURL, shell: shell) : 0
            let outcome = repoIndexer.moveProject(
                project: project,
                toPool: targetPool,
                config: config,
                excludeBuildArtifacts: excludeBuildArtifacts,
                requiredSafetyMarginBytes: requiredSafetyMarginBytes,
                destinationFreeBytesOverride: destinationFreeBytesOverride
            )
            let reclaimed = outcome.success ? preSize : 0
            totalReclaimed += reclaimed
            results.append(
                RepoOffloadItemResult(
                    projectName: project.name,
                    success: outcome.success,
                    reclaimedBytes: reclaimed,
                    message: outcome.message
                )
            )
        }

        let okCount = results.filter(\.success).count
        let summary = "Selesai memindahkan \(okCount)/\(results.count) repo ke \(targetPool.name) (\(DiskSpaceInfo.formatBytes(totalReclaimed)) ruang internal dibebaskan)."
        logger.log(
            level: okCount == results.count ? .info : .warn,
            category: .projection,
            action: "batch_repo_offload",
            message: summary,
            poolName: targetPool.name,
            metadata: ["reclaimed_bytes": "\(totalReclaimed)", "succeeded": "\(okCount)/\(results.count)"]
        )
        return BatchOffloadOutcome(
            dryRun: false,
            targetPoolName: targetPool.name,
            results: results,
            totalReclaimedBytes: totalReclaimed,
            summaryMessage: summary
        )
    }

    private func measureDirectArtifacts(in dirURL: URL) -> Int64 {
        var total: Int64 = 0
        for name in Self.artifactDirNames {
            let candidate = dirURL.appendingPathComponent(name, isDirectory: true)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                total += ArtifactCleaner.measureDirectoryBytes(at: candidate, shell: shell)
            }
        }
        return total
    }
}
