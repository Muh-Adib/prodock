import Foundation
import ProDockCore

private func printUsage() {
    let text = """
    prodock — CLI pengelola Storage Pool, Repo Index, Package Store, Context, Sleep Guard, Memory Guard & Tracer gh (v0.7)

    Pemakaian:
      prodock status
      prodock memory
      prodock preflight
      prodock pools
      prodock disk internal
      prodock mount <nama-atau-id>
      prodock eject <nama-atau-id> [--image-only]
      prodock repo scan
      prodock repo list [--pool NAME] [--stale] [--conflicts] [--json]
      prodock repo sync [--apply]
      prodock repo trace <project>
      prodock repo move <project> --to <pool> [--exclude-build-artifacts]
      prodock repo offload --to <pool> [--project NAME | --all-internal] [--exclude-build-artifacts] [--apply]
      prodock repo scratch [--sort junk|size|age|name] [--filter all|trash|duplicates|adopt|review]
      prodock repo adopt <nama-atau-path> --to <pool> [--init-git] [--remove-original]
      prodock triage [--sort junk|size|age|name] [--filter ...] [--inspect <name>] [--trash-candidates [--apply]]
      prodock resolve <project> [--json]
      prodock config projection-mode [registry|eject-clean|static]
      prodock cache scan [--deep]
      prodock cache stores
      prodock cache store-apply <pool> --manager <bun|pnpm|npm>
      prodock cache store-revert <pool> --manager <bun|pnpm|npm>
      prodock cache store-clean <bun|pnpm|npm> [--apply]
      prodock cache clean --stale [--apply]
      prodock cache compact <pool>
      prodock context audit [<project>]
      prodock context init <project> [--pointers]
      prodock context resume <project> [--summary TEXT] [--next TEXT] [--fallback]
      prodock context handoff <project> [--query TEXT] [--budget CHARS]
      prodock context hook-stop [--cwd PATH]
      prodock context hook-install | hook-uninstall
      prodock context sessions scan
      prodock context sessions search <query> [--project NAME]
      prodock context sessions archive --older-than <days> --to <pool> [--apply]
      prodock checkpoint create <project> | list <project> | sweep
      prodock sleep-guard status | drill
      prodock logs [--tail N] [--level debug|info|warn|error] [--pool NAME]
      prodock help
    """
    print(text)
}

private func findPool(query: String, in pools: [StoragePool]) -> StoragePool? {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return pools.first(where: {
        $0.id.uuidString.lowercased() == q || $0.name.lowercased().contains(q)
    })
}

private func findProject(query: String, in projects: [IndexedProject]) -> IndexedProject? {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return projects.first(where: { $0.name.lowercased() == q })
        ?? projects.first(where: { $0.name.lowercased().contains(q) })
}

private func runScratchTriageCLI(
    subArgs: [String],
    config: ProDockConfig,
    repoStore: RepoIndexStore,
    scratchAuditor: AgentScratchAuditor
) {
    var sortOption: ScratchSortOption = .junkLikelihood
    if let sIdx = subArgs.firstIndex(of: "--sort"), sIdx + 1 < subArgs.count,
       let parsed = ScratchSortOption.fromCLI(subArgs[sIdx + 1]) {
        sortOption = parsed
    }
    var filterOption: ScratchFilterOption = .all
    if let fIdx = subArgs.firstIndex(of: "--filter"), fIdx + 1 < subArgs.count,
       let parsed = ScratchFilterOption.fromCLI(subArgs[fIdx + 1]) {
        filterOption = parsed
    }

    let idx = repoStore.load()
    let snap = scratchAuditor.scanScratch(
        config: config,
        indexedProjects: idx.projects,
        sortBy: sortOption
    )

    if let iIdx = subArgs.firstIndex(of: "--inspect"), iIdx + 1 < subArgs.count {
        let query = subArgs[iIdx + 1]
        guard let item = snap.items.first(where: {
            $0.path == query || $0.name.caseInsensitiveCompare(query) == .orderedSame
        }) ?? snap.items.first(where: { $0.name.lowercased().contains(query.lowercased()) }) else {
            fputs("Item scratch '\(query)' tidak ditemukan.\n", stderr)
            exit(1)
        }
        let detail = scratchAuditor.inspectItemDetail(item: item, indexedProjects: idx.projects)
        print("Inspeksi Detail: \(item.name) [\(item.recommendation.badgeText) · \(item.confidenceScore)%]")
        print("  Path    : \(item.path)")
        print("  Sumber  : \(item.sourceLabel) · Usia: \(item.ageDays) hari · Ukuran: \(DiskSpaceInfo.formatBytes(item.sizeBytes))")
        print("  Git     : \(item.isGitRepo ? "YA" : "TIDAK") · FileCount: \(item.fileCount) · Artifact: \(DiskSpaceInfo.formatBytes(item.artifactBytes))")
        for r in item.reasons {
            print("  Alasan  : \(r)")
        }
        if !detail.topChildren.isEmpty {
            print("  Isi Terbesar (\(detail.topChildren.count) dari \(detail.totalChildCount)):")
            for c in detail.topChildren {
                let kindTag = c.isDirectory ? "[DIR]" : "[FILE]"
                let dupTag = c.isIndexedDuplicate ? " [DUPLIKAT DI REPO INDEX]" : ""
                print("    - \(DiskSpaceInfo.formatBytes(c.sizeBytes)) | \(kindTag) \(c.name)\(dupTag)")
            }
        }
        return
    }

    if subArgs.contains("--trash-candidates") {
        let apply = subArgs.contains("--apply")
        let candidates = snap.items.filter(\.isTrashRecommended)
        let ids = Set(candidates.map(\.id))
        let outcome = scratchAuditor.trashScratchItems(
            itemIDs: ids,
            from: snap,
            config: config,
            allowActive: false,
            dryRun: !apply
        )
        print(outcome.summaryMessage)
        for p in outcome.trashedPaths {
            let matched = candidates.first(where: { $0.path == p })
            print("  - [\(matched?.recommendation.badgeText ?? "TRASH")] \(DiskSpaceInfo.formatBytes(matched?.sizeBytes ?? 0)) | \(matched?.name ?? p)")
            if let reason = matched?.reasons.first {
                print("      Alasan: \(reason)")
            }
        }
        for e in outcome.errors {
            print("  ! \(e)")
        }
        if !apply && !candidates.isEmpty {
            print("Tambahkan '--apply' untuk memindahkan kandidat di atas secara aman ke macOS Trash (dapat dipulihkan).")
        }
        return
    }

    let listed = ScratchAuditSnapshot.sortItems(snap.filtered(by: filterOption), by: sortOption)
    print("ProDock Smart Scratch Triage (\(listed.count) dari \(snap.items.count) item, total \(DiskSpaceInfo.formatBytes(snap.totalBytes)), kandidat Trash \(DiskSpaceInfo.formatBytes(snap.reclaimableTrashBytes))):")
    print("  Urutan: \(sortOption.displayName) · Filter: \(filterOption.displayName)")
    for item in listed {
        let gitTag = item.isGitRepo ? "[GIT]" : (item.isDirectory ? "[DIR]" : "[FILE]")
        print("  - [\(item.recommendation.badgeText) \(item.confidenceScore)%] \(gitTag) \(DiskSpaceInfo.formatBytes(item.sizeBytes)) | \(item.name) (\(item.ageDays)h)")
        print("      Path  : \(item.path)")
        if let reason = item.reasons.first {
            print("      Alasan: \(reason)")
        }
        print("      Saran : \(item.suggestedAction)")
    }
}

let args = Array(CommandLine.arguments.dropFirst())
let cmd = args.first ?? "status"

let logger = DebugLogger()
let store = StoragePoolStore(logger: logger)
let manager = StoragePoolManager(store: store, logger: logger)
let preflight = PreflightChecker(logger: logger)
let repoStore = RepoIndexStore(logger: logger)
let repoIndexer = RepoIndexer(store: repoStore, logger: logger)
let ghTracer = GitHubTracer(logger: logger)
let cacheStore = CacheIndexStore()
let artifactCleaner = ArtifactCleaner(logger: logger)
let pkgStoreManager = PackageStoreManager(logger: logger)
let ssdAdvisor = SSDLongevityAdvisor(logger: logger)
let contextManager = ProjectContextManager(logger: logger)
let sessionIndexer = AgentSessionIndexer(logger: logger)
let resumeManager = ResumePointManager(contextManager: contextManager, sessionIndexer: sessionIndexer, logger: logger)
let scratchAuditor = AgentScratchAuditor(logger: logger)
let checkpointManager = CheckpointManager(logger: logger)
let sleepGuardManager = SleepGuardManager(
    storageManager: manager,
    checkpointManager: checkpointManager,
    resumeManager: resumeManager,
    processInspector: manager.processInspector,
    logger: logger
)
let internalDiskAdvisor = InternalDiskAdvisor(
    repoIndexer: repoIndexer,
    processInspector: manager.processInspector,
    logger: logger
)

switch cmd {
case "help", "-h", "--help":
    printUsage()

case "disk":
    let sub = args.count >= 2 ? args[1] : "internal"
    guard sub == "internal" else {
        fputs("Pemakaian: prodock disk internal\n", stderr)
        exit(2)
    }
    let config = store.loadConfig()
    let snaps = manager.inspectAll(pools: config.storagePools.filter(\.enabled), includeHolders: true)
    let idx = repoStore.load().projects.isEmpty ? repoIndexer.scanAll(config: config, poolSnapshots: snaps) : repoStore.load()
    let cacheSnap = cacheStore.load()
    let sessIdx = sessionIndexer.loadIndex()
    let report = internalDiskAdvisor.analyze(
        config: config,
        poolSnapshots: snaps,
        repoIndex: idx,
        cacheSnapshot: cacheSnap,
        sessionIndex: sessIdx
    )
    print("ProDock Internal Disk Relief Advisor:")
    print("  Ruang Bebas Internal : \(DiskSpaceInfo.formatBytes(report.internalFreeBytes)) / \(DiskSpaceInfo.formatBytes(report.internalTotalBytes)) (\(String(format: "%.1f", report.internalFreePercent))%, ambang \(report.minFreeSpacePercent)%)")
    print("  Repo Internal        : \(report.internalRepoCandidates.count) repo (\(DiskSpaceInfo.formatBytes(report.totalOffloadableRepoBytes)))")
    print("  Build Cache Internal : \(DiskSpaceInfo.formatBytes(report.internalArtifactBytes))")
    print("  Package Store Legacy : \(DiskSpaceInfo.formatBytes(report.internalPackageStoreBytes))")
    print("  Agent Sessions Aktif : \(DiskSpaceInfo.formatBytes(report.internalAgentSessionBytes))")
    if let targetName = report.recommendedTargetPoolName {
        print("  Target SSD Saran     : \(targetName) (bebas \(DiskSpaceInfo.formatBytes(report.recommendedTargetFreeBytes)))")
        print("  Proyeksi Setelah Offload: \(DiskSpaceInfo.formatBytes(report.projectedFreeBytesAfterRepoOffload)) (\(String(format: "%.1f", report.projectedFreePercentAfterRepoOffload))%)")
    }
    for cand in report.internalRepoCandidates {
        let status = cand.blockReason ?? "SIAP PINDAH"
        print("  - \(cand.project.name) | \(DiskSpaceInfo.formatBytes(cand.totalBytes)) (artifact \(DiskSpaceInfo.formatBytes(cand.buildArtifactBytes))) | \(status)")
    }
    if !report.developerCaches.isEmpty {
        print("  Developer & Agent Cache Radar:")
        for c in report.developerCaches {
            print("    - \(DiskSpaceInfo.formatBytes(c.sizeBytes)) | [\(c.category.badgeText)] \(c.name) (\(c.path))")
        }
    }
    if !report.internalRepoCandidates.isEmpty {
        let targetHint = report.recommendedTargetPoolName ?? "DevSSD"
        let quotedHint = targetHint.contains(" ") ? "\"\(targetHint)\"" : targetHint
        print("Preview pindah: prodock repo offload --to \(quotedHint) --all-internal --exclude-build-artifacts")
    }

case "memory":
    let config = store.loadConfig()
    let internalSnap = manager.inspect(pool: config.storagePools.first(where: { $0.kind == .internalPool }) ?? StoragePoolStore.makeDefaultInternalPool())
    let internalFree = internalSnap.targetSpace?.freeBytes ?? 0
    let pressure = SystemPressureMonitor().inspect(internalFreeBytes: internalFree, topLimit: 8)
    print("ProDock Memory & Swap Pressure Guard [\(pressure.swapStarvationRisk ? "RISIKO SWAP STARVATION" : pressure.memoryPressureLevel.badgeText)]:")
    print("  RAM Fisik      : \(DiskSpaceInfo.formatBytes(pressure.physicalMemoryBytes)) | Aktif: \(DiskSpaceInfo.formatBytes(pressure.activeBytes)) | Wired: \(DiskSpaceInfo.formatBytes(pressure.wiredBytes))")
    print("  Terkompresi    : \(DiskSpaceInfo.formatBytes(pressure.compressedBytes)) | Bebas: \(DiskSpaceInfo.formatBytes(pressure.freeBytes))")
    print("  Swap Internal  : \(DiskSpaceInfo.formatBytes(pressure.swapUsedBytes)) / \(DiskSpaceInfo.formatBytes(pressure.swapTotalBytes)) (Disk internal bebas \(DiskSpaceInfo.formatBytes(pressure.internalFreeBytes)))")
    print("  Saran          : \(pressure.advisoryMessage)")
    print("  Top Pemakai RAM:")
    for app in pressure.topMemoryApps {
        let cliTag = app.isSuspendableCLI ? " [CLI]" : ""
        print("    - \(DiskSpaceInfo.formatBytes(app.totalRSSBytes)) | \(app.appName) (\(app.processCount) proc)\(cliTag)")
    }

case "preflight":
    let report = preflight.runCheck()
    print("ProDock Pre-Flight Check")
    print("  git : \(report.git.installed ? "OK (\(report.git.version ?? "-"))" : "TIDAK ADA")")
    if !report.git.remediationHint.isEmpty {
        print("        -> \(report.git.remediationHint)")
    }
    if report.gh.installed {
        let authStr = report.gh.authenticated ? "login sebagai \(report.gh.accountName ?? "akun aktif")" : "belum login"
        print("  gh  : \(report.gh.version ?? "OK") — \(authStr)")
    } else {
        print("  gh  : TIDAK TERPASANG")
    }
    if !report.gh.remediationHint.isEmpty {
        print("        -> \(report.gh.remediationHint)")
    }
    exit(report.isAllReady ? 0 : 1)

case "pools":
    let config = store.loadConfig()
    print("Workspace Root     : \(config.workspaceRoot)")
    print("Ambang Stale       : \(config.staleThresholdDays) hari")
    print("Storage Pools (\(config.storagePools.count)):")
    for p in config.storagePools {
        print("  - \(p.name) [\(p.kind.shortLabel)] mount=\(p.mountPoint) autoMount=\(p.autoMount) enabled=\(p.enabled)")
    }

case "status":
    let report = preflight.runCheck()
    let config = store.loadConfig()
    print("ProDock Status — \(ISO8601DateFormatter().string(from: Date()))")
    print("  Pre-Flight  : \(report.isAllReady ? "SIAP (git + gh aktif)" : "PERLU PERHATIAN (jalankan 'prodock preflight')")")
    print("  Workspace   : \(config.workspaceRoot) (Stale >= \(config.staleThresholdDays) hari)")
    print("  Storage Pools:")
    let enabledPools = config.storagePools.filter(\.enabled)
    let snaps = manager.inspectAll(pools: enabledPools, includeHolders: true)
    for snap in snaps {
        let pool = snap.pool
        let spaceStr = snap.targetSpace.map {
            "bebas \(DiskSpaceInfo.formatBytes($0.freeBytes))/\(DiskSpaceInfo.formatBytes($0.totalBytes))"
        } ?? "-"
        print("    [\(snap.phase.badgeText)] \(pool.name) (\(pool.mountPoint)) — \(snap.statusMessage) | \(spaceStr)")
    }

case "mount":
    guard args.count >= 2 else {
        fputs("Pemakaian: prodock mount <nama-atau-id>\n", stderr)
        exit(2)
    }
    let config = store.loadConfig()
    guard let pool = findPool(query: args[1], in: config.storagePools) else {
        fputs("Storage Pool '\(args[1])' tidak ditemukan.\n", stderr)
        exit(1)
    }
    let outcome = manager.safeMount(pool: pool, auto: false)
    if outcome.success && config.projectionMode == .ejectCleanSymlink {
        let idx = repoStore.load()
        _ = repoIndexer.reconcileProjections(index: idx, dryRun: false)
    }
    print(outcome.message)
    exit(outcome.success ? 0 : 1)

case "eject":
    guard args.count >= 2 else {
        fputs("Pemakaian: prodock eject <nama-atau-id> [--image-only]\n", stderr)
        exit(2)
    }
    let imageOnly = args.contains("--image-only")
    let config = store.loadConfig()
    guard let pool = findPool(query: args[1], in: config.storagePools) else {
        fputs("Storage Pool '\(args[1])' tidak ditemukan.\n", stderr)
        exit(1)
    }
    let outcome = manager.safeEject(pool: pool, imageOnly: imageOnly)
    if outcome.success && config.projectionMode == .ejectCleanSymlink {
        let idx = repoStore.load()
        let cleaned = repoIndexer.cleanExternalSymlinks(forPoolID: pool.id, index: idx)
        if cleaned > 0 {
            print("(\(cleaned) symlink sementara dibersihkan sesuai mode Eject-Clean)")
        }
    }
    print(outcome.message)
    exit(outcome.success ? 0 : 1)

case "repo":
    let sub = args.count >= 2 ? args[1] : "list"
    let subArgs = Array(args.dropFirst(2))
    let config = store.loadConfig()

    switch sub {
    case "scan":
        let snaps = config.storagePools.filter(\.enabled).map { manager.inspect(pool: $0) }
        let idx = repoIndexer.scanAll(config: config, poolSnapshots: snaps)
        let staleCount = idx.projects.filter { $0.isStale(defaultThresholdDays: config.staleThresholdDays) }.count
        let conflictCount = idx.projects.filter { $0.projectionStatus == .projectionConflict }.count
        let needHealCount = idx.projects.filter { $0.projectionStatus.isAutoHealable }.count
        print("ProDock Repo Index Scan Selesai:")
        print("  Workspace Root : \(idx.workspaceRoot)")
        print("  Projects       : \(idx.projects.count)")
        print("  Project Groups : \(idx.projectGroups.count)")
        print("  Stale (>=\(config.staleThresholdDays)h)  : \(staleCount)")
        print("  Siap Auto-Heal : \(needHealCount)")
        print("  Konflik        : \(conflictCount)")
        print("  Stray Items    : \(idx.strayItems.count)")

    case "list":
        let idx = repoStore.load()
        var poolFilter: String?
        var onlyStale = false
        var onlyConflicts = false
        var jsonOut = false

        var j = 0
        while j < subArgs.count {
            switch subArgs[j] {
            case "--pool":
                if j + 1 < subArgs.count { poolFilter = subArgs[j + 1].lowercased(); j += 1 }
            case "--stale":
                onlyStale = true
            case "--conflicts":
                onlyConflicts = true
            case "--json":
                jsonOut = true
            default:
                break
            }
            j += 1
        }

        let filtered = idx.projects.filter { p in
            if let pf = poolFilter, !p.storagePoolName.lowercased().contains(pf) { return false }
            if onlyStale && !p.isStale(defaultThresholdDays: config.staleThresholdDays) { return false }
            if onlyConflicts && p.projectionStatus != .projectionConflict { return false }
            return true
        }

        if jsonOut {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(filtered), let str = String(data: data, encoding: .utf8) {
                print(str)
            }
        } else if filtered.isEmpty {
            print("(Belum ada Project terindeks yang cocok. Jalankan 'prodock repo scan' terlebih dahulu.)")
        } else {
            print("Projects (\(filtered.count) dari \(idx.projects.count) total):")
            for p in filtered {
                let staleTag = p.isStale(defaultThresholdDays: config.staleThresholdDays) ? " [STALE]" : ""
                let grpTag = p.projectGroupName.map { " [Group: \($0)]" } ?? ""
                let wtTag = p.worktrees.count > 1 ? " (\(p.worktrees.count) worktrees)" : ""
                let dirtyTag = p.dirtyFileCount > 0 ? " *\(p.dirtyFileCount)" : ""
                print("  - \(p.name)\(wtTag)\(grpTag) | \(p.storagePoolName) | \(p.branch)\(dirtyTag) | \(p.projectionStatus.badgeText)\(staleTag)")
            }
            if !idx.projectGroups.isEmpty {
                print("Project Groups (\(idx.projectGroups.count)):")
                for g in idx.projectGroups {
                    print("  - \(g.name) [\(g.storagePoolName)]: \(g.memberProjectNames.joined(separator: ", "))")
                }
            }
        }

    case "sync":
        let apply = subArgs.contains("--apply")
        let idx = repoStore.load()
        let (_, report) = repoIndexer.reconcileProjections(index: idx, dryRun: !apply)
        print(report.summaryMessage)
        for act in report.actions where act.kind != .alreadySynced {
            print("  [\(act.kind.rawValue)] \(act.projectName): \(act.detail)")
        }

    case "trace":
        guard let targetName = subArgs.first else {
            fputs("Pemakaian: prodock repo trace <nama-project>\n", stderr)
            exit(2)
        }
        let idx = repoStore.load()
        guard let project = findProject(query: targetName, in: idx.projects) else {
            fputs("Project '\(targetName)' tidak ada di Repo Index. Jalankan 'prodock repo scan' terlebih dahulu.\n", stderr)
            exit(1)
        }
        let trace = ghTracer.trace(project: project)
        _ = repoStore.updateGitHubTrace(projectID: project.id, trace: trace)
        print("Tracer Project: \(project.name) (\(trace.nameWithOwner))")
        print("  Mode       : \(trace.isOfflineFallback ? "OFFLINE FALLBACK" : "ONLINE (gh)")")
        print("  Default    : \(trace.defaultBranch) · Visibility: \(trace.isPrivate ? "Private" : "Public")")
        if let rel = trace.latestReleaseTag {
            print("  Rilis Akhir: \(rel)")
        }
        if let err = trace.errorMessage {
            print("  Catatan    : \(err)")
        }
        print("  PR Terbuka : \(trace.openPRs.count)")
        for pr in trace.openPRs {
            print("    #\(pr.number) [\(pr.headBranch)] \(pr.title)")
        }
        print("  Milestone GitHub: \(trace.openMilestones.count)")
        for ms in trace.openMilestones {
            print("    #\(ms.number) \(ms.title) (open=\(ms.openIssues), closed=\(ms.closedIssues))")
        }
        print("  Roadmap Lokal (\(project.localMilestones.count) Milestone di ROADMAP.md):")
        for lm in project.localMilestones {
            print("    - \(lm.title): \(lm.completedCount)/\(lm.totalCount) selesai")
        }

    case "move":
        guard let targetName = subArgs.first,
              let toIdx = subArgs.firstIndex(of: "--to"),
              toIdx + 1 < subArgs.count else {
            fputs("Pemakaian: prodock repo move <nama-project> --to <nama-pool> [--exclude-build-artifacts]\n", stderr)
            exit(2)
        }
        let poolQuery = subArgs[toIdx + 1]
        let excludeArtifacts = subArgs.contains("--exclude-build-artifacts")
        let idx = repoStore.load()
        guard let project = findProject(query: targetName, in: idx.projects) else {
            fputs("Project '\(targetName)' tidak ditemukan di Repo Index.\n", stderr)
            exit(1)
        }
        guard let targetPool = findPool(query: poolQuery, in: config.storagePools) else {
            fputs("Storage Pool '\(poolQuery)' tidak ditemukan.\n", stderr)
            exit(1)
        }
        let outcome = repoIndexer.moveProject(
            project: project,
            toPool: targetPool,
            config: config,
            excludeBuildArtifacts: excludeArtifacts
        )
        print(outcome.message)
        if outcome.success {
            let snaps = config.storagePools.filter(\.enabled).map { manager.inspect(pool: $0) }
            _ = repoIndexer.scanAll(config: config, poolSnapshots: snaps)
        }
        exit(outcome.success ? 0 : 1)

    case "offload":
        guard let toIdx = subArgs.firstIndex(of: "--to"),
              toIdx + 1 < subArgs.count else {
            fputs("Pemakaian: prodock repo offload --to <nama-pool> [--project NAME | --all-internal] [--exclude-build-artifacts] [--apply]\n", stderr)
            exit(2)
        }
        let poolQuery = subArgs[toIdx + 1]
        guard let targetPool = findPool(query: poolQuery, in: config.storagePools) else {
            fputs("Storage Pool '\(poolQuery)' tidak ditemukan.\n", stderr)
            exit(1)
        }
        let apply = subArgs.contains("--apply")
        let excludeArtifacts = subArgs.contains("--exclude-build-artifacts")
        let allInternal = subArgs.contains("--all-internal")
        var projectQuery: String?
        if let pIdx = subArgs.firstIndex(of: "--project"), pIdx + 1 < subArgs.count {
            projectQuery = subArgs[pIdx + 1]
        }

        let idx = repoStore.load()
        let selected: [IndexedProject]
        if let projectQuery {
            guard let matched = findProject(query: projectQuery, in: idx.projects.filter { !$0.isExternal }) else {
                fputs("Project internal '\(projectQuery)' tidak ditemukan.\n", stderr)
                exit(1)
            }
            selected = [matched]
        } else if allInternal {
            selected = idx.projects.filter { !$0.isExternal }
        } else {
            fputs("Sebutkan --project <nama> atau --all-internal.\n", stderr)
            exit(2)
        }

        let outcome = internalDiskAdvisor.offloadRepos(
            projects: selected,
            toPool: targetPool,
            config: config,
            excludeBuildArtifacts: excludeArtifacts,
            dryRun: !apply
        )
        print(outcome.summaryMessage)
        for r in outcome.results {
            print("  - [\(r.success ? "OK" : "GAGAL")] \(r.projectName): \(r.message)")
        }
        if apply && outcome.results.contains(where: \.success) {
            let snaps = config.storagePools.filter(\.enabled).map { manager.inspect(pool: $0) }
            _ = repoIndexer.scanAll(config: config, poolSnapshots: snaps)
        }
        if !apply && !selected.isEmpty {
            print("Tambahkan '--apply' untuk menjalankan pemindahan aman via atomic swap.")
        }
        if apply {
            exit(outcome.results.allSatisfy(\.success) ? 0 : 1)
        }

    case "scratch":
        runScratchTriageCLI(subArgs: subArgs, config: config, repoStore: repoStore, scratchAuditor: scratchAuditor)

    case "adopt":
        guard let targetQuery = subArgs.first,
              let toIdx = subArgs.firstIndex(of: "--to"),
              toIdx + 1 < subArgs.count else {
            fputs("Pemakaian: prodock repo adopt <nama-atau-path> --to <nama-pool> [--init-git] [--remove-original]\n", stderr)
            exit(2)
        }
        let poolQuery = subArgs[toIdx + 1]
        let initGit = subArgs.contains("--init-git")
        let removeOrig = subArgs.contains("--remove-original")
        guard let targetPool = findPool(query: poolQuery, in: config.storagePools) else {
            fputs("Storage Pool '\(poolQuery)' tidak ditemukan.\n", stderr)
            exit(1)
        }
        let snap = scratchAuditor.scanScratch(config: config, indexedProjects: repoStore.load().projects)
        guard let item = snap.items.first(where: {
            $0.path == targetQuery || $0.name.caseInsensitiveCompare(targetQuery) == .orderedSame
        }) ?? snap.items.first(where: { $0.name.lowercased().contains(targetQuery.lowercased()) }) else {
            fputs("Item scratch '\(targetQuery)' tidak ditemukan. Jalankan 'prodock repo scratch'.\n", stderr)
            exit(1)
        }
        let outcome = scratchAuditor.adoptScratchItem(
            item: item,
            toPool: targetPool,
            config: config,
            initGit: initGit,
            removeOriginal: removeOrig
        )
        print(outcome.message)
        if outcome.success {
            let snaps = config.storagePools.filter(\.enabled).map { manager.inspect(pool: $0) }
            _ = repoIndexer.scanAll(config: config, poolSnapshots: snaps)
        }
        exit(outcome.success ? 0 : 1)

    default:
        printUsage()
        exit(2)
    }

case "triage":
    let subArgs = Array(args.dropFirst())
    let config = store.loadConfig()
    runScratchTriageCLI(subArgs: subArgs, config: config, repoStore: repoStore, scratchAuditor: scratchAuditor)

case "checkpoint":
    let sub = args.count >= 2 ? args[1] : "list"
    if sub == "sweep" {
        let config = store.loadConfig()
        let snaps = manager.inspectAll(pools: config.storagePools.filter(\.enabled), includeHolders: false)
        let idx = repoStore.load().projects.isEmpty ? repoIndexer.scanAll(config: config, poolSnapshots: snaps) : repoStore.load()
        let report = checkpointManager.sweepDirtyProjects(projects: idx.projects, reason: "manual-sweep", keepLatestCount: 5)
        sleepGuardManager.recordPrewarmedCheckpoints(refsByPoolID: report.refsByPoolID)
        print(report.summaryMessage)
        print("  Dilewati bersih: \(report.skippedCleanCount), Gagal: \(report.failedCount)")
        exit(report.failedCount == 0 ? 0 : 1)
    }

    guard args.count >= 3 else {
        fputs("Pemakaian: prodock checkpoint <create|list> <project> | prodock checkpoint sweep\n", stderr)
        exit(2)
    }
    let idx = repoStore.load()
    guard let proj = findProject(query: args[2], in: idx.projects) else {
        fputs("Project '\(args[2])' tidak ditemukan di Repo Index.\n", stderr)
        exit(1)
    }
    switch sub {
    case "create":
        if let rec = checkpointManager.createHiddenCheckpoint(project: proj, reason: "manual-cli", evenIfClean: true) {
            print("Checkpoint tersembunyi dibuat: \(rec.refName) (commit \(String(rec.commitSHA.prefix(8))), \(rec.dirtyFileCount) dirty)")
        } else {
            fputs("Gagal membuat Checkpoint untuk '\(proj.name)'.\n", stderr)
            exit(1)
        }
    case "list":
        let list = checkpointManager.listCheckpoints(project: proj)
        if list.isEmpty {
            print("(Belum ada Checkpoint ProDock di \(proj.name))")
        } else {
            let fmt = ISO8601DateFormatter()
            print("Checkpoint Tersembunyi \(proj.name) (\(list.count)):")
            for c in list {
                print("  - \(c.refName) | \(String(c.commitSHA.prefix(8))) | \(fmt.string(from: c.createdAt)) | \(c.reason)")
            }
        }
    default:
        printUsage()
        exit(2)
    }

case "sleep-guard":
    let sub = args.count >= 2 ? args[1] : "status"
    switch sub {
    case "drill":
        let config = store.loadConfig()
        let snaps = manager.inspectAll(pools: config.storagePools.filter(\.enabled), includeHolders: true)
        let idx = repoStore.load()
        let report = sleepGuardManager.runReadinessDrill(
            pools: config.storagePools,
            projects: idx.projects,
            snapshots: snaps,
            budgetSeconds: 1.5
        )
        print(report.summaryMessage)
        for p in report.pools {
            print("  - \(p.poolName) [\(p.mounted ? "TER-MOUNT" : "OFFLINE")]: \(p.notes)")
        }
        exit(report.withinBudget ? 0 : 1)

    default:
        let states = sleepGuardManager.currentStates()
        if states.isEmpty {
            print("Sleep Guard aktif dan siap melindungi semua Storage Pool eksternal sebelum Mac tidur.")
        } else {
            for st in states.values.sorted(by: { $0.poolName < $1.poolName }) {
                print("  - \(st.poolName): [\(st.phase.badgeText)] \(st.detailMessage)")
            }
        }
    }

case "resolve":
    guard args.count >= 2 else {
        fputs("Pemakaian: prodock resolve <nama-project> [--json]\n", stderr)
        exit(2)
    }
    let query = args[1]
    let jsonOut = args.contains("--json")
    let idx = repoStore.load()
    guard let project = findProject(query: query, in: idx.projects) else {
        fputs("Project '\(query)' tidak ditemukan di Repo Index / Registry (~/.prodock/registry.json).\n", stderr)
        exit(1)
    }
    let online = project.projectionStatus != .offline && FileManager.default.fileExists(atPath: project.physicalPath)
    let rpPath = resumeManager.resumeFileURL(projectID: project.id).path
    if jsonOut {
        let payload: [String: Any] = [
            "id": project.id,
            "name": project.name,
            "online": online,
            "physicalPath": project.physicalPath,
            "storagePoolName": project.storagePoolName,
            "branch": project.branch,
            "resumePointPath": rpPath
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            print(str)
        }
    } else if online {
        print(project.physicalPath)
    } else {
        fputs("OFFLINE: '\(project.name)' berada di Storage Pool '\(project.storagePoolName)' yang sedang tidak ter-mount.\n", stderr)
        fputs("Colok & mount '\(project.storagePoolName)' atau baca Resume Point lokal di: \(rpPath)\n", stderr)
    }
    exit(online ? 0 : 3)

case "config":
    let sub = args.count >= 2 ? args[1] : "projection-mode"
    let config = store.loadConfig()
    switch sub {
    case "projection-mode":
        if args.count >= 3 {
            guard let mode = ProjectionMode.fromCLI(args[2]) else {
                fputs("Mode tidak dikenal '\(args[2])'. Pilih: registry | eject-clean | static\n", stderr)
                exit(2)
            }
            let updated = store.updateWorkspaceSettings(
                workspaceRoot: config.workspaceRoot,
                staleThresholdDays: config.staleThresholdDays,
                projectionMode: mode
            )
            let idx = repoStore.load()
            repoStore.writeRegistryManifest(snapshot: idx, projectionMode: updated.projectionMode)
            print("Projection Mode diperbarui ke: \(updated.projectionMode.displayName)")
        } else {
            print("Projection Mode aktif: \(config.projectionMode.displayName) (\(config.projectionMode.shortCLIValue))")
            print("Registry path        : \(repoStore.registryFileURL.path)")
        }
    default:
        printUsage()
        exit(2)
    }

case "cache":
    let sub = args.count >= 2 ? args[1] : "scan"
    let subArgs = Array(args.dropFirst(2))
    let config = store.loadConfig()

    switch sub {
    case "scan":
        let deep = subArgs.contains("--deep")
        let snaps = config.storagePools.filter(\.enabled).map { manager.inspect(pool: $0) }
        let idx = repoStore.load()
        let previousCache = cacheStore.load()
        let artifacts = artifactCleaner.scanArtifacts(
            index: idx,
            config: config,
            previousArtifacts: previousCache.artifacts,
            externalTimeout: deep ? 45.0 : 2.5,
            forceDeep: deep
        )
        let stores = pkgStoreManager.inspectStores(config: config, poolSnapshots: snaps)
        let slacks = ssdAdvisor.inspectBackingImages(config: config, poolSnapshots: snaps)
        let cacheSnap = CacheScanSnapshot(
            scannedAt: Date(),
            artifacts: artifacts,
            packageStores: stores,
            backingImageSlack: slacks
        )
        cacheStore.save(cacheSnap)
        print("ProDock Cache & Build Artifact Scan Selesai:")
        print("  Build Artifacts    : \(artifacts.count) folder (\(DiskSpaceInfo.formatBytes(cacheSnap.totalArtifactBytes)))")
        print("  Stale (>=\(config.staleThresholdDays)h)       : \(artifacts.filter(\.isProjectStale).count) folder (\(DiskSpaceInfo.formatBytes(cacheSnap.staleArtifactBytes)))")
        print("  Package Stores     : \(stores.count) lokasi (\(DiskSpaceInfo.formatBytes(cacheSnap.totalStoreBytes)))")
        for item in artifacts.prefix(12) {
            let staleTag = item.isProjectStale ? " [STALE]" : ""
            let sizeLabel = (item.measurementTimedOut && item.sizeBytes == 0)
                ? "USB lambat (coba --deep)"
                : DiskSpaceInfo.formatBytes(item.sizeBytes)
            print("    - \(sizeLabel) | \(item.projectName)/\(item.artifactName) [\(item.storagePoolName)]\(staleTag)")
        }
        if artifacts.count > 12 {
            print("    ... dan \(artifacts.count - 12) artefak lainnya.")
        }

    case "stores":
        let snaps = config.storagePools.filter(\.enabled).map { manager.inspect(pool: $0) }
        let stores = pkgStoreManager.inspectStores(config: config, poolSnapshots: snaps)
        print("ProDock Package Stores:")
        for st in stores {
            let statusTag = st.isGlobalLegacyStore ? "GLOBAL" : (st.isCoLocatedConfigured ? "CO-LOCATED AKTIF" : "BELUM DIAKTIFKAN")
            print("  - [\(st.manager.displayName)] \(st.poolName): \(DiskSpaceInfo.formatBytes(st.sizeBytes)) | \(statusTag) | \(st.storePath)")
        }

    case "store-apply", "store-revert":
        guard let poolName = subArgs.first,
              let mgrIdx = subArgs.firstIndex(of: "--manager"),
              mgrIdx + 1 < subArgs.count,
              let mgr = PackageManagerKind(rawValue: subArgs[mgrIdx + 1].lowercased()) else {
            fputs("Pemakaian: prodock cache \(sub) <nama-pool> --manager <bun|pnpm|npm>\n", stderr)
            exit(2)
        }
        guard let pool = findPool(query: poolName, in: config.storagePools) else {
            fputs("Storage Pool '\(poolName)' tidak ditemukan.\n", stderr)
            exit(1)
        }
        let outcome = sub == "store-apply"
            ? pkgStoreManager.applyPerVolumeStore(pool: pool, manager: mgr, config: config)
            : pkgStoreManager.revertPerVolumeStore(pool: pool, manager: mgr, config: config)
        print(outcome.message)
        exit(outcome.success ? 0 : 1)

    case "store-clean":
        guard let mgrName = subArgs.first,
              let mgr = PackageManagerKind(rawValue: mgrName.lowercased()) else {
            fputs("Pemakaian: prodock cache store-clean <bun|pnpm|npm> [--apply]\n", stderr)
            exit(2)
        }
        let apply = subArgs.contains("--apply")
        let path = pkgStoreManager.globalLegacyStorePath(for: mgr)
        let exists = FileManager.default.fileExists(atPath: path)
        if !apply {
            let bytes = exists ? ArtifactCleaner.measureDirectoryBytesWithStatus(at: URL(fileURLWithPath: path), shell: ShellRunner.shared, timeout: 45.0).bytes : 0
            print("[DRY-RUN] Store global \(mgr.displayName): \(DiskSpaceInfo.formatBytes(bytes)) di \(path)")
            if exists {
                print("Tambahkan '--apply' untuk menghapus global store lama setelah co-located store aktif di SSD.")
            }
        } else {
            let outcome = pkgStoreManager.cleanGlobalLegacyStore(manager: mgr)
            print(outcome.message)
            exit(outcome.success ? 0 : 1)
        }

    case "clean":
        let apply = subArgs.contains("--apply")
        let staleOnly = subArgs.contains("--stale")
        let cached = cacheStore.load()
        let items = cached.artifacts.isEmpty
            ? artifactCleaner.scanArtifacts(index: repoStore.load(), config: config)
            : cached.artifacts
        let targets = staleOnly ? items.filter(\.isProjectStale) : items
        let totalBytes = targets.reduce(Int64(0)) { $0 + $1.sizeBytes }

        if !apply {
            print("Pratinjau Pembersihan Build Artifact (\(targets.count) item, \(DiskSpaceInfo.formatBytes(totalBytes))):")
            for t in targets {
                print("  - \(DiskSpaceInfo.formatBytes(t.sizeBytes)) | \(t.projectName)/\(t.artifactName) (\(t.path))")
            }
            print("Tambahkan '--apply' untuk mengeksekusi penghapusan.")
        } else {
            let outcome = artifactCleaner.cleanArtifacts(selectedIDs: Set(targets.map(\.id)), from: items)
            print(outcome.summaryMessage)
            let updatedArtifacts = items.filter { FileManager.default.fileExists(atPath: $0.path) }
            var nextCache = cached
            nextCache.artifacts = updatedArtifacts
            nextCache.scannedAt = Date()
            cacheStore.save(nextCache)
        }

    case "compact":
        guard let poolName = subArgs.first else {
            fputs("Pemakaian: prodock cache compact <nama-pool>\n", stderr)
            exit(2)
        }
        guard let pool = findPool(query: poolName, in: config.storagePools) else {
            fputs("Storage Pool '\(poolName)' tidak ditemukan.\n", stderr)
            exit(1)
        }
        let snap = manager.inspect(pool: pool)
        let outcome = ssdAdvisor.compactBackingImage(pool: pool, snapshot: snap)
        print(outcome.message)
        exit(outcome.success ? 0 : 1)

    default:
        printUsage()
        exit(2)
    }

case "context":
    let sub = args.count >= 2 ? args[1] : "audit"
    let subArgs = Array(args.dropFirst(2))
    let config = store.loadConfig()
    let idx = repoStore.load()

    switch sub {
    case "audit":
        let targets: [IndexedProject]
        if let q = subArgs.first, let matched = findProject(query: q, in: idx.projects) {
            targets = [matched]
        } else {
            targets = idx.projects
        }
        print("ProDock Project Context Audit (\(targets.count) project):")
        for proj in targets {
            let audit = contextManager.auditProject(project: proj)
            let docs = [
                audit.hasAgentsMD ? "AGENTS" : nil,
                audit.hasGlossaryMD ? "GLOSSARY" : nil,
                audit.hasRoadmapMD ? "ROADMAP" : nil,
                audit.hasADRDirectory ? "ADR(\(audit.adrCount))" : nil
            ].compactMap { $0 }.joined(separator: ", ")
            print("  - \(proj.name) | \(audit.health.badgeText) | [\(docs.isEmpty ? "kosong" : docs)]")
            for issue in audit.issues {
                print("      * \(issue)")
            }
        }

    case "init":
        guard let q = subArgs.first, let proj = findProject(query: q, in: idx.projects) else {
            fputs("Pemakaian: prodock context init <project> [--pointers]\n", stderr)
            exit(1)
        }
        let outcome = contextManager.ensureSingleEntrypoint(
            project: proj,
            createMissingPointers: subArgs.contains("--pointers")
        )
        print(outcome.message)
        exit(outcome.success ? 0 : 1)

    case "resume":
        guard let q = subArgs.first, let proj = findProject(query: q, in: idx.projects) else {
            fputs("Pemakaian: prodock context resume <project> [--summary TEXT] [--next TEXT] [--fallback]\n", stderr)
            exit(1)
        }
        let forceFallback = subArgs.contains("--fallback")
        var summaryText: String?
        var nextText: String?
        if let sIdx = subArgs.firstIndex(of: "--summary"), sIdx + 1 < subArgs.count {
            summaryText = subArgs[sIdx + 1]
        }
        if let nIdx = subArgs.firstIndex(of: "--next"), nIdx + 1 < subArgs.count {
            nextText = subArgs[nIdx + 1]
        }

        let rp: ResumePoint
        if !forceFallback, let summaryText {
            let steps = nextText.map { [$0] } ?? []
            rp = resumeManager.saveAgentResumePoint(
                project: proj,
                agentName: "CLI / Agent",
                completedSummary: summaryText,
                nextSteps: steps
            )
        } else {
            let sessIdx = sessionIndexer.loadIndex()
            rp = resumeManager.buildDeterministicFallback(project: proj, recentSessions: sessIdx.sessions)
        }
        print(rp.toMarkdown())

    case "handoff":
        guard let q = subArgs.first, let proj = findProject(query: q, in: idx.projects) else {
            fputs("Pemakaian: prodock context handoff <project> [--query TEXT] [--budget CHARS]\n", stderr)
            exit(1)
        }
        var searchQuery: String?
        if let qIdx = subArgs.firstIndex(of: "--query"), qIdx + 1 < subArgs.count {
            searchQuery = subArgs[qIdx + 1]
        }
        var budget = ContextBudgetConfig()
        if let bIdx = subArgs.firstIndex(of: "--budget"), bIdx + 1 < subArgs.count, let maxTotal = Int(subArgs[bIdx + 1]), maxTotal >= 1000 {
            let t1 = max(500, Int(Double(maxTotal) * 0.35))
            let t2 = max(300, Int(Double(maxTotal) * 0.40))
            let t3 = max(200, maxTotal - t1 - t2)
            budget = ContextBudgetConfig(maxTier1Chars: t1, maxTier2Chars: t2, maxTier3ExcerptChars: t3)
        }
        let sessIdx = sessionIndexer.loadIndex()
        let bundle = resumeManager.buildHandoffBundle(
            project: proj,
            query: searchQuery,
            sessionIndex: sessIdx,
            budget: budget
        )
        print("<!-- Handoff Budget: \(bundle.totalChars)/\(budget.totalMaxChars) chars (~\(bundle.estimatedTokens) token) -->\n")
        print(bundle.promptText)

    case "hook-stop":
        var cwdPath = FileManager.default.currentDirectoryPath
        if let cIdx = subArgs.firstIndex(of: "--cwd"), cIdx + 1 < subArgs.count {
            cwdPath = subArgs[cIdx + 1]
        }
        let resolvedCwd = URL(fileURLWithPath: cwdPath).resolvingSymlinksInPath().path
        if let proj = idx.projects.first(where: {
            resolvedCwd == $0.physicalPath
                || resolvedCwd.hasPrefix($0.physicalPath + "/")
                || cwdPath == $0.workspaceProjectionPath
                || cwdPath.hasPrefix($0.workspaceProjectionPath + "/")
        }) {
            let existing = resumeManager.loadResumePoint(projectID: proj.id)
            if existing == nil {
                let sessIdx = sessionIndexer.loadIndex()
                let rp = resumeManager.buildDeterministicFallback(project: proj, recentSessions: sessIdx.sessions)
                print("Resume Point cadangan disimpan untuk \(rp.projectName).")
            } else {
                let rp = resumeManager.buildDeterministicFallback(project: proj, recentSessions: sessionIndexer.loadIndex().sessions)
                print("Resume Point diperbarui pada hook Stop untuk \(rp.projectName).")
            }
        } else {
            print("CWD tidak cocok dengan project ProDock terindeks (\(cwdPath)); hook Stop dilewati.")
        }

    case "hook-install":
        let outcome = resumeManager.installClaudeStopHook()
        print(outcome.message)
        exit(outcome.success ? 0 : 1)

    case "hook-uninstall":
        let outcome = resumeManager.uninstallClaudeStopHook()
        print(outcome.message)
        exit(outcome.success ? 0 : 1)

    case "sessions":
        let action = subArgs.first ?? "scan"
        let sArgs = Array(subArgs.dropFirst())
        switch action {
        case "scan":
            let snap = sessionIndexer.scanSessions(projects: idx.projects)
            let archivable = snap.archivableSessions(olderThanDays: config.staleThresholdDays)
            print("ProDock Agent Session Scan:")
            print("  Total Sesi         : \(snap.sessions.count) (\(snap.sessions.filter(\.isArchived).count) diarsipkan)")
            print("  Aktif di Internal  : \(DiskSpaceInfo.formatBytes(snap.activeInternalBytes))")
            print("  Arsip Eksternal    : \(DiskSpaceInfo.formatBytes(snap.archivedBytes))")
            print("  Siap Arsip (>=\(config.staleThresholdDays)h): \(archivable.count) sesi")
            for s in snap.sessions.prefix(12) {
                let tag = s.isArchived ? "[ARSIP]" : "[INTERNAL]"
                print("    - [\(s.agentKind.displayName)] \(tag) \(DiskSpaceInfo.formatBytes(s.sizeBytes)) | \(s.title) (\(s.ageDays)h)")
            }

        case "search":
            guard let query = sArgs.first else {
                fputs("Pemakaian: prodock context sessions search <query> [--project NAME]\n", stderr)
                exit(2)
            }
            var projectFilter: String?
            if let pIdx = sArgs.firstIndex(of: "--project"), pIdx + 1 < sArgs.count {
                projectFilter = sArgs[pIdx + 1]
            }
            let snap = sessionIndexer.loadIndex()
            let hits = sessionIndexer.search(query: query, projectName: projectFilter, in: snap)
            print("Hasil Pencarian Session Archive ('\(query)' — \(hits.count) cocok):")
            for h in hits {
                let tag = h.isArchived ? "[ARSIP]" : "[INTERNAL]"
                print("  - [\(h.agentKind.displayName)] \(tag) skor \(h.score) | \(h.title)")
                print("      \(h.matchedSnippet)")
            }

        case "archive":
            let apply = sArgs.contains("--apply")
            var olderThan = config.staleThresholdDays
            if let oIdx = sArgs.firstIndex(of: "--older-than"), oIdx + 1 < sArgs.count, let d = Int(sArgs[oIdx + 1]) {
                olderThan = max(1, d)
            }
            var poolName = ""
            if let tIdx = sArgs.firstIndex(of: "--to"), tIdx + 1 < sArgs.count {
                poolName = sArgs[tIdx + 1]
            }
            let snap = sessionIndexer.loadIndex().sessions.isEmpty
                ? sessionIndexer.scanSessions(projects: idx.projects)
                : sessionIndexer.loadIndex()
            let candidates = snap.archivableSessions(olderThanDays: olderThan)
            let totalBytes = candidates.reduce(Int64(0)) { $0 + $1.sizeBytes }

            if !apply {
                print("Pratinjau Session Archive (>=\(olderThan) hari: \(candidates.count) sesi, \(DiskSpaceInfo.formatBytes(totalBytes))):")
                for c in candidates.prefix(20) {
                    print("  - [\(c.agentKind.displayName)] \(DiskSpaceInfo.formatBytes(c.sizeBytes)) | \(c.title) (\(c.ageDays)h)")
                }
                if candidates.count > 20 {
                    print("  ... dan \(candidates.count - 20) sesi lainnya.")
                }
                print("Tambahkan '--to <nama-pool> --apply' untuk memindahkan arsip ke Storage Pool.")
            } else {
                guard !poolName.isEmpty, let targetPool = findPool(query: poolName, in: config.storagePools) else {
                    fputs("Storage Pool tujuan '\(poolName)' tidak ditemukan. Gunakan --to <nama-pool>.\n", stderr)
                    exit(1)
                }
                let (_, outcome) = sessionIndexer.archiveSessions(
                    sessionIDs: Set(candidates.map(\.id)),
                    from: snap,
                    targetPool: targetPool
                )
                print(outcome.summaryMessage)
                exit(outcome.errors.isEmpty ? 0 : 1)
            }

        default:
            fputs("Subperintah sessions tidak dikenal: \(action)\n", stderr)
            exit(2)
        }

    default:
        printUsage()
        exit(2)
    }

case "logs":
    var tail = 20
    var levelFilter: LogLevel?
    var poolFilter: String?
    var i = 1
    while i < args.count {
        switch args[i] {
        case "--tail":
            if i + 1 < args.count, let n = Int(args[i + 1]) { tail = max(1, n); i += 1 }
        case "--level":
            if i + 1 < args.count { levelFilter = LogLevel(rawValue: args[i + 1].lowercased()); i += 1 }
        case "--pool":
            if i + 1 < args.count { poolFilter = args[i + 1]; i += 1 }
        default:
            break
        }
        i += 1
    }
    let entries = logger.query(level: levelFilter, poolName: poolFilter, limit: tail)
    let fmt = ISO8601DateFormatter()
    if entries.isEmpty {
        print("(Belum ada entri debug log)")
    } else {
        for e in entries.reversed() {
            let poolTag = e.poolName.map { " [\($0)]" } ?? ""
            print("\(fmt.string(from: e.timestamp)) [\(e.level.label)] [\(e.category.rawValue)]\(poolTag) \(e.action): \(e.message)")
        }
    }

default:
    printUsage()
    exit(2)
}
