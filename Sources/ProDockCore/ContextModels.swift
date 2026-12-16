import Foundation

public enum AgentKind: String, Codable, CaseIterable, Sendable {
    case claudeCode
    case codex
    case antigravity
    case openCode
    case termul
    case custom

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .openCode: return "OpenCode"
        case .termul: return "Termul"
        case .custom: return "Agent"
        }
    }

    public var iconName: String {
        switch self {
        case .claudeCode: return "terminal"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .antigravity: return "sparkles"
        case .openCode: return "cpu"
        case .termul: return "rectangle.connected.to.line.below"
        case .custom: return "person.crop.circle"
        }
    }
}

public enum ProjectContextHealth: String, Codable, Equatable, Sendable {
    case healthy
    case missingEntrypoint
    case duplicatedRules

    public var badgeText: String {
        switch self {
        case .healthy: return "SATU PINTU OK"
        case .missingEntrypoint: return "AGENTS.MD HILANG"
        case .duplicatedRules: return "ATURAN GANDA"
        }
    }
}

public struct ProjectContextAudit: Codable, Identifiable, Equatable, Sendable {
    public var id: String { projectID }
    public let projectID: String
    public let projectName: String
    public let physicalPath: String
    public let hasAgentsMD: Bool
    public let hasClaudeMD: Bool
    public let hasGeminiMD: Bool
    public let hasGlossaryMD: Bool
    public let hasRoadmapMD: Bool
    public let hasADRDirectory: Bool
    public let adrCount: Int
    public let claudePointsToAgents: Bool
    public let geminiPointsToAgents: Bool
    public let health: ProjectContextHealth
    public let issues: [String]
    public let trackedForbiddenFiles: [String]

    public init(
        projectID: String,
        projectName: String,
        physicalPath: String,
        hasAgentsMD: Bool,
        hasClaudeMD: Bool,
        hasGeminiMD: Bool,
        hasGlossaryMD: Bool,
        hasRoadmapMD: Bool,
        hasADRDirectory: Bool,
        adrCount: Int,
        claudePointsToAgents: Bool,
        geminiPointsToAgents: Bool,
        health: ProjectContextHealth,
        issues: [String],
        trackedForbiddenFiles: [String]
    ) {
        self.projectID = projectID
        self.projectName = projectName
        self.physicalPath = physicalPath
        self.hasAgentsMD = hasAgentsMD
        self.hasClaudeMD = hasClaudeMD
        self.hasGeminiMD = hasGeminiMD
        self.hasGlossaryMD = hasGlossaryMD
        self.hasRoadmapMD = hasRoadmapMD
        self.hasADRDirectory = hasADRDirectory
        self.adrCount = adrCount
        self.claudePointsToAgents = claudePointsToAgents
        self.geminiPointsToAgents = geminiPointsToAgents
        self.health = health
        self.issues = issues
        self.trackedForbiddenFiles = trackedForbiddenFiles
    }
}

public enum ResumePointSource: String, Codable, Equatable, Sendable {
    case agentWritten
    case deterministicFallback

    public var badgeText: String {
        switch self {
        case .agentWritten: return "AGENT WRITTEN"
        case .deterministicFallback: return "DETERMINISTIC FALLBACK"
        }
    }
}

public struct ResumePoint: Codable, Identifiable, Equatable, Sendable {
    public var id: String { projectID }
    public let projectID: String
    public let projectName: String
    public let source: ResumePointSource
    public let agentName: String
    public let updatedAt: Date
    public let branch: String
    public let headSHA: String
    public let dirtyFiles: [String]
    public let diffSummary: String
    public let activeMilestoneTitle: String?
    public let activeReleaseCriteria: [String]
    public let lastCheckpointRef: String?
    public let lastSessionTailSummary: String?
    public let completedSummary: String
    public let nextSteps: [String]
    public let openQuestions: [String]
    public let mirrorFilePath: String

    public init(
        projectID: String,
        projectName: String,
        source: ResumePointSource,
        agentName: String,
        updatedAt: Date = Date(),
        branch: String,
        headSHA: String,
        dirtyFiles: [String] = [],
        diffSummary: String = "",
        activeMilestoneTitle: String? = nil,
        activeReleaseCriteria: [String] = [],
        lastCheckpointRef: String? = nil,
        lastSessionTailSummary: String? = nil,
        completedSummary: String,
        nextSteps: [String] = [],
        openQuestions: [String] = [],
        mirrorFilePath: String
    ) {
        self.projectID = projectID
        self.projectName = projectName
        self.source = source
        self.agentName = agentName
        self.updatedAt = updatedAt
        self.branch = branch
        self.headSHA = headSHA
        self.dirtyFiles = dirtyFiles
        self.diffSummary = diffSummary
        self.activeMilestoneTitle = activeMilestoneTitle
        self.activeReleaseCriteria = activeReleaseCriteria
        self.lastCheckpointRef = lastCheckpointRef
        self.lastSessionTailSummary = lastSessionTailSummary
        self.completedSummary = completedSummary
        self.nextSteps = nextSteps
        self.openQuestions = openQuestions
        self.mirrorFilePath = mirrorFilePath
    }

    public func toMarkdown() -> String {
        let iso = ISO8601DateFormatter().string(from: updatedAt)
        var lines: [String] = [
            "# Resume Point — \(projectName)",
            "",
            "- **Sumber**: \(source.badgeText) (\(agentName))",
            "- **Diperbarui**: \(iso)",
            "- **Branch / HEAD**: `\(branch)` @ `\(headSHA.isEmpty ? "-" : String(headSHA.prefix(10)))`",
            "- **Milestone Aktif**: \(activeMilestoneTitle ?? "Tidak terdeteksi di ROADMAP.md")"
        ]

        if let ckpt = lastCheckpointRef, !ckpt.isEmpty {
            lines.append("- **Checkpoint Terakhir**: `\(ckpt)`")
        }

        if !dirtyFiles.isEmpty {
            lines.append("")
            lines.append("## Perubahan Belum Commit (\(dirtyFiles.count))")
            for f in dirtyFiles.prefix(15) {
                lines.append("- `\(f)`")
            }
            if dirtyFiles.count > 15 {
                lines.append("- ... +\(dirtyFiles.count - 15) berkas lainnya")
            }
        }

        if !diffSummary.isEmpty {
            lines.append("")
            lines.append("## Ringkasan Diff")
            lines.append("```")
            lines.append(diffSummary)
            lines.append("```")
        }

        lines.append("")
        lines.append("## Status Kerja")
        lines.append(completedSummary)

        if !nextSteps.isEmpty {
            lines.append("")
            lines.append("## Langkah Berikutnya")
            for step in nextSteps {
                lines.append("- \(step)")
            }
        }

        if !activeReleaseCriteria.isEmpty {
            lines.append("")
            lines.append("## Release Criteria Aktif")
            for item in activeReleaseCriteria.prefix(6) {
                lines.append("- [ ] \(item)")
            }
        }

        if let tail = lastSessionTailSummary, !tail.isEmpty {
            lines.append("")
            lines.append("## Tail Sesi Terakhir")
            lines.append(tail)
        }

        if !openQuestions.isEmpty {
            lines.append("")
            lines.append("## Pertanyaan Terbuka")
            for q in openQuestions {
                lines.append("- \(q)")
            }
        }

        return DebugLogger.redact(lines.joined(separator: "\n"))
    }
}

public struct ContextBudgetConfig: Codable, Equatable, Sendable {
    public let maxTier1Chars: Int
    public let maxTier2Chars: Int
    public let maxTier3ExcerptChars: Int

    public var totalMaxChars: Int {
        maxTier1Chars + maxTier2Chars + maxTier3ExcerptChars
    }

    public init(
        maxTier1Chars: Int = 6000,
        maxTier2Chars: Int = 10000,
        maxTier3ExcerptChars: Int = 4000
    ) {
        self.maxTier1Chars = maxTier1Chars
        self.maxTier2Chars = maxTier2Chars
        self.maxTier3ExcerptChars = maxTier3ExcerptChars
    }
}

public struct HandoffBundle: Codable, Equatable, Sendable {
    public let projectID: String
    public let projectName: String
    public let generatedAt: Date
    public let resumePoint: ResumePoint
    public let tier1Text: String
    public let tier2Refs: [String]
    public let tier3Excerpts: [SessionSearchHit]
    public let totalChars: Int
    public let estimatedTokens: Int
    public let withinBudget: Bool
    public let promptText: String

    public init(
        projectID: String,
        projectName: String,
        generatedAt: Date = Date(),
        resumePoint: ResumePoint,
        tier1Text: String,
        tier2Refs: [String],
        tier3Excerpts: [SessionSearchHit],
        totalChars: Int,
        estimatedTokens: Int,
        withinBudget: Bool,
        promptText: String
    ) {
        self.projectID = projectID
        self.projectName = projectName
        self.generatedAt = generatedAt
        self.resumePoint = resumePoint
        self.tier1Text = tier1Text
        self.tier2Refs = tier2Refs
        self.tier3Excerpts = tier3Excerpts
        self.totalChars = totalChars
        self.estimatedTokens = estimatedTokens
        self.withinBudget = withinBudget
        self.promptText = promptText
    }
}

public struct AgentSessionRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let agentKind: AgentKind
    public let title: String
    public let inferredProjectName: String?
    public let originalPath: String
    public let archivePath: String?
    public let isArchived: Bool
    public let sizeBytes: Int64
    public let modifiedAt: Date
    public let keywords: [String]
    public let previewExcerpt: String

    public var ageDays: Int {
        max(0, Int(Date().timeIntervalSince(modifiedAt) / 86_400))
    }

    public init(
        id: String,
        agentKind: AgentKind,
        title: String,
        inferredProjectName: String? = nil,
        originalPath: String,
        archivePath: String? = nil,
        isArchived: Bool = false,
        sizeBytes: Int64,
        modifiedAt: Date,
        keywords: [String] = [],
        previewExcerpt: String = ""
    ) {
        self.id = id
        self.agentKind = agentKind
        self.title = title
        self.inferredProjectName = inferredProjectName
        self.originalPath = originalPath
        self.archivePath = archivePath
        self.isArchived = isArchived
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.keywords = keywords
        self.previewExcerpt = previewExcerpt
    }
}

public struct SessionSearchHit: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let sessionID: String
    public let agentKind: AgentKind
    public let title: String
    public let inferredProjectName: String?
    public let isArchived: Bool
    public let matchedSnippet: String
    public let modifiedAt: Date
    public let score: Int

    public init(
        sessionID: String,
        agentKind: AgentKind,
        title: String,
        inferredProjectName: String? = nil,
        isArchived: Bool,
        matchedSnippet: String,
        modifiedAt: Date,
        score: Int
    ) {
        self.id = sessionID
        self.sessionID = sessionID
        self.agentKind = agentKind
        self.title = title
        self.inferredProjectName = inferredProjectName
        self.isArchived = isArchived
        self.matchedSnippet = matchedSnippet
        self.modifiedAt = modifiedAt
        self.score = score
    }
}

public struct SessionArchiveOutcome: Equatable, Sendable {
    public let archivedCount: Int
    public let skippedCount: Int
    public let reclaimedInternalBytes: Int64
    public let archiveRootPath: String
    public let errors: [String]

    public var summaryMessage: String {
        let base = "Mengarsipkan \(archivedCount) sesi ke \(archiveRootPath), ruang internal dibebaskan \(DiskSpaceInfo.formatBytes(reclaimedInternalBytes))"
        if errors.isEmpty {
            return base
        }
        return "\(base) (\(skippedCount) dilewati: \(errors.first ?? ""))"
    }

    public init(
        archivedCount: Int,
        skippedCount: Int,
        reclaimedInternalBytes: Int64,
        archiveRootPath: String,
        errors: [String]
    ) {
        self.archivedCount = archivedCount
        self.skippedCount = skippedCount
        self.reclaimedInternalBytes = reclaimedInternalBytes
        self.archiveRootPath = archiveRootPath
        self.errors = errors
    }
}

public struct SessionIndexSnapshot: Codable, Equatable, Sendable {
    public var scannedAt: Date
    public var sessions: [AgentSessionRecord]

    public var activeInternalBytes: Int64 {
        sessions.filter { !$0.isArchived }.reduce(0) { $0 + $1.sizeBytes }
    }

    public var archivedBytes: Int64 {
        sessions.filter(\.isArchived).reduce(0) { $0 + $1.sizeBytes }
    }

    public func archivableSessions(olderThanDays: Int) -> [AgentSessionRecord] {
        sessions.filter { !$0.isArchived && $0.ageDays >= olderThanDays }
    }

    public init(scannedAt: Date = .distantPast, sessions: [AgentSessionRecord] = []) {
        self.scannedAt = scannedAt
        self.sessions = sessions
    }
}
