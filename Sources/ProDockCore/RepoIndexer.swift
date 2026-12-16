import Foundation

public final class RepoIndexer: @unchecked Sendable {
    public static let buildArtifactDirectories: Set<String> = [
        "node_modules", ".next", "dist", "target", ".build", ".turbo",
        ".git", ".venv", "venv", ".cache", ".nuxt", "build", "DerivedData", ".pnpm-store"
    ]

    private let fm = FileManager.default
    private let shell: ShellRunning
    private let store: RepoIndexStore
    private let processInspector: ProcessInspector
    private let logger: DebugLogger
    private let gitExecutable: String
    private let agentProjectsDirectory: URL

    public init(
        shell: ShellRunning = ShellRunner.shared,
        store: RepoIndexStore = RepoIndexStore(),
        processInspector: ProcessInspector = ProcessInspector(),
        logger: DebugLogger? = nil,
        gitExecutable: String = "/usr/bin/git",
        agentProjectsDirectory: URL? = nil
    ) {
        self.shell = shell
        self.store = store
        self.processInspector = processInspector
        self.logger = logger ?? DebugLogger(
            logsDirectory: store.baseDirectory.appendingPathComponent("logs", isDirectory: true)
        )
        self.gitExecutable = FileManager.default.isExecutableFile(atPath: gitExecutable)
            ? gitExecutable
            : "/opt/homebrew/bin/git"
        self.agentProjectsDirectory = agentProjectsDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects", isDirectory: true)
    }

    // MARK: - Full Scan (Offline-Preserving)

    public func scanAll(config: ProDockConfig, poolSnapshots: [StoragePoolSnapshot]) -> RepoIndexSnapshot {
        let previous = store.load()
        let overrides = store.loadOverrides()

        let previousTraceByID = Dictionary(
            previous.projects.compactMap { p in p.githubTrace.map { (p.id, $0) } },
            uniquingKeysWith: { first, _ in first }
        )

        var seenProjectIDs = Set<String>()
        var allProjects: [IndexedProject] = []
        var allGroups: [IndexedProjectGroup] = []
        var allStrays: [StrayItem] = []

        let workspaceRoot = config.workspaceRoot
        var activeExternalPoolIDs = Set<UUID>()

        for snap in poolSnapshots where snap.pool.enabled {
            let pool = snap.pool
            if pool.kind == .internalPool {
                let scanned = scanContainerDirectory(
                    at: workspaceRoot,
                    pool: pool,
                    workspaceRoot: workspaceRoot,
                    overrides: overrides,
                    previousTraces: previousTraceByID,
                    skipSymlinks: true
                )
                for p in scanned.projects where !seenProjectIDs.contains(p.id) {
                    seenProjectIDs.insert(p.id)
                    allProjects.append(p)
                }
                allGroups.append(contentsOf: scanned.groups)
                allStrays.append(contentsOf: scanned.strays)
            } else if snap.targetMounted {
                activeExternalPoolIDs.insert(pool.id)
                let poolBase = resolvePoolProjectsDirectory(pool: pool)
                let scanned = scanContainerDirectory(
                    at: poolBase,
                    pool: pool,
                    workspaceRoot: workspaceRoot,
                    overrides: overrides,
                    previousTraces: previousTraceByID,
                    skipSymlinks: false
                )
                for p in scanned.projects where !seenProjectIDs.contains(p.id) {
                    seenProjectIDs.insert(p.id)
                    allProjects.append(p)
                }
                allGroups.append(contentsOf: scanned.groups)
                allStrays.append(contentsOf: scanned.strays)
            }
        }

        // Pertahankan indeks Project dan ProjectGroup dari Storage Pool eksternal yang sedang offline
        for oldProject in previous.projects where oldProject.isExternal && !activeExternalPoolIDs.contains(oldProject.storagePoolID) {
            if !seenProjectIDs.contains(oldProject.id) {
                var offlineCopy = oldProject
                offlineCopy.projectionStatus = .offline
                offlineCopy.projectionDetail = "Storage Pool '\(oldProject.storagePoolName)' sedang offline"
                seenProjectIDs.insert(offlineCopy.id)
                allProjects.append(offlineCopy)
            }
        }

        for oldGroup in previous.projectGroups where !activeExternalPoolIDs.contains(oldGroup.storagePoolID) {
            if !allGroups.contains(where: { $0.id == oldGroup.id }) {
                allGroups.append(oldGroup)
            }
        }

        let sortedProjects = allProjects.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let sortedGroups = allGroups.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let sortedStrays = allStrays.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }

        let snapshot = RepoIndexSnapshot(
            updatedAt: Date(),
            workspaceRoot: workspaceRoot,
            projects: sortedProjects,
            projectGroups: sortedGroups,
            strayItems: sortedStrays
        )
        store.save(snapshot, projectionMode: config.projectionMode)

        let conflictCount = sortedProjects.filter { $0.projectionStatus == .projectionConflict }.count
        logger.log(
            level: .info,
            category: .projection,
            action: "repo_index_scan",
            message: "Indeks selesai: \(sortedProjects.count) Project, \(sortedGroups.count) Project Group, \(conflictCount) Konflik, \(sortedStrays.count) Stray Item",
            metadata: [
                "projects": "\(sortedProjects.count)",
                "groups": "\(sortedGroups.count)",
                "conflicts": "\(conflictCount)",
                "strays": "\(sortedStrays.count)"
            ]
        )

        return snapshot
    }

    public func resolvePoolProjectsDirectory(pool: StoragePool) -> String {
        let mountURL = URL(fileURLWithPath: pool.mountPoint, isDirectory: true)
        if !pool.projectsSubpath.isEmpty {
            let subURL = mountURL.appendingPathComponent(pool.projectsSubpath, isDirectory: true)
            if fm.fileExists(atPath: subURL.path) {
                return subURL.path
            }
        }
        return mountURL.path
    }

    private func scanContainerDirectory(
        at containerPath: String,
        pool: StoragePool,
        workspaceRoot: String,
        overrides: RepoIndexOverrides,
        previousTraces: [String: GitHubTraceSnapshot],
        skipSymlinks: Bool
    ) -> (projects: [IndexedProject], groups: [IndexedProjectGroup], strays: [StrayItem]) {
        guard let entries = try? fm.contentsOfDirectory(
            at: URL(fileURLWithPath: containerPath, isDirectory: true),
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            return ([], [], [])
        }

        var rawGitDirs: [(url: URL, commonDir: String, groupName: String?)] = []
        var potentialGroups: [(url: URL, members: [(url: URL, commonDir: String)])] = []
        var strays: [StrayItem] = []

        for item in entries {
            let name = item.lastPathComponent
            if name == ".DS_Store" || name == ".devssd-id" || name == ".metadata_never_index" || name == ".fseventsd" {
                continue
            }
            if Self.buildArtifactDirectories.contains(name) { continue }

            let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            let isSymlink = vals?.isSymbolicLink ?? false
            let isDir = vals?.isDirectory ?? false

            if isSymlink {
                // Abaikan symlink agar repo di dalam ProjectGroup tidak terindeks ganda sebagai alias
                continue
            }

            if !isDir && !isSymlink {
                let size = Int64(vals?.fileSize ?? 0)
                if size > 0 {
                    strays.append(
                        StrayItem(
                            id: item.path,
                            name: name,
                            path: item.path,
                            locationLabel: pool.name,
                            isDirectory: false,
                            sizeBytes: size
                        )
                    )
                }
                continue
            }

            if isGitRepository(at: item) {
                let common = gitCommonDir(for: item)
                rawGitDirs.append((item, common, nil))
            } else if isDir {
                // Cek apakah folder non-Git ini merupakan Project Group (berisi ≥1 sub-repo Git)
                let subMembers = findDirectGitSubrepos(in: item)
                if !subMembers.isEmpty {
                    potentialGroups.append((item, subMembers))
                } else {
                    strays.append(
                        StrayItem(
                            id: item.path,
                            name: name,
                            path: item.path,
                            locationLabel: pool.name,
                            isDirectory: true,
                            sizeBytes: 0
                        )
                    )
                }
            }
        }

        var allRawRepos = rawGitDirs
        var groups: [IndexedProjectGroup] = []
        for grp in potentialGroups {
            let memberNames = grp.members.map { $0.url.lastPathComponent }.sorted()
            groups.append(
                IndexedProjectGroup(
                    id: "\(pool.id.uuidString):group:\(grp.url.lastPathComponent)",
                    name: grp.url.lastPathComponent,
                    storagePoolID: pool.id,
                    storagePoolName: pool.name,
                    physicalPath: grp.url.path,
                    memberProjectNames: memberNames
                )
            )
            for m in grp.members {
                allRawRepos.append((m.url, m.commonDir, grp.url.lastPathComponent))
            }
        }

        // Kelompokkan worktree yang berbagi gitCommonDir agar tepat 1 Project = 1 repo Git
        var groupedByCommonDir: [String: [(url: URL, commonDir: String, groupName: String?)]] = [:]
        for repo in allRawRepos {
            groupedByCommonDir[repo.commonDir, default: []].append(repo)
        }

        var projects: [IndexedProject] = []
        for (commonDir, candidates) in groupedByCommonDir {
            // Pilih worktree utama (yang .git-nya adalah direktori nyata, bukan file gitdir)
            let primary = candidates.first(where: { isPrimaryWorktree($0.url) }) ?? candidates[0]
            let project = buildIndexedProject(
                at: primary.url,
                commonDir: commonDir,
                pool: pool,
                workspaceRoot: workspaceRoot,
                projectGroupName: primary.groupName,
                overrides: overrides,
                previousTraces: previousTraces
            )
            projects.append(project)
        }

        return (projects, groups, strays)
    }

    private func findDirectGitSubrepos(in dir: URL) -> [(url: URL, commonDir: String)] {
        guard let subEntries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var result: [(URL, String)] = []
        for sub in subEntries {
            let vals = try? sub.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard vals?.isDirectory == true, vals?.isSymbolicLink != true else { continue }
            if isGitRepository(at: sub) {
                result.append((sub, gitCommonDir(for: sub)))
            }
        }
        return result
    }

    private func isGitRepository(at dir: URL) -> Bool {
        fm.fileExists(atPath: dir.appendingPathComponent(".git").path)
    }

    private func isPrimaryWorktree(_ dir: URL) -> Bool {
        var isDir: ObjCBool = false
        let gitPath = dir.appendingPathComponent(".git").path
        return fm.fileExists(atPath: gitPath, isDirectory: &isDir) && isDir.boolValue
    }

    private func gitCommonDir(for dir: URL) -> String {
        let res = shell.run(
            executable: gitExecutable,
            arguments: ["-C", dir.path, "rev-parse", "--git-common-dir"],
            timeout: 5.0
        )
        let raw = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if res.exitCode == 0, !raw.isEmpty {
            let url = raw.hasPrefix("/")
                ? URL(fileURLWithPath: raw)
                : dir.appendingPathComponent(raw)
            return url.resolvingSymlinksInPath().standardizedFileURL.path
        }
        return dir.appendingPathComponent(".git").resolvingSymlinksInPath().standardizedFileURL.path
    }

    private func buildIndexedProject(
        at dir: URL,
        commonDir: String,
        pool: StoragePool,
        workspaceRoot: String,
        projectGroupName: String?,
        overrides: RepoIndexOverrides,
        previousTraces: [String: GitHubTraceSnapshot]
    ) -> IndexedProject {
        let name = dir.lastPathComponent
        let id = "\(pool.id.uuidString):\(commonDir)"
        let isExternal = pool.kind != .internalPool
        let projectionPath = URL(fileURLWithPath: workspaceRoot, isDirectory: true)
            .appendingPathComponent(name).path

        let branchRes = shell.run(executable: gitExecutable, arguments: ["-C", dir.path, "--no-optional-locks", "rev-parse", "--abbrev-ref", "HEAD"], timeout: 2.5)
        let branch = branchRes.exitCode == 0
            ? branchRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : "HEAD"

        let statusRes = shell.run(executable: gitExecutable, arguments: ["-C", dir.path, "--no-optional-locks", "status", "--porcelain", "-uno"], timeout: 2.5)
        let dirtyCount = statusRes.exitCode == 0
            ? statusRes.stdout.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
            : 0

        let remoteRes = shell.run(executable: gitExecutable, arguments: ["-C", dir.path, "--no-optional-locks", "remote", "get-url", "origin"], timeout: 2.5)
        let remoteURL = remoteRes.exitCode == 0
            ? remoteRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil
        let slug = remoteURL.flatMap { GitHubTracer.parseGitHubSlug(from: $0) }

        let wtRes = shell.run(executable: gitExecutable, arguments: ["-C", dir.path, "--no-optional-locks", "worktree", "list", "--porcelain"], timeout: 2.5)
        let worktrees = wtRes.exitCode == 0
            ? Self.parseWorktrees(from: wtRes.stdout)
            : [ProjectWorktree(path: dir.path, branch: branch, headSHA: "", isDetached: false)]

        let logRes = shell.run(executable: gitExecutable, arguments: ["-C", dir.path, "--no-optional-locks", "log", "-1", "--format=%ct"], timeout: 2.5)
        let lastCommitDate: Date? = {
            let trimmed = logRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if logRes.exitCode == 0, let ts = TimeInterval(trimmed) {
                return Date(timeIntervalSince1970: ts)
            }
            return nil
        }()

        let lastNonArtifactEdit = Self.latestNonArtifactModificationDate(in: dir)
        let lastAgentActivity = Self.latestAgentSessionModificationDate(
            forPaths: [dir.path, projectionPath],
            agentProjectsDir: agentProjectsDirectory
        )
        let lastTouched = [lastCommitDate, lastNonArtifactEdit, lastAgentActivity].compactMap { $0 }.max()

        let projEval = evaluateProjection(
            physicalPath: dir.path,
            projectionPath: projectionPath,
            isExternal: isExternal
        )

        let hasAgents = fm.fileExists(atPath: dir.appendingPathComponent("AGENTS.md").path)
        let hasGlossary = fm.fileExists(atPath: dir.appendingPathComponent("GLOSSARY.md").path)
        let roadmapURL = dir.appendingPathComponent("ROADMAP.md")
        let hasRoadmap = fm.fileExists(atPath: roadmapURL.path)
        let localMilestones: [RoadmapMilestoneSummary] = {
            guard hasRoadmap, let text = try? String(contentsOf: roadmapURL, encoding: .utf8) else { return [] }
            return GitHubTracer.parseLocalRoadmap(content: text)
        }()

        return IndexedProject(
            id: id,
            name: name,
            storagePoolID: pool.id,
            storagePoolName: pool.name,
            isExternal: isExternal,
            physicalPath: dir.path,
            workspaceProjectionPath: projectionPath,
            projectGroupName: projectGroupName,
            branch: branch.isEmpty ? "HEAD" : branch,
            dirtyFileCount: dirtyCount,
            remoteURL: remoteURL,
            githubSlug: slug,
            worktrees: worktrees,
            lastCommitDate: lastCommitDate,
            lastNonArtifactEditDate: lastNonArtifactEdit,
            lastAgentActivityDate: lastAgentActivity,
            lastTouchedDate: lastTouched,
            customStaleThresholdDays: overrides.customStaleThresholdDaysByProjectID[id],
            projectionStatus: projEval.status,
            projectionDetail: projEval.detail,
            hasAgentsMD: hasAgents,
            hasGlossaryMD: hasGlossary,
            hasRoadmapMD: hasRoadmap,
            localMilestones: localMilestones,
            githubTrace: previousTraces[id],
            lastIndexedAt: Date()
        )
    }

    // MARK: - Workspace Projection & Non-Destructive Auto-Heal

    public func evaluateProjection(
        physicalPath: String,
        projectionPath: String,
        isExternal: Bool
    ) -> (status: ProjectionStatus, detail: String) {
        if !isExternal {
            return (.internalNative, "Project tersimpan langsung di disk internal")
        }

        let resolvedTarget = URL(fileURLWithPath: physicalPath).resolvingSymlinksInPath().standardizedFileURL.path
        var isDir: ObjCBool = false
        let existsAtLink = fm.fileExists(atPath: projectionPath, isDirectory: &isDir)

        guard let attrs = try? fm.attributesOfItem(atPath: projectionPath) else {
            return (.missing, "Workspace Projection belum ada di \(projectionPath)")
        }

        let fileType = attrs[.type] as? FileAttributeType
        if fileType == .typeSymbolicLink {
            let dest = (try? fm.destinationOfSymbolicLink(atPath: projectionPath)) ?? ""
            let resolvedDest = URL(fileURLWithPath: dest).resolvingSymlinksInPath().standardizedFileURL.path
            if resolvedDest == resolvedTarget || dest == physicalPath {
                return (.synced, "Symlink aktif menuju \(physicalPath)")
            }
            return (.wrongTarget, "Symlink mengarah ke '\(dest)', bukan '\(physicalPath)'")
        }

        if fileType == .typeRegular {
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            if size == 0 {
                return (.zeroByteFile, "Tertimpa berkas kosong 0-byte — aman untuk Auto-Heal")
            }
            return (.projectionConflict, "KONFLIK: jalur ditempati berkas berisi data (\(size) B) — tidak ditimpa")
        }

        if existsAtLink && isDir.boolValue {
            return (.projectionConflict, "KONFLIK: jalur ditempati direktori nyata — tidak ditimpa")
        }

        return (.projectionConflict, "KONFLIK: jalur ditempati item tak dikenal")
    }

    public func reconcileProjections(
        index: RepoIndexSnapshot,
        dryRun: Bool
    ) -> (updatedIndex: RepoIndexSnapshot, report: ProjectionReconcileReport) {
        var actions: [ProjectionReconcileAction] = []
        var updatedProjects = index.projects

        for idx in updatedProjects.indices {
            var project = updatedProjects[idx]
            guard project.isExternal else { continue }

            if project.projectionStatus == .offline || !fm.fileExists(atPath: project.physicalPath) {
                actions.append(
                    ProjectionReconcileAction(
                        projectID: project.id,
                        projectName: project.name,
                        linkPath: project.workspaceProjectionPath,
                        targetPath: project.physicalPath,
                        kind: .skippedOffline,
                        detail: "Storage Pool offline — dilewati"
                    )
                )
                continue
            }

            let eval = evaluateProjection(
                physicalPath: project.physicalPath,
                projectionPath: project.workspaceProjectionPath,
                isExternal: true
            )

            switch eval.status {
            case .synced, .internalNative:
                project.projectionStatus = eval.status
                project.projectionDetail = eval.detail
                actions.append(
                    ProjectionReconcileAction(
                        projectID: project.id,
                        projectName: project.name,
                        linkPath: project.workspaceProjectionPath,
                        targetPath: project.physicalPath,
                        kind: .alreadySynced,
                        detail: eval.detail
                    )
                )

            case .missing:
                if dryRun {
                    actions.append(
                        ProjectionReconcileAction(
                            projectID: project.id,
                            projectName: project.name,
                            linkPath: project.workspaceProjectionPath,
                            targetPath: project.physicalPath,
                            kind: .createdSymlink,
                            detail: "Akan membuat symlink -> \(project.physicalPath)"
                        )
                    )
                } else {
                    do {
                        try fm.createDirectory(
                            at: URL(fileURLWithPath: project.workspaceProjectionPath).deletingLastPathComponent(),
                            withIntermediateDirectories: true
                        )
                        try fm.createSymbolicLink(
                            atPath: project.workspaceProjectionPath,
                            withDestinationPath: project.physicalPath
                        )
                        project.projectionStatus = .synced
                        project.projectionDetail = "Symlink dibuat menuju \(project.physicalPath)"
                        actions.append(
                            ProjectionReconcileAction(
                                projectID: project.id,
                                projectName: project.name,
                                linkPath: project.workspaceProjectionPath,
                                targetPath: project.physicalPath,
                                kind: .createdSymlink,
                                detail: project.projectionDetail
                            )
                        )
                    } catch {
                        actions.append(
                            ProjectionReconcileAction(
                                projectID: project.id,
                                projectName: project.name,
                                linkPath: project.workspaceProjectionPath,
                                targetPath: project.physicalPath,
                                kind: .failed,
                                detail: error.localizedDescription
                            )
                        )
                    }
                }

            case .zeroByteFile:
                if dryRun {
                    actions.append(
                        ProjectionReconcileAction(
                            projectID: project.id,
                            projectName: project.name,
                            linkPath: project.workspaceProjectionPath,
                            targetPath: project.physicalPath,
                            kind: .healedZeroByte,
                            detail: "Akan mengganti berkas kosong 0-byte dengan symlink"
                        )
                    )
                } else {
                    do {
                        // Pastikan ganda masih regular file 0-byte sebelum menghapus
                        let attrs = try fm.attributesOfItem(atPath: project.workspaceProjectionPath)
                        let fType = attrs[.type] as? FileAttributeType
                        let fSize = (attrs[.size] as? NSNumber)?.int64Value ?? -1
                        guard fType == .typeRegular && fSize == 0 else {
                            throw NSError(domain: "ProDock", code: 409, userInfo: [NSLocalizedDescriptionKey: "Item bukan berkas 0-byte lagi"])
                        }
                        try fm.removeItem(atPath: project.workspaceProjectionPath)
                        try fm.createSymbolicLink(
                            atPath: project.workspaceProjectionPath,
                            withDestinationPath: project.physicalPath
                        )
                        project.projectionStatus = .synced
                        project.projectionDetail = "Berkas 0-byte dipulihkan ke symlink"
                        actions.append(
                            ProjectionReconcileAction(
                                projectID: project.id,
                                projectName: project.name,
                                linkPath: project.workspaceProjectionPath,
                                targetPath: project.physicalPath,
                                kind: .healedZeroByte,
                                detail: project.projectionDetail
                            )
                        )
                    } catch {
                        actions.append(
                            ProjectionReconcileAction(
                                projectID: project.id,
                                projectName: project.name,
                                linkPath: project.workspaceProjectionPath,
                                targetPath: project.physicalPath,
                                kind: .failed,
                                detail: error.localizedDescription
                            )
                        )
                    }
                }

            case .wrongTarget:
                if dryRun {
                    actions.append(
                        ProjectionReconcileAction(
                            projectID: project.id,
                            projectName: project.name,
                            linkPath: project.workspaceProjectionPath,
                            targetPath: project.physicalPath,
                            kind: .healedWrongTarget,
                            detail: "Akan memperbarui target symlink ke \(project.physicalPath)"
                        )
                    )
                } else {
                    do {
                        let attrs = try fm.attributesOfItem(atPath: project.workspaceProjectionPath)
                        guard (attrs[.type] as? FileAttributeType) == .typeSymbolicLink else {
                            throw NSError(domain: "ProDock", code: 409, userInfo: [NSLocalizedDescriptionKey: "Bukan symlink"])
                        }
                        try fm.removeItem(atPath: project.workspaceProjectionPath)
                        try fm.createSymbolicLink(
                            atPath: project.workspaceProjectionPath,
                            withDestinationPath: project.physicalPath
                        )
                        project.projectionStatus = .synced
                        project.projectionDetail = "Target symlink diperbarui ke \(project.physicalPath)"
                        actions.append(
                            ProjectionReconcileAction(
                                projectID: project.id,
                                projectName: project.name,
                                linkPath: project.workspaceProjectionPath,
                                targetPath: project.physicalPath,
                                kind: .healedWrongTarget,
                                detail: project.projectionDetail
                            )
                        )
                    } catch {
                        actions.append(
                            ProjectionReconcileAction(
                                projectID: project.id,
                                projectName: project.name,
                                linkPath: project.workspaceProjectionPath,
                                targetPath: project.physicalPath,
                                kind: .failed,
                                detail: error.localizedDescription
                            )
                        )
                    }
                }

            case .projectionConflict:
                project.projectionStatus = .projectionConflict
                project.projectionDetail = eval.detail
                actions.append(
                    ProjectionReconcileAction(
                        projectID: project.id,
                        projectName: project.name,
                        linkPath: project.workspaceProjectionPath,
                        targetPath: project.physicalPath,
                        kind: .refusedConflict,
                        detail: eval.detail
                    )
                )

            case .offline:
                break
            }

            updatedProjects[idx] = project
        }

        var nextIndex = index
        nextIndex.projects = updatedProjects
        if !dryRun {
            nextIndex.updatedAt = Date()
            store.save(nextIndex)
        }

        let report = ProjectionReconcileReport(dryRun: dryRun, actions: actions)
        logger.log(
            level: report.conflictCount > 0 ? .warn : .info,
            category: .projection,
            action: dryRun ? "projection_reconcile_dryrun" : "projection_reconcile_apply",
            message: report.summaryMessage
        )
        return (nextIndex, report)
    }

    // MARK: - Move Project Across Storage Pools

    private static let buildArtifactExcludes: [String] = [
        ".next", ".nuxt", "dist", "build", ".turbo", ".cache", "target", ".build"
    ]

    public func moveProject(
        project: IndexedProject,
        toPool targetPool: StoragePool,
        config: ProDockConfig,
        excludeBuildArtifacts: Bool = false,
        requiredSafetyMarginBytes: Int64 = 512 * 1024 * 1024,
        destinationFreeBytesOverride: Int64? = nil
    ) -> ActionOutcome {
        if project.storagePoolID == targetPool.id {
            return ActionOutcome(success: false, message: "Project '\(project.name)' sudah berada di \(targetPool.name).")
        }
        guard project.worktrees.count <= 1 else {
            return ActionOutcome(
                success: false,
                message: "Pindah Project ditolak sementara: '\(project.name)' memiliki \(project.worktrees.count) linked Git worktree yang tautannya akan rusak bila dipindah."
            )
        }

        guard fm.fileExists(atPath: project.physicalPath) else {
            return ActionOutcome(success: false, message: "Sumber Project tidak ditemukan (pastikan Storage Pool asal ter-mount).")
        }

        let holders = processInspector.inspectActiveHolders(mountPoint: project.physicalPath)
        if !holders.isEmpty {
            let names = holders.map { "\($0.command) (PID \($0.pid))" }.joined(separator: ", ")
            return ActionOutcome(
                success: false,
                message: "Pindah Project dibatalkan: masih dipakai oleh \(names).",
                blockingHolders: holders
            )
        }

        let poolProjectsRoot = targetPool.kind == .internalPool
            ? config.workspaceRoot
            : resolvePoolProjectsDirectory(pool: targetPool)
        guard fm.fileExists(atPath: poolProjectsRoot) else {
            return ActionOutcome(success: false, message: "Direktori tujuan di '\(targetPool.name)' belum siap: \(poolProjectsRoot).")
        }

        let sourceURL = URL(fileURLWithPath: project.physicalPath, isDirectory: true)
        let totalSourceBytes = ArtifactCleaner.measureDirectoryBytes(at: sourceURL, shell: shell)
        var skippedArtifactBytes: Int64 = 0
        if excludeBuildArtifacts {
            for rel in Self.buildArtifactExcludes {
                let candidate = sourceURL.appendingPathComponent(rel, isDirectory: true)
                if fm.fileExists(atPath: candidate.path) {
                    skippedArtifactBytes += ArtifactCleaner.measureDirectoryBytes(at: candidate, shell: shell)
                }
            }
        }
        let estimatedCopyBytes = max(0, totalSourceBytes - skippedArtifactBytes)

        let diskInspector = DiskInspector(shell: shell)
        let resolvedDestFree = destinationFreeBytesOverride ?? diskInspector.fileSystemSpace(at: poolProjectsRoot)?.freeBytes
        if let destFree = resolvedDestFree,
           destFree < estimatedCopyBytes + requiredSafetyMarginBytes {
            return ActionOutcome(
                success: false,
                message: "Ruang tujuan di '\(targetPool.name)' tidak cukup: butuh \(DiskSpaceInfo.formatBytes(estimatedCopyBytes)) + margin \(DiskSpaceInfo.formatBytes(requiredSafetyMarginBytes)), tersedia \(DiskSpaceInfo.formatBytes(destFree))."
            )
        }

        let destBaseURL: URL
        if let grp = project.projectGroupName, !grp.isEmpty {
            destBaseURL = URL(fileURLWithPath: poolProjectsRoot, isDirectory: true).appendingPathComponent(grp, isDirectory: true)
            if targetPool.kind != .internalPool {
                try? fm.createDirectory(at: destBaseURL, withIntermediateDirectories: true)
            }
        } else {
            destBaseURL = URL(fileURLWithPath: poolProjectsRoot, isDirectory: true)
        }
        let destProjectURL = destBaseURL.appendingPathComponent(project.name, isDirectory: true)
        if targetPool.kind != .internalPool && fm.fileExists(atPath: destProjectURL.path) {
            return ActionOutcome(success: false, message: "Di '\(targetPool.name)' sudah ada folder bernama '\(project.name)'.")
        }

        let sourceHeadRes = shell.run(
            executable: gitExecutable,
            arguments: ["-C", project.physicalPath, "rev-parse", "--verify", "HEAD"],
            timeout: 5.0
        )
        let expectedHeadSHA = sourceHeadRes.exitCode == 0
            ? sourceHeadRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil

        let stagingURL = destBaseURL
            .appendingPathComponent(".\(project.name).prodock-move-\(UUID().uuidString.prefix(6))", isDirectory: true)

        var rsyncArgs = ["-aH"]
        if excludeBuildArtifacts {
            for rel in Self.buildArtifactExcludes {
                rsyncArgs.append("--exclude=\(rel)")
            }
        }
        rsyncArgs.append("\(project.physicalPath)/")
        rsyncArgs.append("\(stagingURL.path)/")

        let rsyncRes = shell.run(
            executable: "/usr/bin/rsync",
            arguments: rsyncArgs,
            timeout: 300.0
        )

        let gitVerify = shell.run(
            executable: gitExecutable,
            arguments: ["-C", stagingURL.path, "rev-parse", "--git-dir"],
            timeout: 5.0
        )
        var headMatched = true
        if let expectedHeadSHA, !expectedHeadSHA.isEmpty {
            let destHeadRes = shell.run(
                executable: gitExecutable,
                arguments: ["-C", stagingURL.path, "rev-parse", "--verify", "HEAD"],
                timeout: 5.0
            )
            let destHeadSHA = destHeadRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            headMatched = (destHeadRes.exitCode == 0 && destHeadSHA == expectedHeadSHA)
        }

        guard rsyncRes.exitCode == 0,
              gitVerify.exitCode == 0,
              headMatched else {
            try? fm.removeItem(at: stagingURL)
            let errDetail = rsyncRes.exitCode != 0
                ? rsyncRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                : (headMatched ? "verifikasi git-dir gagal" : "HEAD SHA hasil salin tidak cocok dengan sumber")
            logger.log(
                level: .error,
                category: .projection,
                action: "move_project_failed",
                message: "rsync gagal memindahkan \(project.name) ke \(targetPool.name): \(errDetail)",
                poolName: targetPool.name,
                projectName: project.name
            )
            return ActionOutcome(success: false, message: "Gagal menyalin Project ke \(targetPool.name): \(errDetail)")
        }

        do {
            if targetPool.kind == .internalPool {
                // Target adalah disk internal (WorkspaceRoot): backup sementara symlink lama bila ada, lalu swap
                if let attrs = try? fm.attributesOfItem(atPath: destProjectURL.path),
                   (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                    try fm.removeItem(atPath: destProjectURL.path)
                } else if fm.fileExists(atPath: destProjectURL.path) {
                    try? fm.removeItem(at: stagingURL)
                    return ActionOutcome(success: false, message: "Jalur tujuan di Workspace Root sudah terisi folder nyata.")
                }
                try fm.moveItem(at: stagingURL, to: destProjectURL)
                try fm.removeItem(atPath: project.physicalPath)
            } else {
                // Zero-Data-Loss Atomic Swap:
                // 1) staging -> tujuan SSD, 2) sumber -> backup sementara, 3) buat & verifikasi symlink, 4) hapus backup.
                let sourceBackupURL = sourceURL.deletingLastPathComponent()
                    .appendingPathComponent(".\(project.name).prodock-orig-\(String(UUID().uuidString.prefix(6)))", isDirectory: true)
                try fm.moveItem(at: stagingURL, to: destProjectURL)
                do {
                    try fm.moveItem(at: sourceURL, to: sourceBackupURL)
                    let linkPath = project.workspaceProjectionPath
                    if let attrs = try? fm.attributesOfItem(atPath: linkPath),
                       (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                        try fm.removeItem(atPath: linkPath)
                    }
                    if !fm.fileExists(atPath: linkPath) {
                        try fm.createSymbolicLink(atPath: linkPath, withDestinationPath: destProjectURL.path)
                    }
                    let eval = evaluateProjection(physicalPath: destProjectURL.path, projectionPath: linkPath, isExternal: true)
                    guard eval.status == .synced else {
                        throw NSError(domain: "ProDock", code: 500, userInfo: [NSLocalizedDescriptionKey: "Verifikasi symlink gagal setelah swap: \(eval.detail)"])
                    }
                    try? fm.removeItem(at: sourceBackupURL)
                } catch {
                    if fm.fileExists(atPath: sourceBackupURL.path) && !fm.fileExists(atPath: sourceURL.path) {
                        try? fm.moveItem(at: sourceBackupURL, to: sourceURL)
                    }
                    throw error
                }
            }

            let reclaimedText = DiskSpaceInfo.formatBytes(totalSourceBytes)
            logger.log(
                level: .info,
                category: .projection,
                action: "move_project_success",
                message: "Project '\(project.name)' dipindahkan dari \(project.storagePoolName) ke \(targetPool.name) (hemat sumber \(reclaimedText))",
                poolName: targetPool.name,
                projectName: project.name,
                metadata: [
                    "reclaimed_bytes": "\(totalSourceBytes)",
                    "excluded_build_artifacts": excludeBuildArtifacts ? "true" : "false"
                ]
            )
            return ActionOutcome(
                success: true,
                message: "Project '\(project.name)' berhasil dipindahkan ke \(targetPool.name) (\(reclaimedText) dibebaskan dari \(project.storagePoolName))."
            )
        } catch {
            logger.log(
                level: .error,
                category: .projection,
                action: "move_project_swap_error",
                message: "Gagal swap saat pindah \(project.name): \(error.localizedDescription)",
                poolName: targetPool.name,
                projectName: project.name
            )
            return ActionOutcome(success: false, message: "Gagal menyelesaikan pemindahan: \(error.localizedDescription)")
        }
    }

    @discardableResult
    public func cleanExternalSymlinks(forPoolID poolID: UUID, index: RepoIndexSnapshot) -> Int {
        var removedCount = 0
        for project in index.projects where project.storagePoolID == poolID && project.isExternal {
            let linkPath = project.workspaceProjectionPath
            guard let attrs = try? fm.attributesOfItem(atPath: linkPath),
                  (attrs[.type] as? FileAttributeType) == .typeSymbolicLink,
                  let dest = try? fm.destinationOfSymbolicLink(atPath: linkPath) else {
                continue
            }
            if dest == project.physicalPath || dest.hasPrefix(project.physicalPath + "/") {
                if (try? fm.removeItem(atPath: linkPath)) != nil {
                    removedCount += 1
                }
            }
        }
        if removedCount > 0 {
            logger.log(
                level: .info,
                category: .projection,
                action: "clean_external_symlinks",
                message: "Membersihkan \(removedCount) symlink sementara saat Storage Pool di-eject (mode Eject-Clean)",
                poolID: poolID.uuidString,
                metadata: ["removed": "\(removedCount)"]
            )
        }
        return removedCount
    }

    // MARK: - Static Helpers (Unit-Testable)

    public static func parseWorktrees(from output: String) -> [ProjectWorktree] {
        var list: [ProjectWorktree] = []
        var curPath: String?
        var curSHA = ""
        var curBranch = "HEAD"
        var curDetached = false

        func flush() {
            if let p = curPath {
                list.append(ProjectWorktree(path: p, branch: curBranch, headSHA: curSHA, isDetached: curDetached))
            }
        }

        for line in output.components(separatedBy: .newlines) {
            if line.isEmpty {
                flush()
                curPath = nil
                curSHA = ""
                curBranch = "HEAD"
                curDetached = false
                continue
            }
            if line.hasPrefix("worktree ") {
                curPath = String(line.dropFirst("worktree ".count))
            } else if line.hasPrefix("HEAD ") {
                curSHA = String(line.dropFirst("HEAD ".count))
            } else if line.hasPrefix("branch ") {
                let ref = String(line.dropFirst("branch ".count))
                curBranch = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
            } else if line == "detached" {
                curDetached = true
                curBranch = "detached"
            }
        }
        flush()
        return list
    }

    public static func latestNonArtifactModificationDate(in directory: URL) -> Date? {
        let fm = FileManager.default
        var latest: Date?

        func consider(_ url: URL) {
            guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                  let mdate = vals.contentModificationDate else { return }
            if latest == nil || mdate > latest! {
                latest = mdate
            }
        }

        func walk(dir: URL, depth: Int) {
            guard depth <= 2,
                  let items = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
                    options: []
                  ) else { return }

            for item in items {
                let name = item.lastPathComponent
                if buildArtifactDirectories.contains(name) || name == ".DS_Store" {
                    continue
                }
                let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey])
                if vals?.isSymbolicLink == true { continue }
                consider(item)
                if vals?.isDirectory == true && depth < 2 {
                    walk(dir: item, depth: depth + 1)
                }
            }
        }

        walk(dir: directory, depth: 0)
        return latest
    }

    public static func latestAgentSessionModificationDate(forPaths paths: [String], agentProjectsDir: URL) -> Date? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: agentProjectsDir.path) else { return nil }
        var latest: Date?
        for path in paths {
            let encoded = path.replacingOccurrences(of: "/", with: "-")
            let candidate = agentProjectsDir.appendingPathComponent(encoded, isDirectory: true)
            if let vals = try? candidate.resourceValues(forKeys: [.contentModificationDateKey]),
               let mdate = vals.contentModificationDate {
                if latest == nil || mdate > latest! {
                    latest = mdate
                }
            }
        }
        return latest
    }
}
