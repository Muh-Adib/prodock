import Foundation
import AppKit
import Combine
import ProDockCore

public enum SidebarSection: String, CaseIterable, Identifiable {
    case drivesGuard
    case reposProjections
    case cacheArtifacts
    case contextRoadmap
    case healthLogs

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .drivesGuard: return "Drives & Guard"
        case .reposProjections: return "Repos & Projections"
        case .cacheArtifacts: return "Cache & Artifacts"
        case .contextRoadmap: return "Context & Roadmap"
        case .healthLogs: return "SSD Health & Log"
        }
    }

    public var outlineIcon: String {
        switch self {
        case .drivesGuard: return "externaldrive"
        case .reposProjections: return "folder"
        case .cacheArtifacts: return "shippingbox"
        case .contextRoadmap: return "tray"
        case .healthLogs: return "stethoscope"
        }
    }

    public var filledIcon: String {
        switch self {
        case .drivesGuard: return "externaldrive.fill"
        case .reposProjections: return "folder.fill"
        case .cacheArtifacts: return "shippingbox.fill"
        case .contextRoadmap: return "tray.fill"
        case .healthLogs: return "stethoscope"
        }
    }

    public var milestoneBadge: String? {
        nil
    }

    var accent: ModuleAccent {
        switch self {
        case .drivesGuard: return .drivesGuard
        case .reposProjections: return .reposProjections
        case .cacheArtifacts: return .cacheArtifacts
        case .contextRoadmap: return .contextRoadmap
        case .healthLogs: return .healthLogs
        }
    }
}

public enum RepoFilterMode: String, CaseIterable, Identifiable {
    case all
    case external
    case internalOnly
    case stale
    case conflicts
    case groupsAndStray

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "Semua"
        case .external: return "Eksternal"
        case .internalOnly: return "Internal"
        case .stale: return "Stale"
        case .conflicts: return "Konflik / Symlink"
        case .groupsAndStray: return "Groups & Stray"
        }
    }
}

public enum CacheSubTab: String, CaseIterable, Identifiable {
    case artifacts
    case stores
    case longevity

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .artifacts: return "Build Artifacts"
        case .stores: return "Package Stores"
        case .longevity: return "Umur SSD"
        }
    }

    public var outlineIcon: String {
        switch self {
        case .artifacts: return "shippingbox"
        case .stores: return "square.stack.3d.up"
        case .longevity: return "shield"
        }
    }

    public var filledIcon: String {
        switch self {
        case .artifacts: return "shippingbox.fill"
        case .stores: return "square.stack.3d.up.fill"
        case .longevity: return "shield.fill"
        }
    }
}

public enum ArtifactFilterMode: String, CaseIterable, Identifiable {
    case all
    case staleOnly
    case internalOnly
    case externalOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "Semua"
        case .staleOnly: return "Stale"
        case .internalOnly: return "Internal"
        case .externalOnly: return "Eksternal"
        }
    }
}

public enum ContextSubTab: String, CaseIterable, Identifiable {
    case handoff
    case auditRoadmap
    case sessionArchive

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .handoff: return "Handoff & Resume"
        case .auditRoadmap: return "Audit Context"
        case .sessionArchive: return "Session Archive"
        }
    }

    public var outlineIcon: String {
        switch self {
        case .handoff: return "arrow.triangle.swap"
        case .auditRoadmap: return "checkmark.shield"
        case .sessionArchive: return "archivebox"
        }
    }

    public var filledIcon: String {
        switch self {
        case .handoff: return "arrow.triangle.swap"
        case .auditRoadmap: return "checkmark.shield.fill"
        case .sessionArchive: return "archivebox.fill"
        }
    }
}

public struct BannerFeedback: Equatable {
    public let isError: Bool
    public let message: String
}

@MainActor
public final class AppViewModel: ObservableObject {
    @Published public var config: ProDockConfig
    @Published public var snapshots: [StoragePoolSnapshot] = []
    @Published public var driveCandidates: [PhysicalDriveCandidate] = []
    @Published public var preflight: PreflightReport
    @Published public var debugLogs: [DebugLogEntry] = []
    @Published public var ioBudgetState: IOBudgetState = IOBudgetState()
    @Published public var busyPoolIDs: Set<UUID> = []
    @Published public var banner: BannerFeedback?
    @Published public var lastHealthResult: HealthCheckResult?
    @Published public var lastHealthPoolName: String = ""
    @Published public var loginLaunchEnabled: Bool = false

    @Published public var selectedSection: SidebarSection = .drivesGuard
    @Published public var selectedPoolID: UUID?
    @Published public var showAddPoolSheet: Bool = false
    @Published public var showSettingsSheet: Bool = false
    @Published public var showOnboardingSheet: Bool = false

    // Milestone 2: Repo Index, Projection & Tracer State
    @Published public var repoIndex: RepoIndexSnapshot
    @Published public var isScanningRepos: Bool = false
    @Published public var isTracingGitHub: Bool = false
    @Published public var selectedProjectID: String?
    @Published public var repoFilter: RepoFilterMode = .all
    @Published public var repoSearchText: String = ""
    @Published public var lastReconcileReport: ProjectionReconcileReport?
    @Published public var showMoveProjectSheet: Bool = false

    // Milestone 3: Cache, Package Store & Longevity State
    @Published public var cacheSnapshot: CacheScanSnapshot
    @Published public var isScanningCache: Bool = false
    @Published public var isCleaningCache: Bool = false
    @Published public var selectedArtifactIDs: Set<String> = []
    @Published public var cacheSubTab: CacheSubTab = .artifacts
    @Published public var artifactFilter: ArtifactFilterMode = .all
    @Published public var showCleanPreviewSheet: Bool = false
    @Published public var lastCleanOutcome: ArtifactCleanOutcome?

    // Milestone 4: Context, Resume Point & Session Archive State
    @Published public var contextSubTab: ContextSubTab = .handoff
    @Published public var contextAudits: [ProjectContextAudit] = []
    @Published public var activeHandoff: HandoffBundle?
    @Published public var sessionIndex: SessionIndexSnapshot = SessionIndexSnapshot()
    @Published public var sessionSearchQuery: String = ""
    @Published public var sessionSearchHits: [SessionSearchHit] = []
    @Published public var selectedSessionIDs: Set<String> = []
    @Published public var archiveDestinationPoolID: UUID?
    @Published public var claudeHookInstalled: Bool = false
    @Published public var showArchivePreviewSheet: Bool = false
    @Published public var isScanningSessions: Bool = false
    @Published public var isArchivingSessions: Bool = false

    // Agent Scratch Radar & Smart Triage State (ADR-0007)
    @Published public var scratchSnapshot: ScratchAuditSnapshot = ScratchAuditSnapshot()
    @Published public var isScanningScratch: Bool = false
    @Published public var scratchSort: ScratchSortOption = .junkLikelihood
    @Published public var scratchFilter: ScratchFilterOption = .all
    @Published public var selectedScratchIDs: Set<String> = []
    @Published public var showScratchTrashSheet: Bool = false
    @Published public var showScratchInspectSheet: Bool = false
    @Published public var inspectedScratchDetail: ScratchDetailInspection?
    @Published public var lastScratchTrashOutcome: ScratchTrashOutcome?

    // Milestone 5: Sleep Guard & Checkpoints State
    @Published public var sleepGuardStates: [UUID: SleepGuardPoolState] = [:]
    @Published public var lastSleepDrillReport: SleepGuardDrillReport?
    private var sleepSessionActive = false
    private var detachedPoolIDsDuringSleep = Set<UUID>()

    // Internal Disk Relief Advisor & Offload State
    @Published public var internalReliefReport: InternalDiskReliefReport?
    @Published public var showInternalOffloadSheet: Bool = false
    @Published public var selectedOffloadProjectIDs: Set<String> = []
    @Published public var offloadExcludeBuildArtifacts: Bool = true
    @Published public var isOffloadingRepos: Bool = false

    // System RAM & Swap Pressure Guard State (v0.7)
    @Published public var systemPressure: SystemPressureSnapshot?

    // Debug Log Filter State
    @Published public var logFilterLevel: LogLevel? = nil
    @Published public var logFilterCategory: LogCategory? = nil
    @Published public var logSearchText: String = ""

    public let logger: DebugLogger
    public let store: StoragePoolStore
    public let diskInspector: DiskInspector
    public let manager: StoragePoolManager
    public let ioQueue: IOBudgetQueue
    public let preflightChecker: PreflightChecker
    public let repoStore: RepoIndexStore
    public let repoIndexer: RepoIndexer
    public let ghTracer: GitHubTracer
    public let cacheStore: CacheIndexStore
    public let artifactCleaner: ArtifactCleaner
    public let pkgStoreManager: PackageStoreManager
    public let ssdAdvisor: SSDLongevityAdvisor
    public let contextManager: ProjectContextManager
    public let sessionIndexer: AgentSessionIndexer
    public let resumeManager: ResumePointManager
    public let scratchAuditor: AgentScratchAuditor
    public let checkpointManager: CheckpointManager
    public let sleepGuardManager: SleepGuardManager
    public let internalDiskAdvisor: InternalDiskAdvisor
    public let pressureMonitor: SystemPressureMonitor

    public var onOpenMainWindow: ((SidebarSection) -> Void)?
    public var onQuit: (() -> Void)?

    private var isForegroundActive = false
    private var refreshTimer: Timer?
    private var checkpointSweepTimer: Timer?
    private var isRefreshing = false
    private var isSweepingCheckpoints = false
    private var diskEventWorkItem: DispatchWorkItem?
    private var autoMountCooldown: [UUID: Date] = [:]

    public static let appLaunchAgentLabel = "com.prodock.app"

    public init(startTimers: Bool = true) {
        let logger = DebugLogger()
        let store = StoragePoolStore(logger: logger)
        let diskInspector = DiskInspector()
        let manager = StoragePoolManager(store: store, diskInspector: diskInspector, logger: logger)
        let ioQueue = IOBudgetQueue(logger: logger)
        let preflightChecker = PreflightChecker(logger: logger)
        let repoStore = RepoIndexStore(logger: logger)
        let repoIndexer = RepoIndexer(store: repoStore, logger: logger)
        let ghTracer = GitHubTracer(logger: logger)
        let cacheStore = CacheIndexStore()
        let artifactCleaner = ArtifactCleaner(logger: logger)
        let pkgStoreManager = PackageStoreManager(logger: logger)
        let ssdAdvisor = SSDLongevityAdvisor(diskInspector: diskInspector, logger: logger)
        let contextManager = ProjectContextManager(logger: logger)
        let sessionIndexer = AgentSessionIndexer(logger: logger)
        let resumeManager = ResumePointManager(contextManager: contextManager, sessionIndexer: sessionIndexer, logger: logger)
        let scratchAuditor = AgentScratchAuditor(logger: logger)
        let checkpointManager = CheckpointManager(logger: logger)
        let sleepGuardManager = SleepGuardManager(
            storageManager: manager,
            checkpointManager: checkpointManager,
            resumeManager: resumeManager,
            processInspector: manager.processInspector,
            logger: logger
        )
        let internalDiskAdvisor = InternalDiskAdvisor(
            repoIndexer: repoIndexer,
            processInspector: manager.processInspector,
            logger: logger
        )
        let pressureMonitor = SystemPressureMonitor()

        self.logger = logger
        self.store = store
        self.diskInspector = diskInspector
        self.manager = manager
        self.ioQueue = ioQueue
        self.preflightChecker = preflightChecker
        self.repoStore = repoStore
        self.repoIndexer = repoIndexer
        self.ghTracer = ghTracer
        self.cacheStore = cacheStore
        self.artifactCleaner = artifactCleaner
        self.pkgStoreManager = pkgStoreManager
        self.ssdAdvisor = ssdAdvisor
        self.contextManager = contextManager
        self.sessionIndexer = sessionIndexer
        self.resumeManager = resumeManager
        self.scratchAuditor = scratchAuditor
        self.checkpointManager = checkpointManager
        self.sleepGuardManager = sleepGuardManager
        self.internalDiskAdvisor = internalDiskAdvisor
        self.pressureMonitor = pressureMonitor

        let loadedConfig = store.loadConfig()
        self.config = loadedConfig
        self.preflight = preflightChecker.runCheck()
        let loadedIndex = repoStore.load()
        self.repoIndex = loadedIndex
        self.selectedProjectID = loadedIndex.projects.first?.id
        self.cacheSnapshot = cacheStore.load()
        self.sessionIndex = sessionIndexer.loadIndex()
        self.sleepGuardStates = sleepGuardManager.currentStates()
        self.claudeHookInstalled = resumeManager.isClaudeStopHookInstalled()
        self.archiveDestinationPoolID = loadedConfig.storagePools.first(where: { $0.enabled && $0.kind != .internalPool })?.id
        self.loginLaunchEnabled = FileManager.default.fileExists(atPath: Self.appLaunchAgentURL.path)

        ioQueue.onStateChange = { [weak self] state in
            DispatchQueue.main.async {
                self?.ioBudgetState = state
            }
        }

        if startTimers {
            if !self.preflight.isAllReady {
                self.showOnboardingSheet = true
            }
            startTimer(interval: 60.0)
            startCheckpointSweepTimer()
            refreshNow(triggerRepoScan: true, forceHolders: true)
            refreshDebugLogs()
        } else {
            let initSnaps = manager.inspectAll(pools: loadedConfig.storagePools.filter(\.enabled), includeHolders: true)
            self.snapshots = initSnaps
            self.contextAudits = loadedIndex.projects.prefix(12).map { contextManager.auditProject(project: $0) }
            if let first = loadedIndex.projects.first {
                self.activeHandoff = resumeManager.buildHandoffBundle(project: first, sessionIndex: self.sessionIndex)
            }
            self.internalReliefReport = internalDiskAdvisor.analyze(
                config: loadedConfig,
                poolSnapshots: initSnaps,
                repoIndex: loadedIndex,
                cacheSnapshot: self.cacheSnapshot,
                sessionIndex: self.sessionIndex
            )
            let internalFree = initSnaps.first(where: { $0.pool.kind == .internalPool })?.targetSpace?.freeBytes ?? 0
            self.systemPressure = pressureMonitor.inspect(internalFreeBytes: internalFree)
            self.debugLogs = logger.query(limit: 40)
        }
    }

    public static var appLaunchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.prodock.app.plist")
    }

    public static var legacyLaunchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.user.mount-devssd.plist")
    }

    public var isLegacyAgentLoaded: Bool {
        FileManager.default.fileExists(atPath: Self.legacyLaunchAgentURL.path)
    }

    public var internalSnapshot: StoragePoolSnapshot? {
        snapshots.first(where: { $0.pool.kind == .internalPool })
    }

    public var externalSnapshots: [StoragePoolSnapshot] {
        snapshots.filter { $0.pool.kind != .internalPool }
    }

    public var selectedProject: IndexedProject? {
        guard let id = selectedProjectID else { return filteredProjects.first }
        return repoIndex.projects.first(where: { $0.id == id }) ?? filteredProjects.first
    }

    public var staleProjectsCount: Int {
        repoIndex.projects.filter { $0.isStale(defaultThresholdDays: config.staleThresholdDays) }.count
    }

    public var projectionIssuesCount: Int {
        repoIndex.projects.filter { $0.projectionStatus == .projectionConflict || $0.projectionStatus.isAutoHealable }.count
    }

    public var conflictCount: Int {
        repoIndex.projects.filter { $0.projectionStatus == .projectionConflict }.count
    }

    public var offlinePoolsPresent: Bool {
        externalSnapshots.contains(where: { !$0.targetMounted })
    }

    public var filteredArtifacts: [BuildArtifactItem] {
        cacheSnapshot.artifacts.filter { item in
            switch artifactFilter {
            case .all: return true
            case .staleOnly: return item.isProjectStale
            case .internalOnly: return !item.isExternal
            case .externalOnly: return item.isExternal
            }
        }
    }

    public var selectedArtifacts: [BuildArtifactItem] {
        cacheSnapshot.artifacts.filter { selectedArtifactIDs.contains($0.id) }
    }

    public var selectedArtifactBytes: Int64 {
        selectedArtifacts.reduce(0) { $0 + $1.sizeBytes }
    }

    public var filteredProjects: [IndexedProject] {
        let query = repoSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return repoIndex.projects.filter { p in
            switch repoFilter {
            case .all: break
            case .external: if !p.isExternal { return false }
            case .internalOnly: if p.isExternal { return false }
            case .stale: if !p.isStale(defaultThresholdDays: config.staleThresholdDays) { return false }
            case .conflicts:
                if p.projectionStatus != .projectionConflict && !p.projectionStatus.isAutoHealable {
                    return false
                }
            case .groupsAndStray: break
            }

            if !query.isEmpty {
                let hay = [p.name, p.branch, p.storagePoolName, p.projectGroupName ?? "", p.githubSlug ?? ""]
                    .joined(separator: " ")
                    .lowercased()
                if !hay.contains(query) { return false }
            }
            return true
        }
    }

    public func setForegroundActive(_ active: Bool) {
        isForegroundActive = active
        startTimer(interval: active ? 8.0 : 60.0)
        if active {
            refreshNow(triggerRepoScan: false, forceHolders: true)
            refreshDebugLogs()
        }
    }

    private func startTimer(interval: TimeInterval) {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshNow(triggerRepoScan: false)
            }
        }
    }

    private func startCheckpointSweepTimer() {
        checkpointSweepTimer?.invalidate()
        checkpointSweepTimer = Timer.scheduledTimer(withTimeInterval: 600.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sweepBackgroundCheckpoints()
            }
        }
    }

    public func refreshNow(triggerRepoScan: Bool = false, forceHolders: Bool = false) {
        guard !isRefreshing else { return }
        isRefreshing = true
        let loaded = store.loadConfig()
        self.config = loaded
        let enabledPools = loaded.storagePools.filter(\.enabled)
        let includeHolders = isForegroundActive || forceHolders || triggerRepoScan

        ioQueue.submit(
            name: "Inspeksi Storage Pools",
            silentIfFast: !triggerRepoScan && !forceHolders
        ) { [manager] in
            manager.inspectAll(pools: enabledPools, includeHolders: includeHolders)
        } completion: { [weak self] newSnapshots in
            DispatchQueue.main.async {
                guard let self else { return }
                self.snapshots = newSnapshots
                if self.selectedPoolID == nil {
                    self.selectedPoolID = newSnapshots.first?.id
                }
                self.isRefreshing = false
                if triggerRepoScan {
                    self.scanRepoIndex()
                } else if self.internalReliefReport == nil {
                    self.refreshInternalDiskAdvisor()
                }
                if self.isForegroundActive || self.systemPressure == nil {
                    self.refreshSystemPressure()
                }
            }
        }
    }

    // MARK: - Repo Index, Projections & GitHub Tracer

    public func scanRepoIndex() {
        guard !isScanningRepos else { return }
        isScanningRepos = true
        let currentConfig = config
        let currentSnaps = snapshots.isEmpty
            ? currentConfig.storagePools.filter(\.enabled).map { manager.inspect(pool: $0) }
            : snapshots

        ioQueue.submit(name: "Scan & Indeks Repositori") { [repoIndexer] in
            repoIndexer.scanAll(config: currentConfig, poolSnapshots: currentSnaps)
        } completion: { [weak self] updatedIndex in
            DispatchQueue.main.async {
                guard let self else { return }
                self.repoIndex = updatedIndex
                self.isScanningRepos = false
                if self.selectedProjectID == nil || !updatedIndex.projects.contains(where: { $0.id == self.selectedProjectID }) {
                    self.selectedProjectID = updatedIndex.projects.first?.id
                }
                self.refreshInternalDiskAdvisor()
                self.sweepBackgroundCheckpoints()
                self.refreshDebugLogs()
            }
        }
    }

    public func sweepBackgroundCheckpoints() {
        guard !isSweepingCheckpoints else { return }
        let mountedExtIDs = Set(snapshots.filter { $0.pool.kind != .internalPool && $0.targetMounted }.map(\.pool.id))
        let targets = repoIndex.projects.filter { $0.isExternal && mountedExtIDs.contains($0.storagePoolID) && $0.projectionStatus != .offline }
        guard !targets.isEmpty else { return }

        isSweepingCheckpoints = true
        ioQueue.submit(name: "Background Checkpoint Sweep", silentIfFast: true) { [checkpointManager, sleepGuardManager] in
            let report = checkpointManager.sweepDirtyProjects(projects: targets, reason: "auto-idle", keepLatestCount: 5)
            sleepGuardManager.recordPrewarmedCheckpoints(refsByPoolID: report.refsByPoolID)
            return report
        } completion: { [weak self] _ in
            DispatchQueue.main.async {
                self?.isSweepingCheckpoints = false
                self?.refreshDebugLogs()
            }
        }
    }

    public func reconcileProjections(apply: Bool) {
        let currentIndex = repoIndex
        ioQueue.submit(name: apply ? "Auto-Heal Workspace Projections" : "Cek Workspace Projections") { [repoIndexer] in
            repoIndexer.reconcileProjections(index: currentIndex, dryRun: !apply)
        } completion: { [weak self] pair in
            DispatchQueue.main.async {
                guard let self else { return }
                self.repoIndex = pair.0
                self.lastReconcileReport = pair.1
                self.banner = BannerFeedback(
                    isError: pair.1.conflictCount > 0 && apply,
                    message: pair.1.summaryMessage
                )
                self.refreshDebugLogs()
            }
        }
    }

    public func traceProjectWithGitHub(project: IndexedProject) {
        guard !isTracingGitHub else { return }
        isTracingGitHub = true

        ioQueue.submit(name: "Trace GitHub: \(project.name)", poolName: project.storagePoolName) { [ghTracer, repoStore] in
            let trace = ghTracer.trace(project: project)
            return repoStore.updateGitHubTrace(projectID: project.id, trace: trace)
        } completion: { [weak self] updatedIndex in
            DispatchQueue.main.async {
                guard let self else { return }
                self.repoIndex = updatedIndex
                self.isTracingGitHub = false
                if let p = updatedIndex.projects.first(where: { $0.id == project.id }),
                   let tr = p.githubTrace {
                    self.banner = BannerFeedback(
                        isError: false,
                        message: tr.isOfflineFallback
                            ? "Trace \(project.name) memakai fallback offline."
                            : "Trace \(tr.nameWithOwner): \(tr.openPRs.count) PR terbuka."
                    )
                }
                self.refreshDebugLogs()
            }
        }
    }

    public func setProjectStaleOverride(projectID: String, days: Int?) {
        repoIndex = repoStore.setStaleOverride(projectID: projectID, days: days)
        refreshDebugLogs()
    }

    public func moveProject(project: IndexedProject, toPool targetPool: StoragePool, excludeBuildArtifacts: Bool = false) {
        let currentConfig = config
        ioQueue.submit(name: "Pindah Project \(project.name)", poolName: targetPool.name) { [repoIndexer, manager] in
            let outcome = repoIndexer.moveProject(
                project: project,
                toPool: targetPool,
                config: currentConfig,
                excludeBuildArtifacts: excludeBuildArtifacts
            )
            if outcome.success {
                let snaps = currentConfig.storagePools.filter(\.enabled).map { manager.inspect(pool: $0) }
                let idx = repoIndexer.scanAll(config: currentConfig, poolSnapshots: snaps)
                return (outcome, snaps, idx as RepoIndexSnapshot?)
            }
            return (outcome, [], nil)
        } completion: { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.banner = BannerFeedback(isError: !result.0.success, message: result.0.message)
                if let newIdx = result.2 {
                    self.snapshots = result.1
                    self.repoIndex = newIdx
                    self.refreshInternalDiskAdvisor()
                }
                self.refreshDebugLogs()
            }
        }
    }

    public func refreshInternalDiskAdvisor() {
        let currentConfig = config
        let currentSnaps = snapshots
        let currentIdx = repoIndex
        let currentCache = cacheSnapshot
        let currentSess = sessionIndex
        ioQueue.submit(name: "Analisis Ruang Disk Internal") { [internalDiskAdvisor] in
            internalDiskAdvisor.analyze(
                config: currentConfig,
                poolSnapshots: currentSnaps,
                repoIndex: currentIdx,
                cacheSnapshot: currentCache,
                sessionIndex: currentSess
            )
        } completion: { [weak self] report in
            DispatchQueue.main.async {
                self?.internalReliefReport = report
                self?.refreshDebugLogs()
            }
        }
    }

    public func openInternalOffloadSheet() {
        if let report = internalReliefReport {
            selectedOffloadProjectIDs = Set(report.internalRepoCandidates.filter(\.isReadyToOffload).map(\.id))
        } else {
            selectedOffloadProjectIDs = Set(repoIndex.projects.filter { !$0.isExternal }.map(\.id))
        }
        showInternalOffloadSheet = true
    }

    public func offloadSelectedInternalRepos(toPool targetPool: StoragePool, excludeBuildArtifacts: Bool) {
        let selectedIDs = selectedOffloadProjectIDs
        let targets = repoIndex.projects.filter { selectedIDs.contains($0.id) && !$0.isExternal }
        guard !targets.isEmpty else { return }

        isOffloadingRepos = true
        let currentConfig = config
        ioQueue.submit(name: "Pindahkan \(targets.count) Repo Internal ke \(targetPool.name)", poolName: targetPool.name) { [internalDiskAdvisor, repoIndexer, manager] in
            let outcome = internalDiskAdvisor.offloadRepos(
                projects: targets,
                toPool: targetPool,
                config: currentConfig,
                excludeBuildArtifacts: excludeBuildArtifacts,
                dryRun: false
            )
            let snaps = currentConfig.storagePools.filter(\.enabled).map { manager.inspect(pool: $0) }
            let idx = repoIndexer.scanAll(config: currentConfig, poolSnapshots: snaps)
            return (outcome, snaps, idx)
        } completion: { [weak self] tuple in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isOffloadingRepos = false
                self.showInternalOffloadSheet = false
                self.snapshots = tuple.1
                self.repoIndex = tuple.2
                let failed = tuple.0.results.filter { !$0.success }
                self.banner = BannerFeedback(isError: !failed.isEmpty && failed.count == tuple.0.results.count, message: tuple.0.summaryMessage)
                self.refreshInternalDiskAdvisor()
                self.refreshDebugLogs()
            }
        }
    }

    public func openProjectInFinder(project: IndexedProject) {
        let path = FileManager.default.fileExists(atPath: project.physicalPath)
            ? project.physicalPath
            : project.workspaceProjectionPath
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        }
    }

    public func openProjectInTerminal(project: IndexedProject) {
        let path = FileManager.default.fileExists(atPath: project.workspaceProjectionPath)
            ? project.workspaceProjectionPath
            : project.physicalPath
        guard FileManager.default.fileExists(atPath: path) else { return }
        _ = ShellRunner.shared.run(executable: "/usr/bin/open", arguments: ["-a", "Terminal", path], timeout: 5.0)
    }

    // MARK: - Milestone 3: Cache, Artifacts & SSD Longevity

    public func scanCacheAndArtifacts() {
        guard !isScanningCache else { return }
        isScanningCache = true
        let currentConfig = config
        let currentIndex = repoIndex
        let previousArtifacts = cacheSnapshot.artifacts
        let currentSnaps = snapshots.isEmpty
            ? currentConfig.storagePools.filter(\.enabled).map { manager.inspect(pool: $0) }
            : snapshots

        ioQueue.submit(name: "Scan Cache, Package Store & Artefak") { [artifactCleaner, pkgStoreManager, ssdAdvisor, cacheStore] in
            let artifacts = artifactCleaner.scanArtifacts(
                index: currentIndex,
                config: currentConfig,
                previousArtifacts: previousArtifacts
            )
            let stores = pkgStoreManager.inspectStores(config: currentConfig, poolSnapshots: currentSnaps)
            let slacks = ssdAdvisor.inspectBackingImages(config: currentConfig, poolSnapshots: currentSnaps)
            let snap = CacheScanSnapshot(
                scannedAt: Date(),
                artifacts: artifacts,
                packageStores: stores,
                backingImageSlack: slacks
            )
            cacheStore.save(snap)
            return snap
        } completion: { [weak self] snap in
            DispatchQueue.main.async {
                guard let self else { return }
                self.cacheSnapshot = snap
                self.selectedArtifactIDs = self.selectedArtifactIDs.intersection(Set(snap.artifacts.map(\.id)))
                self.isScanningCache = false
                self.refreshDebugLogs()
            }
        }
    }

    public func toggleArtifactSelection(_ id: String) {
        if selectedArtifactIDs.contains(id) {
            selectedArtifactIDs.remove(id)
        } else {
            selectedArtifactIDs.insert(id)
        }
    }

    public func selectAllStaleArtifacts() {
        let staleIDs = cacheSnapshot.artifacts.filter(\.isProjectStale).map(\.id)
        selectedArtifactIDs.formUnion(staleIDs)
    }

    public func clearArtifactSelection() {
        selectedArtifactIDs.removeAll()
    }

    public func cleanSelectedArtifacts() {
        let targetIDs = selectedArtifactIDs
        let allItems = cacheSnapshot.artifacts
        guard !targetIDs.isEmpty, !isCleaningCache else { return }
        isCleaningCache = true
        showCleanPreviewSheet = false

        ioQueue.submit(name: "Bersihkan Build Artifact Terpilih") { [artifactCleaner, cacheStore] in
            let outcome = artifactCleaner.cleanArtifacts(selectedIDs: targetIDs, from: allItems)
            let remaining = allItems.filter { FileManager.default.fileExists(atPath: $0.path) }
            return (outcome, remaining, cacheStore)
        } completion: { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isCleaningCache = false
                self.lastCleanOutcome = result.0
                self.cacheSnapshot.artifacts = result.1
                self.cacheSnapshot.scannedAt = Date()
                result.2.save(self.cacheSnapshot)
                self.selectedArtifactIDs.removeAll()
                self.banner = BannerFeedback(isError: !result.0.errors.isEmpty, message: result.0.summaryMessage)
                self.refreshNow(triggerRepoScan: false)
                self.refreshDebugLogs()
            }
        }
    }

    public func applyCoLocatedStore(pool: StoragePool, manager mgr: PackageManagerKind) {
        let currentConfig = config
        ioQueue.submit(name: "Aktifkan \(mgr.displayName) Store di \(pool.name)", poolName: pool.name) { [pkgStoreManager] in
            pkgStoreManager.applyPerVolumeStore(pool: pool, manager: mgr, config: currentConfig)
        } completion: { [weak self] outcome in
            DispatchQueue.main.async {
                self?.banner = BannerFeedback(isError: !outcome.success, message: outcome.message)
                self?.scanCacheAndArtifacts()
            }
        }
    }

    public func cleanGlobalLegacyStore(manager mgr: PackageManagerKind) {
        let procInspector = manager.processInspector
        ioQueue.submit(name: "Bersihkan Global Store \(mgr.displayName)") { [pkgStoreManager] in
            pkgStoreManager.cleanGlobalLegacyStore(manager: mgr, processInspector: procInspector)
        } completion: { [weak self] outcome in
            DispatchQueue.main.async {
                self?.banner = BannerFeedback(isError: !outcome.success, message: outcome.message)
                self?.scanCacheAndArtifacts()
                self?.refreshNow(triggerRepoScan: false)
                self?.refreshInternalDiskAdvisor()
            }
        }
    }

    public func refreshSystemPressure() {
        let internalFree = internalSnapshot?.targetSpace?.freeBytes ?? 0
        ioQueue.submit(name: "Inspeksi Tekanan RAM & Swap", silentIfFast: true) { [pressureMonitor] in
            pressureMonitor.inspect(internalFreeBytes: internalFree)
        } completion: { [weak self] snap in
            DispatchQueue.main.async {
                self?.systemPressure = snap
            }
        }
    }

    public func cleanRegeneratableDevCaches() {
        let caches = internalReliefReport?.developerCaches.filter(\.safeToCleanDirectly) ?? []
        guard !caches.isEmpty else { return }
        ioQueue.submit(name: "Bersihkan Developer Cache") { [internalDiskAdvisor] in
            internalDiskAdvisor.cleanRegeneratableCaches(items: caches)
        } completion: { [weak self] outcome in
            DispatchQueue.main.async {
                self?.banner = BannerFeedback(isError: !outcome.errors.isEmpty && outcome.deletedCount == 0, message: outcome.summaryMessage)
                self?.refreshNow(triggerRepoScan: false)
                self?.refreshInternalDiskAdvisor()
                self?.refreshDebugLogs()
            }
        }
    }

    public func cleanInternalBuildArtifacts(for project: IndexedProject) {
        ioQueue.submit(name: "Bersihkan Build Artifact \(project.name)") { [internalDiskAdvisor] in
            internalDiskAdvisor.cleanInternalProjectBuildArtifacts(project: project)
        } completion: { [weak self] outcome in
            DispatchQueue.main.async {
                self?.banner = BannerFeedback(isError: !outcome.errors.isEmpty && outcome.deletedCount == 0, message: outcome.summaryMessage)
                self?.refreshInternalDiskAdvisor()
                self?.scanCacheAndArtifacts()
                self?.refreshDebugLogs()
            }
        }
    }

    public func terminateInternalRepoHolders(for project: IndexedProject) {
        let procInspector = manager.processInspector
        ioQueue.submit(name: "Hentikan Pemegang \(project.name)") {
            let holders = procInspector.inspectActiveHolders(mountPoint: project.physicalPath)
            let pids = holders.filter(\.isSafeToTerminate).map(\.pid)
            let signaled = procInspector.gracefulTerminate(pids: pids)
            return signaled.count
        } completion: { [weak self] count in
            DispatchQueue.main.async {
                self?.banner = BannerFeedback(
                    isError: count == 0,
                    message: count > 0
                        ? "Mengirim SIGTERM ke \(count) proses pemegang '\(project.name)'. Tunggu 1-2 detik lalu klik muat ulang."
                        : "Tidak ada proses aman yang bisa dihentikan via SIGTERM pada '\(project.name)'."
                )
                self?.refreshInternalDiskAdvisor()
                self?.refreshDebugLogs()
            }
        }
    }

    public func revertCoLocatedStore(pool: StoragePool, manager mgr: PackageManagerKind) {
        let currentConfig = config
        ioQueue.submit(name: "Kembalikan \(mgr.displayName) Store di \(pool.name)", poolName: pool.name) { [pkgStoreManager] in
            pkgStoreManager.revertPerVolumeStore(pool: pool, manager: mgr, config: currentConfig)
        } completion: { [weak self] outcome in
            DispatchQueue.main.async {
                self?.banner = BannerFeedback(isError: !outcome.success, message: outcome.message)
                self?.scanCacheAndArtifacts()
            }
        }
    }

    public func disableSpotlight(pool: StoragePool) {
        ioQueue.submit(name: "Matikan Spotlight di \(pool.name)", poolName: pool.name) { [ssdAdvisor] in
            ssdAdvisor.ensureSpotlightDisabled(pool: pool)
        } completion: { [weak self] outcome in
            DispatchQueue.main.async {
                self?.banner = BannerFeedback(isError: !outcome.success, message: outcome.message)
                self?.scanCacheAndArtifacts()
            }
        }
    }

    public func compactBackingImage(pool: StoragePool) {
        guard let snap = snapshots.first(where: { $0.pool.id == pool.id }) else { return }
        ioQueue.submit(name: "Padatkan Backing Image \(pool.name)", poolName: pool.name) { [ssdAdvisor] in
            ssdAdvisor.compactBackingImage(pool: pool, snapshot: snap)
        } completion: { [weak self] outcome in
            DispatchQueue.main.async {
                self?.banner = BannerFeedback(isError: !outcome.success, message: outcome.message)
                self?.scanCacheAndArtifacts()
            }
        }
    }

    // MARK: - Pre-Flight & Debug Log

    public func rerunPreflight() {
        ioQueue.submit(name: "Pre-Flight Check git & gh") { [preflightChecker] in
            preflightChecker.runCheck()
        } completion: { [weak self] report in
            DispatchQueue.main.async {
                self?.preflight = report
                self?.refreshDebugLogs()
            }
        }
    }

    public func refreshDebugLogs() {
        let level = logFilterLevel
        let category = logFilterCategory
        let search = logSearchText
        DispatchQueue.global(qos: .utility).async { [logger] in
            let entries = logger.query(level: level, category: category, search: search, limit: 300)
            DispatchQueue.main.async {
                self.debugLogs = entries
            }
        }
    }

    // MARK: - Disk Events

    public func handleDiskTopologyChanged(notifyHandler: @escaping (String, String) -> Void) {
        diskEventWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let loaded = self.store.loadConfig()
            self.config = loaded

            let now = Date()
            var eligibleAutoMountIDs = Set<UUID>()
            for pool in loaded.storagePools where pool.enabled && pool.autoMount && !pool.legacyDevSSDAdaptor && pool.kind != .internalPool {
                let lastAttempt = self.autoMountCooldown[pool.id] ?? .distantPast
                if now.timeIntervalSince(lastAttempt) > 10.0 {
                    eligibleAutoMountIDs.insert(pool.id)
                    self.autoMountCooldown[pool.id] = now
                }
            }

            let enabled = loaded.storagePools.filter(\.enabled)
            let immutableEligibleIDs = eligibleAutoMountIDs
            self.ioQueue.submit(name: "Sinkronisasi Event Disk") { [manager, diskInspector, repoIndexer, sleepGuardManager] in
                diskInspector.invalidateCache()
                let initialSnaps = manager.inspectAll(pools: enabled, includeHolders: true)
                var updatedSnapshots: [StoragePoolSnapshot] = []
                for var snap in initialSnaps {
                    let pool = snap.pool
                    if snap.needsVerification {
                        DispatchQueue.main.async {
                            notifyHandler(
                                "Unplanned Detach Terdeteksi",
                                "\(pool.name) terputus tanpa Safe Eject. Jalankan Verifikasi di ProDock."
                            )
                        }
                    }

                    if immutableEligibleIDs.contains(pool.id),
                       snap.hostConnected,
                       !snap.targetMounted,
                       snap.maintenanceMode == nil {
                        let outcome = manager.safeMount(pool: pool, auto: true)
                        snap = manager.inspect(pool: pool)
                        if outcome.success && snap.targetMounted {
                            DispatchQueue.main.async {
                                notifyHandler("Storage Pool Siap", "\(pool.name) ter-mount aman.")
                            }
                        }
                    }
                    _ = sleepGuardManager.handlePoolReconnectedAfterWake(pool: pool, snapshot: snap)
                    updatedSnapshots.append(snap)
                }
                let updatedIndex = repoIndexer.scanAll(config: loaded, poolSnapshots: updatedSnapshots)
                return (updatedSnapshots, updatedIndex, sleepGuardManager.currentStates())
            } completion: { [weak self] triple in
                DispatchQueue.main.async {
                    self?.snapshots = triple.0
                    self?.repoIndex = triple.1
                    self?.sleepGuardStates = triple.2
                    self?.sweepBackgroundCheckpoints()
                    self?.refreshDebugLogs()
                }
            }
        }
        diskEventWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }

    public func handleWillSleepSynchronously(budgetSeconds: TimeInterval = 1.5) {
        sleepSessionActive = true
        detachedPoolIDsDuringSleep.removeAll()
        _ = sleepGuardManager.prepareForSleep(
            pools: config.storagePools,
            projects: repoIndex.projects,
            snapshots: snapshots,
            budgetSeconds: budgetSeconds,
            runInlineCheckpoints: false
        )
        sleepGuardStates = sleepGuardManager.currentStates()
        refreshDebugLogs()
    }

    public func handleWillSleep() {
        handleWillSleepSynchronously(budgetSeconds: 1.5)
    }

    public func runSleepGuardDrill() {
        let currentPools = config.storagePools
        let currentProjects = repoIndex.projects
        let currentSnaps = snapshots
        ioQueue.submit(name: "Uji Kesiapan Sleep Guard") { [sleepGuardManager] in
            sleepGuardManager.runReadinessDrill(
                pools: currentPools,
                projects: currentProjects,
                snapshots: currentSnaps,
                budgetSeconds: 1.5
            )
        } completion: { [weak self] report in
            DispatchQueue.main.async {
                guard let self else { return }
                self.lastSleepDrillReport = report
                self.banner = BannerFeedback(isError: !report.withinBudget, message: report.summaryMessage)
                self.refreshDebugLogs()
            }
        }
    }

    public func notePoolUnmountedDuringSleep() {
        guard sleepSessionActive else { return }
        for (poolID, state) in sleepGuardStates where state.phase == .suspendedDuringSleep {
            detachedPoolIDsDuringSleep.insert(poolID)
        }
    }

    public func handleDidWake(notifyHandler: @escaping (String, String) -> Void) {
        sleepSessionActive = false
        let detached = detachedPoolIDsDuringSleep
        detachedPoolIDsDuringSleep.removeAll()
        let enabled = config.storagePools.filter(\.enabled)

        ioQueue.submit(name: "Sleep Guard Pemulihan Bangun") { [manager, sleepGuardManager] in
            let currentSnaps = enabled.map { manager.inspect(pool: $0) }
            let updates = sleepGuardManager.handleWake(snapshots: currentSnaps, detachObservedDuringSleep: detached)
            let updatedSnaps = enabled.map { manager.inspect(pool: $0) }
            return (updatedSnaps, sleepGuardManager.currentStates(), updates)
        } completion: { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.snapshots = result.0
                self.sleepGuardStates = result.1
                for upd in result.2 where upd.needsUserAction {
                    notifyHandler("Sleep Guard: \(upd.poolName)", upd.detailMessage)
                }
                self.refreshDebugLogs()
            }
        }
    }

    public func completeSleepRecovery(poolID: UUID, terminateStaleHolders: Bool) {
        ioQueue.submit(name: "Selesaikan Pemulihan Sleep Guard") { [sleepGuardManager] in
            let outcome = sleepGuardManager.completeOneClickRecovery(
                poolID: poolID,
                terminateStaleHolders: terminateStaleHolders
            )
            return (outcome, sleepGuardManager.currentStates())
        } completion: { [weak self] pair in
            DispatchQueue.main.async {
                self?.sleepGuardStates = pair.1
                self?.banner = BannerFeedback(isError: !pair.0.success, message: pair.0.message)
                self?.refreshNow(triggerRepoScan: false)
                self?.refreshDebugLogs()
            }
        }
    }

    // MARK: - Pool Actions

    public func safeEject(pool: StoragePool, imageOnly: Bool = false) {
        guard pool.kind != .internalPool, !busyPoolIDs.contains(pool.id) else { return }
        busyPoolIDs.insert(pool.id)
        banner = nil
        let projectionMode = config.projectionMode
        let currentIndex = repoIndex

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let outcome = self.manager.safeEject(pool: pool, imageOnly: imageOnly)
            if outcome.success && projectionMode == .ejectCleanSymlink {
                _ = self.repoIndexer.cleanExternalSymlinks(forPoolID: pool.id, index: currentIndex)
            }
            let updated = self.manager.inspect(pool: pool)
            DispatchQueue.main.async {
                self.busyPoolIDs.remove(pool.id)
                self.replaceSnapshot(updated)
                self.banner = BannerFeedback(isError: !outcome.success, message: outcome.message)
                self.refreshDebugLogs()
                if outcome.success {
                    self.scanRepoIndex()
                }
            }
        }
    }

    public func safeEjectAllExternal() {
        let mounted = externalSnapshots.filter { $0.targetMounted || $0.hostConnected }.map(\.pool)
        for pool in mounted {
            safeEject(pool: pool, imageOnly: false)
        }
    }

    public func terminateHoldersAndEject(pool: StoragePool, pids: [Int32]) {
        guard !busyPoolIDs.contains(pool.id) else { return }
        busyPoolIDs.insert(pool.id)
        banner = nil

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let outcome = self.manager.gracefulStopAndEject(pool: pool, pids: pids)
            let updated = self.manager.inspect(pool: pool)
            DispatchQueue.main.async {
                self.busyPoolIDs.remove(pool.id)
                self.replaceSnapshot(updated)
                self.banner = BannerFeedback(isError: !outcome.success, message: outcome.message)
                self.refreshDebugLogs()
            }
        }
    }

    public func terminateSingleHolder(pool: StoragePool, pid: Int32) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let signaled = self.manager.processInspector.gracefulTerminate(pids: [pid])
            self.logger.log(
                level: signaled.isEmpty ? .warn : .info,
                category: .eject,
                action: "sigterm_single_holder",
                message: signaled.isEmpty ? "Gagal kirim SIGTERM ke PID \(pid)" : "Kirim SIGTERM ke PID \(pid)",
                poolID: pool.id.uuidString,
                poolName: pool.name
            )
            Thread.sleep(forTimeInterval: 0.6)
            let updated = self.manager.inspect(pool: pool)
            DispatchQueue.main.async {
                self.replaceSnapshot(updated)
                self.banner = BannerFeedback(
                    isError: signaled.isEmpty,
                    message: signaled.isEmpty
                        ? "Gagal mengirim SIGTERM ke PID \(pid)."
                        : "Sinyal berhenti (SIGTERM) dikirim ke PID \(pid)."
                )
                self.refreshDebugLogs()
            }
        }
    }

    public func safeMount(pool: StoragePool) {
        guard pool.kind != .internalPool, !busyPoolIDs.contains(pool.id) else { return }
        busyPoolIDs.insert(pool.id)
        banner = nil
        let projectionMode = config.projectionMode
        let currentIndex = repoIndex

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let outcome = self.manager.safeMount(pool: pool, auto: false)
            if outcome.success && projectionMode == .ejectCleanSymlink {
                _ = self.repoIndexer.reconcileProjections(index: currentIndex, dryRun: false)
            }
            let updated = self.manager.inspect(pool: pool)
            DispatchQueue.main.async {
                self.busyPoolIDs.remove(pool.id)
                self.replaceSnapshot(updated)
                self.banner = BannerFeedback(isError: !outcome.success, message: outcome.message)
                self.refreshDebugLogs()
                if outcome.success {
                    self.scanRepoIndex()
                }
            }
        }
    }

    public func toggleMaintenanceFreeze(pool: StoragePool, enable: Bool) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            self.manager.toggleMaintenanceFreeze(pool: pool, enable: enable)
            let updated = self.manager.inspect(pool: pool)
            DispatchQueue.main.async {
                self.replaceSnapshot(updated)
                self.banner = BannerFeedback(
                    isError: false,
                    message: enable
                        ? "Maintenance Freeze aktif untuk \(pool.name)."
                        : "Maintenance Freeze \(pool.name) dimatikan."
                )
                self.refreshDebugLogs()
            }
        }
    }

    public func runHealthCheck(pool: StoragePool) {
        guard !busyPoolIDs.contains(pool.id) else { return }
        busyPoolIDs.insert(pool.id)

        ioQueue.submit(name: "Verifikasi \(pool.name)", poolName: pool.name) { [manager] in
            let res = manager.runHealthCheck(pool: pool)
            let snap = manager.inspect(pool: pool)
            return (res, snap)
        } completion: { [weak self] pair in
            DispatchQueue.main.async {
                guard let self else { return }
                self.busyPoolIDs.remove(pool.id)
                self.replaceSnapshot(pair.1)
                self.lastHealthResult = pair.0
                self.lastHealthPoolName = pool.name
                self.selectedSection = .healthLogs
                self.onOpenMainWindow?(.healthLogs)
                self.refreshDebugLogs()
            }
        }
    }

    public func openInFinder(snapshot: StoragePoolSnapshot) {
        let path: String?
        if snapshot.pool.kind == .internalPool {
            path = config.workspaceRoot
        } else {
            path = snapshot.targetMounted ? snapshot.pool.mountPoint : snapshot.hostMountPoint
        }
        if let path, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        }
    }

    public func scanExternalDrives() {
        ioQueue.submit(name: "Scan Physical Drives") { [diskInspector] in
            diskInspector.discoverExternalDrives()
        } completion: { [weak self] drives in
            DispatchQueue.main.async {
                self?.driveCandidates = drives
                self?.refreshDebugLogs()
            }
        }
    }

    // MARK: - Config CRUD

    public func upsertPool(_ pool: StoragePool) {
        config = store.upsertPool(pool)
        refreshNow(triggerRepoScan: true)
        refreshDebugLogs()
    }

    public func deletePool(id: UUID) {
        config = store.deletePool(id: id)
        refreshNow(triggerRepoScan: true)
        refreshDebugLogs()
    }

    public func updateWorkspaceSettings(workspaceRoot: String, staleThresholdDays: Int, projectionMode: ProjectionMode? = nil) {
        config = store.updateWorkspaceSettings(
            workspaceRoot: workspaceRoot,
            staleThresholdDays: staleThresholdDays,
            projectionMode: projectionMode
        )
        repoStore.writeRegistryManifest(snapshot: repoIndex, projectionMode: config.projectionMode)
        banner = BannerFeedback(isError: false, message: "Pengaturan ProDock (Mode: \(config.projectionMode.displayName)) disimpan.")
        scanRepoIndex()
        refreshDebugLogs()
    }

    public var displayedScratchItems: [AgentScratchItem] {
        ScratchAuditSnapshot.sortItems(scratchSnapshot.filtered(by: scratchFilter), by: scratchSort)
    }

    public func scanAgentScratch() {
        guard !isScanningScratch else { return }
        isScanningScratch = true
        let currentConfig = config
        let currentProjects = repoIndex.projects
        let sortOption = scratchSort
        ioQueue.submit(name: "Audit Folder Scratch Agen") { [scratchAuditor] in
            scratchAuditor.scanScratch(config: currentConfig, indexedProjects: currentProjects, sortBy: sortOption)
        } completion: { [weak self] snap in
            DispatchQueue.main.async {
                guard let self else { return }
                self.scratchSnapshot = snap
                self.selectedScratchIDs = self.selectedScratchIDs.intersection(Set(snap.items.map(\.id)))
                self.isScanningScratch = false
                self.refreshDebugLogs()
            }
        }
    }

    public func toggleScratchSelection(_ id: String) {
        if selectedScratchIDs.contains(id) {
            selectedScratchIDs.remove(id)
        } else {
            selectedScratchIDs.insert(id)
        }
    }

    public func selectRecommendedTrashScratch() {
        let ids = scratchSnapshot.items.filter(\.isTrashRecommended).map(\.id)
        selectedScratchIDs.formUnion(ids)
    }

    public func inspectScratchItem(_ item: AgentScratchItem) {
        let currentProjects = repoIndex.projects
        ioQueue.submit(name: "Inspeksi Detail \(item.name)") { [scratchAuditor] in
            scratchAuditor.inspectItemDetail(item: item, indexedProjects: currentProjects)
        } completion: { [weak self] detail in
            DispatchQueue.main.async {
                self?.inspectedScratchDetail = detail
                self?.showScratchInspectSheet = true
            }
        }
    }

    public func trashSelectedScratchItems() {
        let ids = selectedScratchIDs
        let snap = scratchSnapshot
        let currentConfig = config
        guard !ids.isEmpty else { return }
        showScratchTrashSheet = false
        ioQueue.submit(name: "Pindahkan Scratch Terpilih ke Trash") { [scratchAuditor] in
            scratchAuditor.trashScratchItems(itemIDs: ids, from: snap, config: currentConfig, allowActive: false, dryRun: false)
        } completion: { [weak self] outcome in
            DispatchQueue.main.async {
                guard let self else { return }
                self.lastScratchTrashOutcome = outcome
                self.selectedScratchIDs.removeAll()
                self.banner = BannerFeedback(isError: !outcome.errors.isEmpty, message: outcome.summaryMessage)
                self.scanAgentScratch()
                self.refreshDebugLogs()
            }
        }
    }

    public func adoptScratchItemToExternalPool(_ item: AgentScratchItem) {
        guard let targetPool = externalSnapshots.first(where: \.targetMounted)?.pool
            ?? config.storagePools.first(where: { $0.enabled && $0.kind != .internalPool }) else {
            banner = BannerFeedback(isError: true, message: "Belum ada Storage Pool eksternal ter-mount sebagai tujuan adopsi.")
            return
        }
        let currentConfig = config
        ioQueue.submit(name: "Adopsi '\(item.name)' ke \(targetPool.name)", poolName: targetPool.name) { [scratchAuditor] in
            scratchAuditor.adoptScratchItem(
                item: item,
                toPool: targetPool,
                config: currentConfig,
                initGit: !item.isGitRepo,
                removeOriginal: false
            )
        } completion: { [weak self] outcome in
            DispatchQueue.main.async {
                self?.banner = BannerFeedback(isError: !outcome.success, message: outcome.message)
                self?.scanAgentScratch()
                self?.scanRepoIndex()
                self?.refreshDebugLogs()
            }
        }
    }

    // MARK: - LaunchAgent (Login Item)

    public func setLoginLaunch(enabled: Bool) {
        let plistURL = Self.appLaunchAgentURL
        let bundleExec = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/ProDock").path
        let fallbackExec = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/ProDock.app/Contents/MacOS/ProDock").path
        let execPath = FileManager.default.isExecutableFile(atPath: bundleExec) ? bundleExec : fallbackExec

        if enabled {
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
              <key>Label</key><string>\(Self.appLaunchAgentLabel)</string>
              <key>ProgramArguments</key>
              <array>
                <string>\(execPath)</string>
              </array>
              <key>RunAtLoad</key><true/>
              <key>KeepAlive</key><false/>
              <key>StandardOutPath</key><string>\(store.baseDirectory.path)/launchagent.out</string>
              <key>StandardErrorPath</key><string>\(store.baseDirectory.path)/launchagent.err</string>
            </dict>
            </plist>
            """
            try? FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? plist.write(to: plistURL, atomically: true, encoding: .utf8)
            _ = ShellRunner.shared.run(executable: "/bin/launchctl", arguments: ["load", plistURL.path], timeout: 5.0)
            loginLaunchEnabled = true
        } else {
            _ = ShellRunner.shared.run(executable: "/bin/launchctl", arguments: ["unload", plistURL.path], timeout: 5.0)
            try? FileManager.default.removeItem(at: plistURL)
            loginLaunchEnabled = false
        }
        logger.log(
            level: .info,
            category: .system,
            action: "toggle_login_launch",
            message: "Auto-start login ProDock=\(enabled)"
        )
    }

    // MARK: - Menu Bar Icon

    public var overallMenuBarIcon: (symbol: String, color: NSColor, tooltip: String) {
        if externalSnapshots.contains(where: { $0.phase == .collisionOrError || $0.phase == .needsVerification }) {
            return ("externaldrive.badge.exclamationmark", .systemRed, "ProDock: Perlu Verifikasi / Peringatan")
        }
        if externalSnapshots.contains(where: { $0.phase == .mounting || $0.phase == .ejecting }) || !busyPoolIDs.isEmpty {
            return ("externaldrive.badge.timemachine", .systemBlue, "ProDock: Sedang memproses mount/eject...")
        }
        if externalSnapshots.contains(where: { $0.phase == .readyBusy }) {
            return ("externaldrive.fill.badge.person.crop", .systemOrange, "ProDock: Storage Pool eksternal sedang dipakai")
        }
        if externalSnapshots.contains(where: { $0.phase == .readyIdle }) {
            return ("externaldrive.fill.badge.checkmark", .systemGreen, "ProDock: Storage Pool siap & aman")
        }
        return ("externaldrive.badge.checkmark", .labelColor, "ProDock: Mode Internal-Only Aktif")
    }

    // MARK: - Milestone 4: Context, Resume Point & Session Archive

    public var contextSelectedProject: IndexedProject? {
        if let id = selectedProjectID, let match = repoIndex.projects.first(where: { $0.id == id }) {
            return match
        }
        return repoIndex.projects.first
    }

    public func auditAllProjectContexts() {
        let projects = repoIndex.projects
        ioQueue.submit(name: "Audit Project Context") { [contextManager] in
            projects.map { contextManager.auditProject(project: $0) }
        } completion: { [weak self] audits in
            DispatchQueue.main.async {
                self?.contextAudits = audits
            }
        }
    }

    public func initializeProjectContext(for project: IndexedProject) {
        ioQueue.submit(name: "Inisialisasi Context \(project.name)") { [contextManager] in
            contextManager.ensureSingleEntrypoint(project: project, createMissingPointers: false)
        } completion: { [weak self] outcome in
            DispatchQueue.main.async {
                self?.banner = BannerFeedback(isError: !outcome.success, message: outcome.message)
                self?.auditAllProjectContexts()
                self?.refreshDebugLogs()
            }
        }
    }

    public func generateHandoff(for project: IndexedProject, query: String? = nil) {
        let idx = sessionIndex
        ioQueue.submit(name: "Susun Handoff \(project.name)") { [resumeManager] in
            resumeManager.buildHandoffBundle(project: project, query: query, sessionIndex: idx)
        } completion: { [weak self] bundle in
            DispatchQueue.main.async {
                self?.activeHandoff = bundle
                self?.refreshDebugLogs()
            }
        }
    }

    public func buildDeterministicFallback(for project: IndexedProject) {
        let idx = sessionIndex
        ioQueue.submit(name: "Fallback Resume Point \(project.name)") { [resumeManager] in
            _ = resumeManager.buildDeterministicFallback(project: project, recentSessions: idx.sessions)
            return resumeManager.buildHandoffBundle(project: project, sessionIndex: idx)
        } completion: { [weak self] bundle in
            DispatchQueue.main.async {
                self?.activeHandoff = bundle
                self?.banner = BannerFeedback(isError: false, message: "Fallback Resume Point deterministik dibuat untuk \(project.name).")
                self?.refreshDebugLogs()
            }
        }
    }

    public func copyHandoffPromptToClipboard() {
        guard let bundle = activeHandoff else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(bundle.promptText, forType: .string)
        banner = BannerFeedback(
            isError: false,
            message: "Paket Handoff \(bundle.projectName) disalin (~\(bundle.estimatedTokens) token)."
        )
    }

    public func toggleClaudeStopHook() {
        let install = !claudeHookInstalled
        let outcome = install
            ? resumeManager.installClaudeStopHook()
            : resumeManager.uninstallClaudeStopHook()
        claudeHookInstalled = resumeManager.isClaudeStopHookInstalled()
        banner = BannerFeedback(isError: !outcome.success, message: outcome.message)
        refreshDebugLogs()
    }

    public func scanAgentSessions() {
        guard !isScanningSessions else { return }
        isScanningSessions = true
        let projects = repoIndex.projects
        let existing = sessionIndex
        ioQueue.submit(name: "Pindai Agent Sessions") { [sessionIndexer] in
            sessionIndexer.scanSessions(projects: projects, existing: existing)
        } completion: { [weak self] snap in
            DispatchQueue.main.async {
                guard let self else { return }
                self.sessionIndex = snap
                self.isScanningSessions = false
                if !self.sessionSearchQuery.isEmpty {
                    self.searchSessions()
                }
                self.refreshDebugLogs()
            }
        }
    }

    public func searchSessions() {
        let q = sessionSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            sessionSearchHits = []
            return
        }
        sessionSearchHits = sessionIndexer.search(query: q, in: sessionIndex, includeArchived: true, limit: 30)
    }

    public func toggleSessionSelection(_ id: String) {
        if selectedSessionIDs.contains(id) {
            selectedSessionIDs.remove(id)
        } else {
            selectedSessionIDs.insert(id)
        }
    }

    public func selectArchivableSessions(olderThanDays: Int) {
        let ids = sessionIndex.archivableSessions(olderThanDays: olderThanDays).map(\.id)
        selectedSessionIDs.formUnion(ids)
    }

    public func archiveSelectedSessions() {
        guard !selectedSessionIDs.isEmpty,
              let poolID = archiveDestinationPoolID,
              let targetPool = config.storagePools.first(where: { $0.id == poolID }),
              !isArchivingSessions else { return }
        isArchivingSessions = true
        showArchivePreviewSheet = false
        let ids = selectedSessionIDs
        let snap = sessionIndex

        ioQueue.submit(name: "Arsipkan Agent Sessions ke \(targetPool.name)", poolName: targetPool.name) { [sessionIndexer] in
            sessionIndexer.archiveSessions(sessionIDs: ids, from: snap, targetPool: targetPool)
        } completion: { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.sessionIndex = result.0
                self.isArchivingSessions = false
                self.selectedSessionIDs.removeAll()
                self.banner = BannerFeedback(isError: !result.1.errors.isEmpty, message: result.1.summaryMessage)
                self.refreshNow(triggerRepoScan: false)
                self.refreshDebugLogs()
            }
        }
    }

    private func replaceSnapshot(_ snapshot: StoragePoolSnapshot) {
        if let idx = snapshots.firstIndex(where: { $0.id == snapshot.id }) {
            snapshots[idx] = snapshot
        } else {
            refreshNow(triggerRepoScan: false)
        }
    }
}
