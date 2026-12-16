import Foundation

public enum StoragePoolKind: String, Codable, CaseIterable, Sendable {
    case internalPool
    case directExternal
    case backingImage

    public var displayName: String {
        switch self {
        case .internalPool: return "Penyimpanan Internal Mac"
        case .directExternal: return "SSD Eksternal Langsung (APFS / ExFAT / HFS+)"
        case .backingImage: return "Backing Image APFS di atas SSD Fisik"
        }
    }

    public var shortLabel: String {
        switch self {
        case .internalPool: return "INTERNAL"
        case .directExternal: return "DIRECT SSD"
        case .backingImage: return "BACKING IMAGE"
        }
    }
}

public struct StoragePool: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: StoragePoolKind
    public var hostVolumeUUID: String
    public var hostPartitionUUID: String?
    public var backingImageRelativePath: String?
    public var targetVolumeUUID: String
    public var mountPoint: String
    public var projectsSubpath: String
    public var ejectPhysicalOnEject: Bool
    public var autoMount: Bool
    public var minFreeSpacePercent: Int
    public var disableSpotlight: Bool
    public var legacyDevSSDAdaptor: Bool
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        kind: StoragePoolKind,
        hostVolumeUUID: String,
        hostPartitionUUID: String? = nil,
        backingImageRelativePath: String? = nil,
        targetVolumeUUID: String,
        mountPoint: String,
        projectsSubpath: String = "Code",
        ejectPhysicalOnEject: Bool = true,
        autoMount: Bool = true,
        minFreeSpacePercent: Int = 10,
        disableSpotlight: Bool = true,
        legacyDevSSDAdaptor: Bool = false,
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.hostVolumeUUID = hostVolumeUUID
        self.hostPartitionUUID = hostPartitionUUID
        self.backingImageRelativePath = backingImageRelativePath
        self.targetVolumeUUID = targetVolumeUUID
        self.mountPoint = mountPoint
        self.projectsSubpath = projectsSubpath
        self.ejectPhysicalOnEject = ejectPhysicalOnEject
        self.autoMount = autoMount
        self.minFreeSpacePercent = minFreeSpacePercent
        self.disableSpotlight = disableSpotlight
        self.legacyDevSSDAdaptor = legacyDevSSDAdaptor
        self.enabled = enabled
    }
}

public enum ProjectionMode: String, Codable, CaseIterable, Sendable {
    case registryOnly
    case ejectCleanSymlink
    case staticSymlink

    public var displayName: String {
        switch self {
        case .registryOnly: return "Registry-Only (Tanpa Symlink — Standar Baru)"
        case .ejectCleanSymlink: return "Symlink Otomatis Bersih saat Eject"
        case .staticSymlink: return "Symlink Statis (Legacy)"
        }
    }

    public var shortCLIValue: String {
        switch self {
        case .registryOnly: return "registry"
        case .ejectCleanSymlink: return "eject-clean"
        case .staticSymlink: return "static"
        }
    }

    public static func fromCLI(_ raw: String) -> ProjectionMode? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "registry", "registry-only", "registryonly": return .registryOnly
        case "eject-clean", "ejectclean", "ejectcleansymlink": return .ejectCleanSymlink
        case "static", "static-symlink", "staticsymlink", "legacy": return .staticSymlink
        default: return nil
        }
    }
}

public struct ProDockConfig: Codable, Equatable, Sendable {
    public var workspaceRoot: String
    public var staleThresholdDays: Int
    public var storagePools: [StoragePool]
    public var projectionMode: ProjectionMode
    public var customScratchRoots: [String]

    enum CodingKeys: String, CodingKey {
        case workspaceRoot, staleThresholdDays, storagePools, projectionMode, customScratchRoots
    }

    public init(
        workspaceRoot: String = ProDockConfig.defaultWorkspaceRoot,
        staleThresholdDays: Int = 30,
        storagePools: [StoragePool],
        projectionMode: ProjectionMode = .registryOnly,
        customScratchRoots: [String] = []
    ) {
        self.workspaceRoot = workspaceRoot
        self.staleThresholdDays = staleThresholdDays
        self.storagePools = storagePools
        self.projectionMode = projectionMode
        self.customScratchRoots = customScratchRoots
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.workspaceRoot = try container.decodeIfPresent(String.self, forKey: .workspaceRoot) ?? ProDockConfig.defaultWorkspaceRoot
        self.staleThresholdDays = try container.decodeIfPresent(Int.self, forKey: .staleThresholdDays) ?? 30
        self.storagePools = try container.decode([StoragePool].self, forKey: .storagePools)
        self.projectionMode = try container.decodeIfPresent(ProjectionMode.self, forKey: .projectionMode) ?? .registryOnly
        self.customScratchRoots = try container.decodeIfPresent([String].self, forKey: .customScratchRoots) ?? []
    }

    public static var defaultWorkspaceRoot: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Code", isDirectory: true).path
    }
}

public enum HolderCategory: String, Codable, Sendable {
    case agentOrCoding
    case systemOrUtility
    case other

    public var displayName: String {
        switch self {
        case .agentOrCoding: return "Coding / Agen"
        case .systemOrUtility: return "Sistem / Utilitas"
        case .other: return "Lainnya"
        }
    }
}

public struct ActiveHolder: Identifiable, Equatable, Sendable {
    public var id: String { "\(pid)-\(onHostVolume ? "host" : "target")" }
    public let pid: Int32
    public let command: String
    public let fullCommand: String
    public let samplePath: String
    public let inferredProject: String?
    public let category: HolderCategory
    public let onHostVolume: Bool
    public let isSafeToTerminate: Bool

    public init(
        pid: Int32,
        command: String,
        fullCommand: String,
        samplePath: String,
        inferredProject: String?,
        category: HolderCategory,
        onHostVolume: Bool = false,
        isSafeToTerminate: Bool
    ) {
        self.pid = pid
        self.command = command
        self.fullCommand = fullCommand
        self.samplePath = samplePath
        self.inferredProject = inferredProject
        self.category = category
        self.onHostVolume = onHostVolume
        self.isSafeToTerminate = isSafeToTerminate
    }
}

public struct WriterLock: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let pid: Int32?
    public let owner: String
    public let since: String
    public let isAlive: Bool

    public init(name: String, pid: Int32?, owner: String, since: String, isAlive: Bool) {
        self.name = name
        self.pid = pid
        self.owner = owner
        self.since = since
        self.isAlive = isAlive
    }
}

public struct DiskSpaceInfo: Equatable, Sendable {
    public let freeBytes: Int64
    public let totalBytes: Int64

    public var freePercent: Double {
        guard totalBytes > 0 else { return 0 }
        return (Double(freeBytes) / Double(totalBytes)) * 100.0
    }

    public var usedBytes: Int64 {
        max(0, totalBytes - freeBytes)
    }

    public init(freeBytes: Int64, totalBytes: Int64) {
        self.freeBytes = freeBytes
        self.totalBytes = totalBytes
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB, .useTB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

public enum PoolStatusPhase: String, Codable, Sendable {
    case readyIdle
    case readyBusy
    case mounting
    case ejecting
    case ejectedSafeToUnplug
    case disconnected
    case maintenanceFreeze
    case collisionOrError
    case needsVerification

    public var badgeText: String {
        switch self {
        case .readyIdle: return "SIAP"
        case .readyBusy: return "DIPAKAI"
        case .mounting: return "MOUNTING..."
        case .ejecting: return "EJECTING..."
        case .ejectedSafeToUnplug: return "AMAN DICABUT"
        case .disconnected: return "OFFLINE"
        case .maintenanceFreeze: return "MAINTENANCE"
        case .collisionOrError: return "PERINGATAN"
        case .needsVerification: return "PERLU VERIFIKASI"
        }
    }
}

public struct StoragePoolSnapshot: Identifiable, Equatable, Sendable {
    public var id: UUID { pool.id }
    public let pool: StoragePool
    public var phase: PoolStatusPhase
    public var hostConnected: Bool
    public var hostMountPoint: String?
    public var hostSpace: DiskSpaceInfo?
    public var targetMounted: Bool
    public var targetDevice: String?
    public var targetSpace: DiskSpaceInfo?
    public var activeHolders: [ActiveHolder]
    public var hostHolders: [ActiveHolder]
    public var writerLocks: [WriterLock]
    public var maintenanceMode: String?
    public var maintenanceReason: String?
    public var mountLockActive: Bool
    public var statusMessage: String
    public var lastError: String?
    public var needsVerification: Bool

    public var isLowSpace: Bool {
        let minPct = Double(pool.minFreeSpacePercent)
        if let hs = hostSpace, hs.freePercent < minPct { return true }
        if let ts = targetSpace, ts.freePercent < minPct { return true }
        return false
    }

    public var allTerminableHolders: [ActiveHolder] {
        (activeHolders + hostHolders).filter { $0.isSafeToTerminate }
    }

    public init(
        pool: StoragePool,
        phase: PoolStatusPhase,
        hostConnected: Bool = false,
        hostMountPoint: String? = nil,
        hostSpace: DiskSpaceInfo? = nil,
        targetMounted: Bool = false,
        targetDevice: String? = nil,
        targetSpace: DiskSpaceInfo? = nil,
        activeHolders: [ActiveHolder] = [],
        hostHolders: [ActiveHolder] = [],
        writerLocks: [WriterLock] = [],
        maintenanceMode: String? = nil,
        maintenanceReason: String? = nil,
        mountLockActive: Bool = false,
        statusMessage: String = "",
        lastError: String? = nil,
        needsVerification: Bool = false
    ) {
        self.pool = pool
        self.phase = phase
        self.hostConnected = hostConnected
        self.hostMountPoint = hostMountPoint
        self.hostSpace = hostSpace
        self.targetMounted = targetMounted
        self.targetDevice = targetDevice
        self.targetSpace = targetSpace
        self.activeHolders = activeHolders
        self.hostHolders = hostHolders
        self.writerLocks = writerLocks
        self.maintenanceMode = maintenanceMode
        self.maintenanceReason = maintenanceReason
        self.mountLockActive = mountLockActive
        self.statusMessage = statusMessage
        self.lastError = lastError
        self.needsVerification = needsVerification
    }
}

public struct PhysicalDriveCandidate: Identifiable, Equatable, Sendable {
    public var id: String { "\(deviceIdentifier)-\(volumeUUID)" }
    public let name: String
    public let volumeUUID: String
    public let partitionUUID: String?
    public let mountPoint: String
    public let deviceIdentifier: String
    public let filesystem: String
    public let totalBytes: Int64
    public let freeBytes: Int64
    public let detectedBackingImages: [String]

    public init(
        name: String,
        volumeUUID: String,
        partitionUUID: String?,
        mountPoint: String,
        deviceIdentifier: String,
        filesystem: String,
        totalBytes: Int64,
        freeBytes: Int64,
        detectedBackingImages: [String]
    ) {
        self.name = name
        self.volumeUUID = volumeUUID
        self.partitionUUID = partitionUUID
        self.mountPoint = mountPoint
        self.deviceIdentifier = deviceIdentifier
        self.filesystem = filesystem
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.detectedBackingImages = detectedBackingImages
    }
}

public struct HealthCheckResult: Equatable, Sendable {
    public let success: Bool
    public let summary: String
    public let output: String
    public let timestamp: Date

    public init(success: Bool, summary: String, output: String, timestamp: Date = Date()) {
        self.success = success
        self.summary = summary
        self.output = output
        self.timestamp = timestamp
    }
}

public struct ActionOutcome: Equatable, Sendable {
    public let success: Bool
    public let message: String
    public let blockingHolders: [ActiveHolder]

    public init(success: Bool, message: String, blockingHolders: [ActiveHolder] = []) {
        self.success = success
        self.message = message
        self.blockingHolders = blockingHolders
    }
}

// MARK: - Debug Log

public enum LogLevel: String, Codable, CaseIterable, Sendable {
    case debug
    case info
    case warn
    case error

    public var label: String {
        rawValue.uppercased()
    }
}

public enum LogCategory: String, Codable, CaseIterable, Sendable {
    case storage
    case eject
    case mount
    case preflight
    case ioBudget
    case projection
    case context
    case sleepGuard
    case system

    public var displayName: String {
        switch self {
        case .storage: return "Storage"
        case .eject: return "Safe Eject"
        case .mount: return "Mount"
        case .preflight: return "Pre-Flight"
        case .ioBudget: return "I/O Budget"
        case .projection: return "Projection"
        case .context: return "Context"
        case .sleepGuard: return "Sleep Guard"
        case .system: return "Sistem"
        }
    }
}

public struct DebugLogEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let level: LogLevel
    public let category: LogCategory
    public let action: String
    public let message: String
    public let poolID: String?
    public let poolName: String?
    public let projectName: String?
    public let metadata: [String: String]

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: LogLevel,
        category: LogCategory,
        action: String,
        message: String,
        poolID: String? = nil,
        poolName: String? = nil,
        projectName: String? = nil,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.action = action
        self.message = message
        self.poolID = poolID
        self.poolName = poolName
        self.projectName = projectName
        self.metadata = metadata
    }
}

// MARK: - Pre-Flight

public struct DependencyCheckStatus: Equatable, Sendable {
    public let toolName: String
    public let installed: Bool
    public let executablePath: String?
    public let version: String?
    public let authenticated: Bool
    public let accountName: String?
    public let remediationHint: String

    public var isReady: Bool {
        installed && authenticated
    }

    public init(
        toolName: String,
        installed: Bool,
        executablePath: String? = nil,
        version: String? = nil,
        authenticated: Bool = true,
        accountName: String? = nil,
        remediationHint: String = ""
    ) {
        self.toolName = toolName
        self.installed = installed
        self.executablePath = executablePath
        self.version = version
        self.authenticated = authenticated
        self.accountName = accountName
        self.remediationHint = remediationHint
    }
}

public struct PreflightReport: Equatable, Sendable {
    public let checkedAt: Date
    public let git: DependencyCheckStatus
    public let gh: DependencyCheckStatus

    public var isAllReady: Bool {
        git.isReady && gh.isReady
    }

    public init(checkedAt: Date = Date(), git: DependencyCheckStatus, gh: DependencyCheckStatus) {
        self.checkedAt = checkedAt
        self.git = git
        self.gh = gh
    }
}

public struct IOBudgetState: Equatable, Sendable {
    public let activeJobName: String?
    public let pendingCount: Int
    public let completedCount: Int

    public init(activeJobName: String? = nil, pendingCount: Int = 0, completedCount: Int = 0) {
        self.activeJobName = activeJobName
        self.pendingCount = pendingCount
        self.completedCount = completedCount
    }
}
