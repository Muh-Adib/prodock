import Foundation

public struct RepoIndexOverrides: Codable, Equatable, Sendable {
    public var customStaleThresholdDaysByProjectID: [String: Int]

    public init(customStaleThresholdDaysByProjectID: [String: Int] = [:]) {
        self.customStaleThresholdDaysByProjectID = customStaleThresholdDaysByProjectID
    }
}

public struct ProjectRegistryEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let physicalPath: String
    public let storagePoolName: String
    public let isExternal: Bool
    public let status: String
    public let branch: String
    public let agentsMDPath: String?
    public let resumePointPath: String

    public init(
        id: String,
        name: String,
        physicalPath: String,
        storagePoolName: String,
        isExternal: Bool,
        status: String,
        branch: String,
        agentsMDPath: String?,
        resumePointPath: String
    ) {
        self.id = id
        self.name = name
        self.physicalPath = physicalPath
        self.storagePoolName = storagePoolName
        self.isExternal = isExternal
        self.status = status
        self.branch = branch
        self.agentsMDPath = agentsMDPath
        self.resumePointPath = resumePointPath
    }
}

public struct ProjectRegistryManifest: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let projectionMode: ProjectionMode
    public let workspaceRoot: String
    public let projects: [ProjectRegistryEntry]

    public init(
        generatedAt: Date = Date(),
        projectionMode: ProjectionMode,
        workspaceRoot: String,
        projects: [ProjectRegistryEntry]
    ) {
        self.generatedAt = generatedAt
        self.projectionMode = projectionMode
        self.workspaceRoot = workspaceRoot
        self.projects = projects
    }
}

public final class RepoIndexStore: @unchecked Sendable {
    public let baseDirectory: URL
    public let indexFileURL: URL
    public let overridesFileURL: URL
    public let registryFileURL: URL

    private let fm = FileManager.default
    private let lock = NSLock()
    private let logger: DebugLogger

    public init(
        baseDirectory: URL? = nil,
        logger: DebugLogger? = nil
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let root = baseDirectory ?? home.appendingPathComponent(".prodock", isDirectory: true)
        self.baseDirectory = root
        let indexDir = root.appendingPathComponent("index", isDirectory: true)
        self.indexFileURL = indexDir.appendingPathComponent("repo-index.json")
        self.overridesFileURL = indexDir.appendingPathComponent("repo-overrides.json")
        self.registryFileURL = root.appendingPathComponent("registry.json")
        self.logger = logger ?? DebugLogger(
            logsDirectory: root.appendingPathComponent("logs", isDirectory: true)
        )
    }

    public func ensureDirectories() {
        try? fm.createDirectory(at: indexFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    public func load() -> RepoIndexSnapshot {
        lock.lock()
        defer { lock.unlock() }
        ensureDirectories()

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if fm.fileExists(atPath: indexFileURL.path),
           let data = try? Data(contentsOf: indexFileURL),
           let decoded = try? decoder.decode(RepoIndexSnapshot.self, from: data) {
            return decoded
        }
        return RepoIndexSnapshot()
    }

    public func save(_ snapshot: RepoIndexSnapshot, projectionMode: ProjectionMode = .registryOnly) {
        lock.lock()
        defer { lock.unlock() }
        ensureDirectories()

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: indexFileURL, options: .atomic)
        }

        writeRegistryManifestUnlocked(snapshot: snapshot, projectionMode: projectionMode)
    }

    public func writeRegistryManifest(snapshot: RepoIndexSnapshot, projectionMode: ProjectionMode) {
        lock.lock()
        defer { lock.unlock() }
        ensureDirectories()
        writeRegistryManifestUnlocked(snapshot: snapshot, projectionMode: projectionMode)
    }

    private func writeRegistryManifestUnlocked(snapshot: RepoIndexSnapshot, projectionMode: ProjectionMode) {
        let resumeDir = baseDirectory.appendingPathComponent("resume", isDirectory: true)
        let entries = snapshot.projects.map { proj -> ProjectRegistryEntry in
            let safeID = proj.id
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: ":", with: "_")
                .replacingOccurrences(of: " ", with: "_")
            let resumePath = resumeDir.appendingPathComponent("\(safeID).json").path
            let agentsPath = proj.hasAgentsMD
                ? URL(fileURLWithPath: proj.physicalPath, isDirectory: true).appendingPathComponent("AGENTS.md").path
                : nil
            return ProjectRegistryEntry(
                id: proj.id,
                name: proj.name,
                physicalPath: proj.physicalPath,
                storagePoolName: proj.storagePoolName,
                isExternal: proj.isExternal,
                status: proj.projectionStatus == .offline ? "OFFLINE" : "ONLINE",
                branch: proj.branch,
                agentsMDPath: agentsPath,
                resumePointPath: resumePath
            )
        }
        let manifest = ProjectRegistryManifest(
            generatedAt: Date(),
            projectionMode: projectionMode,
            workspaceRoot: snapshot.workspaceRoot,
            projects: entries
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(manifest) {
            try? data.write(to: registryFileURL, options: .atomic)
        }
    }

    public func loadOverrides() -> RepoIndexOverrides {
        lock.lock()
        defer { lock.unlock() }
        ensureDirectories()
        if fm.fileExists(atPath: overridesFileURL.path),
           let data = try? Data(contentsOf: overridesFileURL),
           let decoded = try? JSONDecoder().decode(RepoIndexOverrides.self, from: data) {
            return decoded
        }
        return RepoIndexOverrides()
    }

    public func setStaleOverride(projectID: String, days: Int?) -> RepoIndexSnapshot {
        lock.lock()
        defer { lock.unlock() }
        ensureDirectories()

        var overrides = RepoIndexOverrides()
        if fm.fileExists(atPath: overridesFileURL.path),
           let data = try? Data(contentsOf: overridesFileURL),
           let decoded = try? JSONDecoder().decode(RepoIndexOverrides.self, from: data) {
            overrides = decoded
        }

        if let days {
            overrides.customStaleThresholdDaysByProjectID[projectID] = max(1, days)
        } else {
            overrides.customStaleThresholdDaysByProjectID.removeValue(forKey: projectID)
        }

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(overrides) {
            try? data.write(to: overridesFileURL, options: .atomic)
        }

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var snapshot = RepoIndexSnapshot()
        if fm.fileExists(atPath: indexFileURL.path),
           let data = try? Data(contentsOf: indexFileURL),
           let decoded = try? dec.decode(RepoIndexSnapshot.self, from: data) {
            snapshot = decoded
        }

        if let idx = snapshot.projects.firstIndex(where: { $0.id == projectID }) {
            snapshot.projects[idx].customStaleThresholdDays = days.map { max(1, $0) }
            let snapEnc = JSONEncoder()
            snapEnc.dateEncodingStrategy = .iso8601
            snapEnc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? snapEnc.encode(snapshot) {
                try? data.write(to: indexFileURL, options: .atomic)
            }
            logger.log(
                level: .info,
                category: .projection,
                action: "set_stale_override",
                message: days.map { "Atur ambang Stale Project=\($0) hari" } ?? "Kembalikan ambang Stale Project ke bawaan global",
                projectName: snapshot.projects[idx].name
            )
        }
        return snapshot
    }

    public func updateGitHubTrace(projectID: String, trace: GitHubTraceSnapshot) -> RepoIndexSnapshot {
        lock.lock()
        defer { lock.unlock() }
        ensureDirectories()

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var snapshot = RepoIndexSnapshot()
        if fm.fileExists(atPath: indexFileURL.path),
           let data = try? Data(contentsOf: indexFileURL),
           let decoded = try? dec.decode(RepoIndexSnapshot.self, from: data) {
            snapshot = decoded
        }

        if let idx = snapshot.projects.firstIndex(where: { $0.id == projectID }) {
            snapshot.projects[idx].githubTrace = trace
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(snapshot) {
                try? data.write(to: indexFileURL, options: .atomic)
            }
        }
        return snapshot
    }
}
