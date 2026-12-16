import Foundation
import Darwin

public struct RawLsofMatch: Equatable, Sendable {
    public let pid: Int32
    public let command: String
    public let samplePath: String
    public let inferredProject: String?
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
        guard !mountPoint.isEmpty, mountPoint != "/" else { return [] }
        let res = shell.run(executable: "/usr/sbin/lsof", arguments: ["-n", "-w", "-F", "pcn"], timeout: 10.0)
        guard !res.stdout.isEmpty else { return [] }

        let selfPID = getpid()
        let matches = Self.parseLsofOutput(res.stdout, mountPoint: mountPoint, selfPID: selfPID)
        if matches.isEmpty { return [] }

        let pidList = matches.map { String($0.pid) }.joined(separator: ",")
        let psRes = shell.run(executable: "/bin/ps", arguments: ["-p", pidList, "-o", "pid=,comm=,args="], timeout: 5.0)
        let psInfo = Self.parsePsOutput(psRes.stdout)

        var results: [ActiveHolder] = []
        for match in matches {
            let info = psInfo[match.pid]
            let cmd = info?.command ?? match.command
            let fullCmd = info?.args ?? cmd

            if ignoreImageHolders && Self.isDiskImageHelper(command: cmd, fullCommand: fullCmd) {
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
                    onHostVolume: onHostVolume,
                    isSafeToTerminate: safeToTerminate
                )
            )
        }

        return results.sorted {
            if $0.category != $1.category {
                return $0.category == .agentOrCoding
            }
            return $0.pid < $1.pid
        }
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

    /// Mengirim SIGTERM saja (tanpa SIGKILL) ke PID yang diizinkan.
    public func gracefulTerminate(pids: [Int32]) -> [Int32] {
        var signaled: [Int32] = []
        let selfPID = getpid()
        for pid in pids where pid > 1 && pid != selfPID {
            if kill(pid, SIGTERM) == 0 {
                signaled.append(pid)
            }
        }
        return signaled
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
            let parts = trimmed.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count >= 2, let pid = Int32(parts[0]) else { continue }
            let comm = URL(fileURLWithPath: String(parts[1])).lastPathComponent
            let args = parts.count >= 3 ? String(parts[2]) : comm
            map[pid] = (comm, args)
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
