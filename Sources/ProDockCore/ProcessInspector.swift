import Foundation
import Darwin

public struct RawLsofMatch: Equatable, Sendable {
    public let pid: Int32
    public let command: String
    public let samplePath: String
    public let inferredProject: String?
}

public protocol SignalSending: Sendable {
    @discardableResult
    func send(signal: Int32, to pid: Int32) -> Bool
}

public struct SystemSignalSender: SignalSending {
    public init() {}

    @discardableResult
    public func send(signal: Int32, to pid: Int32) -> Bool {
        guard pid > 1, pid != getpid() else { return false }
        // Hanya izinkan sinyal kendali aman (SIGSTOP, SIGCONT, SIGTERM); sinyal mematikan paksa dilarang.
        guard signal == SIGSTOP || signal == SIGCONT || signal == SIGTERM else { return false }
        return Darwin.kill(pid, signal) == 0
    }
}

public final class ProcessInspector: @unchecked Sendable {
    private let shell: ShellRunning

    public init(shell: ShellRunning = ShellRunner.shared) {
        self.shell = shell
    }

    public func inspectActiveHolders(
        mountPoint: String,
        onHostVolume: Bool = false,
        ignoreImageHolders: Bool = false
    ) -> [ActiveHolder] {
        let grouped = inspectActiveHoldersBatch(
            targets: [(mountPoint: mountPoint, onHostVolume: onHostVolume, ignoreImageHolders: ignoreImageHolders)]
        )
        return grouped[mountPoint] ?? []
    }

    public func inspectActiveHoldersBatch(
        targets: [(mountPoint: String, onHostVolume: Bool, ignoreImageHolders: Bool)]
    ) -> [String: [ActiveHolder]] {
        let validTargets = targets.filter { !$0.mountPoint.isEmpty && $0.mountPoint != "/" }
        guard !validTargets.isEmpty else { return [:] }

        let res = shell.run(executable: "/usr/sbin/lsof", arguments: ["-n", "-w", "-F", "pcn"], timeout: 10.0)
        guard !res.stdout.isEmpty else { return [:] }

        let selfPID = getpid()
        var matchesByTarget: [(target: (mountPoint: String, onHostVolume: Bool, ignoreImageHolders: Bool), matches: [RawLsofMatch])] = []
        var unionPIDs = Set<Int32>()

        for target in validTargets {
            let matches = Self.parseLsofOutput(res.stdout, mountPoint: target.mountPoint, selfPID: selfPID)
            if !matches.isEmpty {
                matchesByTarget.append((target, matches))
                for m in matches { unionPIDs.insert(m.pid) }
            }
        }
        guard !unionPIDs.isEmpty else { return [:] }

        let pidList = unionPIDs.sorted().map(String.init).joined(separator: ",")
        let psRes = shell.run(executable: "/bin/ps", arguments: ["-p", pidList, "-ww", "-o", "pid=,args="], timeout: 5.0)
        let psInfo = Self.parsePsOutput(psRes.stdout)

        var output: [String: [ActiveHolder]] = [:]
        for entry in matchesByTarget {
            var results: [ActiveHolder] = []
            for match in entry.matches {
                let info = psInfo[match.pid]
                let cmd = info?.command ?? match.command
                let fullCmd = info?.args ?? cmd

                if entry.target.ignoreImageHolders && Self.isDiskImageHelper(command: cmd, fullCommand: fullCmd) {
                    continue
                }

                let category = Self.classifyProcess(command: cmd, fullCommand: fullCmd)
                let safeToTerminate = Self.isSafeToTerminate(pid: match.pid, command: cmd, fullCommand: fullCmd, selfPID: selfPID)

                results.append(
                    ActiveHolder(
                        pid: match.pid,
                        command: cmd,
                        fullCommand: fullCmd,
                        samplePath: match.samplePath,
                        inferredProject: match.inferredProject,
                        category: category,
                        onHostVolume: entry.target.onHostVolume,
                        isSafeToTerminate: safeToTerminate
                    )
                )
            }
            output[entry.target.mountPoint] = results.sorted {
                if $0.category != $1.category {
                    return $0.category == .agentOrCoding
                }
                return $0.pid < $1.pid
            }
        }
        return output
    }

    public func readLocks(in locksDirectory: URL) -> (mountLockActive: Bool, writerLocks: [WriterLock]) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: locksDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return (false, [])
        }

        var mountActive = false
        var writers: [WriterLock] = []

        for item in items where item.pathExtension == "lock" {
            let baseName = item.deletingPathExtension().lastPathComponent
            let pidStr = (try? String(contentsOf: item.appendingPathComponent("pid"), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let owner = (try? String(contentsOf: item.appendingPathComponent("owner"), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let since = (try? String(contentsOf: item.appendingPathComponent("since"), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            let pid = Int32(pidStr)
            let alive = pid.map { Self.isProcessAlive(pid: $0) } ?? false

            if baseName == "mount" {
                if alive { mountActive = true }
            } else {
                let displayName = baseName.hasPrefix("project-")
                    ? String(baseName.dropFirst("project-".count))
                    : baseName
                writers.append(
                    WriterLock(
                        name: displayName,
                        pid: pid,
                        owner: owner,
                        since: since,
                        isAlive: alive
                    )
                )
            }
        }

        return (mountActive, writers.sorted { $0.name < $1.name })
    }

    /// Mengirim SIGTERM saja (tanpa sinyal paksa) ke PID yang diizinkan.
    public func gracefulTerminate(pids: [Int32], signalSender: SignalSending = SystemSignalSender()) -> [Int32] {
        var signaled: [Int32] = []
        let selfPID = getpid()
        for pid in pids where pid > 1 && pid != selfPID {
            if signalSender.send(signal: SIGTERM, to: pid) {
                signaled.append(pid)
            }
        }
        return signaled
    }

    public func suspendCLIProcesses(
        holders: [ActiveHolder],
        signalSender: SignalSending = SystemSignalSender()
    ) -> (suspended: [Int32], skippedGUI: [Int32]) {
        let selfPID = getpid()
        var suspended: [Int32] = []
        var skippedGUI: [Int32] = []

        for h in holders {
            if Self.isSuspendableCLIProcess(pid: h.pid, command: h.command, fullCommand: h.fullCommand, selfPID: selfPID) {
                if signalSender.send(signal: SIGSTOP, to: h.pid) {
                    suspended.append(h.pid)
                }
            } else if h.pid > 1 && h.pid != selfPID {
                skippedGUI.append(h.pid)
            }
        }
        return (suspended, skippedGUI)
    }

    public func resumeProcesses(
        pids: [Int32],
        signalSender: SignalSending = SystemSignalSender()
    ) -> [Int32] {
        var resumed: [Int32] = []
        let selfPID = getpid()
        for pid in pids where pid > 1 && pid != selfPID {
            if signalSender.send(signal: SIGCONT, to: pid) {
                resumed.append(pid)
            }
        }
        return resumed
    }

    public static func isSuspendableCLIProcess(
        pid: Int32,
        command: String,
        fullCommand: String,
        selfPID: Int32
    ) -> Bool {
        if !isSafeToTerminate(pid: pid, command: command, fullCommand: fullCommand, selfPID: selfPID) {
            return false
        }
        let lowerCmd = command.lowercased()
        let lowerFull = fullCommand.lowercased()

        // Aplikasi GUI, IDE, browser, dan helper .app TIDAK boleh pernah menerima SIGSTOP.
        if lowerFull.contains(".app/contents/macos/") || lowerFull.contains(".app/contents/frameworks/") {
            return false
        }
        let guiMarkers = [
            "xcode", "vscode", "visual studio code", "cursor", "zed", "antigravity",
            "electron", "safari", "chrome", "firefox", "arc", "iterm", "terminal",
            "ghostty", "warp", "alacritty", "kitty", "finder", "preview", "textedit"
        ]
        if guiMarkers.contains(where: { lowerCmd == $0 || lowerCmd.hasPrefix($0 + " ") || lowerFull.contains("/\($0).app/") }) {
            return false
        }

        let cliBinaries: Set<String> = [
            "claude", "codex", "opencode", "troupe", "magpie", "termul",
            "node", "bun", "deno", "npm", "pnpm", "yarn", "npx", "bunx",
            "python", "python3", "uvicorn", "uv", "pytest",
            "vite", "next", "tsc", "esbuild", "webpack", "wrangler",
            "cargo", "rustc", "swift", "swiftc", "swift-build", "go", "ruby", "rsync"
        ]
        if cliBinaries.contains(lowerCmd) {
            return true
        }
        return cliBinaries.contains(where: { lowerFull.contains("/\($0) ") || lowerFull.hasSuffix("/\($0)") })
    }

    public static func isProcessAlive(pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    public static func parseLsofOutput(_ output: String, mountPoint: String, selfPID: Int32) -> [RawLsofMatch] {
        let normalizedMP = mountPoint.hasSuffix("/") ? String(mountPoint.dropLast()) : mountPoint
        let prefix = normalizedMP + "/"

        var currentPID: Int32?
        var currentCmd = ""
        var seenPIDs = Set<Int32>()
        var matches: [RawLsofMatch] = []

        for line in output.components(separatedBy: .newlines) {
            guard let first = line.first else { continue }
            let rest = String(line.dropFirst())
            switch first {
            case "p":
                currentPID = Int32(rest)
                currentCmd = ""
            case "c":
                currentCmd = rest
            case "n":
                guard let pid = currentPID, pid != selfPID else { continue }
                if rest == normalizedMP || rest.hasPrefix(prefix) {
                    if !seenPIDs.contains(pid) {
                        seenPIDs.insert(pid)
                        let project = inferProjectName(from: rest, mountPoint: normalizedMP)
                        matches.append(
                            RawLsofMatch(
                                pid: pid,
                                command: currentCmd,
                                samplePath: rest,
                                inferredProject: project
                            )
                        )
                    }
                }
            default:
                continue
            }
        }

        return matches
    }

    public static func inferProjectName(from path: String, mountPoint: String) -> String? {
        let normalizedMP = mountPoint.hasSuffix("/") ? String(mountPoint.dropLast()) : mountPoint
        guard path.hasPrefix(normalizedMP + "/") else { return nil }
        let relative = String(path.dropFirst(normalizedMP.count + 1))
        let parts = relative.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return nil }
        if parts[0] == "Code", parts.count >= 2 {
            return parts[1]
        }
        return parts[0]
    }

    public static func parsePsOutput(_ output: String) -> [Int32: (command: String, args: String)] {
        var map: [Int32: (String, String)] = [:]
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count == 2, let pid = Int32(parts[0]) else { continue }
            let rest = String(parts[1]).trimmingCharacters(in: .whitespaces)
            guard !rest.isEmpty else { continue }

            let comm: String
            if let appRange = rest.range(of: ".app/Contents/") {
                let beforeApp = String(rest[..<appRange.lowerBound])
                comm = URL(fileURLWithPath: beforeApp).lastPathComponent
            } else {
                let firstToken = String(rest.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace }).first ?? Substring(rest))
                comm = URL(fileURLWithPath: firstToken).lastPathComponent
            }
            map[pid] = (comm, rest)
        }
        return map
    }

    public static func classifyProcess(command: String, fullCommand: String) -> HolderCategory {
        let lowerCmd = command.lowercased()
        let lowerFull = fullCommand.lowercased()

        let systemMarkers = [
            "cleanmymac", "diskimages-helper", "finder", "mds", "mds_stores", "mdworker",
            "fseventsd", "spotlight", "launchd", "windowserver", "revisiond", "backupd",
            "tmutil", "coreduetd", "quicklook"
        ]
        if systemMarkers.contains(where: { lowerCmd.contains($0) || lowerFull.contains($0) }) {
            return .systemOrUtility
        }

        let codingMarkers = [
            "claude", "codex", "antigravity", "troupe", "termul", "magpie", "opencode",
            "node", "bun", "deno", "python", "ruby", "go", "cargo", "rustc", "swift",
            "git", "vite", "next", "wrangler", "tsc", "esbuild", "webpack", "docker",
            "postgres", "redis", "uvicorn", "code", "cursor", "zed", "zsh", "bash", "fish", "tmux"
        ]
        if codingMarkers.contains(where: { lowerCmd.contains($0) || lowerFull.contains($0) }) {
            return .agentOrCoding
        }

        return .other
    }

    public static func isDiskImageHelper(command: String, fullCommand: String) -> Bool {
        let lowerCmd = command.lowercased()
        let lowerFull = fullCommand.lowercased()
        return lowerCmd.contains("diskimages-helper") || lowerFull.contains("diskimages-helper")
    }

    public static func isSafeToTerminate(pid: Int32, command: String, fullCommand: String, selfPID: Int32) -> Bool {
        if pid <= 1 || pid == selfPID { return false }
        let lowerCmd = command.lowercased()
        let lowerFull = fullCommand.lowercased()
        let protected = [
            "launchd", "windowserver", "finder", "diskimages-helper", "fseventsd",
            "mds", "mds_stores", "loginwindow", "kernel_task", "prodock", "devssdguard"
        ]
        return !protected.contains(where: { lowerCmd.contains($0) || lowerFull.contains($0) })
    }
}
