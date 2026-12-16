import Foundation

public final class ProjectContextManager: @unchecked Sendable {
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

    public func auditProject(project: IndexedProject) -> ProjectContextAudit {
        let repoURL = URL(fileURLWithPath: project.physicalPath, isDirectory: true)
        guard project.projectionStatus != .offline, fm.fileExists(atPath: repoURL.path) else {
            return ProjectContextAudit(
                projectID: project.id,
                projectName: project.name,
                physicalPath: project.physicalPath,
                hasAgentsMD: project.hasAgentsMD,
                hasClaudeMD: false,
                hasGeminiMD: false,
                hasGlossaryMD: project.hasGlossaryMD,
                hasRoadmapMD: project.hasRoadmapMD,
                hasADRDirectory: false,
                adrCount: 0,
                claudePointsToAgents: false,
                geminiPointsToAgents: false,
                health: project.hasAgentsMD ? .healthy : .missingEntrypoint,
                issues: project.projectionStatus == .offline ? ["Storage Pool sedang offline."] : [],
                trackedForbiddenFiles: []
            )
        }

        let agentsURL = repoURL.appendingPathComponent("AGENTS.md")
        let claudeURL = repoURL.appendingPathComponent("CLAUDE.md")
        let geminiURL = repoURL.appendingPathComponent("GEMINI.md")
        let glossaryURL = repoURL.appendingPathComponent("GLOSSARY.md")
        let roadmapURL = repoURL.appendingPathComponent("ROADMAP.md")
        let adrURL = repoURL.appendingPathComponent("docs/adr", isDirectory: true)

        let hasAgents = fm.fileExists(atPath: agentsURL.path)
        let hasClaude = fm.fileExists(atPath: claudeURL.path)
        let hasGemini = fm.fileExists(atPath: geminiURL.path)
        let hasGlossary = fm.fileExists(atPath: glossaryURL.path)
        let hasRoadmap = fm.fileExists(atPath: roadmapURL.path)
        let hasADR = fm.fileExists(atPath: adrURL.path)
        let adrCount = hasADR
            ? ((try? fm.contentsOfDirectory(atPath: adrURL.path).filter { $0.hasSuffix(".md") }.count) ?? 0)
            : 0

        let claudePointerOK = isValidPointerFile(at: claudeURL)
        let geminiPointerOK = isValidPointerFile(at: geminiURL)

        var issues: [String] = []
        if !hasAgents {
            issues.append("Belum ada AGENTS.md sebagai pintu masuk Project Context satu pintu.")
        }
        if hasClaude && !claudePointerOK {
            issues.append("CLAUDE.md berisi aturan panjang/terpisah dan belum sekadar penunjuk ke AGENTS.md.")
        }
        if hasGemini && !geminiPointerOK {
            issues.append("GEMINI.md berisi aturan panjang/terpisah dan belum sekadar penunjuk ke AGENTS.md.")
        }

        let trackedForbidden = verifyZeroTrackedResumeOrSessionFiles(repoPath: repoURL.path)
        if !trackedForbidden.isEmpty {
            issues.append("Berkas lokal (.prodock/resume-point/session) terdeteksi di git: \(trackedForbidden.joined(separator: ", "))")
        }

        let health: ProjectContextHealth
        if !hasAgents {
            health = .missingEntrypoint
        } else if (hasClaude && !claudePointerOK) || (hasGemini && !geminiPointerOK) {
            health = .duplicatedRules
        } else {
            health = .healthy
        }

        return ProjectContextAudit(
            projectID: project.id,
            projectName: project.name,
            physicalPath: project.physicalPath,
            hasAgentsMD: hasAgents,
            hasClaudeMD: hasClaude,
            hasGeminiMD: hasGemini,
            hasGlossaryMD: hasGlossary,
            hasRoadmapMD: hasRoadmap,
            hasADRDirectory: hasADR,
            adrCount: adrCount,
            claudePointsToAgents: claudePointerOK,
            geminiPointsToAgents: geminiPointerOK,
            health: health,
            issues: issues,
            trackedForbiddenFiles: trackedForbidden
        )
    }

    public func ensureSingleEntrypoint(
        project: IndexedProject,
        createMissingPointers: Bool = false
    ) -> ActionOutcome {
        let repoURL = URL(fileURLWithPath: project.physicalPath, isDirectory: true)
        guard fm.fileExists(atPath: repoURL.path) else {
            return ActionOutcome(success: false, message: "Path project tidak ditemukan: \(repoURL.path)")
        }

        var actions: [String] = []
        let agentsURL = repoURL.appendingPathComponent("AGENTS.md")
        if !fm.fileExists(atPath: agentsURL.path) {
            let content = """
            # \(project.name) — Project Context

            Satu pintu instruksi untuk semua coding agent yang bekerja pada repositori ini.

            ## Dokumen Terkait
            - [ROADMAP.md](ROADMAP.md): Milestone aktif dan Release Criteria.
            - [GLOSSARY.md](GLOSSARY.md): Istilah domain kanonik proyek.
            - [docs/adr/](docs/adr/): Keputusan arsitektur yang sudah dikunci.

            ## Aturan Kerja Agent
            1. Mulai dengan membaca Resume Point lokal (`.prodock/resume-point.md` bila tersedia) sebelum melangkah.
            2. Jangan pernah meng-commit Resume Point, token/rahasia, atau log Agent Session mentah ke repositori.
            3. Perbarui `ROADMAP.md` hanya saat Release Criteria terbukti lulus.
            """
            do {
                try content.write(to: agentsURL, atomically: true, encoding: .utf8)
                actions.append("AGENTS.md dibuat")
            } catch {
                return ActionOutcome(success: false, message: "Gagal membuat AGENTS.md: \(error.localizedDescription)")
            }
        }

        if createMissingPointers {
            let pointerText = """
            # Agent Entry Point

            Baca dan patuhi semua instruksi pada [AGENTS.md](AGENTS.md).
            """
            for name in ["CLAUDE.md", "GEMINI.md"] {
                let ptrURL = repoURL.appendingPathComponent(name)
                if !fm.fileExists(atPath: ptrURL.path) {
                    try? pointerText.write(to: ptrURL, atomically: true, encoding: .utf8)
                    actions.append("\(name) dibuat")
                }
            }
        }

        if ensureResumePointGitignored(repoPath: repoURL.path) {
            actions.append(".git/info/exclude siap")
        }

        let summary = actions.isEmpty
            ? "Project Context \(project.name) sudah memenuhi standar satu pintu."
            : "\(project.name): \(actions.joined(separator: ", "))."

        logger.log(
            level: .info,
            category: .context,
            action: "ensure_project_context",
            message: summary,
            projectName: project.name
        )
        return ActionOutcome(success: true, message: summary)
    }

    @discardableResult
    public func ensureResumePointGitignored(repoPath: String) -> Bool {
        let checkRes = shell.run(
            executable: "/usr/bin/git",
            arguments: ["-C", repoPath, "check-ignore", "-q", ".prodock/resume-point.md"],
            timeout: 5.0
        )
        if checkRes.exitCode == 0 {
            return true
        }

        let commonDirRes = shell.run(
            executable: "/usr/bin/git",
            arguments: ["-C", repoPath, "rev-parse", "--git-common-dir"],
            timeout: 5.0
        )
        guard commonDirRes.exitCode == 0 else { return false }
        let rawCommon = commonDirRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawCommon.isEmpty else { return false }

        let commonGitURL = rawCommon.hasPrefix("/")
            ? URL(fileURLWithPath: rawCommon, isDirectory: true)
            : URL(fileURLWithPath: repoPath, isDirectory: true).appendingPathComponent(rawCommon, isDirectory: true).standardizedFileURL
        guard fm.fileExists(atPath: commonGitURL.path) else {
            return false
        }

        let infoDir = commonGitURL.appendingPathComponent("info", isDirectory: true)
        try? fm.createDirectory(at: infoDir, withIntermediateDirectories: true)
        let excludeURL = infoDir.appendingPathComponent("exclude")
        var existing = (try? String(contentsOf: excludeURL, encoding: .utf8)) ?? ""
        if !existing.contains(".prodock/") {
            if !existing.isEmpty && !existing.hasSuffix("\n") {
                existing.append("\n")
            }
            existing.append("# prodock:local-resume\n.prodock/\n")
            do {
                try existing.write(to: excludeURL, atomically: true, encoding: .utf8)
                return true
            } catch {
                return false
            }
        }
        return true
    }

    public func verifyZeroTrackedResumeOrSessionFiles(repoPath: String) -> [String] {
        var flagged = Set<String>()
        let lsRes = shell.run(
            executable: "/usr/bin/git",
            arguments: ["-C", repoPath, "ls-files"],
            timeout: 8.0
        )
        if lsRes.exitCode == 0 {
            for line in lsRes.stdout.components(separatedBy: .newlines) where !line.isEmpty {
                if Self.isForbiddenContextArtifactPath(line) {
                    flagged.insert(line)
                }
            }
        }

        let statusRes = shell.run(
            executable: "/usr/bin/git",
            arguments: ["-C", repoPath, "status", "--porcelain"],
            timeout: 8.0
        )
        if statusRes.exitCode == 0 {
            for line in statusRes.stdout.components(separatedBy: .newlines) where line.count > 3 {
                let pathPart = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                if Self.isForbiddenContextArtifactPath(pathPart) {
                    flagged.insert(pathPart)
                }
            }
        }

        return Array(flagged).sorted()
    }

    public static func isForbiddenContextArtifactPath(_ relativePath: String) -> Bool {
        let lower = relativePath.lowercased()
        return lower == ".prodock"
            || lower.hasPrefix(".prodock/")
            || lower.contains("/.prodock/")
            || lower.contains("resume-point")
            || lower.contains("agent-session")
            || lower.contains("session-archive")
    }

    private func isValidPointerFile(at url: URL) -> Bool {
        guard fm.fileExists(atPath: url.path),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            return false
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count <= 600 && trimmed.localizedCaseInsensitiveContains("AGENTS.md")
    }
}
