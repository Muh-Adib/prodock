import Foundation
import Testing
@testable import ProDockCore

private final class SpySleepSignalSender: SignalSending, @unchecked Sendable {
    struct Call: Equatable {
        let pid: Int32
        let signal: Int32
    }

    private let lock = NSLock()
    var calls: [Call] = []

    func send(signal: Int32, to pid: Int32) -> Bool {
        lock.lock()
        calls.append(Call(pid: pid, signal: signal))
        lock.unlock()
        return true
    }
}

private final class OrderTrackingShell: ShellRunning, @unchecked Sendable {
    private let lock = NSLock()
    var commands: [String] = []

    func run(executable: String, arguments: [String], timeout: TimeInterval) -> ShellResult {
        run(executable: executable, arguments: arguments, timeout: timeout, environment: nil)
    }

    func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        environment: [String: String]?
    ) -> ShellResult {
        let cmd = ([executable] + arguments).joined(separator: " ")
        lock.lock()
        commands.append(cmd)
        lock.unlock()

        if executable == "/usr/bin/git" {
            // Simulasikan checkpoint lambat (0.05s) untuk menguji budget waktu.
            Thread.sleep(forTimeInterval: 0.05)
            return ShellResult(exitCode: 0, stdout: "deadbeef1234", stderr: "")
        }
        return ShellResult(exitCode: 0, stdout: "", stderr: "")
    }
}

@Suite("ProDock Internal Disk Relief & Sleep Guard Hardening Tests")
struct InternalDiskAndSleepHardeningTests {

    @Test("InternalDiskAdvisor memeringkat repo internal terbesar dan memproyeksikan ruang bebas")
    func internalDiskAdvisorRanksInternalReposAndProjectsFreeSpace() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("prodock-advisor-\(UUID().uuidString)", isDirectory: true)
        let workspace = tempRoot.appendingPathComponent("Workspace", isDirectory: true)
        let extPoolDir = tempRoot.appendingPathComponent("ExtSSD", isDirectory: true)
        let extCodeDir = extPoolDir.appendingPathComponent("Code", isDirectory: true)
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fm.createDirectory(at: extCodeDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let smallRepo = workspace.appendingPathComponent("small-app", isDirectory: true)
        let largeRepo = workspace.appendingPathComponent("large-app", isDirectory: true)
        for repo in [smallRepo, largeRepo] {
            try fm.createDirectory(at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        }
        try Data(repeating: 0x41, count: 64 * 1024).write(to: smallRepo.appendingPathComponent("main.swift"))
        try Data(repeating: 0x42, count: 512 * 1024).write(to: largeRepo.appendingPathComponent("bundle.bin"))
        let nextDir = largeRepo.appendingPathComponent(".next", isDirectory: true)
        try fm.createDirectory(at: nextDir, withIntermediateDirectories: true)
        try Data(repeating: 0x43, count: 256 * 1024).write(to: nextDir.appendingPathComponent("cache.bin"))

        let internalPool = StoragePoolStore.makeDefaultInternalPool()
        let externalPool = StoragePool(
            name: "DevSSD",
            kind: .directExternal,
            hostVolumeUUID: "EXT-UUID",
            targetVolumeUUID: "EXT-UUID",
            mountPoint: extPoolDir.path
        )
        let config = ProDockConfig(workspaceRoot: workspace.path, storagePools: [internalPool, externalPool])

        let snaps: [StoragePoolSnapshot] = [
            StoragePoolSnapshot(
                pool: internalPool,
                phase: .readyIdle,
                hostConnected: true,
                hostMountPoint: "/",
                targetMounted: true,
                targetSpace: DiskSpaceInfo(freeBytes: 10_000_000_000, totalBytes: 250_000_000_000),
                statusMessage: "Internal"
            ),
            StoragePoolSnapshot(
                pool: externalPool,
                phase: .readyIdle,
                hostConnected: true,
                hostMountPoint: extPoolDir.path,
                targetMounted: true,
                targetSpace: DiskSpaceInfo(freeBytes: 350_000_000_000, totalBytes: 500_000_000_000),
                statusMessage: "External"
            )
        ]

        let pSmall = IndexedProject(
            id: "int-small",
            name: "small-app",
            storagePoolID: internalPool.id,
            storagePoolName: internalPool.name,
            isExternal: false,
            physicalPath: smallRepo.path,
            workspaceProjectionPath: smallRepo.path
        )
        let pLarge = IndexedProject(
            id: "int-large",
            name: "large-app",
            storagePoolID: internalPool.id,
            storagePoolName: internalPool.name,
            isExternal: false,
            physicalPath: largeRepo.path,
            workspaceProjectionPath: largeRepo.path
        )
        let index = RepoIndexSnapshot(workspaceRoot: workspace.path, projects: [pSmall, pLarge])
        let advisor = InternalDiskAdvisor()

        let report = advisor.analyze(
            config: config,
            poolSnapshots: snaps,
            repoIndex: index,
            cacheSnapshot: CacheScanSnapshot(),
            sessionIndex: SessionIndexSnapshot()
        )

        #expect(report.isLowSpace == true)
        #expect(report.internalRepoCandidates.count == 2)
        #expect(report.internalRepoCandidates.first?.project.name == "large-app")
        #expect((report.internalRepoCandidates.first?.buildArtifactBytes ?? 0) >= 256 * 1024)
        #expect(report.recommendedTargetPoolName == "DevSSD")
        #expect(report.projectedFreeBytesAfterRepoOffload > report.internalFreeBytes)
        #expect(report.totalOffloadableRepoBytes >= 768 * 1024)
    }

    @Test("moveProject Atomic Swap mengecualikan build artifacts opsional dan menjaga Git HEAD SHA + symlink")
    func moveProjectAtomicSwapExcludesBuildArtifactsAndPreservesGitHead() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("prodock-atomic-\(UUID().uuidString)", isDirectory: true)
        let workspace = tempRoot.appendingPathComponent("Workspace", isDirectory: true)
        let extPoolDir = tempRoot.appendingPathComponent("ExtSSD", isDirectory: true)
        let extCodeDir = extPoolDir.appendingPathComponent("Code", isDirectory: true)
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fm.createDirectory(at: extCodeDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let srcRepo = workspace.appendingPathComponent("sample-web", isDirectory: true)
        try fm.createDirectory(at: srcRepo, withIntermediateDirectories: true)

        let shell = ShellRunner.shared
        #expect(shell.run(executable: "/usr/bin/git", arguments: ["-C", srcRepo.path, "init"], timeout: 5.0).exitCode == 0)
        #expect(shell.run(executable: "/usr/bin/git", arguments: ["-C", srcRepo.path, "config", "user.email", "test@prodock.local"], timeout: 5.0).exitCode == 0)
        #expect(shell.run(executable: "/usr/bin/git", arguments: ["-C", srcRepo.path, "config", "user.name", "ProDock Test"], timeout: 5.0).exitCode == 0)
        try "console.log('ok');\n".write(to: srcRepo.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)
        let nextCache = srcRepo.appendingPathComponent(".next", isDirectory: true)
        try fm.createDirectory(at: nextCache, withIntermediateDirectories: true)
        try Data(repeating: 0xAA, count: 64 * 1024).write(to: nextCache.appendingPathComponent("cache.bin"))
        try "SECRET=1\n".write(to: srcRepo.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        #expect(shell.run(executable: "/usr/bin/git", arguments: ["-C", srcRepo.path, "add", "index.js"], timeout: 5.0).exitCode == 0)
        #expect(shell.run(executable: "/usr/bin/git", arguments: ["-C", srcRepo.path, "commit", "-m", "init"], timeout: 5.0).exitCode == 0)
        let expectedHead = shell.run(executable: "/usr/bin/git", arguments: ["-C", srcRepo.path, "rev-parse", "HEAD"], timeout: 5.0)
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        let internalPool = StoragePoolStore.makeDefaultInternalPool()
        let externalPool = StoragePool(
            name: "ExtSSD",
            kind: .directExternal,
            hostVolumeUUID: "EXT-UUID",
            targetVolumeUUID: "EXT-UUID",
            mountPoint: extPoolDir.path
        )
        let config = ProDockConfig(workspaceRoot: workspace.path, storagePools: [internalPool, externalPool])
        let proj = IndexedProject(
            id: "int-sample",
            name: "sample-web",
            storagePoolID: internalPool.id,
            storagePoolName: internalPool.name,
            isExternal: false,
            physicalPath: srcRepo.path,
            workspaceProjectionPath: srcRepo.path
        )

        let indexer = RepoIndexer(store: RepoIndexStore(baseDirectory: tempRoot), logger: DebugLogger(logsDirectory: tempRoot.appendingPathComponent("logs")))
        let outcome = indexer.moveProject(
            project: proj,
            toPool: externalPool,
            config: config,
            excludeBuildArtifacts: true,
            requiredSafetyMarginBytes: 1024,
            destinationFreeBytesOverride: 500_000_000
        )

        #expect(outcome.success == true)
        let movedRepo = extCodeDir.appendingPathComponent("sample-web", isDirectory: true)
        #expect(fm.fileExists(atPath: movedRepo.appendingPathComponent("index.js").path))
        #expect(fm.fileExists(atPath: movedRepo.appendingPathComponent(".env").path))
        #expect(!fm.fileExists(atPath: movedRepo.appendingPathComponent(".next").path))

        let movedHead = shell.run(executable: "/usr/bin/git", arguments: ["-C", movedRepo.path, "rev-parse", "HEAD"], timeout: 5.0)
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(movedHead == expectedHead)

        let attrs = try fm.attributesOfItem(atPath: srcRepo.path)
        #expect((attrs[.type] as? FileAttributeType) == .typeSymbolicLink)
        let resolvedDest = URL(fileURLWithPath: try fm.destinationOfSymbolicLink(atPath: srcRepo.path)).standardizedFileURL.path
        #expect(resolvedDest == movedRepo.standardizedFileURL.path)
    }

    @Test("moveProject menolak pemindahan apabila kapasitas kosong SSD tujuan tidak cukup")
    func moveProjectRefusesWhenDestinationSpaceInsufficient() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("prodock-nospace-\(UUID().uuidString)", isDirectory: true)
        let workspace = tempRoot.appendingPathComponent("Workspace", isDirectory: true)
        let extPoolDir = tempRoot.appendingPathComponent("ExtSSD", isDirectory: true)
        let extCodeDir = extPoolDir.appendingPathComponent("Code", isDirectory: true)
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fm.createDirectory(at: extCodeDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let srcRepo = workspace.appendingPathComponent("big-repo", isDirectory: true)
        try fm.createDirectory(at: srcRepo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try Data(repeating: 0x55, count: 2 * 1024 * 1024).write(to: srcRepo.appendingPathComponent("payload.dat"))

        let internalPool = StoragePoolStore.makeDefaultInternalPool()
        let externalPool = StoragePool(
            name: "TinySSD",
            kind: .directExternal,
            hostVolumeUUID: "TINY-UUID",
            targetVolumeUUID: "TINY-UUID",
            mountPoint: extPoolDir.path
        )
        let config = ProDockConfig(workspaceRoot: workspace.path, storagePools: [internalPool, externalPool])
        let proj = IndexedProject(
            id: "int-big",
            name: "big-repo",
            storagePoolID: internalPool.id,
            storagePoolName: internalPool.name,
            isExternal: false,
            physicalPath: srcRepo.path,
            workspaceProjectionPath: srcRepo.path
        )

        let indexer = RepoIndexer(store: RepoIndexStore(baseDirectory: tempRoot))
        let outcome = indexer.moveProject(
            project: proj,
            toPool: externalPool,
            config: config,
            excludeBuildArtifacts: false,
            requiredSafetyMarginBytes: 512 * 1024 * 1024,
            destinationFreeBytesOverride: 1_000_000 // Hanya 1 MB
        )

        #expect(outcome.success == false)
        #expect(outcome.message.contains("tidak cukup"))
        #expect(fm.fileExists(atPath: srcRepo.appendingPathComponent("payload.dat").path))
        #expect(!fm.fileExists(atPath: extCodeDir.appendingPathComponent("big-repo").path))
    }

    @Test("SleepGuard prepareForSleep mendahulukan SIGSTOP CLI dan mematuhi anggaran waktu sleep")
    func sleepGuardPreparePrioritizesSIGSTOPBeforeCheckpointsAndRespectsTimeBudget() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("prodock-sg-budget-\(UUID().uuidString)", isDirectory: true)
        let extMount = tempRoot.appendingPathComponent("ExtSSD", isDirectory: true)
        try fm.createDirectory(at: extMount, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let trackingShell = OrderTrackingShell()
        let store = StoragePoolStore(baseDirectory: tempRoot)
        let logger = DebugLogger(logsDirectory: tempRoot.appendingPathComponent("logs"))
        let storageManager = StoragePoolManager(store: store, shell: trackingShell, logger: logger)
        let ckptManager = CheckpointManager(shell: trackingShell, logger: logger)
        let resumeManager = ResumePointManager(
            contextManager: ProjectContextManager(logger: logger),
            sessionIndexer: AgentSessionIndexer(logger: logger),
            shell: trackingShell,
            logger: logger
        )
        let spySignal = SpySleepSignalSender()

        let pool = StoragePool(
            name: "ExtSSD",
            kind: .directExternal,
            hostVolumeUUID: "EXT",
            targetVolumeUUID: "EXT",
            mountPoint: extMount.path
        )

        // Buat 6 dirty repo agar waktu checkpoint (~6 * 0.1s) melebihi budget super ketat (0.04s)
        var projects: [IndexedProject] = []
        for idx in 1...6 {
            let dir = extMount.appendingPathComponent("Code/proj-\(idx)", isDirectory: true)
            try fm.createDirectory(at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
            projects.append(
                IndexedProject(
                    id: "p\(idx)",
                    name: "proj-\(idx)",
                    storagePoolID: pool.id,
                    storagePoolName: pool.name,
                    isExternal: true,
                    physicalPath: dir.path,
                    workspaceProjectionPath: dir.path,
                    dirtyFileCount: 2
                )
            )
        }

        let holders = [
            ActiveHolder(
                pid: 8801,
                command: "claude",
                fullCommand: "/usr/local/bin/claude",
                samplePath: extMount.path,
                inferredProject: "proj-1",
                category: .agentOrCoding,
                isSafeToTerminate: true
            )
        ]
        let snap = StoragePoolSnapshot(
            pool: pool,
            phase: .readyBusy,
            hostConnected: true,
            hostMountPoint: extMount.path,
            targetMounted: true,
            activeHolders: holders,
            statusMessage: "Busy"
        )

        let sleepGuard = SleepGuardManager(
            stateFileURL: tempRoot.appendingPathComponent("sg.json"),
            storageManager: storageManager,
            checkpointManager: ckptManager,
            resumeManager: resumeManager,
            processInspector: ProcessInspector(),
            signalSender: spySignal,
            logger: logger
        )

        let states = sleepGuard.prepareForSleep(
            pools: [pool],
            projects: projects,
            snapshots: [snap],
            budgetSeconds: 0.04
        )

        #expect(states.count == 1)
        #expect(states[0].suspendedPIDs == [8801])
        #expect(spySignal.calls.contains(SpySleepSignalSender.Call(pid: 8801, signal: SIGSTOP)))
        // Anggaran ketat harus menghentikan loop sebelum semua 6 repo sempat dibuat checkpoint-nya
        #expect(states[0].checkpointRefs.count < 6)
        // sync dipanggil di akhir setelah checkpoint
        #expect(trackingShell.commands.last == "/bin/sync")
    }

    @Test("SleepGuard Readiness Drill mengukur latensi tanpa mengirim SIGSTOP ke proses")
    func sleepGuardDrillMeasuresLatencyWithoutSuspendingProcesses() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("prodock-sg-drill-\(UUID().uuidString)", isDirectory: true)
        let extMount = tempRoot.appendingPathComponent("ExtSSD", isDirectory: true)
        try fm.createDirectory(at: extMount.appendingPathComponent("Code/repo-a/.git"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let trackingShell = OrderTrackingShell()
        let store = StoragePoolStore(baseDirectory: tempRoot)
        let logger = DebugLogger(logsDirectory: tempRoot.appendingPathComponent("logs"))
        let storageManager = StoragePoolManager(store: store, shell: trackingShell, logger: logger)
        let spySignal = SpySleepSignalSender()

        let pool = StoragePool(
            name: "ExtSSD",
            kind: .directExternal,
            hostVolumeUUID: "EXT",
            targetVolumeUUID: "EXT",
            mountPoint: extMount.path
        )
        let dirtyProj = IndexedProject(
            id: "pa",
            name: "repo-a",
            storagePoolID: pool.id,
            storagePoolName: pool.name,
            isExternal: true,
            physicalPath: extMount.appendingPathComponent("Code/repo-a").path,
            workspaceProjectionPath: extMount.appendingPathComponent("Code/repo-a").path,
            dirtyFileCount: 1
        )
        let holders = [
            ActiveHolder(
                pid: 9101,
                command: "bun",
                fullCommand: "/usr/local/bin/bun dev",
                samplePath: extMount.path,
                inferredProject: "repo-a",
                category: .agentOrCoding,
                isSafeToTerminate: true
            ),
            ActiveHolder(
                pid: 9102,
                command: "Cursor",
                fullCommand: "/Applications/Cursor.app/Contents/MacOS/Cursor",
                samplePath: extMount.path,
                inferredProject: "repo-a",
                category: .other,
                isSafeToTerminate: true
            )
        ]
        let snap = StoragePoolSnapshot(
            pool: pool,
            phase: .readyBusy,
            hostConnected: true,
            hostMountPoint: extMount.path,
            targetMounted: true,
            activeHolders: holders,
            statusMessage: "Busy"
        )

        let sleepGuard = SleepGuardManager(
            stateFileURL: tempRoot.appendingPathComponent("sg.json"),
            storageManager: storageManager,
            processInspector: ProcessInspector(),
            signalSender: spySignal,
            logger: logger
        )

        let report = sleepGuard.runReadinessDrill(
            pools: [pool],
            projects: [dirtyProj],
            snapshots: [snap],
            budgetSeconds: 3.5
        )

        #expect(spySignal.calls.isEmpty)
        #expect(report.pools.count == 1)
        #expect(report.pools[0].cliHolderCount == 1)
        #expect(report.pools[0].guiHolderCount == 1)
        #expect(report.pools[0].dirtyProjectCount == 1)
        #expect(report.withinBudget == true)
    }

    @Test("ProcessInspector mengurai ps args penuh tanpa terpotong meski ada spasi nama aplikasi")
    func processInspectorParsesUntruncatedPsArgsWithSpaces() {
        let sample = """
        20551 /Applications/Antigravity IDE.app/Contents/Frameworks/Antigravity IDE Helper (Renderer).app/Contents/MacOS/Antigravity IDE Helper (Renderer) --type=renderer
        80114 /opt/homebrew/bin/uv tool uvx git+https://github.com/example/repo
        90001 /usr/local/bin/claude --resume session-1
        """

        let parsed = ProcessInspector.parsePsOutput(sample)
        #expect(parsed[20551]?.command == "Antigravity IDE")
        #expect(parsed[80114]?.command == "uv")
        #expect(parsed[90001]?.command == "claude")
        #expect(
            ProcessInspector.isSuspendableCLIProcess(
                pid: 20551,
                command: parsed[20551]!.command,
                fullCommand: parsed[20551]!.args,
                selfPID: 999
            ) == false
        )
        #expect(
            ProcessInspector.isSuspendableCLIProcess(
                pid: 90001,
                command: parsed[90001]!.command,
                fullCommand: parsed[90001]!.args,
                selfPID: 999
            ) == true
        )
    }

    @Test("CheckpointManager menduplikasi-nol tree yang sama dan memangkas ref lama")
    func checkpointManagerDeduplicatesUnchangedTreeAndPrunesOldRefs() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("prodock-dedup-\(UUID().uuidString)", isDirectory: true)
        let repoURL = tempRoot.appendingPathComponent("dedup-repo", isDirectory: true)
        try fm.createDirectory(at: repoURL, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let shell = ShellRunner.shared
        #expect(shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "init", "-b", "main"], timeout: 5.0).exitCode == 0)
        #expect(shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "config", "user.email", "t@prodock.local"], timeout: 5.0).exitCode == 0)
        #expect(shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "config", "user.name", "Test"], timeout: 5.0).exitCode == 0)
        try "base\n".write(to: repoURL.appendingPathComponent("app.txt"), atomically: true, encoding: .utf8)
        #expect(shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "add", "app.txt"], timeout: 5.0).exitCode == 0)
        #expect(shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "commit", "-m", "init"], timeout: 5.0).exitCode == 0)

        try "dirty-v1\n".write(to: repoURL.appendingPathComponent("app.txt"), atomically: true, encoding: .utf8)
        let mgr = CheckpointManager(shell: shell, logger: DebugLogger(logsDirectory: tempRoot.appendingPathComponent("logs")))
        let proj = IndexedProject(
            id: "dedup-1",
            name: "dedup-repo",
            storagePoolID: UUID(),
            storagePoolName: "DevSSD",
            isExternal: true,
            physicalPath: repoURL.path,
            workspaceProjectionPath: repoURL.path,
            dirtyFileCount: 1
        )

        let first = mgr.createHiddenCheckpoint(project: proj, reason: "sweep-1", keepLatestCount: 3)
        #expect(first != nil)
        #expect(first?.reusedExisting == false)

        let second = mgr.createHiddenCheckpoint(project: proj, reason: "sweep-2", keepLatestCount: 3)
        #expect(second != nil)
        #expect(second?.reusedExisting == true)
        #expect(second?.refName == first?.refName)
        #expect(mgr.listCheckpoints(project: proj, limit: 10).count == 1)

        // Buat 5 perubahan berbeda -> hanya 3 ref terbaru yang boleh tersisa
        for step in 2...6 {
            try "dirty-v\(step)\n".write(to: repoURL.appendingPathComponent("app.txt"), atomically: true, encoding: .utf8)
            Thread.sleep(forTimeInterval: 0.05)
            let nextRec = mgr.createHiddenCheckpoint(project: proj, reason: "sweep-\(step)", keepLatestCount: 3)
            #expect(nextRec != nil)
            #expect(nextRec?.reusedExisting == false)
        }
        #expect(mgr.listCheckpoints(project: proj, limit: 10).count == 3)
    }

    @Test("SleepGuard jalur cepat pre-warmed tidak memanggil git saat tidur dan selesai di bawah 200 ms")
    func sleepGuardSubSecondPrewarmedSleepSkipsInlineGitAndAttachesCachedRefs() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("prodock-sg-fast-\(UUID().uuidString)", isDirectory: true)
        let extMount = tempRoot.appendingPathComponent("ExtSSD", isDirectory: true)
        try fm.createDirectory(at: extMount.appendingPathComponent("Code/fast-app/.git"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let trackingShell = OrderTrackingShell()
        let store = StoragePoolStore(baseDirectory: tempRoot)
        let logger = DebugLogger(logsDirectory: tempRoot.appendingPathComponent("logs"))
        let storageManager = StoragePoolManager(store: store, shell: trackingShell, logger: logger)
        let ckptManager = CheckpointManager(shell: trackingShell, logger: logger)
        let spySignal = SpySleepSignalSender()

        let pool = StoragePool(
            name: "ExtSSD",
            kind: .directExternal,
            hostVolumeUUID: "EXT",
            targetVolumeUUID: "EXT",
            mountPoint: extMount.path
        )
        let dirtyProj = IndexedProject(
            id: "fast-1",
            name: "fast-app",
            storagePoolID: pool.id,
            storagePoolName: pool.name,
            isExternal: true,
            physicalPath: extMount.appendingPathComponent("Code/fast-app").path,
            workspaceProjectionPath: extMount.appendingPathComponent("Code/fast-app").path,
            dirtyFileCount: 4
        )
        let holders = [
            ActiveHolder(
                pid: 9201,
                command: "claude",
                fullCommand: "/usr/local/bin/claude",
                samplePath: extMount.path,
                inferredProject: "fast-app",
                category: .agentOrCoding,
                isSafeToTerminate: true
            )
        ]
        let snap = StoragePoolSnapshot(
            pool: pool,
            phase: .readyBusy,
            hostConnected: true,
            hostMountPoint: extMount.path,
            targetMounted: true,
            activeHolders: holders,
            statusMessage: "Busy"
        )

        let sg = SleepGuardManager(
            stateFileURL: tempRoot.appendingPathComponent("sg.json"),
            storageManager: storageManager,
            checkpointManager: ckptManager,
            processInspector: ProcessInspector(),
            signalSender: spySignal,
            logger: logger
        )
        sg.recordPrewarmedCheckpoints(refsByPoolID: [pool.id: ["refs/prodock/checkpoints/20261217-prewarm-a1b2c3"]])

        let t0 = Date()
        let states = sg.prepareForSleep(
            pools: [pool],
            projects: [dirtyProj],
            snapshots: [snap],
            budgetSeconds: 1.5,
            runInlineCheckpoints: false
        )
        let elapsedMs = Int(Date().timeIntervalSince(t0) * 1000)

        #expect(states.count == 1)
        #expect(states[0].suspendedPIDs == [9201])
        #expect(states[0].checkpointRefs == ["refs/prodock/checkpoints/20261217-prewarm-a1b2c3"])
        #expect(spySignal.calls.contains(SpySleepSignalSender.Call(pid: 9201, signal: SIGSTOP)))
        #expect(!trackingShell.commands.contains(where: { $0.contains("/usr/bin/git") }))
        #expect(elapsedMs < 200)
    }
}
