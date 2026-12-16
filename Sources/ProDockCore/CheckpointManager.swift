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

    public init(
        projectID: String,
        projectName: String,
        refName: String,
        commitSHA: String,
        branch: String,
        headSHA: String,
        createdAt: Date = Date(),
        reason: String,
        dirtyFileCount: Int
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

    /// Membuat Checkpoint Git pada ref tersembunyi `refs/prodock/checkpoints/*` memakai
    /// berkas indeks sementara (`GIT_INDEX_FILE`), sehingga `git status`, indeks asli, dan cabang utama tidak pernah berubah.
    public func createHiddenCheckpoint(
        project: IndexedProject,
        reason: String = "sleep-guard",
        evenIfClean: Bool = false
    ) -> CheckpointRecord? {
        let path = project.physicalPath
        guard project.projectionStatus != .offline, fm.fileExists(atPath: path) else {
            return nil
        }

        let headRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "rev-parse", "HEAD"], timeout: 5.0)
        guard headRes.exitCode == 0 else { return nil }
        let headSHA = headRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !headSHA.isEmpty else { return nil }

        let branchRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "rev-parse", "--abbrev-ref", "HEAD"], timeout: 5.0)
        let branch = branchRes.exitCode == 0 ? branchRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : project.branch

        let statusRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "status", "--porcelain"], timeout: 5.0)
        let dirtyCount = statusRes.exitCode == 0
            ? statusRes.stdout.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
            : 0
        guard evenIfClean || dirtyCount > 0 else { return nil }

        let gitDirRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "rev-parse", "--git-dir"], timeout: 5.0)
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
        let addRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "add", "-A"], timeout: 10.0, environment: env)
        guard addRes.exitCode == 0 else { return nil }

        let treeRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "write-tree"], timeout: 10.0, environment: env)
        guard treeRes.exitCode == 0 else { return nil }
        let treeSHA = treeRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !treeSHA.isEmpty else { return nil }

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

        let record = CheckpointRecord(
            projectID: project.id,
            projectName: project.name,
            refName: refName,
            commitSHA: commitSHA,
            branch: branch,
            headSHA: headSHA,
            createdAt: Date(),
            reason: reason,
            dirtyFileCount: dirtyCount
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

    private static let checkpointStampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df
    }()
}
