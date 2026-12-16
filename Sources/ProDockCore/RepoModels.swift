import Foundation

public enum ProjectionStatus: String, Codable, CaseIterable, Sendable {
    case internalNative
    case synced
    case missing
    case zeroByteFile
    case wrongTarget
    case projectionConflict
    case offline

    public var badgeText: String {
        switch self {
        case .internalNative: return "INTERNAL"
        case .synced: return "PROJECTION OK"
        case .missing: return "SYMLINK HILANG"
        case .zeroByteFile: return "FILE 0-BYTE"
        case .wrongTarget: return "TARGET BEDA"
        case .projectionConflict: return "KONFLIK"
        case .offline: return "OFFLINE"
        }
    }

    public var isHealthy: Bool {
        self == .internalNative || self == .synced
    }

    public var isAutoHealable: Bool {
        self == .missing || self == .zeroByteFile || self == .wrongTarget
    }
}

public struct ProjectWorktree: Codable, Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let path: String
    public let branch: String
    public let headSHA: String
    public let isDetached: Bool

    public init(path: String, branch: String, headSHA: String, isDetached: Bool) {
        self.path = path
        self.branch = branch
        self.headSHA = headSHA
        self.isDetached = isDetached
    }
}

public struct RoadmapMilestoneSummary: Codable, Identifiable, Equatable, Sendable {
    public var id: String { title }
    public let title: String
    public let completedCount: Int
    public let totalCount: Int

    public init(title: String, completedCount: Int, totalCount: Int) {
        self.title = title
        self.completedCount = completedCount
        self.totalCount = totalCount
    }
}

public struct GitHubPullRequestSummary: Codable, Identifiable, Equatable, Sendable {
    public var id: Int { number }
    public let number: Int
    public let title: String
    public let headBranch: String
    public let url: String

    public init(number: Int, title: String, headBranch: String, url: String) {
        self.number = number
        self.title = title
        self.headBranch = headBranch
        self.url = url
    }
}

public struct GitHubMilestoneSummary: Codable, Identifiable, Equatable, Sendable {
    public var id: Int { number }
    public let number: Int
    public let title: String
    public let openIssues: Int
    public let closedIssues: Int
    public let state: String

    public init(number: Int, title: String, openIssues: Int, closedIssues: Int, state: String) {
        self.number = number
        self.title = title
        self.openIssues = openIssues
        self.closedIssues = closedIssues
        self.state = state
    }
}

public struct GitHubTraceSnapshot: Codable, Equatable, Sendable {
    public let nameWithOwner: String
    public let defaultBranch: String
    public let isPrivate: Bool
    public let pushedAt: String?
    public let repoURL: String?
    public let openPRs: [GitHubPullRequestSummary]
    public let openMilestones: [GitHubMilestoneSummary]
    public let latestReleaseTag: String?
    public let tracedAt: Date
    public let isOfflineFallback: Bool
    public let errorMessage: String?

    public init(
        nameWithOwner: String,
        defaultBranch: String,
        isPrivate: Bool,
        pushedAt: String? = nil,
        repoURL: String? = nil,
        openPRs: [GitHubPullRequestSummary] = [],
        openMilestones: [GitHubMilestoneSummary] = [],
        latestReleaseTag: String? = nil,
        tracedAt: Date = Date(),
        isOfflineFallback: Bool = false,
        errorMessage: String? = nil
    ) {
        self.nameWithOwner = nameWithOwner
        self.defaultBranch = defaultBranch
        self.isPrivate = isPrivate
        self.pushedAt = pushedAt
        self.repoURL = repoURL
        self.openPRs = openPRs
        self.openMilestones = openMilestones
        self.latestReleaseTag = latestReleaseTag
        self.tracedAt = tracedAt
        self.isOfflineFallback = isOfflineFallback
        self.errorMessage = errorMessage
    }
}

public struct IndexedProject: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var storagePoolID: UUID
    public var storagePoolName: String
    public var isExternal: Bool
    public var physicalPath: String
    public var workspaceProjectionPath: String
    public var projectGroupName: String?
    public var branch: String
    public var dirtyFileCount: Int
    public var remoteURL: String?
    public var githubSlug: String?
    public var worktrees: [ProjectWorktree]
    public var lastCommitDate: Date?
    public var lastNonArtifactEditDate: Date?
    public var lastAgentActivityDate: Date?
    public var lastTouchedDate: Date?
    public var customStaleThresholdDays: Int?
    public var projectionStatus: ProjectionStatus
    public var projectionDetail: String
    public var hasAgentsMD: Bool
    public var hasGlossaryMD: Bool
    public var hasRoadmapMD: Bool
    public var localMilestones: [RoadmapMilestoneSummary]
    public var githubTrace: GitHubTraceSnapshot?
    public var lastIndexedAt: Date

    public init(
        id: String,
        name: String,
        storagePoolID: UUID,
        storagePoolName: String,
        isExternal: Bool,
        physicalPath: String,
        workspaceProjectionPath: String,
        projectGroupName: String? = nil,
        branch: String = "HEAD",
        dirtyFileCount: Int = 0,
        remoteURL: String? = nil,
        githubSlug: String? = nil,
        worktrees: [ProjectWorktree] = [],
        lastCommitDate: Date? = nil,
        lastNonArtifactEditDate: Date? = nil,
        lastAgentActivityDate: Date? = nil,
        lastTouchedDate: Date? = nil,
        customStaleThresholdDays: Int? = nil,
        projectionStatus: ProjectionStatus = .internalNative,
        projectionDetail: String = "",
        hasAgentsMD: Bool = false,
        hasGlossaryMD: Bool = false,
        hasRoadmapMD: Bool = false,
        localMilestones: [RoadmapMilestoneSummary] = [],
        githubTrace: GitHubTraceSnapshot? = nil,
        lastIndexedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.storagePoolID = storagePoolID
        self.storagePoolName = storagePoolName
        self.isExternal = isExternal
        self.physicalPath = physicalPath
        self.workspaceProjectionPath = workspaceProjectionPath
        self.projectGroupName = projectGroupName
        self.branch = branch
        self.dirtyFileCount = dirtyFileCount
        self.remoteURL = remoteURL
        self.githubSlug = githubSlug
        self.worktrees = worktrees
        self.lastCommitDate = lastCommitDate
        self.lastNonArtifactEditDate = lastNonArtifactEditDate
        self.lastAgentActivityDate = lastAgentActivityDate
        self.lastTouchedDate = lastTouchedDate
        self.customStaleThresholdDays = customStaleThresholdDays
        self.projectionStatus = projectionStatus
        self.projectionDetail = projectionDetail
        self.hasAgentsMD = hasAgentsMD
        self.hasGlossaryMD = hasGlossaryMD
        self.hasRoadmapMD = hasRoadmapMD
        self.localMilestones = localMilestones
        self.githubTrace = githubTrace
        self.lastIndexedAt = lastIndexedAt
    }

    public func effectiveThresholdDays(defaultThresholdDays: Int) -> Int {
        max(1, customStaleThresholdDays ?? defaultThresholdDays)
    }

    public func daysSinceTouched(now: Date = Date()) -> Int? {
        guard let lastTouchedDate else { return nil }
        let seconds = max(0, now.timeIntervalSince(lastTouchedDate))
        return Int(seconds / 86_400)
    }

    public func isStale(defaultThresholdDays: Int, now: Date = Date()) -> Bool {
        guard let days = daysSinceTouched(now: now) else { return false }
        return days >= effectiveThresholdDays(defaultThresholdDays: defaultThresholdDays)
    }
}

public struct IndexedProjectGroup: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let storagePoolID: UUID
    public let storagePoolName: String
    public let physicalPath: String
    public let memberProjectNames: [String]

    public init(
        id: String,
        name: String,
        storagePoolID: UUID,
        storagePoolName: String,
        physicalPath: String,
        memberProjectNames: [String]
    ) {
        self.id = id
        self.name = name
        self.storagePoolID = storagePoolID
        self.storagePoolName = storagePoolName
        self.physicalPath = physicalPath
        self.memberProjectNames = memberProjectNames
    }
}

public struct StrayItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let locationLabel: String
    public let isDirectory: Bool
    public let sizeBytes: Int64

    public init(
        id: String,
        name: String,
        path: String,
        locationLabel: String,
        isDirectory: Bool,
        sizeBytes: Int64
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.locationLabel = locationLabel
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
    }
}

public struct RepoIndexSnapshot: Codable, Equatable, Sendable {
    public var updatedAt: Date
    public var workspaceRoot: String
    public var projects: [IndexedProject]
    public var projectGroups: [IndexedProjectGroup]
    public var strayItems: [StrayItem]

    public init(
        updatedAt: Date = Date(),
        workspaceRoot: String = ProDockConfig.defaultWorkspaceRoot,
        projects: [IndexedProject] = [],
        projectGroups: [IndexedProjectGroup] = [],
        strayItems: [StrayItem] = []
    ) {
        self.updatedAt = updatedAt
        self.workspaceRoot = workspaceRoot
        self.projects = projects
        self.projectGroups = projectGroups
        self.strayItems = strayItems
    }
}

public enum ProjectionActionKind: String, Codable, Sendable {
    case alreadySynced
    case createdSymlink
    case healedZeroByte
    case healedWrongTarget
    case refusedConflict
    case skippedOffline
    case failed
}

public struct ProjectionReconcileAction: Identifiable, Equatable, Sendable {
    public var id: String { projectID }
    public let projectID: String
    public let projectName: String
    public let linkPath: String
    public let targetPath: String
    public let kind: ProjectionActionKind
    public let detail: String

    public init(
        projectID: String,
        projectName: String,
        linkPath: String,
        targetPath: String,
        kind: ProjectionActionKind,
        detail: String
    ) {
        self.projectID = projectID
        self.projectName = projectName
        self.linkPath = linkPath
        self.targetPath = targetPath
        self.kind = kind
        self.detail = detail
    }
}

public struct ProjectionReconcileReport: Equatable, Sendable {
    public let dryRun: Bool
    public let actions: [ProjectionReconcileAction]

    public var createdCount: Int { actions.filter { $0.kind == .createdSymlink }.count }
    public var healedCount: Int { actions.filter { $0.kind == .healedZeroByte || $0.kind == .healedWrongTarget }.count }
    public var conflictCount: Int { actions.filter { $0.kind == .refusedConflict }.count }
    public var offlineCount: Int { actions.filter { $0.kind == .skippedOffline }.count }
    public var syncedCount: Int { actions.filter { $0.kind == .alreadySynced }.count }

    public var summaryMessage: String {
        if dryRun {
            return "Pratinjau: \(syncedCount) OK, \(createdCount + healedCount) siap diperbaiki, \(conflictCount) konflik, \(offlineCount) offline."
        }
        return "Sinkronisasi selesai: \(createdCount) dibuat, \(healedCount) diperbaiki, \(conflictCount) konflik ditolak, \(syncedCount) sudah sesuai."
    }

    public init(dryRun: Bool, actions: [ProjectionReconcileAction]) {
        self.dryRun = dryRun
        self.actions = actions
    }
}
