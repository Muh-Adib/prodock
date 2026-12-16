import Foundation

public enum PackageManagerKind: String, Codable, CaseIterable, Sendable {
    case bun
    case pnpm
    case npm

    public var displayName: String {
        switch self {
        case .bun: return "Bun"
        case .pnpm: return "pnpm"
        case .npm: return "npm"
        }
    }

    public var defaultStoreRelativePath: String {
        switch self {
        case .bun: return "bun"
        case .pnpm: return "pnpm"
        case .npm: return "npm"
        }
    }

    public var iconName: String {
        switch self {
        case .bun: return "hare"
        case .pnpm: return "square.stack.3d.up"
        case .npm: return "shippingbox"
        }
    }
}

public struct BuildArtifactItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let projectID: String
    public let projectName: String
    public let storagePoolID: UUID
    public let storagePoolName: String
    public let isExternal: Bool
    public let isProjectStale: Bool
    public let artifactName: String
    public let path: String
    public let sizeBytes: Int64
    public let directoryMtime: Date?
    public let measurementTimedOut: Bool

    enum CodingKeys: String, CodingKey {
        case id, projectID, projectName, storagePoolID, storagePoolName
        case isExternal, isProjectStale, artifactName, path, sizeBytes
        case directoryMtime, measurementTimedOut
    }

    public init(
        projectID: String,
        projectName: String,
        storagePoolID: UUID,
        storagePoolName: String,
        isExternal: Bool,
        isProjectStale: Bool,
        artifactName: String,
        path: String,
        sizeBytes: Int64,
        directoryMtime: Date? = nil,
        measurementTimedOut: Bool = false
    ) {
        self.id = path
        self.projectID = projectID
        self.projectName = projectName
        self.storagePoolID = storagePoolID
        self.storagePoolName = storagePoolName
        self.isExternal = isExternal
        self.isProjectStale = isProjectStale
        self.artifactName = artifactName
        self.path = path
        self.sizeBytes = sizeBytes
        self.directoryMtime = directoryMtime
        self.measurementTimedOut = measurementTimedOut
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedPath = try container.decode(String.self, forKey: .path)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? decodedPath
        self.projectID = try container.decode(String.self, forKey: .projectID)
        self.projectName = try container.decode(String.self, forKey: .projectName)
        self.storagePoolID = try container.decode(UUID.self, forKey: .storagePoolID)
        self.storagePoolName = try container.decode(String.self, forKey: .storagePoolName)
        self.isExternal = try container.decode(Bool.self, forKey: .isExternal)
        self.isProjectStale = try container.decode(Bool.self, forKey: .isProjectStale)
        self.artifactName = try container.decode(String.self, forKey: .artifactName)
        self.path = decodedPath
        self.sizeBytes = try container.decode(Int64.self, forKey: .sizeBytes)
        self.directoryMtime = try container.decodeIfPresent(Date.self, forKey: .directoryMtime)
        self.measurementTimedOut = try container.decodeIfPresent(Bool.self, forKey: .measurementTimedOut) ?? false
    }
}

public struct PackageStoreStatus: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let manager: PackageManagerKind
    public let poolID: UUID
    public let poolName: String
    public let storePath: String
    public let sizeBytes: Int64
    public let isCoLocatedConfigured: Bool
    public let isSameVolumeAsPool: Bool
    public let existsOnDisk: Bool
    public let isGlobalLegacyStore: Bool

    public init(
        manager: PackageManagerKind,
        poolID: UUID,
        poolName: String,
        storePath: String,
        sizeBytes: Int64,
        isCoLocatedConfigured: Bool,
        isSameVolumeAsPool: Bool,
        existsOnDisk: Bool,
        isGlobalLegacyStore: Bool = false
    ) {
        self.id = "\(poolID.uuidString):\(manager.rawValue):\(isGlobalLegacyStore ? "global" : "colocated")"
        self.manager = manager
        self.poolID = poolID
        self.poolName = poolName
        self.storePath = storePath
        self.sizeBytes = sizeBytes
        self.isCoLocatedConfigured = isCoLocatedConfigured
        self.isSameVolumeAsPool = isSameVolumeAsPool
        self.existsOnDisk = existsOnDisk
        self.isGlobalLegacyStore = isGlobalLegacyStore
    }
}

public struct BackingImageSlackInfo: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let poolID: UUID
    public let poolName: String
    public let imagePath: String
    public let physicalSizeBytes: Int64
    public let virtualUsedBytes: Int64
    public let reclaimableSlackBytes: Int64
    public let isDetachedAndCompactable: Bool
    public let spotlightDisabled: Bool

    public init(
        poolID: UUID,
        poolName: String,
        imagePath: String,
        physicalSizeBytes: Int64,
        virtualUsedBytes: Int64,
        reclaimableSlackBytes: Int64,
        isDetachedAndCompactable: Bool,
        spotlightDisabled: Bool
    ) {
        self.id = poolID.uuidString
        self.poolID = poolID
        self.poolName = poolName
        self.imagePath = imagePath
        self.physicalSizeBytes = physicalSizeBytes
        self.virtualUsedBytes = virtualUsedBytes
        self.reclaimableSlackBytes = reclaimableSlackBytes
        self.isDetachedAndCompactable = isDetachedAndCompactable
        self.spotlightDisabled = spotlightDisabled
    }
}

public struct CacheScanSnapshot: Codable, Equatable, Sendable {
    public var scannedAt: Date
    public var artifacts: [BuildArtifactItem]
    public var packageStores: [PackageStoreStatus]
    public var backingImageSlack: [BackingImageSlackInfo]

    public var totalArtifactBytes: Int64 {
        artifacts.reduce(0) { $0 + $1.sizeBytes }
    }

    public var staleArtifactBytes: Int64 {
        artifacts.filter(\.isProjectStale).reduce(0) { $0 + $1.sizeBytes }
    }

    public var totalStoreBytes: Int64 {
        packageStores.reduce(0) { $0 + $1.sizeBytes }
    }

    public var totalSlackBytes: Int64 {
        backingImageSlack.reduce(0) { $0 + $1.reclaimableSlackBytes }
    }

    public var totalReclaimableBytes: Int64 {
        totalArtifactBytes + totalSlackBytes
    }

    public init(
        scannedAt: Date = Date(),
        artifacts: [BuildArtifactItem] = [],
        packageStores: [PackageStoreStatus] = [],
        backingImageSlack: [BackingImageSlackInfo] = []
    ) {
        self.scannedAt = scannedAt
        self.artifacts = artifacts
        self.packageStores = packageStores
        self.backingImageSlack = backingImageSlack
    }
}

public struct ArtifactCleanOutcome: Equatable, Sendable {
    public let deletedCount: Int
    public let skippedCount: Int
    public let reclaimedBytes: Int64
    public let errors: [String]

    public var summaryMessage: String {
        let sizeStr = DiskSpaceInfo.formatBytes(reclaimedBytes)
        if errors.isEmpty {
            return "Berhasil membersihkan \(deletedCount) Build Artifact (\(sizeStr) dibebaskan)."
        }
        return "Membersihkan \(deletedCount) item (\(sizeStr)), \(skippedCount) dilewati: \(errors.first ?? "")"
    }

    public init(deletedCount: Int, skippedCount: Int, reclaimedBytes: Int64, errors: [String] = []) {
        self.deletedCount = deletedCount
        self.skippedCount = skippedCount
        self.reclaimedBytes = reclaimedBytes
        self.errors = errors
    }
}
