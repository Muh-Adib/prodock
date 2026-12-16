import Foundation
import Testing
@testable import ProDockCore

private final class MockShellRunner: ShellRunning, @unchecked Sendable {
    var handler: (String, [String]) -> ShellResult

    init(handler: @escaping (String, [String]) -> ShellResult) {
        self.handler = handler
    }

    func run(executable: String, arguments: [String], timeout: TimeInterval) -> ShellResult {
        handler(executable, arguments)
    }
}

@Suite("ProDockCore Milestone 1 Tests")
struct ProDockCoreTests {
    @Test("StoragePoolStore always includes Internal pool and supports external CRUD")
    func storagePoolStoreAlwaysHasInternalAndSupportsCRUD() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-store-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = StoragePoolStore(
            baseDirectory: tmpDir.appendingPathComponent("prodock", isDirectory: true),
            legacyDevSSDDirectory: tmpDir.appendingPathComponent("nonexistent-devssd", isDirectory: true)
        )

        let initial = store.loadConfig()
        #expect(initial.storagePools.count == 1)
        #expect(initial.storagePools[0].kind == .internalPool)
        #expect(initial.staleThresholdDays == 30)

        let external = StoragePool(
            name: "SSD Kerja",
            kind: .directExternal,
            hostVolumeUUID: "VOL-1111",
            targetVolumeUUID: "VOL-1111",
            mountPoint: "/Volumes/SSDKerja"
        )
        let afterAdd = store.upsertPool(external)
        #expect(afterAdd.storagePools.count == 2)

        // Internal pool cannot be deleted
        let afterTryDeleteInternal = store.deletePool(id: initial.storagePools[0].id)
        #expect(afterTryDeleteInternal.storagePools.count == 2)

        let afterDeleteExternal = store.deletePool(id: external.id)
        #expect(afterDeleteExternal.storagePools.count == 1)
        #expect(afterDeleteExternal.storagePools[0].kind == .internalPool)
    }

    @Test("Legacy devssd.conf adaptor imports cleanly alongside Internal pool")
    func legacyDevSSDConfigAdaptorImportsCleanly() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-legacy-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let legacyConfDir = tmpDir.appendingPathComponent("devssd/config", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyConfDir, withIntermediateDirectories: true)
        let confContent = """
        DEVSSD_HOST_VOLUME_UUID=5470018C-1308-31AA-B070-E279B81CBECE
        DEVSSD_HOST_PARTITION_UUID=2D03B801-88DF-4527-8FA8-8FFBCB5EDD81
        DEVSSD_IMAGE_REL=DevSSD.sparsebundle
        DEVSSD_VOLUME_NAME=DevSSD
        DEVSSD_VOLUME_UUID=0741EAA9-9D3B-44F7-9FAA-2EB45C32294F
        DEVSSD_MOUNTPOINT=/Volumes/DevSSD
        DEVSSD_EJECT_PHYSICAL=1
        """
        try confContent.write(
            to: legacyConfDir.appendingPathComponent("devssd.conf"),
            atomically: true,
            encoding: .utf8
        )

        let store = StoragePoolStore(
            baseDirectory: tmpDir.appendingPathComponent("prodock", isDirectory: true),
            legacyDevSSDDirectory: tmpDir.appendingPathComponent("devssd", isDirectory: true)
        )

        let loaded = store.loadConfig()
        #expect(loaded.storagePools.count == 2)
        #expect(loaded.storagePools[0].kind == .internalPool)
        #expect(loaded.storagePools[1].kind == .backingImage)
        #expect(loaded.storagePools[1].legacyDevSSDAdaptor)
        #expect(loaded.storagePools[1].hostVolumeUUID == "5470018C-1308-31AA-B070-E279B81CBECE")
    }

    @Test("DebugLogger writes JSONL, redacts secrets, and rotates oversized files")
    func debugLoggerWritesJSONLRedactsSecretsAndRotates() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-log-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let logger = DebugLogger(logsDirectory: tmpDir, maxFileBytes: 400, maxRotatedFiles: 2)

        for i in 0..<6 {
            logger.log(
                level: .info,
                category: .storage,
                action: "test_event_\(i)",
                message: "Auth token=gho_SecretToken1234567890 Bearer abcdef12345",
                metadata: ["api_key": "super_secret_val", "safe": "ok"]
            )
        }

        let entries = logger.query(limit: 20)
        #expect(entries.count >= 2)
        for entry in entries {
            #expect(!entry.message.contains("gho_SecretToken1234567890"))
            #expect(!entry.message.contains("abcdef12345"))
            #expect(entry.message.contains("[REDACTED]"))
            #expect(entry.metadata["api_key"] == "[REDACTED]")
            #expect(entry.metadata["safe"] == "ok")
        }

        let rotated1 = tmpDir.appendingPathComponent("prodock.1.jsonl")
        #expect(FileManager.default.fileExists(atPath: rotated1.path))
    }

    @Test("PreflightChecker validates git and gh states")
    func preflightCheckerDetectsGitAndGhStates() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-preflight-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fakeGit = tmpDir.appendingPathComponent("git")
        let fakeGh = tmpDir.appendingPathComponent("gh")
        try "#!/bin/sh\n".write(to: fakeGit, atomically: true, encoding: .utf8)
        try "#!/bin/sh\n".write(to: fakeGh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeGit.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeGh.path)

        let mockShell = MockShellRunner { exe, args in
            if exe == fakeGit.path {
                return ShellResult(exitCode: 0, stdout: "git version 2.47.0\n", stderr: "")
            }
            if exe == fakeGh.path && args == ["--version"] {
                return ShellResult(exitCode: 0, stdout: "gh version 2.107.0\n", stderr: "")
            }
            if exe == fakeGh.path && args == ["auth", "status"] {
                return ShellResult(exitCode: 0, stdout: "Logged in to github.com account Muh-Adib (keyring)\n", stderr: "")
            }
            return ShellResult(exitCode: 1, stdout: "", stderr: "")
        }

        let checker = PreflightChecker(
            shell: mockShell,
            logger: DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs")),
            gitSearchPaths: [fakeGit.path],
            ghSearchPaths: [fakeGh.path]
        )

        let report = checker.runCheck()
        #expect(report.isAllReady)
        #expect(report.git.version == "git version 2.47.0")
        #expect(report.gh.accountName == "Muh-Adib")
    }

    @Test("IOBudgetQueue executes submitted tasks strictly serially")
    func ioBudgetQueueExecutesStrictlySerially() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-iobudget-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let logger = DebugLogger(logsDirectory: tmpDir)
        let queue = IOBudgetQueue(logger: logger)

        final class CounterBox: @unchecked Sendable {
            let lock = NSLock()
            var active = 0
            var maxConcurrent = 0
            var order: [Int] = []
        }
        let box = CounterBox()

        await withCheckedContinuation { continuation in
            let group = DispatchGroup()
            for idx in 1...4 {
                group.enter()
                queue.submit(name: "job-\(idx)") {
                    box.lock.lock()
                    box.active += 1
                    box.maxConcurrent = max(box.maxConcurrent, box.active)
                    box.lock.unlock()

                    Thread.sleep(forTimeInterval: 0.02)

                    box.lock.lock()
                    box.order.append(idx)
                    box.active -= 1
                    box.lock.unlock()
                } completion: { _ in
                    group.leave()
                }
            }
            group.notify(queue: .global()) {
                continuation.resume()
            }
        }

        #expect(box.maxConcurrent == 1)
        #expect(box.order == [1, 2, 3, 4])
    }

    @Test("ProcessInspector parses lsof output and protects system processes")
    func processInspectorParsesLsofAndProtectsSystemProcesses() {
        let sample = """
        p101
        cnode
        n/Volumes/DevSSD/Code/DemoApp/server.ts
        p202
        cFinder
        n/Volumes/OtherDisk/foo
        p303
        cclaude
        n/Volumes/DevSSD
        p404
        cselfproc
        n/Volumes/DevSSD/Code/OtherApp/index.ts
        """

        let matches = ProcessInspector.parseLsofOutput(sample, mountPoint: "/Volumes/DevSSD", selfPID: 404)
        #expect(matches.count == 2)
        #expect(matches[0].pid == 101)
        #expect(matches[0].inferredProject == "DemoApp")
        #expect(matches[1].pid == 303)
        #expect(matches[1].inferredProject == nil)

        #expect(ProcessInspector.isSafeToTerminate(pid: 5000, command: "node", fullCommand: "node server.js", selfPID: 999))
        #expect(!ProcessInspector.isSafeToTerminate(pid: 5001, command: "diskimages-helper", fullCommand: "diskimages-helper", selfPID: 999))
        #expect(!ProcessInspector.isSafeToTerminate(pid: 5002, command: "ProDock", fullCommand: "/Applications/ProDock.app", selfPID: 999))
    }

    @Test("SafeEject refuses active holders and never uses force")
    func safeEjectRefusesActiveHolderWithoutForce() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-eject-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let store = StoragePoolStore(
            baseDirectory: tmpDir.appendingPathComponent("prodock", isDirectory: true),
            legacyDevSSDDirectory: tmpDir.appendingPathComponent("legacy", isDirectory: true),
            logger: logger
        )

        var calledEject = false
        let mockShell = MockShellRunner { executable, args in
            if executable == "/sbin/mount" {
                return ShellResult(exitCode: 0, stdout: "/dev/disk9s1 on /Volumes/TestSSD (apfs, local)\n", stderr: "")
            }
            if executable == "/usr/sbin/diskutil" && args.first == "info" {
                let plist = """
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0"><dict>
                <key>DeviceIdentifier</key><string>disk9s1</string>
                <key>VolumeName</key><string>TestSSD</string>
                <key>VolumeUUID</key><string>TEST-UUID-1111</string>
                <key>MountPoint</key><string>/Volumes/TestSSD</string>
                <key>FilesystemName</key><string>APFS</string>
                <key>Internal</key><false/>
                </dict></plist>
                """
                return ShellResult(exitCode: 0, stdout: plist, stderr: "")
            }
            if executable == "/usr/sbin/lsof" {
                return ShellResult(exitCode: 0, stdout: "p8888\ncnode\nn/Volumes/TestSSD/app/index.js\n", stderr: "")
            }
            if executable == "/bin/ps" {
                return ShellResult(exitCode: 0, stdout: "8888 node node index.js\n", stderr: "")
            }
            if executable == "/usr/sbin/diskutil" && args.first == "eject" {
                calledEject = true
                return ShellResult(exitCode: 0, stdout: "", stderr: "")
            }
            return ShellResult(exitCode: 0, stdout: "", stderr: "")
        }

        let manager = StoragePoolManager(
            store: store,
            diskInspector: DiskInspector(shell: mockShell),
            processInspector: ProcessInspector(shell: mockShell),
            shell: mockShell,
            logger: logger
        )

        let pool = StoragePool(
            name: "TestSSD",
            kind: .directExternal,
            hostVolumeUUID: "TEST-UUID-1111",
            targetVolumeUUID: "TEST-UUID-1111",
            mountPoint: "/Volumes/TestSSD",
            legacyDevSSDAdaptor: false
        )

        let outcome = manager.safeEject(pool: pool)
        #expect(!outcome.success)
        #expect(!calledEject)
        #expect(outcome.blockingHolders.count == 1)
        #expect(outcome.blockingHolders.first?.pid == 8888)
    }

    // MARK: - Milestone 2 Tests

    @Test("RepoIndexer groups worktrees, detects ProjectGroup, and preserves offline pool entries")
    func repoIndexerScansGitReposGroupsWorktreesAndPreservesOfflinePool() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-indexer-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fm = FileManager.default
        let workspaceRoot = tmpDir.appendingPathComponent("Workspace", isDirectory: true)
        let extPoolRoot = tmpDir.appendingPathComponent("ExtSSD/Code", isDirectory: true)
        try fm.createDirectory(at: workspaceRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: extPoolRoot, withIntermediateDirectories: true)

        // Internal repo
        let internalRepo = workspaceRoot.appendingPathComponent("local-app", isDirectory: true)
        try fm.createDirectory(at: internalRepo.appendingPathComponent(".git"), withIntermediateDirectories: true)

        // External primary repo + secondary worktree sharing git-common-dir
        let extPrimary = extPoolRoot.appendingPathComponent("main-app", isDirectory: true)
        try fm.createDirectory(at: extPrimary.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let extWorktree = extPoolRoot.appendingPathComponent("main-app-staging", isDirectory: true)
        try fm.createDirectory(at: extWorktree, withIntermediateDirectories: true)
        try "gitdir: \(extPrimary.appendingPathComponent(".git/worktrees/staging").path)\n"
            .write(to: extWorktree.appendingPathComponent(".git"), atomically: true, encoding: .utf8)

        // External Project Group (non-git folder containing 2 git repos)
        let groupDir = extPoolRoot.appendingPathComponent("studio-group", isDirectory: true)
        let memberA = groupDir.appendingPathComponent("repo-a", isDirectory: true)
        let memberB = groupDir.appendingPathComponent("repo-b", isDirectory: true)
        try fm.createDirectory(at: memberA.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try fm.createDirectory(at: memberB.appendingPathComponent(".git"), withIntermediateDirectories: true)

        let commonGitDir = extPrimary.appendingPathComponent(".git").resolvingSymlinksInPath().path
        let mockShell = MockShellRunner { exe, args in
            if exe.hasSuffix("git"), let cIdx = args.firstIndex(of: "-C"), cIdx + 1 < args.count {
                let repoPath = args[cIdx + 1]
                let subCmd = Array(args.dropFirst(cIdx + 2).filter { $0 != "--no-optional-locks" })
                if subCmd.starts(with: ["rev-parse", "--git-common-dir"]) {
                    if repoPath.contains("main-app") {
                        return ShellResult(exitCode: 0, stdout: "\(commonGitDir)\n", stderr: "")
                    }
                    return ShellResult(exitCode: 0, stdout: ".git\n", stderr: "")
                }
                if subCmd.starts(with: ["rev-parse", "--abbrev-ref"]) {
                    return ShellResult(exitCode: 0, stdout: "main\n", stderr: "")
                }
                if subCmd.starts(with: ["status"]) {
                    return ShellResult(exitCode: 0, stdout: "", stderr: "")
                }
                if subCmd.starts(with: ["remote"]) {
                    return ShellResult(exitCode: 0, stdout: "https://github.com/org/repo.git\n", stderr: "")
                }
                if subCmd.starts(with: ["worktree"]) {
                    if repoPath.contains("main-app") {
                        return ShellResult(exitCode: 0, stdout: "worktree \(extPrimary.path)\nHEAD abc\nbranch refs/heads/main\n\nworktree \(extWorktree.path)\nHEAD def\ndetached\n\n", stderr: "")
                    }
                    return ShellResult(exitCode: 0, stdout: "worktree \(repoPath)\nHEAD abc\nbranch refs/heads/main\n\n", stderr: "")
                }
                if subCmd.starts(with: ["log"]) {
                    return ShellResult(exitCode: 0, stdout: "\(Int(Date().timeIntervalSince1970))\n", stderr: "")
                }
            }
            return ShellResult(exitCode: 0, stdout: "", stderr: "")
        }

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let repoStore = RepoIndexStore(baseDirectory: tmpDir.appendingPathComponent("prodock"), logger: logger)
        let indexer = RepoIndexer(shell: mockShell, store: repoStore, logger: logger, gitExecutable: "/usr/bin/git")

        let internalPool = StoragePoolStore.makeDefaultInternalPool()
        let extPool = StoragePool(
            name: "ExtSSD",
            kind: .directExternal,
            hostVolumeUUID: "EXT-UUID",
            targetVolumeUUID: "EXT-UUID",
            mountPoint: tmpDir.appendingPathComponent("ExtSSD").path,
            projectsSubpath: "Code"
        )
        let config = ProDockConfig(workspaceRoot: workspaceRoot.path, staleThresholdDays: 30, storagePools: [internalPool, extPool])

        let onlineSnaps = [
            StoragePoolSnapshot(pool: internalPool, phase: .readyIdle, hostConnected: true, targetMounted: true),
            StoragePoolSnapshot(pool: extPool, phase: .readyIdle, hostConnected: true, targetMounted: true)
        ]

        let onlineIdx = indexer.scanAll(config: config, poolSnapshots: onlineSnaps)
        // local-app (internal) + main-app (grouped with main-app-staging) + repo-a + repo-b = 4
        #expect(onlineIdx.projects.count == 4)
        #expect(onlineIdx.projectGroups.count == 1)
        #expect(onlineIdx.projectGroups[0].name == "studio-group")
        #expect(onlineIdx.projectGroups[0].memberProjectNames == ["repo-a", "repo-b"])
        let mainApp = onlineIdx.projects.first(where: { $0.name == "main-app" })
        #expect(mainApp?.worktrees.count == 2)

        // Sekarang simulasi ExtSSD offline: project eksternal tetap tersimpan di RepoIndexStore!
        let offlineSnaps = [
            StoragePoolSnapshot(pool: internalPool, phase: .readyIdle, hostConnected: true, targetMounted: true),
            StoragePoolSnapshot(pool: extPool, phase: .disconnected, hostConnected: false, targetMounted: false)
        ]
        let offlineIdx = indexer.scanAll(config: config, poolSnapshots: offlineSnaps)
        #expect(offlineIdx.projects.count == 4)
        let extOffline = offlineIdx.projects.filter(\.isExternal)
        #expect(extOffline.count == 3)
        #expect(extOffline.allSatisfy { $0.projectionStatus == .offline })
    }

    @Test("Workspace Projection auto-heal fixes missing and 0-byte files but refuses conflicts")
    func workspaceProjectionAutoHealFixesMissingAndZeroByteButRefusesConflict() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-proj-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fm = FileManager.default
        let ws = tmpDir.appendingPathComponent("Workspace", isDirectory: true)
        let ext = tmpDir.appendingPathComponent("Ext/Code", isDirectory: true)
        try fm.createDirectory(at: ws, withIntermediateDirectories: true)
        try fm.createDirectory(at: ext, withIntermediateDirectories: true)

        let pMissingTarget = ext.appendingPathComponent("proj-missing", isDirectory: true)
        let pZeroTarget = ext.appendingPathComponent("proj-zero", isDirectory: true)
        let pConflictDirTarget = ext.appendingPathComponent("proj-conflict-dir", isDirectory: true)
        let pConflictDataTarget = ext.appendingPathComponent("proj-conflict-file", isDirectory: true)
        for d in [pMissingTarget, pZeroTarget, pConflictDirTarget, pConflictDataTarget] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
        }

        // 0-byte regular file at workspace projection path -> should heal
        let zeroFile = ws.appendingPathComponent("proj-zero")
        fm.createFile(atPath: zeroFile.path, contents: Data())

        // Real directory with user data -> MUST REFUSE
        let conflictDir = ws.appendingPathComponent("proj-conflict-dir", isDirectory: true)
        try fm.createDirectory(at: conflictDir, withIntermediateDirectories: true)
        let keepFile = conflictDir.appendingPathComponent("important.txt")
        try "keep me".write(to: keepFile, atomically: true, encoding: .utf8)

        // Non-empty file -> MUST REFUSE
        let conflictFile = ws.appendingPathComponent("proj-conflict-file")
        try "real content".write(to: conflictFile, atomically: true, encoding: .utf8)

        let poolID = UUID()
        let projects = [
            IndexedProject(id: "1", name: "proj-missing", storagePoolID: poolID, storagePoolName: "Ext", isExternal: true, physicalPath: pMissingTarget.path, workspaceProjectionPath: ws.appendingPathComponent("proj-missing").path),
            IndexedProject(id: "2", name: "proj-zero", storagePoolID: poolID, storagePoolName: "Ext", isExternal: true, physicalPath: pZeroTarget.path, workspaceProjectionPath: zeroFile.path),
            IndexedProject(id: "3", name: "proj-conflict-dir", storagePoolID: poolID, storagePoolName: "Ext", isExternal: true, physicalPath: pConflictDirTarget.path, workspaceProjectionPath: conflictDir.path),
            IndexedProject(id: "4", name: "proj-conflict-file", storagePoolID: poolID, storagePoolName: "Ext", isExternal: true, physicalPath: pConflictDataTarget.path, workspaceProjectionPath: conflictFile.path)
        ]

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let store = RepoIndexStore(baseDirectory: tmpDir.appendingPathComponent("prodock"), logger: logger)
        let indexer = RepoIndexer(store: store, logger: logger)

        let index = RepoIndexSnapshot(workspaceRoot: ws.path, projects: projects)
        let (reconciled, report) = indexer.reconcileProjections(index: index, dryRun: false)

        #expect(report.createdCount == 1)
        #expect(report.healedCount == 1)
        #expect(report.conflictCount == 2)

        // Verify symlinks created for missing & 0-byte
        let missingAttrs = try fm.attributesOfItem(atPath: ws.appendingPathComponent("proj-missing").path)
        #expect((missingAttrs[.type] as? FileAttributeType) == .typeSymbolicLink)
        let zeroAttrs = try fm.attributesOfItem(atPath: zeroFile.path)
        #expect((zeroAttrs[.type] as? FileAttributeType) == .typeSymbolicLink)

        // Verify real data untouched
        #expect(try String(contentsOf: keepFile, encoding: .utf8) == "keep me")
        #expect(try String(contentsOf: conflictFile, encoding: .utf8) == "real content")
        #expect(reconciled.projects[2].projectionStatus == .projectionConflict)
        #expect(reconciled.projects[3].projectionStatus == .projectionConflict)
    }

    @Test("StaleProject threshold respects 30-day default, custom override, and ignores BuildArtifacts")
    func staleProjectCalculationHonorsThresholdCustomOverrideAndIgnoresArtifacts() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-stale-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fm = FileManager.default
        let repoDir = tmpDir.appendingPathComponent("sample-repo", isDirectory: true)
        let nodeModules = repoDir.appendingPathComponent("node_modules", isDirectory: true)
        try fm.createDirectory(at: nodeModules, withIntermediateDirectories: true)

        let srcFile = repoDir.appendingPathComponent("main.swift")
        try "print(1)".write(to: srcFile, atomically: true, encoding: .utf8)
        let oldDate = Date().addingTimeInterval(-35 * 86_400)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: srcFile.path)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: repoDir.path)

        // Touch node_modules today — MUST be ignored by non-artifact scan
        let pkgFile = nodeModules.appendingPathComponent("pkg.json")
        try "{}".write(to: pkgFile, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: pkgFile.path)

        let scannedEditDate = RepoIndexer.latestNonArtifactModificationDate(in: repoDir)
        #expect(scannedEditDate != nil)
        #expect(scannedEditDate!.timeIntervalSince1970 <= oldDate.timeIntervalSince1970 + 5)

        var project = IndexedProject(
            id: "stale-test",
            name: "sample-repo",
            storagePoolID: UUID(),
            storagePoolName: "Internal",
            isExternal: false,
            physicalPath: repoDir.path,
            workspaceProjectionPath: repoDir.path,
            lastTouchedDate: scannedEditDate
        )

        #expect(project.isStale(defaultThresholdDays: 30))
        project.customStaleThresholdDays = 60
        #expect(!project.isStale(defaultThresholdDays: 30))
    }

    @Test("GitHubTracer parses slugs, local ROADMAP.md, and falls back gracefully offline")
    func gitHubTracerParsesSlugsLocalRoadmapAndHandlesOfflineGracefully() throws {
        #expect(GitHubTracer.parseGitHubSlug(from: "https://github.com/example-org/demo-studio.git") == "example-org/demo-studio")
        #expect(GitHubTracer.parseGitHubSlug(from: "git@github.com:example-org/api-core.git") == "example-org/api-core")

        let roadmapMD = """
        ## Milestone 1 — `v0.2`: Fondasi
        - [x] Task A
        - [x] Task B
        - [ ] Task C

        ## Backlog
        - [ ] Future D
        """
        let milestones = GitHubTracer.parseLocalRoadmap(content: roadmapMD)
        #expect(milestones.count == 1)
        #expect(milestones[0].completedCount == 2)
        #expect(milestones[0].totalCount == 3)

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-gh-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fakeGh = tmpDir.appendingPathComponent("gh")
        try "#!/bin/sh\n".write(to: fakeGh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeGh.path)

        let onlineShell = MockShellRunner { _, args in
            if args.first == "repo" {
                return ShellResult(exitCode: 0, stdout: #"{"nameWithOwner":"example-org/demo-studio","defaultBranchRef":{"name":"main"},"isPrivate":false,"url":"https://github.com/example-org/demo-studio"}"#, stderr: "")
            }
            if args.first == "pr" {
                return ShellResult(exitCode: 0, stdout: #"[{"number":28,"title":"feat: test","headRefName":"feat/x","url":"https://github.com/example-org/demo-studio/pull/28"}]"#, stderr: "")
            }
            if args.first == "api" {
                return ShellResult(exitCode: 0, stdout: #"[{"number":1,"title":"v2.1","open_issues":2,"closed_issues":5,"state":"open"}]"#, stderr: "")
            }
            if args.first == "release" {
                return ShellResult(exitCode: 0, stdout: #"[{"tagName":"v2.0.0"}]"#, stderr: "")
            }
            return ShellResult(exitCode: 1, stdout: "", stderr: "")
        }

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let tracer = GitHubTracer(shell: onlineShell, logger: logger, ghSearchPaths: [fakeGh.path])
        var proj = IndexedProject(
            id: "gh-1",
            name: "demo-studio",
            storagePoolID: UUID(),
            storagePoolName: "DevSSD",
            isExternal: true,
            physicalPath: "/Volumes/DevSSD/Code/demo-studio",
            workspaceProjectionPath: "/Users/test/Code/demo-studio",
            githubSlug: "example-org/demo-studio"
        )

        let onlineTrace = tracer.trace(project: proj)
        #expect(!onlineTrace.isOfflineFallback)
        #expect(onlineTrace.openPRs.count == 1)
        #expect(onlineTrace.openMilestones.count == 1)
        #expect(onlineTrace.latestReleaseTag == "v2.0.0")

        // Offline simulation preserves cached trace cleanly
        proj.githubTrace = onlineTrace
        let offlineShell = MockShellRunner { _, _ in
            ShellResult(exitCode: 1, stdout: "", stderr: "error connecting to api.github.com")
        }
        let offlineTracer = GitHubTracer(shell: offlineShell, logger: logger, ghSearchPaths: [fakeGh.path])
        let offlineTrace = offlineTracer.trace(project: proj)
        #expect(offlineTrace.isOfflineFallback)
        #expect(offlineTrace.openPRs.count == 1)
    }

    // MARK: - Milestone 3 Tests

    @Test("ArtifactCleaner scans, measures, and deletes only selected artifacts")
    func artifactCleanerScansMeasuresAndDeletesOnlySelectedItems() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-artifact-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fm = FileManager.default
        let projDir = tmpDir.appendingPathComponent("my-app", isDirectory: true)
        let nmDir = projDir.appendingPathComponent("node_modules", isDirectory: true)
        let nextDir = projDir.appendingPathComponent(".next", isDirectory: true)
        let srcDir = projDir.appendingPathComponent("src", isDirectory: true)
        let gitDir = projDir.appendingPathComponent(".git", isDirectory: true)

        for d in [nmDir, nextDir, srcDir, gitDir] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        try Data(repeating: 65, count: 8192).write(to: nmDir.appendingPathComponent("lib.bin"))
        try Data(repeating: 66, count: 4096).write(to: nextDir.appendingPathComponent("build.bin"))
        try "console.log('hi')".write(to: srcDir.appendingPathComponent("index.ts"), atomically: true, encoding: .utf8)

        let poolID = UUID()
        let project = IndexedProject(
            id: "art-1",
            name: "my-app",
            storagePoolID: poolID,
            storagePoolName: "Internal Mac",
            isExternal: false,
            physicalPath: projDir.path,
            workspaceProjectionPath: projDir.path,
            lastTouchedDate: Date().addingTimeInterval(-40 * 86_400)
        )

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let cleaner = ArtifactCleaner(logger: logger)
        let index = RepoIndexSnapshot(workspaceRoot: tmpDir.path, projects: [project])
        let config = ProDockConfig(workspaceRoot: tmpDir.path, staleThresholdDays: 30, storagePools: [StoragePoolStore.makeDefaultInternalPool()])

        let scanned = cleaner.scanArtifacts(index: index, config: config)
        #expect(scanned.count == 2)
        #expect(scanned.allSatisfy { $0.isProjectStale })

        guard let nmItem = scanned.first(where: { $0.artifactName == "node_modules" }) else {
            Issue.record("node_modules not scanned")
            return
        }

        let outcome = cleaner.cleanArtifacts(selectedIDs: [nmItem.id], from: scanned)
        #expect(outcome.deletedCount == 1)
        #expect(outcome.reclaimedBytes >= 8192)
        #expect(!fm.fileExists(atPath: nmDir.path))
        #expect(fm.fileExists(atPath: nextDir.path))
        #expect(fm.fileExists(atPath: srcDir.appendingPathComponent("index.ts").path))
        #expect(fm.fileExists(atPath: gitDir.path))

        let logs = logger.query(category: .storage, limit: 10)
        #expect(logs.contains(where: { $0.action == "clean_build_artifacts" && $0.metadata["reclaimed_bytes"] != nil }))
    }

    @Test("PackageStoreManager applies, verifies, and reverts per-volume configs without losing user settings")
    func packageStorePerVolumeApplyVerifyAndRevertRoundtrip() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-pkgstore-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fm = FileManager.default
        let poolMount = tmpDir.appendingPathComponent("TestSSD", isDirectory: true)
        let poolProjects = poolMount.appendingPathComponent("Code", isDirectory: true)
        try fm.createDirectory(at: poolProjects, withIntermediateDirectories: true)

        // Existing user setting in .npmrc must be preserved!
        let npmrcURL = poolProjects.appendingPathComponent(".npmrc")
        try "ignore-scripts=true\n".write(to: npmrcURL, atomically: true, encoding: .utf8)

        let pool = StoragePool(
            name: "TestSSD",
            kind: .directExternal,
            hostVolumeUUID: "TEST-UUID",
            targetVolumeUUID: "TEST-UUID",
            mountPoint: poolMount.path,
            projectsSubpath: "Code"
        )
        let config = ProDockConfig(workspaceRoot: tmpDir.path, storagePools: [pool])
        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let storeMgr = PackageStoreManager(
            logger: logger,
            homeDirectory: tmpDir,
            prodockDirectory: tmpDir.appendingPathComponent(".prodock")
        )

        for mgr in PackageManagerKind.allCases {
            let applyRes = storeMgr.applyPerVolumeStore(pool: pool, manager: mgr, config: config)
            #expect(applyRes.success)
            #expect(storeMgr.verifyPerVolumeStore(pool: pool, manager: mgr, config: config))
        }

        let npmrcAfterApply = try String(contentsOf: npmrcURL, encoding: .utf8)
        #expect(npmrcAfterApply.contains("ignore-scripts=true"))
        #expect(npmrcAfterApply.contains("cache="))
        #expect(npmrcAfterApply.contains("store-dir="))

        for mgr in PackageManagerKind.allCases {
            let revRes = storeMgr.revertPerVolumeStore(pool: pool, manager: mgr, config: config)
            #expect(revRes.success)
            #expect(!storeMgr.verifyPerVolumeStore(pool: pool, manager: mgr, config: config))
        }

        let npmrcAfterRevert = try String(contentsOf: npmrcURL, encoding: .utf8)
        #expect(npmrcAfterRevert.contains("ignore-scripts=true"))
        #expect(!npmrcAfterRevert.contains("prodock:begin"))
    }

    @Test("SSDLongevityAdvisor refuses compact while Backing Image is still mounted")
    func ssdLongevityCompactRefusesWhileMounted() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-compact-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let hostMP = tmpDir.appendingPathComponent("ExternalDrive", isDirectory: true)
        let imgDir = hostMP.appendingPathComponent("DevSSD.sparsebundle", isDirectory: true)
        try FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)

        var compactCalled = false
        let mockShell = MockShellRunner { exe, args in
            if exe == "/usr/bin/hdiutil" && args.first == "compact" {
                compactCalled = true
                return ShellResult(exitCode: 0, stdout: "", stderr: "")
            }
            return ShellResult(exitCode: 0, stdout: "", stderr: "")
        }

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let advisor = SSDLongevityAdvisor(shell: mockShell, logger: logger)
        let pool = StoragePool(
            name: "DevSSD",
            kind: .backingImage,
            hostVolumeUUID: "HOST-UUID",
            backingImageRelativePath: "DevSSD.sparsebundle",
            targetVolumeUUID: "TARGET-UUID",
            mountPoint: "/Volumes/DevSSD"
        )

        let mountedSnap = StoragePoolSnapshot(
            pool: pool,
            phase: .readyIdle,
            hostConnected: true,
            hostMountPoint: hostMP.path,
            targetMounted: true
        )
        let refusedOutcome = advisor.compactBackingImage(pool: pool, snapshot: mountedSnap)
        #expect(!refusedOutcome.success)
        #expect(!compactCalled)

        let detachedSnap = StoragePoolSnapshot(
            pool: pool,
            phase: .ejectedSafeToUnplug,
            hostConnected: true,
            hostMountPoint: hostMP.path,
            targetMounted: false
        )
        let okOutcome = advisor.compactBackingImage(pool: pool, snapshot: detachedSnap)
        #expect(okOutcome.success)
        #expect(compactCalled)
    }

    @Test("ArtifactCleaner skips enumerator fallback on timeout and reuses matching mtime cache")
    func artifactCleanerSkipsEnumeratorOnTimeoutAndReusesMtimeCache() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prodock-art-cache-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let repoURL = tmpDir.appendingPathComponent("demo-repo", isDirectory: true)
        let nmURL = repoURL.appendingPathComponent("node_modules", isDirectory: true)
        try FileManager.default.createDirectory(at: nmURL, withIntermediateDirectories: true)
        let bigFile = nmURL.appendingPathComponent("payload.bin")
        try Data(repeating: 0xAA, count: 8192).write(to: bigFile)

        let timeoutShell = MockShellRunner { _, _ in
            ShellResult(exitCode: 124, stdout: "", stderr: "", timedOut: true)
        }
        let timedOutMeasurement = ArtifactCleaner.measureDirectoryBytesWithStatus(
            at: nmURL,
            shell: timeoutShell,
            timeout: 1.0
        )
        #expect(timedOutMeasurement.timedOut)
        #expect(timedOutMeasurement.bytes == 0)

        var shellCalls = 0
        let countingShell = MockShellRunner { _, _ in
            shellCalls += 1
            return ShellResult(exitCode: 0, stdout: "128\t\(nmURL.path)\n", stderr: "")
        }

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let cleaner = ArtifactCleaner(logger: logger, shell: countingShell)
        let pool = StoragePool(
            name: "TestPool",
            kind: .internalPool,
            hostVolumeUUID: "TEST-HOST",
            targetVolumeUUID: "TEST-TARGET",
            mountPoint: tmpDir.path
        )
        let config = ProDockConfig(storagePools: [pool])
        let proj = IndexedProject(
            id: "demo-repo-id",
            name: "demo-repo",
            storagePoolID: pool.id,
            storagePoolName: pool.name,
            isExternal: false,
            physicalPath: repoURL.path,
            workspaceProjectionPath: repoURL.path
        )
        let index = RepoIndexSnapshot(workspaceRoot: tmpDir.path, projects: [proj])

        let firstScan = cleaner.scanArtifacts(index: index, config: config)
        #expect(firstScan.count == 1)
        #expect(firstScan.first?.sizeBytes == Int64(128 * 1024))
        #expect(firstScan.first?.measurementTimedOut == false)
        #expect(shellCalls == 1)

        let secondScan = cleaner.scanArtifacts(index: index, config: config, previousArtifacts: firstScan)
        #expect(secondScan.count == 1)
        #expect(secondScan.first?.sizeBytes == Int64(128 * 1024))
        #expect(shellCalls == 1)
    }

    @Test("Handoff between two agents respects Context Budget without copying raw sessions to repo")
    func handoffBetweenTwoAgentsRespectsContextBudgetWithoutCopyingRawSessions() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-handoff-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let repoURL = tmpDir.appendingPathComponent("sample-app", isDirectory: true)
        let adrURL = repoURL.appendingPathComponent("docs/adr", isDirectory: true)
        let claudeRoot = tmpDir.appendingPathComponent("claude-sessions", isDirectory: true)
        let sessionItem = claudeRoot.appendingPathComponent("-sample-app", isDirectory: true)
        try fm.createDirectory(at: adrURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: sessionItem, withIntermediateDirectories: true)

        let shell = ShellRunner.shared
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "init"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "config", "user.email", "test@prodock.local"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "config", "user.name", "ProDock Test"], timeout: 5.0)

        let largeAgentsText = "# sample-app\n" + String(repeating: "Aturan arsitektur inti dan standar coding proyek. ", count: 140)
        try largeAgentsText.write(to: repoURL.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        try "# Roadmap\n## Milestone 1\n- [ ] Selesaikan API autentikasi\n".write(
            to: repoURL.appendingPathComponent("ROADMAP.md"),
            atomically: true,
            encoding: .utf8
        )
        try "# Glossary\n".write(to: repoURL.appendingPathComponent("GLOSSARY.md"), atomically: true, encoding: .utf8)
        try "# ADR 0001\n".write(to: adrURL.appendingPathComponent("0001-core.md"), atomically: true, encoding: .utf8)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "add", "AGENTS.md", "ROADMAP.md", "GLOSSARY.md", "docs/adr/0001-core.md"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "commit", "-m", "init"], timeout: 5.0)

        // Raw agent session lives ONLY in private internal directory and contains a fake secret token
        try "Diskusi sesi sebelumnya sample-app ghp_SecretToken1234567890 untuk modul autentikasi."
            .write(to: sessionItem.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        let pool = StoragePool(name: "Internal", kind: .internalPool, hostVolumeUUID: "H", targetVolumeUUID: "T", mountPoint: tmpDir.path)
        let project = IndexedProject(
            id: "sample-id",
            name: "sample-app",
            storagePoolID: pool.id,
            storagePoolName: pool.name,
            isExternal: false,
            physicalPath: repoURL.path,
            workspaceProjectionPath: repoURL.path
        )

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let ctxMgr = ProjectContextManager(shell: shell, logger: logger)
        let sessIdxMgr = AgentSessionIndexer(
            indexURL: tmpDir.appendingPathComponent("session-index.json"),
            sessionRoots: [(.claudeCode, claudeRoot)],
            logger: logger
        )
        let sessSnap = sessIdxMgr.scanSessions(projects: [project])
        let resumeMgr = ResumePointManager(
            resumeDirectory: tmpDir.appendingPathComponent("resume"),
            contextManager: ctxMgr,
            sessionIndexer: sessIdxMgr,
            shell: shell,
            logger: logger
        )

        let saved = resumeMgr.saveAgentResumePoint(
            project: project,
            agentName: "Claude Code",
            completedSummary: "Endpoint login dasar selesai ditulis dengan token=rahasiaSuper123.",
            nextSteps: ["Tambahkan unit test refresh token"]
        )
        #expect(saved.source == .agentWritten)
        #expect(!saved.completedSummary.contains("rahasiaSuper123"))

        let tightBudget = ContextBudgetConfig(maxTier1Chars: 1600, maxTier2Chars: 800, maxTier3ExcerptChars: 600)
        let handoff = resumeMgr.buildHandoffBundle(
            project: project,
            query: "autentikasi",
            sessionIndex: sessSnap,
            budget: tightBudget
        )

        #expect(handoff.withinBudget)
        #expect(handoff.totalChars <= tightBudget.totalMaxChars)
        #expect(handoff.promptText.contains("Tier 1A"))
        #expect(handoff.promptText.contains("Tier 1B"))
        #expect(!handoff.promptText.contains("ghp_SecretToken1234567890"))
        #expect(!fm.fileExists(atPath: repoURL.appendingPathComponent("session-index.json").path))
        #expect(!fm.fileExists(atPath: repoURL.appendingPathComponent("transcript.jsonl").path))
        #expect(ctxMgr.verifyZeroTrackedResumeOrSessionFiles(repoPath: repoURL.path).isEmpty)
    }

    @Test("Deterministic fallback synthesizes valid ResumePoint after abrupt stop without LLM")
    func deterministicFallbackSynthesizesValidResumePointAfterAbruptStop() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-fallback-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let repoURL = tmpDir.appendingPathComponent("abrupt-repo", isDirectory: true)
        try fm.createDirectory(at: repoURL, withIntermediateDirectories: true)

        let shell = ShellRunner.shared
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "init"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "config", "user.email", "test@prodock.local"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "config", "user.name", "ProDock Test"], timeout: 5.0)

        try "# AGENTS\n".write(to: repoURL.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        try """
        ## Milestone 2 — Core Engine
        - [x] Setup database
        - [ ] Implementasi migrasi skema otomatis
        - [ ] Uji performa query
        """.write(to: repoURL.appendingPathComponent("ROADMAP.md"), atomically: true, encoding: .utf8)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "add", "AGENTS.md", "ROADMAP.md"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "commit", "-m", "feat: bootstrap core engine"], timeout: 5.0)

        // Create hidden checkpoint ref pointing to HEAD without touching branch history
        let shaRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "rev-parse", "HEAD"], timeout: 4.0)
        let headSHA = shaRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "update-ref", "refs/prodock/checkpoints/ckpt-1", headSHA], timeout: 4.0)

        // Modify tracked file without committing (simulating abrupt stop mid-turn)
        try "# AGENTS\nPerubahan belum selesai.\n".write(to: repoURL.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)

        let pool = StoragePool(name: "Internal", kind: .internalPool, hostVolumeUUID: "H", targetVolumeUUID: "T", mountPoint: tmpDir.path)
        let project = IndexedProject(
            id: "abrupt-id",
            name: "abrupt-repo",
            storagePoolID: pool.id,
            storagePoolName: pool.name,
            isExternal: false,
            physicalPath: repoURL.path,
            workspaceProjectionPath: repoURL.path
        )

        let sessionTail = AgentSessionRecord(
            id: "codex::last",
            agentKind: .codex,
            title: "abrupt-repo migration",
            inferredProjectName: "abrupt-repo",
            originalPath: tmpDir.appendingPathComponent("codex-tail.jsonl").path,
            sizeBytes: 2048,
            modifiedAt: Date(),
            keywords: ["migrasi", "skema"],
            previewExcerpt: "Sedang menulis skrip migrasi skema database ketika koneksi terputus."
        )

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let ctxMgr = ProjectContextManager(shell: shell, logger: logger)
        let sessMgr = AgentSessionIndexer(indexURL: tmpDir.appendingPathComponent("sess.json"), sessionRoots: [], logger: logger)
        let resumeMgr = ResumePointManager(
            resumeDirectory: tmpDir.appendingPathComponent("resume"),
            contextManager: ctxMgr,
            sessionIndexer: sessMgr,
            shell: shell,
            logger: logger
        )

        // No agent-written ResumePoint exists; handoff triggers deterministic fallback
        let rp = resumeMgr.buildDeterministicFallback(project: project, recentSessions: [sessionTail])
        #expect(rp.source == .deterministicFallback)
        #expect(rp.headSHA == headSHA)
        #expect(rp.dirtyFiles.contains(where: { $0.contains("AGENTS.md") }))
        #expect(rp.activeMilestoneTitle == "Milestone 2 — Core Engine")
        #expect(rp.activeReleaseCriteria.contains("Implementasi migrasi skema otomatis"))
        #expect(rp.lastCheckpointRef == "refs/prodock/checkpoints/ckpt-1")
        #expect(rp.lastSessionTailSummary?.contains("migrasi skema database") == true)
        #expect(!rp.nextSteps.isEmpty)
        #expect(fm.fileExists(atPath: rp.mirrorFilePath))
    }

    @Test("Session Archive reclaims internal space and remains searchable offline")
    func sessionArchiveReclaimsInternalSpaceAndRemainsSearchableOffline() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-sess-arch-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let internalRoot = tmpDir.appendingPathComponent("internal-brain", isDirectory: true)
        let extPoolDir = tmpDir.appendingPathComponent("ExternalSSD", isDirectory: true)
        let oldSessionDir = internalRoot.appendingPathComponent("session-old-xyz", isDirectory: true)
        let freshSessionDir = internalRoot.appendingPathComponent("session-fresh-abc", isDirectory: true)
        try fm.createDirectory(at: oldSessionDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: freshSessionDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: extPoolDir, withIntermediateDirectories: true)

        let payload = Data(repeating: 0x42, count: 65_536)
        try payload.write(to: oldSessionDir.appendingPathComponent("blob.bin"))
        try "Implementasi homography corner pin projection mapping StageEngine pada stage utama."
            .write(to: oldSessionDir.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)
        try "Sesi aktif hari ini untuk refactor sidebar."
            .write(to: freshSessionDir.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)

        let oldDate = Date().addingTimeInterval(-45 * 86_400)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: oldSessionDir.path)

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let indexURL = tmpDir.appendingPathComponent("session-index.json")
        let indexer = AgentSessionIndexer(
            indexURL: indexURL,
            sessionRoots: [(.antigravity, internalRoot)],
            logger: logger
        )

        let extPool = StoragePool(name: "ExtSSD", kind: .directExternal, hostVolumeUUID: "EH", targetVolumeUUID: "ET", mountPoint: extPoolDir.path)
        let scanned = indexer.scanSessions(projects: [])
        #expect(scanned.sessions.count == 2)
        let archivable = scanned.archivableSessions(olderThanDays: 30)
        #expect(archivable.count == 1)
        #expect(URL(fileURLWithPath: archivable.first?.originalPath ?? "").lastPathComponent == "session-old-xyz")

        let (afterArchive, outcome) = indexer.archiveSessions(
            sessionIDs: Set(archivable.map(\.id)),
            from: scanned,
            targetPool: extPool
        )
        #expect(outcome.archivedCount == 1)
        #expect(outcome.reclaimedInternalBytes >= 65_536)
        #expect(!fm.fileExists(atPath: oldSessionDir.path))
        #expect(fm.fileExists(atPath: freshSessionDir.path))
        #expect(afterArchive.activeInternalBytes < scanned.activeInternalBytes)

        // Simulate external SSD unplugged/offline by removing external mount dir; offline index search must still hit!
        try fm.removeItem(at: extPoolDir)
        let offlineLoaded = indexer.loadIndex()
        let hits = indexer.search(query: "homography", in: offlineLoaded, includeArchived: true)
        #expect(hits.count == 1)
        #expect(hits.first?.isArchived == true)
        #expect(hits.first?.matchedSnippet.contains("StageEngine") == true)
    }

    @Test("ProjectContextManager enforces single entrypoint and keeps zero tracked Resume/Session files")
    func projectContextAuditAndGitExcludeKeepZeroResumeOrSessionFilesTracked() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-ctx-audit-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let repoURL = tmpDir.appendingPathComponent("clean-repo", isDirectory: true)
        try fm.createDirectory(at: repoURL, withIntermediateDirectories: true)

        let shell = ShellRunner.shared
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "init"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "config", "user.email", "test@prodock.local"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "config", "user.name", "ProDock Test"], timeout: 5.0)

        let longDuplicateRules = String(repeating: "Duplikasi aturan panjang di CLAUDE.md tanpa pointer.\n", count: 25)
        try longDuplicateRules.write(to: repoURL.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)

        let pool = StoragePool(name: "Internal", kind: .internalPool, hostVolumeUUID: "H", targetVolumeUUID: "T", mountPoint: tmpDir.path)
        let project = IndexedProject(
            id: "clean-id",
            name: "clean-repo",
            storagePoolID: pool.id,
            storagePoolName: pool.name,
            isExternal: false,
            physicalPath: repoURL.path,
            workspaceProjectionPath: repoURL.path
        )

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let ctxMgr = ProjectContextManager(shell: shell, logger: logger)

        let initialAudit = ctxMgr.auditProject(project: project)
        #expect(initialAudit.health == .missingEntrypoint)
        #expect(!initialAudit.claudePointsToAgents)

        let initOutcome = ctxMgr.ensureSingleEntrypoint(project: project, createMissingPointers: true)
        #expect(initOutcome.success)
        #expect(fm.fileExists(atPath: repoURL.appendingPathComponent("AGENTS.md").path))
        #expect(fm.fileExists(atPath: repoURL.appendingPathComponent("GEMINI.md").path))

        // Writing local resume mirror under .prodock/ must remain completely ignored by git status
        let prodockDir = repoURL.appendingPathComponent(".prodock", isDirectory: true)
        try fm.createDirectory(at: prodockDir, withIntermediateDirectories: true)
        try "# Local Resume Mirror".write(to: prodockDir.appendingPathComponent("resume-point.md"), atomically: true, encoding: .utf8)

        let trackedAfter = ctxMgr.verifyZeroTrackedResumeOrSessionFiles(repoPath: repoURL.path)
        #expect(trackedAfter.isEmpty)

        // Replace CLAUDE.md with short pointer -> health becomes .healthy
        try "Baca dan ikuti [AGENTS.md](AGENTS.md).".write(to: repoURL.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        let finalAudit = ctxMgr.auditProject(project: project)
        #expect(finalAudit.health == .healthy)
        #expect(finalAudit.claudePointsToAgents)
        #expect(finalAudit.geminiPointsToAgents)
        #expect(finalAudit.trackedForbiddenFiles.isEmpty)
    }

    @Test("Claude Stop hook install and uninstall preserves existing settings")
    func claudeStopHookInstallAndUninstallPreservesExistingSettings() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-hook-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let settingsURL = tmpDir.appendingPathComponent("settings.json")
        let initialJSON = """
        {
          "env": {
            "API_TIMEOUT_MS": "600000"
          },
          "hooks": {
            "PostToolUse": [
              {
                "matcher": "Edit"
              }
            ]
          },
          "modelSettings": {
            "custom": true
          }
        }
        """
        try initialJSON.write(to: settingsURL, atomically: true, encoding: .utf8)

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let resumeMgr = ResumePointManager(resumeDirectory: tmpDir.appendingPathComponent("resume"), logger: logger)

        #expect(!resumeMgr.isClaudeStopHookInstalled(settingsURL: settingsURL))
        let installRes = resumeMgr.installClaudeStopHook(settingsURL: settingsURL, prodockBinaryPath: "/usr/local/bin/prodock")
        #expect(installRes.success)
        #expect(resumeMgr.isClaudeStopHookInstalled(settingsURL: settingsURL))

        let afterInstall = try String(contentsOf: settingsURL, encoding: .utf8)
        #expect(afterInstall.contains("API_TIMEOUT_MS"))
        #expect(afterInstall.contains("PostToolUse"))
        #expect(afterInstall.contains("context hook-stop"))

        let uninstallRes = resumeMgr.uninstallClaudeStopHook(settingsURL: settingsURL)
        #expect(uninstallRes.success)
        #expect(!resumeMgr.isClaudeStopHookInstalled(settingsURL: settingsURL))

        let afterUninstall = try String(contentsOf: settingsURL, encoding: .utf8)
        #expect(afterUninstall.contains("API_TIMEOUT_MS"))
        #expect(afterUninstall.contains("PostToolUse"))
    }

    @Test("SessionArchive prevents overwrite, verifies exact tree, and restores safely")
    func sessionArchivePreventsOverwriteVerifiesExactTreeAndSupportsRestore() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-sess-restore-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let root = tmpDir.appendingPathComponent("brain", isDirectory: true)
        let poolDir = tmpDir.appendingPathComponent("ExtSSD", isDirectory: true)
        let sessDir = root.appendingPathComponent("conv-restore-1", isDirectory: true)
        try fm.createDirectory(at: sessDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: poolDir, withIntermediateDirectories: true)
        try "catatan sesi lengkap".write(to: sessDir.appendingPathComponent("notes.md"), atomically: true, encoding: .utf8)

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let indexer = AgentSessionIndexer(
            indexURL: tmpDir.appendingPathComponent("session-index.json"),
            sessionRoots: [(.antigravity, root)],
            logger: logger
        )
        let extPool = StoragePool(name: "ExtSSD", kind: .directExternal, hostVolumeUUID: "H", targetVolumeUUID: "T", mountPoint: poolDir.path)

        let scanned = indexer.scanSessions(projects: [])
        guard let rec = scanned.sessions.first else {
            Issue.record("No session found")
            return
        }

        // Pre-create collision file/folder at archive destination to verify no-overwrite guard
        let sanitizedID = rec.id.replacingOccurrences(of: ":", with: "_").replacingOccurrences(of: "/", with: "_")
        let collisionDir = poolDir
            .appendingPathComponent(".prodock-session-archive/\(rec.agentKind.rawValue)/\(sanitizedID)__conv-restore-1", isDirectory: true)
        try fm.createDirectory(at: collisionDir, withIntermediateDirectories: true)
        try "existing-data".write(to: collisionDir.appendingPathComponent("keep.txt"), atomically: true, encoding: .utf8)

        let (_, blockedOutcome) = indexer.archiveSessions(sessionIDs: [rec.id], from: scanned, targetPool: extPool)
        #expect(blockedOutcome.archivedCount == 0)
        #expect(blockedOutcome.skippedCount == 1)
        #expect(fm.fileExists(atPath: collisionDir.appendingPathComponent("keep.txt").path))
        #expect(fm.fileExists(atPath: rec.originalPath))

        // Remove collision and test full archive -> restore roundtrip
        try fm.removeItem(at: collisionDir)
        let (archivedSnap, okOutcome) = indexer.archiveSessions(sessionIDs: [rec.id], from: scanned, targetPool: extPool)
        #expect(okOutcome.archivedCount == 1)
        #expect(!fm.fileExists(atPath: rec.originalPath))

        let (restoredSnap, restoreOutcome) = indexer.restoreSession(sessionID: rec.id, from: archivedSnap)
        #expect(restoreOutcome.success)
        #expect(fm.fileExists(atPath: rec.originalPath))
        #expect(restoredSnap.sessions.first(where: { $0.id == rec.id })?.isArchived == false)
    }

    @Test("RepoIndexer.moveProject refuses same pool and linked worktrees")
    func moveProjectRefusesSamePoolAndLinkedWorktrees() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-move-guard-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let pool = StoragePool(name: "PoolA", kind: .internalPool, hostVolumeUUID: "H", targetVolumeUUID: "T", mountPoint: tmpDir.path)
        let poolB = StoragePool(name: "PoolB", kind: .directExternal, hostVolumeUUID: "H2", targetVolumeUUID: "T2", mountPoint: tmpDir.appendingPathComponent("PoolB").path)
        let repoPath = tmpDir.appendingPathComponent("demo-wt", isDirectory: true)
        try fm.createDirectory(at: repoPath, withIntermediateDirectories: true)

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let indexer = RepoIndexer(store: RepoIndexStore(baseDirectory: tmpDir.appendingPathComponent(".prodock"), logger: logger), logger: logger)
        let wt1 = ProjectWorktree(path: repoPath.path, branch: "main", headSHA: "abc", isDetached: false)
        let wt2 = ProjectWorktree(path: repoPath.path + "-wt2", branch: "feat", headSHA: "def", isDetached: false)
        let proj = IndexedProject(
            id: "mv-1",
            name: "demo-wt",
            storagePoolID: pool.id,
            storagePoolName: pool.name,
            isExternal: false,
            physicalPath: repoPath.path,
            workspaceProjectionPath: repoPath.path,
            worktrees: [wt1, wt2]
        )
        let config = ProDockConfig(workspaceRoot: tmpDir.path, storagePools: [pool, poolB])

        let sameOutcome = indexer.moveProject(project: proj, toPool: pool, config: config)
        #expect(!sameOutcome.success)

        let wtOutcome = indexer.moveProject(project: proj, toPool: poolB, config: config)
        #expect(!wtOutcome.success)
        #expect(wtOutcome.message.contains("worktree"))
    }

    @Test("ResumePoint works inside linked Git worktree via --git-common-dir without tracking mirror")
    func resumePointWorktreeUsesCommonGitDirAndSkipsUnignoredMirror() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-wt-resume-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let mainRepo = tmpDir.appendingPathComponent("main-repo", isDirectory: true)
        let wtRepo = tmpDir.appendingPathComponent("wt-feat", isDirectory: true)
        try fm.createDirectory(at: mainRepo, withIntermediateDirectories: true)

        let shell = ShellRunner.shared
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", mainRepo.path, "init"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", mainRepo.path, "config", "user.email", "test@prodock.local"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", mainRepo.path, "config", "user.name", "ProDock Test"], timeout: 5.0)
        try "# Main\n".write(to: mainRepo.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", mainRepo.path, "add", "AGENTS.md"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", mainRepo.path, "commit", "-m", "init"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", mainRepo.path, "worktree", "add", "-b", "feat/x", wtRepo.path], timeout: 5.0)

        let pool = StoragePool(name: "Internal", kind: .internalPool, hostVolumeUUID: "H", targetVolumeUUID: "T", mountPoint: tmpDir.path)
        let wtProject = IndexedProject(
            id: "wt-id",
            name: "wt-feat",
            storagePoolID: pool.id,
            storagePoolName: pool.name,
            isExternal: false,
            physicalPath: wtRepo.path,
            workspaceProjectionPath: wtRepo.path
        )

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let ctxMgr = ProjectContextManager(shell: shell, logger: logger)
        let sessMgr = AgentSessionIndexer(indexURL: tmpDir.appendingPathComponent("sess.json"), sessionRoots: [], logger: logger)
        let resumeMgr = ResumePointManager(
            resumeDirectory: tmpDir.appendingPathComponent("resume"),
            contextManager: ctxMgr,
            sessionIndexer: sessMgr,
            shell: shell,
            logger: logger
        )

        let rp = resumeMgr.saveAgentResumePoint(
            project: wtProject,
            agentName: "Codex",
            completedSummary: "Worktree commit siap.",
            nextSteps: ["Merge branch"]
        )
        #expect(fm.fileExists(atPath: rp.mirrorFilePath))
        #expect(ctxMgr.verifyZeroTrackedResumeOrSessionFiles(repoPath: wtRepo.path).isEmpty)
        #expect(fm.fileExists(atPath: mainRepo.appendingPathComponent(".git/info/exclude").path))

        // Non-git folder must NOT have .prodock/resume-point.md mirror written blindly
        let nonGit = tmpDir.appendingPathComponent("non-git", isDirectory: true)
        try fm.createDirectory(at: nonGit, withIntermediateDirectories: true)
        let nonGitProj = IndexedProject(
            id: "nongit",
            name: "non-git",
            storagePoolID: pool.id,
            storagePoolName: pool.name,
            isExternal: false,
            physicalPath: nonGit.path,
            workspaceProjectionPath: nonGit.path
        )
        let nonGitRP = resumeMgr.saveAgentResumePoint(project: nonGitProj, agentName: "Agent", completedSummary: "Local only", nextSteps: [])
        #expect(!fm.fileExists(atPath: nonGitRP.mirrorFilePath))
    }

    @Test("Claude Stop hook refuses corrupt JSON without wiping and writes backup before updating")
    func claudeStopHookRefusesCorruptJSONAndCreatesBackup() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-corrupt-json-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let settingsURL = tmpDir.appendingPathComponent("settings.json")
        let corruptText = "{ invalid json !!"
        try corruptText.write(to: settingsURL, atomically: true, encoding: .utf8)

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let resumeMgr = ResumePointManager(resumeDirectory: tmpDir.appendingPathComponent("resume"), logger: logger)

        let corruptOutcome = resumeMgr.installClaudeStopHook(settingsURL: settingsURL, prodockBinaryPath: "/usr/local/bin/prodock")
        #expect(!corruptOutcome.success)
        #expect((try String(contentsOf: settingsURL, encoding: .utf8)) == corruptText)

        // Valid settings -> creates .prodock-bak before atomic write
        let validText = #"{"env":{"FOO":"bar"}}"#
        try validText.write(to: settingsURL, atomically: true, encoding: .utf8)
        let okOutcome = resumeMgr.installClaudeStopHook(settingsURL: settingsURL, prodockBinaryPath: "/usr/local/bin/prodock")
        #expect(okOutcome.success)
        #expect(fm.fileExists(atPath: settingsURL.path + ".prodock-bak"))
    }

    @Test("Registry manifest writes cleanly and AgentScratchRadar scans & adopts without overwrite")
    func registryManifestAndAgentScratchRadarScanAndAdoptCleanly() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-reg-scratch-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let scratchRoot = tmpDir.appendingPathComponent("agent-scratch", isDirectory: true)
        let protoDir = scratchRoot.appendingPathComponent("cool-proto", isDirectory: true)
        let poolDir = tmpDir.appendingPathComponent("DevSSD", isDirectory: true)
        let poolCode = poolDir.appendingPathComponent("Code", isDirectory: true)
        try fm.createDirectory(at: protoDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: poolCode, withIntermediateDirectories: true)
        try "print(\"hello prodock\")\n".write(to: protoDir.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let storeBase = tmpDir.appendingPathComponent(".prodock", isDirectory: true)
        let repoStore = RepoIndexStore(baseDirectory: storeBase, logger: logger)
        let pool = StoragePool(name: "DevSSD", kind: .directExternal, hostVolumeUUID: "H", targetVolumeUUID: "T", mountPoint: poolDir.path)
        let config = ProDockConfig(workspaceRoot: tmpDir.path, storagePools: [pool], projectionMode: .registryOnly)

        let auditor = AgentScratchAuditor(scratchRoots: [("Antigravity Scratch", scratchRoot)], logger: logger)
        let scanSnap = auditor.scanScratch(config: config)
        #expect(scanSnap.items.count == 1)
        #expect(scanSnap.items.first?.name == "cool-proto")
        #expect(scanSnap.items.first?.isGitRepo == false)

        guard let item = scanSnap.items.first else { return }
        let adoptRes = auditor.adoptScratchItem(item: item, toPool: pool, config: config, initGit: true, removeOriginal: false)
        #expect(adoptRes.success)
        let adoptedRepo = poolCode.appendingPathComponent("cool-proto", isDirectory: true)
        #expect(fm.fileExists(atPath: adoptedRepo.appendingPathComponent("main.swift").path))
        #expect(fm.fileExists(atPath: adoptedRepo.appendingPathComponent(".git").path))

        // Verify Registry Manifest generated alongside RepoIndex
        let proj = IndexedProject(
            id: "reg-1",
            name: "cool-proto",
            storagePoolID: pool.id,
            storagePoolName: pool.name,
            isExternal: true,
            physicalPath: adoptedRepo.path,
            workspaceProjectionPath: tmpDir.appendingPathComponent("cool-proto").path
        )
        repoStore.save(RepoIndexSnapshot(workspaceRoot: tmpDir.path, projects: [proj]), projectionMode: .registryOnly)
        #expect(fm.fileExists(atPath: repoStore.registryFileURL.path))
        let regData = try Data(contentsOf: repoStore.registryFileURL)
        let regDec = JSONDecoder()
        regDec.dateDecodingStrategy = .iso8601
        let manifest = try regDec.decode(ProjectRegistryManifest.self, from: regData)
        #expect(manifest.projectionMode == .registryOnly)
        #expect(manifest.projects.first?.physicalPath == adoptedRepo.path)
    }
}
