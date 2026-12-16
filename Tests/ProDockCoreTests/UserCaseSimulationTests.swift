import Foundation
import Testing
@testable import ProDockCore

private final class SimMockShell: ShellRunning, @unchecked Sendable {
    var handler: (String, [String]) -> ShellResult

    init(handler: @escaping (String, [String]) -> ShellResult) {
        self.handler = handler
    }

    func run(executable: String, arguments: [String], timeout: TimeInterval) -> ShellResult {
        handler(executable, arguments)
    }
}

@Suite("ProDock End-to-End User Case Simulations")
struct UserCaseSimulationTests {

    @Test("UC1: Safe Eject blocks active holders, never uses -force, clears Eject-Clean symlinks, and refuses compact while mounted")
    func uc1StoragePoolSafeEjectActiveHolderAndEjectCleanSymlink() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-uc1-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let wsRoot = tmpDir.appendingPathComponent("Workspace", isDirectory: true)
        let extMount = tmpDir.appendingPathComponent("ExtVolume", isDirectory: true)
        let extCode = extMount.appendingPathComponent("Code", isDirectory: true)
        let repoPhys = extCode.appendingPathComponent("alpha-app", isDirectory: true)
        let realInternalFolder = wsRoot.appendingPathComponent("local-only-app", isDirectory: true)
        try fm.createDirectory(at: wsRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: repoPhys, withIntermediateDirectories: true)
        try fm.createDirectory(at: realInternalFolder, withIntermediateDirectories: true)

        let extLink = wsRoot.appendingPathComponent("alpha-app")
        try fm.createSymbolicLink(atPath: extLink.path, withDestinationPath: repoPhys.path)

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let extPool = StoragePool(
            name: "ExtSSD",
            kind: .directExternal,
            hostVolumeUUID: "TARGET-UUID-1",
            targetVolumeUUID: "TARGET-UUID-1",
            mountPoint: extMount.path
        )
        let backingPool = StoragePool(
            name: "ExtBacking",
            kind: .backingImage,
            hostVolumeUUID: "HOST-UUID-1",
            backingImageRelativePath: "ExtVolume.sparsebundle",
            targetVolumeUUID: "TARGET-UUID-1",
            mountPoint: extMount.path
        )

        var activeHoldersPresent = true
        var observedArgs: [[String]] = []
        let mockShell = SimMockShell { exe, args in
            observedArgs.append([exe] + args)
            if exe == "/sbin/mount" {
                return ShellResult(exitCode: 0, stdout: "/dev/disk9s1 on \(extMount.path) (apfs, local)\n", stderr: "")
            }
            if exe == "/usr/sbin/diskutil" && args.first == "info" {
                let plist = """
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0"><dict>
                <key>DeviceIdentifier</key><string>disk9s1</string>
                <key>VolumeName</key><string>ExtSSD</string>
                <key>VolumeUUID</key><string>TARGET-UUID-1</string>
                <key>MountPoint</key><string>\(extMount.path)</string>
                <key>FilesystemName</key><string>APFS</string>
                <key>Internal</key><false/>
                </dict></plist>
                """
                return ShellResult(exitCode: 0, stdout: plist, stderr: "")
            }
            if exe == "/usr/sbin/lsof" {
                if activeHoldersPresent {
                    return ShellResult(exitCode: 0, stdout: "p9123\ncnode\nn\(repoPhys.path)/server.ts\n", stderr: "")
                }
                return ShellResult(exitCode: 0, stdout: "", stderr: "")
            }
            if exe == "/bin/ps" {
                return ShellResult(exitCode: 0, stdout: "9123 node node server.ts\n", stderr: "")
            }
            if exe == "/usr/bin/hdiutil" && args.first == "info" {
                return ShellResult(exitCode: 0, stdout: "", stderr: "")
            }
            return ShellResult(exitCode: 0, stdout: "", stderr: "")
        }

        let store = StoragePoolStore(baseDirectory: tmpDir.appendingPathComponent(".prodock"), logger: logger)
        let procInspector = ProcessInspector(shell: mockShell)
        let diskInspector = DiskInspector(shell: mockShell)
        let manager = StoragePoolManager(
            store: store,
            diskInspector: diskInspector,
            processInspector: procInspector,
            shell: mockShell,
            logger: logger
        )

        // 1. Active Holder present -> Safe Eject refused & zero -force issued
        let blocked = manager.safeEject(pool: extPool)
        #expect(!blocked.success)
        #expect(!blocked.blockingHolders.isEmpty)
        #expect(!observedArgs.flatMap { $0 }.contains("-force"))

        // 2. Compact while mounted -> refused
        let advisor = SSDLongevityAdvisor(shell: mockShell, diskInspector: diskInspector, logger: logger)
        let mountedSnap = StoragePoolSnapshot(pool: backingPool, phase: .readyIdle, hostConnected: true, targetMounted: true)
        #expect(!advisor.compactBackingImage(pool: backingPool, snapshot: mountedSnap).success)

        // 3. Holder released + ejectCleanSymlink -> removes only external symlink, never real internal folder
        activeHoldersPresent = false
        let allowed = manager.safeEject(pool: extPool)
        #expect(allowed.success)
        #expect(!observedArgs.flatMap { $0 }.contains("-force"))

        let repoStore = RepoIndexStore(baseDirectory: tmpDir.appendingPathComponent(".prodock"), logger: logger)
        let indexer = RepoIndexer(shell: ShellRunner.shared, store: repoStore, processInspector: procInspector, logger: logger)
        let proj = IndexedProject(
            id: "alpha-id",
            name: "alpha-app",
            storagePoolID: extPool.id,
            storagePoolName: extPool.name,
            isExternal: true,
            physicalPath: repoPhys.path,
            workspaceProjectionPath: extLink.path
        )
        let cleaned = indexer.cleanExternalSymlinks(forPoolID: extPool.id, index: RepoIndexSnapshot(workspaceRoot: wsRoot.path, projects: [proj]))
        #expect(cleaned == 1)
        #expect(!fm.fileExists(atPath: extLink.path))
        #expect(fm.fileExists(atPath: realInternalFolder.path))
    }

    @Test("UC2: Registry-First discovery keeps online/offline paths & Resume Points readable without dangling symlinks")
    func uc2RegistryFirstOnlineAndOfflineResolution() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-uc2-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let wsRoot = tmpDir.appendingPathComponent("Code", isDirectory: true)
        let ssdMount = tmpDir.appendingPathComponent("ExternalPool", isDirectory: true)
        let ssdCode = ssdMount.appendingPathComponent("Code", isDirectory: true)
        let extRepo = ssdCode.appendingPathComponent("orbital-ui", isDirectory: true)
        let intRepo = wsRoot.appendingPathComponent("core-daemon", isDirectory: true)
        try fm.createDirectory(at: extRepo, withIntermediateDirectories: true)
        try fm.createDirectory(at: intRepo, withIntermediateDirectories: true)

        let shell = ShellRunner.shared
        for dir in [extRepo, intRepo] {
            _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", dir.path, "init", "-b", "main"], timeout: 5.0)
            _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", dir.path, "config", "user.email", "sim@prodock.local"], timeout: 5.0)
            _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", dir.path, "config", "user.name", "Sim User"], timeout: 5.0)
            try "# \(dir.lastPathComponent)\n".write(to: dir.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
            _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", dir.path, "add", "AGENTS.md"], timeout: 5.0)
            _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", dir.path, "commit", "-m", "init"], timeout: 5.0)
        }

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let baseDir = tmpDir.appendingPathComponent(".prodock", isDirectory: true)
        let repoStore = RepoIndexStore(baseDirectory: baseDir, logger: logger)
        let intPool = StoragePool(name: "Internal Mac", kind: .internalPool, hostVolumeUUID: "INT", targetVolumeUUID: "INT", mountPoint: wsRoot.path, projectsSubpath: "")
        let extPool = StoragePool(name: "ExtSSD", kind: .directExternal, hostVolumeUUID: "EXT", targetVolumeUUID: "EXT", mountPoint: ssdMount.path, projectsSubpath: "Code")
        let config = ProDockConfig(workspaceRoot: wsRoot.path, storagePools: [intPool, extPool], projectionMode: .registryOnly)

        let intProj = IndexedProject(
            id: "int-1", name: "core-daemon", storagePoolID: intPool.id, storagePoolName: intPool.name,
            isExternal: false, physicalPath: intRepo.path, workspaceProjectionPath: intRepo.path,
            projectionStatus: .internalNative, hasAgentsMD: true
        )
        let extProjOnline = IndexedProject(
            id: "ext-1", name: "orbital-ui", storagePoolID: extPool.id, storagePoolName: extPool.name,
            isExternal: true, physicalPath: extRepo.path, workspaceProjectionPath: wsRoot.appendingPathComponent("orbital-ui").path,
            projectionStatus: .synced, hasAgentsMD: true
        )

        // Write local Resume Point while online
        let ctxMgr = ProjectContextManager(shell: shell, logger: logger)
        let sessIdx = AgentSessionIndexer(indexURL: baseDir.appendingPathComponent("sess.json"), sessionRoots: [], logger: logger)
        let resumeMgr = ResumePointManager(resumeDirectory: baseDir.appendingPathComponent("resume"), contextManager: ctxMgr, sessionIndexer: sessIdx, shell: shell, logger: logger)
        _ = resumeMgr.saveAgentResumePoint(project: extProjOnline, agentName: "Claude Code", completedSummary: "Shader stage siap.", nextSteps: ["Tambah tes"])

        // Save registry while online (zero symlinks required under .registryOnly)
        repoStore.save(RepoIndexSnapshot(workspaceRoot: wsRoot.path, projects: [intProj, extProjOnline]), projectionMode: config.projectionMode)
        #expect(!fm.fileExists(atPath: wsRoot.appendingPathComponent("orbital-ui").path))

        // Simulate external SSD unplugged -> index updated with offline status, Resume Point & Registry remain readable!
        var extProjOffline = extProjOnline
        extProjOffline.projectionStatus = .offline
        repoStore.save(RepoIndexSnapshot(workspaceRoot: wsRoot.path, projects: [intProj, extProjOffline]), projectionMode: config.projectionMode)

        let regData = try Data(contentsOf: repoStore.registryFileURL)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let manifest = try dec.decode(ProjectRegistryManifest.self, from: regData)
        #expect(manifest.projectionMode == .registryOnly)
        #expect(manifest.projects.first(where: { $0.name == "orbital-ui" })?.status == "OFFLINE")
        #expect(resumeMgr.loadResumePoint(projectID: "ext-1")?.completedSummary.contains("Shader stage siap") == true)
    }

    @Test("UC3: Smart Scratch Triage classifies 6 user patterns, sorts, inspects, protects active work, trashes safely, and adopts Git repo")
    func uc3SmartScratchTriageSortInspectSafeTrashAndAdopt() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-uc3-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let scratchRoot = tmpDir.appendingPathComponent("scratch", isDirectory: true)
        let extPoolMount = tmpDir.appendingPathComponent("ExtSSD", isDirectory: true)
        let extPoolCode = extPoolMount.appendingPathComponent("Code", isDirectory: true)
        let simTrashDir = tmpDir.appendingPathComponent("SimTrash", isDirectory: true)
        try fm.createDirectory(at: scratchRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: extPoolCode, withIntermediateDirectories: true)
        try fm.createDirectory(at: simTrashDir, withIntermediateDirectories: true)

        let oldDate = Date().addingTimeInterval(-35 * 86_400)

        // 1. Duplicate audit clone folder containing 2 already-indexed repos
        let dupAudit = scratchRoot.appendingPathComponent("audit-dump", isDirectory: true)
        let dupA = dupAudit.appendingPathComponent("app-alpha", isDirectory: true)
        let dupB = dupAudit.appendingPathComponent("app-beta", isDirectory: true)
        try fm.createDirectory(at: dupA, withIntermediateDirectories: true)
        try fm.createDirectory(at: dupB, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 120_000).write(to: dupA.appendingPathComponent("bundle.js"))
        try Data(repeating: 2, count: 40_000).write(to: dupB.appendingPathComponent("bundle.js"))
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: dupA.appendingPathComponent("bundle.js").path)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: dupB.appendingPathComponent("bundle.js").path)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: dupAudit.path)

        // 2. Old download/test experiment without .git
        let testDir = scratchRoot.appendingPathComponent("dl_test", isDirectory: true)
        try fm.createDirectory(at: testDir, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 60_000).write(to: testDir.appendingPathComponent("dump.xml"))
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: testDir.appendingPathComponent("dump.xml").path)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: testDir.path)

        // 3. Versioned JSON cluster (v3, v5 superseded by v8)
        for v in [3, 5, 8] {
            let f = scratchRoot.appendingPathComponent("report_v\(v).json")
            try Data(repeating: UInt8(v), count: 8000).write(to: f)
            try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: f.path)
        }

        // 4. Empty directory
        let emptyDir = scratchRoot.appendingPathComponent("empty-chats", isDirectory: true)
        try fm.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: emptyDir.path)

        // 5. Active project touched today (<7 days) -> MUST be protected
        let activeDir = scratchRoot.appendingPathComponent("active-sprint", isDirectory: true)
        try fm.createDirectory(at: activeDir.appendingPathComponent("src"), withIntermediateDirectories: true)
        try "print(1)\n".write(to: activeDir.appendingPathComponent("src/main.swift"), atomically: true, encoding: .utf8)

        // 6. Complete old Git repo not yet in RepoIndex -> .adoptToPool
        let adoptDir = scratchRoot.appendingPathComponent("side-gateway", isDirectory: true)
        try fm.createDirectory(at: adoptDir, withIntermediateDirectories: true)
        _ = ShellRunner.shared.run(executable: "/usr/bin/git", arguments: ["-C", adoptDir.path, "init", "-b", "main"], timeout: 5.0)
        try "# Side Gateway\n".write(to: adoptDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: adoptDir.appendingPathComponent("README.md").path)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: adoptDir.path)

        let extPool = StoragePool(name: "ExtSSD", kind: .directExternal, hostVolumeUUID: "H", targetVolumeUUID: "T", mountPoint: extPoolMount.path)
        let config = ProDockConfig(workspaceRoot: tmpDir.path, storagePools: [extPool])
        let indexed = [
            IndexedProject(id: "i1", name: "app-alpha", storagePoolID: extPool.id, storagePoolName: extPool.name, isExternal: true, physicalPath: "/ext/app-alpha", workspaceProjectionPath: "/ws/app-alpha"),
            IndexedProject(id: "i2", name: "app-beta", storagePoolID: extPool.id, storagePoolName: extPool.name, isExternal: true, physicalPath: "/ext/app-beta", workspaceProjectionPath: "/ws/app-beta")
        ]

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let auditor = AgentScratchAuditor(scratchRoots: [("Antigravity Scratch", scratchRoot)], logger: logger)

        let snap = auditor.scanScratch(config: config, indexedProjects: indexed, sortBy: .junkLikelihood)
        let byName = Dictionary(uniqueKeysWithValues: snap.items.map { ($0.name, $0) })

        #expect(byName["empty-chats"]?.recommendation == .safeTrashCandidate)
        #expect(byName["dl_test"]?.recommendation == .safeTrashCandidate)
        #expect(byName["report_v3.json"]?.recommendation == .supersededVersion)
        #expect(byName["report_v3.json"]?.supersededByName == "report_v8.json")
        #expect(byName["report_v5.json"]?.recommendation == .supersededVersion)
        #expect(byName["report_v8.json"]?.recommendation == .reviewManual)
        #expect(byName["audit-dump"]?.recommendation == .duplicateOfIndexedRepo)
        #expect(byName["audit-dump"]?.matchedIndexedRepos == ["app-alpha", "app-beta"])
        #expect(byName["side-gateway"]?.recommendation == .adoptToPool)
        #expect(byName["active-sprint"]?.recommendation == .keepActiveProject)

        // Inspect detail of duplicate folder
        if let dupItem = byName["audit-dump"] {
            let detail = auditor.inspectItemDetail(item: dupItem, indexedProjects: indexed)
            #expect(detail.totalChildCount == 2)
            #expect(detail.topChildren.allSatisfy { $0.isIndexedDuplicate })
        }

        // Sorting & filtering checks
        let sizeSorted = snap.sorted(by: .sizeDescending)
        #expect(sizeSorted.first?.name == "audit-dump")
        let trashOnly = snap.filtered(by: .trashCandidates)
        #expect(trashOnly.contains(where: { $0.name == "dl_test" }))
        #expect(!trashOnly.contains(where: { $0.name == "active-sprint" }))

        // Dry-run vs reversible Trash execution, plus active-project guard & out-of-root guard
        var trashIDs = Set(trashOnly.map(\.id))
        if let activeID = byName["active-sprint"]?.id { trashIDs.insert(activeID) }
        let outOfRootItem = AgentScratchItem(
            sourceLabel: "Fake",
            name: "outside",
            path: extPoolMount.path,
            isDirectory: true,
            isGitRepo: false,
            sizeBytes: 10,
            modifiedAt: oldDate,
            suggestedAction: "none"
        )
        let augmented = ScratchAuditSnapshot(scannedAt: snap.scannedAt, items: snap.items + [outOfRootItem])
        trashIDs.insert(outOfRootItem.id)

        let dryOutcome = auditor.trashScratchItems(itemIDs: trashIDs, from: augmented, config: config, dryRun: true)
        #expect(dryOutcome.trashedCount == trashOnly.count)
        #expect(dryOutcome.skippedCount == 2) // active-sprint + out-of-root rejected
        #expect(fm.fileExists(atPath: testDir.path))

        let liveOutcome = auditor.trashScratchItems(
            itemIDs: trashIDs,
            from: augmented,
            config: config,
            dryRun: false
        ) { url in
            let dst = simTrashDir.appendingPathComponent(url.lastPathComponent)
            try fm.moveItem(at: url, to: dst)
            return dst
        }
        #expect(liveOutcome.trashedCount == trashOnly.count)
        #expect(!fm.fileExists(atPath: testDir.path))
        #expect(fm.fileExists(atPath: simTrashDir.appendingPathComponent("dl_test").path))
        #expect(fm.fileExists(atPath: activeDir.path)) // Active work untouched
        #expect(fm.fileExists(atPath: scratchRoot.appendingPathComponent("report_v8.json").path)) // Latest version preserved

        // Adopt side-gateway to ExtSSD cleanly
        if let adoptItem = byName["side-gateway"] {
            let adoptRes = auditor.adoptScratchItem(item: adoptItem, toPool: extPool, config: config, removeOriginal: false)
            #expect(adoptRes.success)
            #expect(fm.fileExists(atPath: extPoolCode.appendingPathComponent("side-gateway/README.md").path))
        }
    }

    @Test("UC4: Build artifact hygiene ignores symlink decoys, cleans selected items, and PackageStore roundtrips cleanly")
    func uc4BuildArtifactHygieneAndPerVolumePackageStoreRoundtrip() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-uc4-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let poolRoot = tmpDir.appendingPathComponent("ExtSSD", isDirectory: true)
        let poolCode = poolRoot.appendingPathComponent("Code", isDirectory: true)
        let appDir = poolCode.appendingPathComponent("legacy-web", isDirectory: true)
        let nmDir = appDir.appendingPathComponent("node_modules", isDirectory: true)
        let secretTarget = tmpDir.appendingPathComponent("important-data", isDirectory: true)
        try fm.createDirectory(at: nmDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: secretTarget, withIntermediateDirectories: true)
        try Data(repeating: 0x11, count: 16_384).write(to: nmDir.appendingPathComponent("pkg.bin"))
        try "keep".write(to: secretTarget.appendingPathComponent("keep.txt"), atomically: true, encoding: .utf8)

        let decoySymlink = appDir.appendingPathComponent("dist")
        try fm.createSymbolicLink(atPath: decoySymlink.path, withDestinationPath: secretTarget.path)

        let pool = StoragePool(name: "ExtSSD", kind: .directExternal, hostVolumeUUID: "H", targetVolumeUUID: "T", mountPoint: poolRoot.path)
        let proj = IndexedProject(
            id: "uc4-1", name: "legacy-web", storagePoolID: pool.id, storagePoolName: pool.name,
            isExternal: true, physicalPath: appDir.path, workspaceProjectionPath: appDir.path,
            lastTouchedDate: Date().addingTimeInterval(-45 * 86_400)
        )
        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let cleaner = ArtifactCleaner(logger: logger)
        let items = cleaner.scanArtifacts(index: RepoIndexSnapshot(workspaceRoot: tmpDir.path, projects: [proj]), config: ProDockConfig(workspaceRoot: tmpDir.path, storagePools: [pool]))
        #expect(items.count == 1)

        // Inject fake BuildArtifactItem pointing at decoy symlink -> MUST be rejected!
        let decoyItem = BuildArtifactItem(
            projectID: proj.id, projectName: proj.name, storagePoolID: pool.id, storagePoolName: pool.name,
            isExternal: true, isProjectStale: true, artifactName: "dist", path: decoySymlink.path, sizeBytes: 100
        )
        let outcome = cleaner.cleanArtifacts(selectedIDs: Set(items.map(\.id) + [decoyItem.id]), from: items + [decoyItem])
        #expect(outcome.deletedCount == 1)
        #expect(outcome.skippedCount == 1)
        #expect(!fm.fileExists(atPath: nmDir.path))
        #expect(fm.fileExists(atPath: secretTarget.appendingPathComponent("keep.txt").path))

        // Per-volume store roundtrip
        try "ignore-scripts=true\n".write(to: poolCode.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)
        let mgr = PackageStoreManager(logger: logger, homeDirectory: tmpDir, prodockDirectory: tmpDir.appendingPathComponent(".prodock"))
        #expect(mgr.applyPerVolumeStore(pool: pool, manager: .bun, config: ProDockConfig(storagePools: [pool])).success)
        #expect(mgr.verifyPerVolumeStore(pool: pool, manager: .bun, config: ProDockConfig(storagePools: [pool])))
        #expect(mgr.revertPerVolumeStore(pool: pool, manager: .bun, config: ProDockConfig(storagePools: [pool])).success)
    }

    @Test("UC5: Full Multi-Agent Handoff -> Abrupt Stop Fallback -> Session Archive -> Offline Search -> Restore & Hook")
    func uc5MultiAgentHandoffCrashFallbackArchiveOfflineSearchRestoreAndHook() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-uc5-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let repoDir = tmpDir.appendingPathComponent("uc5-app", isDirectory: true)
        let sessionRoot = tmpDir.appendingPathComponent("sessions", isDirectory: true)
        let oldSess = sessionRoot.appendingPathComponent("conv-old-uc5", isDirectory: true)
        let extMount = tmpDir.appendingPathComponent("ExtSSD", isDirectory: true)
        try fm.createDirectory(at: repoDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: oldSess, withIntermediateDirectories: true)
        try fm.createDirectory(at: extMount, withIntermediateDirectories: true)

        let shell = ShellRunner.shared
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoDir.path, "init", "-b", "main"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoDir.path, "config", "user.email", "sim@prodock.local"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoDir.path, "config", "user.name", "Sim User"], timeout: 5.0)
        try "# UC5\n".write(to: repoDir.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        try "## M1 — Sim\n- [ ] Selesaikan handoff end-to-end\n".write(to: repoDir.appendingPathComponent("ROADMAP.md"), atomically: true, encoding: .utf8)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoDir.path, "add", "AGENTS.md", "ROADMAP.md"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoDir.path, "commit", "-m", "init uc5"], timeout: 5.0)

        try "Pembahasan arsitektur WebSocket binary frame uc5-app."
            .write(to: oldSess.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)
        try Data(repeating: 0x7A, count: 32_768).write(to: oldSess.appendingPathComponent("trace.bin"))
        let oldDate = Date().addingTimeInterval(-40 * 86_400)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: oldSess.path)

        let extPool = StoragePool(name: "ExtSSD", kind: .directExternal, hostVolumeUUID: "H", targetVolumeUUID: "T", mountPoint: extMount.path)
        let proj = IndexedProject(
            id: "uc5-id", name: "uc5-app", storagePoolID: extPool.id, storagePoolName: extPool.name,
            isExternal: false, physicalPath: repoDir.path, workspaceProjectionPath: repoDir.path, hasAgentsMD: true, hasRoadmapMD: true
        )

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let ctxMgr = ProjectContextManager(shell: shell, logger: logger)
        let sessIdx = AgentSessionIndexer(indexURL: tmpDir.appendingPathComponent("sess-idx.json"), sessionRoots: [(.antigravity, sessionRoot)], logger: logger)
        let resumeMgr = ResumePointManager(resumeDirectory: tmpDir.appendingPathComponent("resume"), contextManager: ctxMgr, sessionIndexer: sessIdx, shell: shell, logger: logger)

        // Scan -> archive old session -> offline search -> restore
        let scannedSess = sessIdx.scanSessions(projects: [proj])
        let (archivedSnap, archOutcome) = sessIdx.archiveSessions(sessionIDs: Set(scannedSess.sessions.map(\.id)), from: scannedSess, targetPool: extPool)
        #expect(archOutcome.archivedCount == 1)
        #expect(!fm.fileExists(atPath: oldSess.path))

        let offlineHits = sessIdx.search(query: "WebSocket", in: archivedSnap, includeArchived: true)
        #expect(offlineHits.count == 1)
        #expect(offlineHits.first?.isArchived == true)

        let (restoredSnap, restoreRes) = sessIdx.restoreSession(sessionID: scannedSess.sessions[0].id, from: archivedSnap)
        #expect(restoreRes.success)
        #expect(fm.fileExists(atPath: oldSess.appendingPathComponent("trace.bin").path))
        #expect(restoredSnap.sessions.first?.isArchived == false)

        // Agent crash mid-edit -> fallback synthesizes dirty state cleanly
        try "# UC5\nEdit setengah jalan.\n".write(to: repoDir.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        let handoff = resumeMgr.buildHandoffBundle(project: proj, query: "WebSocket", sessionIndex: restoredSnap)
        #expect(handoff.withinBudget)
        #expect(handoff.resumePoint.source == .deterministicFallback)
        #expect(handoff.resumePoint.dirtyFiles.contains(where: { $0.contains("AGENTS.md") }))
        #expect(ctxMgr.verifyZeroTrackedResumeOrSessionFiles(repoPath: repoDir.path).isEmpty)

        // Stop hook install + backup + uninstall
        let settingsURL = tmpDir.appendingPathComponent("claude-settings.json")
        try #"{"env":{"KEEP":"1"}}"#.write(to: settingsURL, atomically: true, encoding: .utf8)
        #expect(resumeMgr.installClaudeStopHook(settingsURL: settingsURL).success)
        #expect(fm.fileExists(atPath: settingsURL.path + ".prodock-bak"))
        #expect(resumeMgr.uninstallClaudeStopHook(settingsURL: settingsURL).success)
    }
}
