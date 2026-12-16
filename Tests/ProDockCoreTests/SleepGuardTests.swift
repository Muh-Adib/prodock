import Foundation
import Testing
@testable import ProDockCore

private final class MockSignalSender: SignalSending, @unchecked Sendable {
    var sentSignals: [(pid: Int32, signal: Int32)] = []

    @discardableResult
    func send(signal: Int32, to pid: Int32) -> Bool {
        sentSignals.append((pid, signal))
        return true
    }
}

private final class SleepGuardMockShell: ShellRunning, @unchecked Sendable {
    var handler: (String, [String]) -> ShellResult

    init(handler: @escaping (String, [String]) -> ShellResult) {
        self.handler = handler
    }

    func run(executable: String, arguments: [String], timeout: TimeInterval) -> ShellResult {
        handler(executable, arguments)
    }
}

@Suite("ProDockCore Milestone 5 Sleep Guard & Checkpoint Tests")
struct SleepGuardTests {

    @Test("Hidden Git Checkpoint preserves git status, real index, and branch history 100%")
    func hiddenCheckpointPreservesGitStatusAndBranchHistory() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-ckpt-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let repoURL = tmpDir.appendingPathComponent("ckpt-repo", isDirectory: true)
        try fm.createDirectory(at: repoURL, withIntermediateDirectories: true)

        let shell = ShellRunner.shared
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "init", "-b", "main"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "config", "user.email", "test@prodock.local"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "config", "user.name", "ProDock Test"], timeout: 5.0)

        try "v1\n".write(to: repoURL.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "add", "main.swift"], timeout: 5.0)
        _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "commit", "-m", "initial"], timeout: 5.0)

        let headBefore = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "rev-parse", "HEAD"], timeout: 5.0).stdout
        let logBefore = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "log", "--oneline"], timeout: 5.0).stdout

        // Make tracked modification + untracked file (both dirty in working tree)
        try "v2 uncommitted\n".write(to: repoURL.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)
        try "untracked draft\n".write(to: repoURL.appendingPathComponent("draft.txt"), atomically: true, encoding: .utf8)
        let statusBefore = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "status", "--porcelain"], timeout: 5.0).stdout

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let mgr = CheckpointManager(shell: shell, logger: logger)
        let proj = IndexedProject(
            id: "ckpt-1", name: "ckpt-repo", storagePoolID: UUID(), storagePoolName: "DevSSD",
            isExternal: false, physicalPath: repoURL.path, workspaceProjectionPath: repoURL.path
        )

        let rec = mgr.createHiddenCheckpoint(project: proj, reason: "sleep-guard")
        #expect(rec != nil)
        #expect(rec?.refName.hasPrefix("refs/prodock/checkpoints/") == true)
        #expect(rec?.dirtyFileCount == 2)

        // Working tree status, staged index, HEAD, and branch log must remain 100% unchanged
        let headAfter = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "rev-parse", "HEAD"], timeout: 5.0).stdout
        let logAfter = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "log", "--oneline"], timeout: 5.0).stdout
        let statusAfter = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "status", "--porcelain"], timeout: 5.0).stdout
        let diffCached = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "diff", "--cached", "--name-only"], timeout: 5.0).stdout

        #expect(headBefore == headAfter)
        #expect(logBefore == logAfter)
        #expect(statusBefore == statusAfter)
        #expect(diffCached.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        // Checkpoint tree itself must actually contain both modified main.swift and draft.txt
        if let sha = rec?.commitSHA {
            let treeFiles = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoURL.path, "ls-tree", "-r", "--name-only", sha], timeout: 5.0).stdout
            #expect(treeFiles.contains("main.swift"))
            #expect(treeFiles.contains("draft.txt"))
        }
    }

    @Test("Sleep Guard Holder Suspension targets CLI processes only and never sends SIGSTOP to GUI IDEs or Finder")
    func sleepGuardNeverSuspendsGUIAppsOnlyCLIProcesses() {
        let sender = MockSignalSender()
        let inspector = ProcessInspector()

        let holders: [ActiveHolder] = [
            ActiveHolder(pid: 1001, command: "claude", fullCommand: "/usr/local/bin/claude --resume", samplePath: "/Volumes/DevSSD/Code/app", inferredProject: "app", category: .agentOrCoding, onHostVolume: false, isSafeToTerminate: true),
            ActiveHolder(pid: 1002, command: "bun", fullCommand: "bun run dev", samplePath: "/Volumes/DevSSD/Code/app", inferredProject: "app", category: .agentOrCoding, onHostVolume: false, isSafeToTerminate: true),
            ActiveHolder(pid: 2001, command: "Cursor", fullCommand: "/Applications/Cursor.app/Contents/MacOS/Cursor", samplePath: "/Volumes/DevSSD/Code/app", inferredProject: "app", category: .agentOrCoding, onHostVolume: false, isSafeToTerminate: true),
            ActiveHolder(pid: 2002, command: "Xcode", fullCommand: "/Applications/Xcode.app/Contents/MacOS/Xcode", samplePath: "/Volumes/DevSSD/Code/app", inferredProject: "app", category: .agentOrCoding, onHostVolume: false, isSafeToTerminate: true),
            ActiveHolder(pid: 2003, command: "Finder", fullCommand: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", samplePath: "/Volumes/DevSSD", inferredProject: nil, category: .systemOrUtility, onHostVolume: false, isSafeToTerminate: false)
        ]

        let result = inspector.suspendCLIProcesses(holders: holders, signalSender: sender)
        #expect(result.suspended == [1001, 1002])
        #expect(result.skippedGUI == [2001, 2002, 2003])
        #expect(sender.sentSignals.count == 2)
        #expect(sender.sentSignals.allSatisfy { $0.signal == SIGSTOP && ($0.pid == 1001 || $0.pid == 1002) })
        #expect(!sender.sentSignals.contains(where: { $0.pid >= 2000 }))
    }

    @Test("Sleep Guard Path 1 (stay connected) resumes suspended CLI processes automatically on wake")
    func sleepGuardPath1StayConnectedResumesSuspendedCLIAutomatically() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-sg1-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let mountDir = tmpDir.appendingPathComponent("DevSSD", isDirectory: true)
        try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let pool = StoragePool(name: "DevSSD", kind: .directExternal, hostVolumeUUID: "H1", targetVolumeUUID: "T1", mountPoint: mountDir.path)
        let cliHolder = ActiveHolder(pid: 3101, command: "node", fullCommand: "node server.js", samplePath: mountDir.path, inferredProject: "web", category: .agentOrCoding, onHostVolume: false, isSafeToTerminate: true)
        let guiHolder = ActiveHolder(pid: 3102, command: "Code", fullCommand: "/Applications/Visual Studio Code.app/Contents/MacOS/Electron", samplePath: mountDir.path, inferredProject: "web", category: .agentOrCoding, onHostVolume: false, isSafeToTerminate: true)

        let snap = StoragePoolSnapshot(
            pool: pool, phase: .readyBusy, hostConnected: true, hostMountPoint: mountDir.path,
            targetMounted: true, targetDevice: "/dev/disk8s1", activeHolders: [cliHolder, guiHolder]
        )

        let store = StoragePoolStore(baseDirectory: tmpDir.appendingPathComponent(".prodock"), logger: logger)
        let mockShell = SleepGuardMockShell { _, _ in ShellResult(exitCode: 0, stdout: "", stderr: "") }
        let storageMgr = StoragePoolManager(store: store, diskInspector: DiskInspector(shell: mockShell), processInspector: ProcessInspector(shell: mockShell), shell: mockShell, logger: logger)
        let sender = MockSignalSender()
        let sg = SleepGuardManager(
            stateFileURL: tmpDir.appendingPathComponent("sg.json"),
            storageManager: storageMgr,
            signalSender: sender,
            logger: logger
        )

        let preStates = sg.prepareForSleep(pools: [pool], projects: [], snapshots: [snap])
        #expect(preStates.first?.phase == .suspendedDuringSleep)
        #expect(preStates.first?.suspendedPIDs == [3101])
        #expect(preStates.first?.skippedGUIPIDs == [3102])
        #expect(sender.sentSignals.contains(where: { $0.pid == 3101 && $0.signal == SIGSTOP }))

        let wakeStates = sg.handleWake(snapshots: [snap], detachObservedDuringSleep: [])
        #expect(wakeStates.first?.phase == .resumedClean)
        #expect(wakeStates.first?.recoveryPath == .path1StayConnected)
        #expect(sender.sentSignals.contains(where: { $0.pid == 3101 && $0.signal == SIGCONT }))
    }

    @Test("Sleep Guard Path 2 (reconnect before wake) flags stale PIDs without SIGCONT and enters Checkpoint recovery")
    func sleepGuardPath2ReconnectBeforeWakeFlagsStaleHoldersAndPreparesRecovery() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-sg2-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let mountDir = tmpDir.appendingPathComponent("DevSSD", isDirectory: true)
        try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let pool = StoragePool(name: "DevSSD", kind: .directExternal, hostVolumeUUID: "H2", targetVolumeUUID: "T2", mountPoint: mountDir.path)
        let cliHolder = ActiveHolder(pid: 4101, command: "bun", fullCommand: "bun dev", samplePath: mountDir.path, inferredProject: "api", category: .agentOrCoding, onHostVolume: false, isSafeToTerminate: true)

        let preSnap = StoragePoolSnapshot(pool: pool, phase: .readyBusy, hostConnected: true, hostMountPoint: mountDir.path, targetMounted: true, targetDevice: "/dev/disk8s1", activeHolders: [cliHolder])
        // Device identifier changed after unplug & replug while lid remained closed
        let wakeSnap = StoragePoolSnapshot(pool: pool, phase: .readyIdle, hostConnected: true, hostMountPoint: mountDir.path, targetMounted: true, targetDevice: "/dev/disk10s1", activeHolders: [])

        let store = StoragePoolStore(baseDirectory: tmpDir.appendingPathComponent(".prodock"), logger: logger)
        let mockShell = SleepGuardMockShell { _, _ in ShellResult(exitCode: 0, stdout: "", stderr: "") }
        let storageMgr = StoragePoolManager(store: store, diskInspector: DiskInspector(shell: mockShell), processInspector: ProcessInspector(shell: mockShell), shell: mockShell, logger: logger)
        let sender = MockSignalSender()
        let sg = SleepGuardManager(stateFileURL: tmpDir.appendingPathComponent("sg.json"), storageManager: storageMgr, signalSender: sender, logger: logger)

        _ = sg.prepareForSleep(pools: [pool], projects: [], snapshots: [preSnap])
        sender.sentSignals.removeAll()

        let wakeStates = sg.handleWake(snapshots: [wakeSnap], detachObservedDuringSleep: [pool.id])
        #expect(wakeStates.first?.phase == .recoveredAfterReconnectBeforeWake)
        #expect(wakeStates.first?.recoveryPath == .path2ReconnectBeforeWake)
        #expect(wakeStates.first?.stalePIDs == [4101])
        // Stale CLI process holding dead mount must NOT be resumed blindly!
        #expect(!sender.sentSignals.contains(where: { $0.pid == 4101 && $0.signal == SIGCONT }))
    }

    @Test("Sleep Guard Path 3 (reconnect after wake) guards empty path on wake then enables 1-click recovery on replug")
    func sleepGuardPath3ReconnectAfterWakeGuardsEmptyPathThenOffersOneClickRecovery() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("prodock-sg3-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let mountDir = tmpDir.appendingPathComponent("DevSSD", isDirectory: true)
        try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)

        let logger = DebugLogger(logsDirectory: tmpDir.appendingPathComponent("logs"))
        let pool = StoragePool(name: "DevSSD", kind: .directExternal, hostVolumeUUID: "H3", targetVolumeUUID: "T3", mountPoint: mountDir.path)
        let cliHolder = ActiveHolder(pid: 5101, command: "claude", fullCommand: "claude", samplePath: mountDir.path, inferredProject: "core", category: .agentOrCoding, onHostVolume: false, isSafeToTerminate: true)

        let preSnap = StoragePoolSnapshot(pool: pool, phase: .readyBusy, hostConnected: true, hostMountPoint: mountDir.path, targetMounted: true, targetDevice: "/dev/disk8s1", activeHolders: [cliHolder])
        let wakeMissingSnap = StoragePoolSnapshot(pool: pool, phase: .disconnected, hostConnected: false, hostMountPoint: nil, targetMounted: false, targetDevice: nil, activeHolders: [])
        let repluggedSnap = StoragePoolSnapshot(pool: pool, phase: .readyIdle, hostConnected: true, hostMountPoint: mountDir.path, targetMounted: true, targetDevice: "/dev/disk11s1", activeHolders: [])

        let store = StoragePoolStore(baseDirectory: tmpDir.appendingPathComponent(".prodock"), logger: logger)
        let mockShell = SleepGuardMockShell { _, _ in ShellResult(exitCode: 0, stdout: "", stderr: "") }
        let storageMgr = StoragePoolManager(store: store, diskInspector: DiskInspector(shell: mockShell), processInspector: ProcessInspector(shell: mockShell), shell: mockShell, logger: logger)
        let sender = MockSignalSender()
        let sg = SleepGuardManager(stateFileURL: tmpDir.appendingPathComponent("sg.json"), storageManager: storageMgr, signalSender: sender, logger: logger)

        _ = sg.prepareForSleep(pools: [pool], projects: [], snapshots: [preSnap])

        // 1. User opens lid with SSD unplugged -> Path 3 empty-path freeze activated
        let wakeStates = sg.handleWake(snapshots: [wakeMissingSnap], detachObservedDuringSleep: [pool.id])
        #expect(wakeStates.first?.phase == .awaitingReconnectAfterWake)
        #expect(wakeStates.first?.recoveryPath == .path3ReconnectAfterWake)

        // 2. User plugs SSD back in after wake -> volume verified, freeze lifted, 1-click recovery offered
        let reconnected = sg.handlePoolReconnectedAfterWake(pool: pool, snapshot: repluggedSnap)
        #expect(reconnected?.phase == .readyForOneClickRecovery)
        #expect(reconnected?.needsUserAction == true)

        // 3. User clicks 1-click recovery -> terminates stale holder via SIGTERM and returns to armedIdle
        sender.sentSignals.removeAll()
        let outcome = sg.completeOneClickRecovery(poolID: pool.id, terminateStaleHolders: true)
        #expect(outcome.success)
        #expect(sg.currentStates()[pool.id]?.phase == .armedIdle)
        #expect(sender.sentSignals.contains(where: { $0.pid == 5101 && $0.signal == SIGTERM }))
    }
}
