import Foundation

public final class GitHubTracer: @unchecked Sendable {
    private let shell: ShellRunning
    private let logger: DebugLogger
    private let ghSearchPaths: [String]

    public init(
        shell: ShellRunning = ShellRunner.shared,
        logger: DebugLogger = DebugLogger(),
        ghSearchPaths: [String] = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
    ) {
        self.shell = shell
        self.logger = logger
        self.ghSearchPaths = ghSearchPaths
    }

    public func trace(project: IndexedProject) -> GitHubTraceSnapshot {
        let slug = project.githubSlug ?? project.remoteURL.flatMap { Self.parseGitHubSlug(from: $0) }
        guard let slug, !slug.isEmpty else {
            return GitHubTraceSnapshot(
                nameWithOwner: project.name,
                defaultBranch: project.branch,
                isPrivate: false,
                tracedAt: Date(),
                isOfflineFallback: true,
                errorMessage: "Repositori tidak memiliki remote GitHub (origin)."
            )
        }

        guard let ghPath = findGhExecutable() else {
            return offlineFallback(
                project: project,
                slug: slug,
                reason: "GitHub CLI (gh) tidak ditemukan."
            )
        }

        let repoRes = shell.run(
            executable: ghPath,
            arguments: ["repo", "view", slug, "--json", "nameWithOwner,defaultBranchRef,isPrivate,pushedAt,url"],
            timeout: 12.0
        )

        guard repoRes.exitCode == 0,
              let repoData = repoRes.stdout.data(using: .utf8),
              let repoObj = try? JSONSerialization.jsonObject(with: repoData) as? [String: Any] else {
            let err = repoRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            logger.log(
                level: .warn,
                category: .context,
                action: "gh_trace_offline_fallback",
                message: "gh repo view gagal untuk \(slug): \(err)",
                poolName: project.storagePoolName,
                projectName: project.name
            )
            return offlineFallback(
                project: project,
                slug: slug,
                reason: err.isEmpty ? "Tidak dapat menjangkau GitHub saat ini (mode offline)." : err
            )
        }

        let nameWithOwner = (repoObj["nameWithOwner"] as? String) ?? slug
        let defaultBranch = ((repoObj["defaultBranchRef"] as? [String: Any])?["name"] as? String) ?? "main"
        let isPrivate = (repoObj["isPrivate"] as? Bool) ?? false
        let pushedAt = repoObj["pushedAt"] as? String
        let repoURL = repoObj["url"] as? String

        let prRes = shell.run(
            executable: ghPath,
            arguments: ["pr", "list", "--repo", slug, "--state", "open", "--limit", "10", "--json", "number,title,headRefName,url"],
            timeout: 12.0
        )
        let prs = prRes.exitCode == 0 ? Self.parseOpenPRs(from: prRes.stdout) : []

        let msRes = shell.run(
            executable: ghPath,
            arguments: ["api", "repos/\(slug)/milestones?state=open"],
            timeout: 12.0
        )
        let milestones = msRes.exitCode == 0 ? Self.parseMilestones(from: msRes.stdout) : []

        let relRes = shell.run(
            executable: ghPath,
            arguments: ["release", "list", "--repo", slug, "--limit", "1", "--json", "tagName"],
            timeout: 10.0
        )
        let latestRelease = relRes.exitCode == 0 ? Self.parseLatestRelease(from: relRes.stdout) : nil

        let trace = GitHubTraceSnapshot(
            nameWithOwner: nameWithOwner,
            defaultBranch: defaultBranch,
            isPrivate: isPrivate,
            pushedAt: pushedAt,
            repoURL: repoURL,
            openPRs: prs,
            openMilestones: milestones,
            latestReleaseTag: latestRelease,
            tracedAt: Date(),
            isOfflineFallback: false,
            errorMessage: nil
        )

        logger.log(
            level: .info,
            category: .context,
            action: "gh_trace_success",
            message: "Trace \(nameWithOwner): \(prs.count) PR terbuka, \(milestones.count) Milestone GitHub",
            poolName: project.storagePoolName,
            projectName: project.name
        )

        return trace
    }

    private func offlineFallback(project: IndexedProject, slug: String, reason: String) -> GitHubTraceSnapshot {
        if let cached = project.githubTrace {
            return GitHubTraceSnapshot(
                nameWithOwner: cached.nameWithOwner,
                defaultBranch: cached.defaultBranch,
                isPrivate: cached.isPrivate,
                pushedAt: cached.pushedAt,
                repoURL: cached.repoURL,
                openPRs: cached.openPRs,
                openMilestones: cached.openMilestones,
                latestReleaseTag: cached.latestReleaseTag,
                tracedAt: cached.tracedAt,
                isOfflineFallback: true,
                errorMessage: reason
            )
        }
        return GitHubTraceSnapshot(
            nameWithOwner: slug,
            defaultBranch: project.branch,
            isPrivate: false,
            tracedAt: Date(),
            isOfflineFallback: true,
            errorMessage: reason
        )
    }

    private func findGhExecutable() -> String? {
        for path in ghSearchPaths where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    // MARK: - Pure Parsers (Unit-Testable)

    public static func parseGitHubSlug(from remoteURL: String) -> String? {
        let trimmed = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var pathPart: String?
        if trimmed.hasPrefix("git@github.com:") {
            pathPart = String(trimmed.dropFirst("git@github.com:".count))
        } else if let range = trimmed.range(of: "github.com/") {
            pathPart = String(trimmed[range.upperBound...])
        }

        guard var clean = pathPart else { return nil }
        if clean.hasSuffix(".git") {
            clean = String(clean.dropLast(4))
        }
        clean = clean.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let comps = clean.split(separator: "/")
        guard comps.count >= 2 else { return nil }
        return "\(comps[0])/\(comps[1])"
    }

    public static func parseLocalRoadmap(content: String) -> [RoadmapMilestoneSummary] {
        var summaries: [RoadmapMilestoneSummary] = []
        var currentTitle: String?
        var completed = 0
        var total = 0

        func flush() {
            if let title = currentTitle {
                summaries.append(RoadmapMilestoneSummary(title: title, completedCount: completed, totalCount: total))
            }
        }

        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("## ") {
                let heading = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                if heading.lowercased().contains("backlog") {
                    flush()
                    currentTitle = nil
                    continue
                }
                flush()
                currentTitle = heading
                completed = 0
                total = 0
            } else if currentTitle != nil {
                if trimmed.hasPrefix("- [x]") || trimmed.hasPrefix("- [X]") {
                    completed += 1
                    total += 1
                } else if trimmed.hasPrefix("- [ ]") {
                    total += 1
                }
            }
        }
        flush()
        return summaries
    }

    public static func parseOpenPRs(from jsonString: String) -> [GitHubPullRequestSummary] {
        guard let data = jsonString.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return arr.compactMap { obj in
            guard let num = obj["number"] as? Int,
                  let title = obj["title"] as? String else { return nil }
            let branch = (obj["headRefName"] as? String) ?? ""
            let url = (obj["url"] as? String) ?? ""
            return GitHubPullRequestSummary(number: num, title: title, headBranch: branch, url: url)
        }
    }

    public static func parseMilestones(from jsonString: String) -> [GitHubMilestoneSummary] {
        guard let data = jsonString.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return arr.compactMap { obj in
            guard let num = obj["number"] as? Int,
                  let title = obj["title"] as? String else { return nil }
            let open = (obj["open_issues"] as? Int) ?? 0
            let closed = (obj["closed_issues"] as? Int) ?? 0
            let state = (obj["state"] as? String) ?? "open"
            return GitHubMilestoneSummary(number: num, title: title, openIssues: open, closedIssues: closed, state: state)
        }
    }

    public static func parseLatestRelease(from jsonString: String) -> String? {
        guard let data = jsonString.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = arr.first else {
            return nil
        }
        return first["tagName"] as? String
    }
}
