import Foundation

public struct CheckpointRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: String { refName }
    public let projectID: String
    public let projectName: String
    public let refName: String
    public let commitSHA: String
    public let branch: String
    public let headSHA: String
    public let createdAt: Date
    public let reason: String
    public let dirtyFileCount: Int
    public let reusedExisting: Bool

    enum CodingKeys: String, CodingKey {
        case projectID, projectName, refName, commitSHA, branch, headSHA, createdAt, reason, dirtyFileCount, reusedExisting
    }

    public init(
        projectID: String,
        projectName: String,
        refName: String,
        commitSHA: String,
        branch: String,
        headSHA: String,
        createdAt: Date = Date(),
        reason: String,
        dirtyFileCount: Int,
        reusedExisting: Bool = false
    ) {
        self.projectID = projectID
        self.projectName = projectName
        self.refName = refName
        self.commitSHA = commitSHA
        self.branch = branch
        self.headSHA = headSHA
        self.createdAt = createdAt
        self.reason = reason
        self.dirtyFileCount = dirtyFileCount
        self.reusedExisting = reusedExisting
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.projectID = try c.decode(String.self, forKey: .projectID)
        self.projectName = try c.decode(String.self, forKey: .projectName)
        self.refName = try c.decode(String.self, forKey: .refName)
        self.commitSHA = try c.decode(String.self, forKey: .commitSHA)
        self.branch = try c.decode(String.self, forKey: .branch)
        self.headSHA = try c.decode(String.self, forKey: .headSHA)
        self.createdAt = try c.decode(Date.self, forKey: .createdAt)
        self.reason = try c.decode(String.self, forKey: .reason)
        self.dirtyFileCount = try c.decode(Int.self, forKey: .dirtyFileCount)
        self.reusedExisting = try c.decodeIfPresent(Bool.self, forKey: .reusedExisting) ?? false
    }
}

public struct CheckpointSweepReport: Codable, Equatable, Sendable {
    public let createdCount: Int
    public let reusedCount: Int
    public let skippedCleanCount: Int
    public let failedCount: Int
    public let prunedRefCount: Int
    public let durationMs: Int
    public let refsByPoolID: [UUID: [String]]
    public let summaryMessage: String

    public init(
        createdCount: Int,
        reusedCount: Int,
        skippedCleanCount: Int,
        failedCount: Int,
        prunedRefCount: Int,
        durationMs: Int,
        refsByPoolID: [UUID: [String]],
        summaryMessage: String
    ) {
        self.createdCount = createdCount
        self.reusedCount = reusedCount
        self.skippedCleanCount = skippedCleanCount
        self.failedCount = failedCount
        self.prunedRefCount = prunedRefCount
        self.durationMs = durationMs
        self.refsByPoolID = refsByPoolID
        self.summaryMessage = summaryMessage
    }
}

public final class CheckpointManager: @unchecked Sendable {
    private let fm = FileManager.default
    private let shell: ShellRunning
    private let logger: DebugLogger

    public init(
        shell: ShellRunning = ShellRunner.shared,
        logger: DebugLogger = DebugLogger()
    ) {
        self.shell = shell
        self.logger = logger
    }

    /// Membuat Checkpoint Git tersembunyi `refs/prodock/checkpoints/*` memakai `GIT_INDEX_FILE` sementara.
    /// Cepat (hanya men-stage jalur yang berubah), ter-deduplikasi berdasarkan SHA tree, dan memangkas ref lama.
    public func createHiddenCheckpoint(
        project: IndexedProject,
        reason: String = "sleep-guard",
        evenIfClean: Bool = false,
        keepLatestCount: Int = 5
    ) -> CheckpointRecord? {
        let path = project.physicalPath
        guard project.projectionStatus != .offline, fm.fileExists(atPath: path) else {
            return nil
        }

        let headRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "--no-optional-locks", "rev-parse", "HEAD"], timeout: 5.0)
        guard headRes.exitCode == 0 else { return nil }
        let headSHA = headRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !headSHA.isEmpty else { return nil }

        let branchRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "--no-optional-locks", "rev-parse", "--abbrev-ref", "HEAD"], timeout: 5.0)
        let branch = branchRes.exitCode == 0 ? branchRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : project.branch

        let dirtyPaths = fastDirtyPaths(at: path)
        let dirtyCount = dirtyPaths.count
        guard evenIfClean || dirtyCount > 0 else { return nil }

        let gitDirRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "--no-optional-locks", "rev-parse", "--git-dir"], timeout: 5.0)
        guard gitDirRes.exitCode == 0 else { return nil }
        let rawGitDir = gitDirRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let gitDirURL = rawGitDir.hasPrefix("/")
            ? URL(fileURLWithPath: rawGitDir, isDirectory: true)
            : URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(rawGitDir, isDirectory: true).standardizedFileURL

        let realIndexURL = gitDirURL.appendingPathComponent("index")
        let tempIndexURL = fm.temporaryDirectory.appendingPathComponent("prodock-git-index-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempIndexURL) }

        if fm.fileExists(atPath: realIndexURL.path) {
            try? fm.copyItem(at: realIndexURL, to: tempIndexURL)
        }

        let env = ["GIT_INDEX_FILE": tempIndexURL.path]
        if dirtyPaths.isEmpty {
            if !fm.fileExists(atPath: tempIndexURL.path) {
                let addRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "add", "-A"], timeout: 30.0, environment: env)
                guard addRes.exitCode == 0 else { return nil }
            }
        } else if dirtyPaths.count > 400 {
            let addRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "add", "-A"], timeout: 30.0, environment: env)
            guard addRes.exitCode == 0 else { return nil }
        } else {
            for start in stride(from: 0, to: dirtyPaths.count, by: 80) {
                let end = min(start + 80, dirtyPaths.count)
                let chunk = Array(dirtyPaths[start..<end])
                let addRes = shell.run(
                    executable: "/usr/bin/git",
                    arguments: ["-C", path, "add", "-A", "--"] + chunk,
                    timeout: 30.0,
                    environment: env
                )
                guard addRes.exitCode == 0 else { return nil }
            }
        }

        let treeRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "write-tree"], timeout: 10.0, environment: env)
        guard treeRes.exitCode == 0 else { return nil }
        let treeSHA = treeRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !treeSHA.isEmpty else { return nil }

        // Deduplikasi: jika SHA tree tepat sama dengan checkpoint terakhir, pakai ref existing tanpa membuat commit duplikat.
        if !evenIfClean {
            let latestRes = shell.run(
                executable: "/usr/bin/git",
                arguments: [
                    "-C", path, "for-each-ref",
                    "--sort=-committerdate", "--count=1",
                    "--format=%(refname)|%(objectname)|%(tree)",
                    "refs/prodock/checkpoints"
                ],
                timeout: 5.0
            )
            if latestRes.exitCode == 0 {
                let line = latestRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                let parts = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                if parts.count == 3, parts[2] == treeSHA {
                    let reusedRecord = CheckpointRecord(
                        projectID: project.id,
                        projectName: project.name,
                        refName: parts[0],
                        commitSHA: parts[1],
                        branch: branch,
                        headSHA: headSHA,
                        createdAt: Date(),
                        reason: reason,
                        dirtyFileCount: dirtyCount,
                        reusedExisting: true
                    )
                    logger.log(
                        level: .debug,
                        category: .sleepGuard,
                        action: "reuse_hidden_checkpoint",
                        message: "Checkpoint \(parts[0]) tetap mutakhir (tree \(String(treeSHA.prefix(8))) tidak berubah)",
                        projectName: project.name,
                        metadata: ["ref": parts[0], "tree": treeSHA]
                    )
                    return reusedRecord
                }
            }
        }

        let message = "prodock-checkpoint: \(reason) (\(dirtyCount) dirty)"
        let commitRes = shell.run(
            executable: "/usr/bin/git",
            arguments: ["-C", path, "commit-tree", treeSHA, "-p", headSHA, "-m", message],
            timeout: 10.0
        )
        guard commitRes.exitCode == 0 else { return nil }
        let commitSHA = commitRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !commitSHA.isEmpty else { return nil }

        let stamp = Self.checkpointStampFormatter.string(from: Date())
        let shortID = String(UUID().uuidString.prefix(6)).lowercased()
        let refName = "refs/prodock/checkpoints/\(stamp)-\(shortID)"

        let refRes = shell.run(
            executable: "/usr/bin/git",
            arguments: ["-C", path, "update-ref", refName, commitSHA],
            timeout: 5.0
        )
        guard refRes.exitCode == 0 else { return nil }

        if keepLatestCount > 0 {
            _ = pruneOldCheckpoints(at: path, keepLatest: keepLatestCount)
        }

        let record = CheckpointRecord(
            projectID: project.id,
            projectName: project.name,
            refName: refName,
            commitSHA: commitSHA,
            branch: branch,
            headSHA: headSHA,
            createdAt: Date(),
            reason: reason,
            dirtyFileCount: dirtyCount,
            reusedExisting: false
        )

        logger.log(
            level: .info,
            category: .sleepGuard,
            action: "create_hidden_checkpoint",
            message: "Checkpoint tersembunyi dibuat: \(refName) (\(dirtyCount) dirty, cabang \(branch) tidak tersentuh)",
            projectName: project.name,
            metadata: ["ref": refName, "commit": commitSHA, "head": headSHA]
        )
        return record
    }

    @discardableResult
    public func sweepDirtyProjects(
        projects: [IndexedProject],
        reason: String = "auto-idle",
        keepLatestCount: Int = 5
    ) -> CheckpointSweepReport {
        let start = Date()
        var created = 0
        var reused = 0
        var skippedClean = 0
        var failed = 0
        var pruned = 0
        var refsByPool: [UUID: [String]] = [:]

        for proj in projects where proj.isExternal && proj.projectionStatus != .offline {
            guard fm.fileExists(atPath: proj.physicalPath) else { continue }
            let path = proj.physicalPath
            let hasLocalDirty = proj.dirtyFileCount > 0 || !fastDirtyPaths(at: path).isEmpty
            if !hasLocalDirty {
                skippedClean += 1
                continue
            }
            if let rec = createHiddenCheckpoint(project: proj, reason: reason, evenIfClean: false, keepLatestCount: keepLatestCount) {
                if rec.reusedExisting {
                    reused += 1
                } else {
                    created += 1
                }
                refsByPool[proj.storagePoolID, default: []].append(rec.refName)
                pruned += pruneOldCheckpoints(at: path, keepLatest: keepLatestCount)
            } else {
                failed += 1
            }
        }

        let elapsedMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
        let summary = "Sweep Checkpoint selesai dalam \(elapsedMs) ms: \(created) baru, \(reused) mutakhir (dedup), \(pruned) ref lama dipangkas."
        logger.log(
            level: failed > 0 ? .warn : .info,
            category: .sleepGuard,
            action: "checkpoint_sweep",
            message: summary,
            metadata: [
                "created": "\(created)",
                "reused": "\(reused)",
                "pruned": "\(pruned)",
                "duration_ms": "\(elapsedMs)"
            ]
        )
        return CheckpointSweepReport(
            createdCount: created,
            reusedCount: reused,
            skippedCleanCount: skippedClean,
            failedCount: failed,
            prunedRefCount: pruned,
            durationMs: elapsedMs,
            refsByPoolID: refsByPool,
            summaryMessage: summary
        )
    }

    @discardableResult
    public func pruneOldCheckpoints(at repoPath: String, keepLatest: Int) -> Int {
        guard keepLatest > 0 else { return 0 }
        let res = shell.run(
            executable: "/usr/bin/git",
            arguments: [
                "-C", repoPath, "for-each-ref",
                "--sort=-committerdate",
                "--format=%(refname)",
                "refs/prodock/checkpoints"
            ],
            timeout: 5.0
        )
        guard res.exitCode == 0 else { return 0 }
        let refs = res.stdout.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard refs.count > keepLatest else { return 0 }
        var removed = 0
        for oldRef in refs.dropFirst(keepLatest) {
            let delRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", repoPath, "update-ref", "-d", oldRef], timeout: 5.0)
            if delRes.exitCode == 0 {
                removed += 1
            }
        }
        return removed
    }

    public func listCheckpoints(project: IndexedProject, limit: Int = 10) -> [CheckpointRecord] {
        let path = project.physicalPath
        guard project.projectionStatus != .offline, fm.fileExists(atPath: path) else { return [] }

        let res = shell.run(
            executable: "/usr/bin/git",
            arguments: [
                "-C", path, "for-each-ref",
                "--sort=-committerdate",
                "--count=\(max(1, limit))",
                "--format=%(refname)|%(objectname)|%(committerdate:iso8601)|%(subject)",
                "refs/prodock/checkpoints"
            ],
            timeout: 5.0
        )
        guard res.exitCode == 0 else { return [] }

        let iso = ISO8601DateFormatter()
        var out: [CheckpointRecord] = []
        for line in res.stdout.components(separatedBy: .newlines) where !line.isEmpty {
            let parts = line.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2 else { continue }
            let date = parts.count >= 3 ? (iso.date(from: parts[2]) ?? Date()) : Date()
            let subj = parts.count >= 4 ? parts[3] : "checkpoint"
            out.append(
                CheckpointRecord(
                    projectID: project.id,
                    projectName: project.name,
                    refName: parts[0],
                    commitSHA: parts[1],
                    branch: project.branch,
                    headSHA: "",
                    createdAt: date,
                    reason: subj,
                    dirtyFileCount: 0
                )
            )
        }
        return out
    }

    private func fastDirtyPaths(at path: String) -> [String] {
        var seen = Set<String>()
        var ordered: [String] = []

        // 1. Tracked/staged changes: `status --porcelain -uno` menghindari false-positive stat mismatch `diff-files` (~11-15 ms).
        let trackedRes = shell.run(
            executable: "/usr/bin/git",
            arguments: ["-C", path, "--no-optional-locks", "status", "--porcelain", "-uno"],
            timeout: 8.0
        )
        if trackedRes.exitCode == 0 {
            for raw in trackedRes.stdout.components(separatedBy: .newlines) where !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let parsedPath: String
                if raw.count > 3, raw[raw.index(raw.startIndex, offsetBy: 2)] == " " {
                    var tail = String(raw.dropFirst(3))
                    if let arrowRange = tail.range(of: " -> ") {
                        tail = String(tail[arrowRange.upperBound...])
                    }
                    if tail.hasPrefix("\""), tail.hasSuffix("\""), tail.count >= 2 {
                        tail = String(tail.dropFirst().dropLast())
                    }
                    parsedPath = tail
                } else {
                    parsedPath = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !parsedPath.isEmpty, seen.insert(parsedPath).inserted {
                    ordered.append(parsedPath)
                }
            }
        }

        // 2. Untracked non-ignored files: `ls-files -o --exclude-standard`.
        let untrackedRes = shell.run(
            executable: "/usr/bin/git",
            arguments: ["-C", path, "--no-optional-locks", "ls-files", "-o", "--exclude-standard"],
            timeout: 8.0
        )
        if untrackedRes.exitCode == 0 {
            for raw in untrackedRes.stdout.components(separatedBy: .newlines) {
                let p = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !p.isEmpty, seen.insert(p).inserted else { continue }
                ordered.append(p)
            }
        }
        return ordered
    }

    private static let checkpointStampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df
    }()
}
