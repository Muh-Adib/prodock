import Foundation

public final class ResumePointManager: @unchecked Sendable {
    public let resumeDirectory: URL

    private let fm = FileManager.default
    private let contextManager: ProjectContextManager
    private let sessionIndexer: AgentSessionIndexer
    private let shell: ShellRunning
    private let logger: DebugLogger

    public init(
        resumeDirectory: URL? = nil,
        contextManager: ProjectContextManager = ProjectContextManager(),
        sessionIndexer: AgentSessionIndexer = AgentSessionIndexer(),
        shell: ShellRunning = ShellRunner.shared,
        logger: DebugLogger = DebugLogger()
    ) {
        let defaultDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".prodock", isDirectory: true)
            .appendingPathComponent("resume", isDirectory: true)
        self.resumeDirectory = resumeDirectory ?? defaultDir
        self.contextManager = contextManager
        self.sessionIndexer = sessionIndexer
        self.shell = shell
        self.logger = logger
    }

    public func resumeFileURL(projectID: String) -> URL {
        let safe = projectID
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        return resumeDirectory.appendingPathComponent("\(safe).json")
    }

    public func loadResumePoint(projectID: String) -> ResumePoint? {
        let url = resumeFileURL(projectID: projectID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ResumePoint.self, from: data)
    }

    public func saveAgentResumePoint(
        project: IndexedProject,
        agentName: String,
        completedSummary: String,
        nextSteps: [String],
        openQuestions: [String] = [],
        lastSessionTailSummary: String? = nil
    ) -> ResumePoint {
        let facts = collectGitAndRoadmapFacts(project: project)
        let mirrorPath = mirrorFileURL(for: project).path

        let rp = ResumePoint(
            projectID: project.id,
            projectName: project.name,
            source: .agentWritten,
            agentName: agentName,
            updatedAt: Date(),
            branch: facts.branch,
            headSHA: facts.headSHA,
            dirtyFiles: facts.dirtyFiles,
            diffSummary: DebugLogger.redact(facts.diffSummary),
            activeMilestoneTitle: facts.activeMilestoneTitle,
            activeReleaseCriteria: facts.activeCriteria,
            lastCheckpointRef: facts.lastCheckpointRef,
            lastSessionTailSummary: lastSessionTailSummary.map { DebugLogger.redact($0) },
            completedSummary: DebugLogger.redact(completedSummary),
            nextSteps: nextSteps.map { DebugLogger.redact($0) },
            openQuestions: openQuestions.map { DebugLogger.redact($0) },
            mirrorFilePath: mirrorPath
        )

        persistAndMirror(resumePoint: rp, project: project)
        logger.log(
            level: .info,
            category: .context,
            action: "save_resume_point",
            message: "Resume Point ditulis oleh \(agentName) pada branch \(rp.branch)",
            projectName: project.name
        )
        return rp
    }

    public func buildDeterministicFallback(
        project: IndexedProject,
        recentSessions: [AgentSessionRecord] = []
    ) -> ResumePoint {
        let facts = collectGitAndRoadmapFacts(project: project)
        let mirrorPath = mirrorFileURL(for: project).path

        let latestSession = recentSessions
            .filter { $0.inferredProjectName?.caseInsensitiveCompare(project.name) == .orderedSame }
            .sorted { $0.modifiedAt > $1.modifiedAt }
            .first
        let tailSummary = latestSession.map {
            "[\($0.agentKind.displayName)] \($0.title): \(String($0.previewExcerpt.prefix(240)))"
        }

        var completedParts: [String] = []
        if !facts.headSHA.isEmpty {
            let shortSHA = String(facts.headSHA.prefix(8))
            let subject = facts.headSubject.isEmpty ? "" : " (\(facts.headSubject))"
            completedParts.append("HEAD berada di \(facts.branch) @ \(shortSHA)\(subject).")
        } else {
            completedParts.append("Repository berada pada branch \(facts.branch).")
        }

        if facts.dirtyFiles.isEmpty {
            completedParts.append("Working tree bersih.")
        } else {
            completedParts.append("Terdapat \(facts.dirtyFiles.count) berkas berubah belum di-commit.")
        }
        if let milestone = facts.activeMilestoneTitle {
            completedParts.append("Milestone aktif: \(milestone).")
        }

        var derivedNextSteps: [String] = []
        if !facts.dirtyFiles.isEmpty {
            derivedNextSteps.append("Tinjau \(facts.dirtyFiles.count) perubahan lokal yang belum di-commit sebelum melanjutkan.")
        }
        for crit in facts.activeCriteria.prefix(3) {
            derivedNextSteps.append("Selesaikan kriteria rilis: \(crit)")
        }
        if derivedNextSteps.isEmpty {
            derivedNextSteps.append("Lanjutkan pekerjaan pada branch \(facts.branch) sesuai AGENTS.md dan ROADMAP.md.")
        }

        let rp = ResumePoint(
            projectID: project.id,
            projectName: project.name,
            source: .deterministicFallback,
            agentName: "ProDock Fallback",
            updatedAt: Date(),
            branch: facts.branch,
            headSHA: facts.headSHA,
            dirtyFiles: facts.dirtyFiles,
            diffSummary: DebugLogger.redact(facts.diffSummary),
            activeMilestoneTitle: facts.activeMilestoneTitle,
            activeReleaseCriteria: facts.activeCriteria,
            lastCheckpointRef: facts.lastCheckpointRef,
            lastSessionTailSummary: tailSummary.map { DebugLogger.redact($0) },
            completedSummary: DebugLogger.redact(completedParts.joined(separator: " ")),
            nextSteps: derivedNextSteps.map { DebugLogger.redact($0) },
            openQuestions: [],
            mirrorFilePath: mirrorPath
        )

        persistAndMirror(resumePoint: rp, project: project)
        logger.log(
            level: .info,
            category: .context,
            action: "build_deterministic_resume_fallback",
            message: "Fallback Resume Point deterministik disusun (HEAD \(String(rp.headSHA.prefix(8))), \(rp.dirtyFiles.count) dirty)",
            projectName: project.name
        )
        return rp
    }

    public func buildHandoffBundle(
        project: IndexedProject,
        query: String? = nil,
        sessionIndex: SessionIndexSnapshot = SessionIndexSnapshot(),
        budget: ContextBudgetConfig = ContextBudgetConfig()
    ) -> HandoffBundle {
        let resumePoint = resolveCurrentResumePoint(project: project, sessionIndex: sessionIndex)
        let repoOnline = project.projectionStatus != .offline && fm.fileExists(atPath: project.physicalPath)

        // Tier 1: Entrypoint (AGENTS.md) + Resume Point + active Release Criteria
        // Pastikan Resume Point selalu mendapat porsi anggaran agar tidak terpotong oleh AGENTS.md yang panjang.
        let resumeBudget = max(400, Int(Double(budget.maxTier1Chars) * 0.65))
        let agentsBudget = max(250, budget.maxTier1Chars - resumeBudget - 24)
        var tier1Parts: [String] = []
        let agentsPath = URL(fileURLWithPath: project.physicalPath).appendingPathComponent("AGENTS.md").path
        if repoOnline && fm.fileExists(atPath: agentsPath) {
            let agentsRaw = (try? String(contentsOfFile: agentsPath, encoding: .utf8)) ?? ""
            tier1Parts.append(truncate("### Tier 1A — Entrypoint (AGENTS.md)\n" + agentsRaw, maxChars: agentsBudget))
        } else {
            tier1Parts.append("### Tier 1A — Entrypoint\nBaca `AGENTS.md` saat Storage Pool '\(project.storagePoolName)' tersambung.")
        }
        tier1Parts.append(truncate("### Tier 1B — Resume Point\n" + resumePoint.toMarkdown(), maxChars: resumeBudget))
        let tier1Text = truncate(tier1Parts.joined(separator: "\n\n"), maxChars: budget.maxTier1Chars)

        // Tier 2: Glossary / ROADMAP / ADR references within budget
        var tier2Refs: [String] = []
        var tier2Blocks: [String] = []
        if repoOnline {
            let repoURL = URL(fileURLWithPath: project.physicalPath, isDirectory: true)
            if fm.fileExists(atPath: repoURL.appendingPathComponent("GLOSSARY.md").path) {
                tier2Refs.append("GLOSSARY.md")
            }
            if fm.fileExists(atPath: repoURL.appendingPathComponent("ROADMAP.md").path) {
                tier2Refs.append("ROADMAP.md")
            }
            let adrURL = repoURL.appendingPathComponent("docs/adr", isDirectory: true)
            if let adrs = try? fm.contentsOfDirectory(atPath: adrURL.path).filter({ $0.hasSuffix(".md") }).sorted() {
                for adr in adrs.prefix(6) {
                    tier2Refs.append("docs/adr/\(adr)")
                }
            }
        } else {
            if project.hasGlossaryMD { tier2Refs.append("GLOSSARY.md (offline)") }
            if project.hasRoadmapMD { tier2Refs.append("ROADMAP.md (offline)") }
        }
        if !tier2Refs.isEmpty {
            tier2Blocks.append("### Tier 2 — Referensi Project Context\n" + tier2Refs.map { "- `\($0)`" }.joined(separator: "\n"))
        }
        let tier2Text = truncate(tier2Blocks.joined(separator: "\n\n"), maxChars: budget.maxTier2Chars)

        // Tier 3: Targeted Session Archive search hits
        let effectiveQuery = (query?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? query!
            : project.name
        let hits = sessionIndexer.search(
            query: effectiveQuery,
            projectName: project.name,
            in: sessionIndex,
            includeArchived: true,
            limit: 4
        )
        var tier3Lines: [String] = []
        if !hits.isEmpty {
            tier3Lines.append("### Tier 3 — Potongan Session Archive Terarah")
            for h in hits {
                let archiveTag = h.isArchived ? "[ARSIP]" : "[AKTIF]"
                tier3Lines.append("- **[\(h.agentKind.displayName)] \(archiveTag) \(h.title)**: \(String(h.matchedSnippet.prefix(240)))")
            }
        }
        let tier3Text = truncate(tier3Lines.joined(separator: "\n"), maxChars: budget.maxTier3ExcerptChars)

        var fullSections = [
            "Lanjutkan pekerjaan pada project **\(project.name)**.",
            tier1Text
        ]
        if !tier2Text.isEmpty { fullSections.append(tier2Text) }
        if !tier3Text.isEmpty { fullSections.append(tier3Text) }

        let prompt = truncate(DebugLogger.redact(fullSections.joined(separator: "\n\n")), maxChars: budget.totalMaxChars)
        let totalChars = prompt.count
        let estTokens = max(1, totalChars / 4)

        logger.log(
            level: .info,
            category: .context,
            action: "build_handoff_bundle",
            message: "Handoff dibangun untuk \(project.name) (\(totalChars) char / ~\(estTokens) token, \(resumePoint.source.rawValue))",
            projectName: project.name
        )

        return HandoffBundle(
            projectID: project.id,
            projectName: project.name,
            generatedAt: Date(),
            resumePoint: resumePoint,
            tier1Text: tier1Text,
            tier2Refs: tier2Refs,
            tier3Excerpts: hits,
            totalChars: totalChars,
            estimatedTokens: estTokens,
            withinBudget: totalChars <= budget.totalMaxChars,
            promptText: prompt
        )
    }

    // MARK: - Claude Code Stop Hook

    public static var defaultClaudeSettingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/settings.json")
    }

    public static var hookCommandMarker: String { "context hook-stop" }

    public func isClaudeStopHookInstalled(settingsURL: URL? = nil) -> Bool {
        let url = settingsURL ?? Self.defaultClaudeSettingsURL
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any],
              let stopGroups = hooks["Stop"] as? [[String: Any]] else {
            return false
        }
        return stopGroups.contains { group in
            guard let inner = group["hooks"] as? [[String: Any]] else { return false }
            return inner.contains { h in
                (h["command"] as? String)?.contains(Self.hookCommandMarker) == true
            }
        }
    }

    public func installClaudeStopHook(
        settingsURL: URL? = nil,
        prodockBinaryPath: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/prodock").path
    ) -> ActionOutcome {
        let url = settingsURL ?? Self.defaultClaudeSettingsURL
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var root: [String: Any] = [:]
            if fm.fileExists(atPath: url.path) {
                let data = try Data(contentsOf: url)
                guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return ActionOutcome(success: false, message: "Format JSON pada \(url.lastPathComponent) bukan objek valid; pemasangan dibatalkan demi keamanan.")
                }
                root = parsed
                let backupURL = URL(fileURLWithPath: url.path + ".prodock-bak")
                try? data.write(to: backupURL, options: .atomic)
            }

            var hooks = (root["hooks"] as? [String: Any]) ?? [:]
            var stopGroups = (hooks["Stop"] as? [[String: Any]]) ?? []

            let alreadyInstalled = stopGroups.contains { group in
                guard let inner = group["hooks"] as? [[String: Any]] else { return false }
                return inner.contains { ($0["command"] as? String)?.contains(Self.hookCommandMarker) == true }
            }
            if alreadyInstalled {
                return ActionOutcome(success: true, message: "Hook Stop Claude Code sudah terpasang.")
            }

            let command = "[ ! -x '\(prodockBinaryPath)' ] || '\(prodockBinaryPath)' context hook-stop"
            let newGroup: [String: Any] = [
                "hooks": [
                    [
                        "type": "command",
                        "command": command,
                        "timeout": 5,
                        "statusMessage": "Menyimpan Resume Point ProDock"
                    ]
                ]
            ]
            stopGroups.append(newGroup)
            hooks["Stop"] = stopGroups
            root["hooks"] = hooks

            let outData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try outData.write(to: url, options: .atomic)
            logger.log(level: .info, category: .context, action: "install_claude_stop_hook", message: "Hook Stop Claude Code dipasang di \(url.path)")
            return ActionOutcome(success: true, message: "Hook Stop Claude Code terpasang di \(url.path).")
        } catch {
            return ActionOutcome(success: false, message: "Gagal memasang hook Stop: \(error.localizedDescription)")
        }
    }

    public func uninstallClaudeStopHook(settingsURL: URL? = nil) -> ActionOutcome {
        let url = settingsURL ?? Self.defaultClaudeSettingsURL
        guard fm.fileExists(atPath: url.path) else {
            return ActionOutcome(success: true, message: "Berkas settings Claude belum ada.")
        }

        do {
            let data = try Data(contentsOf: url)
            guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return ActionOutcome(success: false, message: "Format JSON pada \(url.lastPathComponent) tidak valid; operasi dibatalkan.")
            }
            let backupURL = URL(fileURLWithPath: url.path + ".prodock-bak")
            try? data.write(to: backupURL, options: .atomic)

            var hooks = (root["hooks"] as? [String: Any]) ?? [:]
            var stopGroups = (hooks["Stop"] as? [[String: Any]]) ?? []
            stopGroups.removeAll { group in
                guard let inner = group["hooks"] as? [[String: Any]] else { return false }
                return inner.contains { ($0["command"] as? String)?.contains(Self.hookCommandMarker) == true }
            }
            if stopGroups.isEmpty {
                hooks.removeValue(forKey: "Stop")
            } else {
                hooks["Stop"] = stopGroups
            }
            root["hooks"] = hooks

            let outData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try outData.write(to: url, options: .atomic)
            logger.log(level: .info, category: .context, action: "uninstall_claude_stop_hook", message: "Hook Stop Claude Code dilepas")
            return ActionOutcome(success: true, message: "Hook Stop Claude Code dilepas.")
        } catch {
            return ActionOutcome(success: false, message: "Gagal melepas hook Stop: \(error.localizedDescription)")
        }
    }

    // MARK: - Private

    private func resolveCurrentResumePoint(
        project: IndexedProject,
        sessionIndex: SessionIndexSnapshot
    ) -> ResumePoint {
        let existing = loadResumePoint(projectID: project.id)
        let repoOnline = project.projectionStatus != .offline && fm.fileExists(atPath: project.physicalPath)

        guard let existing else {
            return buildDeterministicFallback(project: project, recentSessions: sessionIndex.sessions)
        }

        if repoOnline {
            let facts = collectGitAndRoadmapFacts(project: project)
            if facts.headSHA != existing.headSHA || facts.dirtyFiles != existing.dirtyFiles {
                return buildDeterministicFallback(project: project, recentSessions: sessionIndex.sessions)
            }
        }
        return existing
    }

    private func persistAndMirror(resumePoint: ResumePoint, project: IndexedProject) {
        try? fm.createDirectory(at: resumeDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(resumePoint) {
            try? data.write(to: resumeFileURL(projectID: project.id), options: .atomic)
        }

        if project.projectionStatus != .offline && fm.fileExists(atPath: project.physicalPath) {
            let ignored = contextManager.ensureResumePointGitignored(repoPath: project.physicalPath)
            if ignored {
                let mirror = mirrorFileURL(for: project)
                try? fm.createDirectory(at: mirror.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? resumePoint.toMarkdown().write(to: mirror, atomically: true, encoding: .utf8)
            } else {
                logger.log(
                    level: .warn,
                    category: .context,
                    action: "skip_unignored_resume_mirror",
                    message: "Cermin .prodock/resume-point.md tidak ditulis karena .git/info/exclude belum memastikan Status Git bersih.",
                    projectName: project.name
                )
            }
        }
    }

    private func mirrorFileURL(for project: IndexedProject) -> URL {
        URL(fileURLWithPath: project.physicalPath, isDirectory: true)
            .appendingPathComponent(".prodock", isDirectory: true)
            .appendingPathComponent("resume-point.md")
    }

    private struct GitAndRoadmapFacts {
        let branch: String
        let headSHA: String
        let headSubject: String
        let dirtyFiles: [String]
        let diffSummary: String
        let lastCheckpointRef: String?
        let activeMilestoneTitle: String?
        let activeCriteria: [String]
    }

    private func collectGitAndRoadmapFacts(project: IndexedProject) -> GitAndRoadmapFacts {
        let path = project.physicalPath
        guard project.projectionStatus != .offline, fm.fileExists(atPath: path) else {
            return GitAndRoadmapFacts(
                branch: project.branch,
                headSHA: "",
                headSubject: "",
                dirtyFiles: [],
                diffSummary: "",
                lastCheckpointRef: nil,
                activeMilestoneTitle: project.localMilestones.first(where: { $0.completedCount < $0.totalCount })?.title,
                activeCriteria: []
            )
        }

        let branchRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "rev-parse", "--abbrev-ref", "HEAD"], timeout: 4.0)
        let branch = branchRes.exitCode == 0
            ? branchRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : project.branch

        let shaRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "rev-parse", "HEAD"], timeout: 4.0)
        let headSHA = shaRes.exitCode == 0 ? shaRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : ""

        let subjRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "log", "-1", "--format=%s"], timeout: 4.0)
        let headSubject = subjRes.exitCode == 0 ? subjRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : ""

        let statusRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "status", "--porcelain"], timeout: 5.0)
        let dirtyFiles: [String] = statusRes.exitCode == 0
            ? statusRes.stdout.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            : []

        let diffRes = shell.run(executable: "/usr/bin/git", arguments: ["-C", path, "diff", "--stat"], timeout: 5.0)
        let diffSummary = diffRes.exitCode == 0
            ? diffRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""

        let ckptRes = shell.run(
            executable: "/usr/bin/git",
            arguments: ["-C", path, "for-each-ref", "--sort=-committerdate", "--count=1", "--format=%(refname)", "refs/prodock/checkpoints"],
            timeout: 4.0
        )
        let lastCkpt = ckptRes.exitCode == 0
            ? ckptRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            : nil

        let (milestone, criteria) = parseActiveMilestoneAndCriteria(repoPath: path)

        return GitAndRoadmapFacts(
            branch: branch.isEmpty ? "HEAD" : branch,
            headSHA: headSHA,
            headSubject: headSubject,
            dirtyFiles: dirtyFiles,
            diffSummary: diffSummary,
            lastCheckpointRef: lastCkpt,
            activeMilestoneTitle: milestone,
            activeCriteria: criteria
        )
    }

    private func parseActiveMilestoneAndCriteria(repoPath: String) -> (String?, [String]) {
        let roadmapURL = URL(fileURLWithPath: repoPath, isDirectory: true).appendingPathComponent("ROADMAP.md")
        guard let content = try? String(contentsOf: roadmapURL, encoding: .utf8) else {
            return (nil, [])
        }

        var currentTitle: String?
        var unchecked: [String] = []
        var activeTitle: String?
        var activeUnchecked: [String] = []

        func flushSection() {
            guard let t = currentTitle, !unchecked.isEmpty, activeTitle == nil else { return }
            activeTitle = t
            activeUnchecked = unchecked
        }

        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("## ") {
                flushSection()
                currentTitle = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                unchecked = []
            } else if trimmed.hasPrefix("- [ ] ") {
                unchecked.append(String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces))
            }
        }
        flushSection()
        return (activeTitle, activeUnchecked)
    }

    private func truncate(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars else { return text }
        let idx = text.index(text.startIndex, offsetBy: max(0, maxChars - 36))
        return String(text[..<idx]) + "\n\n... [dipotong sesuai Context Budget]"
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
