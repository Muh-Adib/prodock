import Foundation

public enum ScratchRecommendationKind: String, Codable, CaseIterable, Sendable {
    case safeTrashCandidate
    case supersededVersion
    case duplicateOfIndexedRepo
    case adoptToPool
    case reviewManual
    case keepActiveProject

    public var badgeText: String {
        switch self {
        case .safeTrashCandidate: return "KANDIDAT TRASH"
        case .supersededVersion: return "VERSI LAMA"
        case .duplicateOfIndexedRepo: return "DUPLIKAT REPO"
        case .adoptToPool: return "ADOPSI KE POOL"
        case .reviewManual: return "TINJAU MANUAL"
        case .keepActiveProject: return "AKTIF (<7 HARI)"
        }
    }

    public var sortPriority: Int {
        switch self {
        case .safeTrashCandidate: return 1
        case .supersededVersion: return 2
        case .duplicateOfIndexedRepo: return 3
        case .adoptToPool: return 4
        case .reviewManual: return 5
        case .keepActiveProject: return 6
        }
    }

    public var isRecommendedForTrash: Bool {
        self == .safeTrashCandidate || self == .supersededVersion
    }
}

public enum ScratchSortOption: String, Codable, CaseIterable, Sendable {
    case junkLikelihood
    case sizeDescending
    case oldestFirst
    case nameAscending

    public var displayName: String {
        switch self {
        case .junkLikelihood: return "Paling Layak Dibersihkan"
        case .sizeDescending: return "Ukuran Terbesar"
        case .oldestFirst: return "Paling Lama"
        case .nameAscending: return "Nama A–Z"
        }
    }

    public static func fromCLI(_ raw: String) -> ScratchSortOption? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "junk", "recommendation", "rekomendasi": return .junkLikelihood
        case "size", "ukuran": return .sizeDescending
        case "age", "oldest", "lama": return .oldestFirst
        case "name", "nama": return .nameAscending
        default: return nil
        }
    }
}

public enum ScratchFilterOption: String, Codable, CaseIterable, Sendable {
    case all
    case trashCandidates
    case duplicates
    case adoptable
    case activeOrReview

    public var displayName: String {
        switch self {
        case .all: return "Semua"
        case .trashCandidates: return "Kandidat Sampah"
        case .duplicates: return "Duplikat / Versi Lama"
        case .adoptable: return "Perlu Adopsi"
        case .activeOrReview: return "Aktif / Tinjau"
        }
    }

    public static func fromCLI(_ raw: String) -> ScratchFilterOption? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "all", "semua": return .all
        case "trash", "sampah": return .trashCandidates
        case "duplicates", "dup", "duplikat": return .duplicates
        case "adopt", "adopsi": return .adoptable
        case "review", "active", "aktif": return .activeOrReview
        default: return nil
        }
    }
}

public struct ScratchChildEntry: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let sizeBytes: Int64
    public let isIndexedDuplicate: Bool

    public init(
        name: String,
        path: String,
        isDirectory: Bool,
        sizeBytes: Int64,
        isIndexedDuplicate: Bool
    ) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.isIndexedDuplicate = isIndexedDuplicate
    }
}

public struct ScratchDetailInspection: Equatable, Sendable {
    public let item: AgentScratchItem
    public let topChildren: [ScratchChildEntry]
    public let totalChildCount: Int

    public init(item: AgentScratchItem, topChildren: [ScratchChildEntry], totalChildCount: Int) {
        self.item = item
        self.topChildren = topChildren
        self.totalChildCount = totalChildCount
    }
}

public struct ScratchTrashOutcome: Equatable, Sendable {
    public let dryRun: Bool
    public let trashedCount: Int
    public let skippedCount: Int
    public let reclaimedBytes: Int64
    public let trashedPaths: [String]
    public let errors: [String]

    public var summaryMessage: String {
        let verb = dryRun ? "Simulasi Trash (Dry-Run)" : "Dipindahkan ke macOS Trash (reversible)"
        let base = "\(verb): \(trashedCount) item (\(DiskSpaceInfo.formatBytes(reclaimedBytes)))"
        if errors.isEmpty {
            return base
        }
        return "\(base), \(skippedCount) dilewati: \(errors.first ?? "")"
    }

    public init(
        dryRun: Bool,
        trashedCount: Int,
        skippedCount: Int,
        reclaimedBytes: Int64,
        trashedPaths: [String],
        errors: [String]
    ) {
        self.dryRun = dryRun
        self.trashedCount = trashedCount
        self.skippedCount = skippedCount
        self.reclaimedBytes = reclaimedBytes
        self.trashedPaths = trashedPaths
        self.errors = errors
    }
}

public struct AgentScratchItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let sourceLabel: String
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let isGitRepo: Bool
    public let sizeBytes: Int64
    public let modifiedAt: Date
    public let suggestedAction: String
    public let fileCount: Int
    public let artifactBytes: Int64
    public let matchedIndexedRepos: [String]
    public let supersededByName: String?
    public let recommendation: ScratchRecommendationKind
    public let confidenceScore: Int
    public let reasons: [String]

    public var ageDays: Int {
        max(0, Int(Date().timeIntervalSince(modifiedAt) / 86_400))
    }

    public var isEmptyDir: Bool {
        isDirectory && fileCount == 0
    }

    public var isRecentlyModified: Bool {
        ageDays < 7
    }

    public var isTrashRecommended: Bool {
        recommendation.isRecommendedForTrash
    }

    enum CodingKeys: String, CodingKey {
        case id, sourceLabel, name, path, isDirectory, isGitRepo, sizeBytes, modifiedAt, suggestedAction
        case fileCount, artifactBytes, matchedIndexedRepos, supersededByName, recommendation, confidenceScore, reasons
    }

    public init(
        sourceLabel: String,
        name: String,
        path: String,
        isDirectory: Bool,
        isGitRepo: Bool,
        sizeBytes: Int64,
        modifiedAt: Date,
        suggestedAction: String,
        fileCount: Int = 0,
        artifactBytes: Int64 = 0,
        matchedIndexedRepos: [String] = [],
        supersededByName: String? = nil,
        recommendation: ScratchRecommendationKind = .reviewManual,
        confidenceScore: Int = 50,
        reasons: [String] = []
    ) {
        self.id = path
        self.sourceLabel = sourceLabel
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.isGitRepo = isGitRepo
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.suggestedAction = suggestedAction
        self.fileCount = fileCount
        self.artifactBytes = artifactBytes
        self.matchedIndexedRepos = matchedIndexedRepos
        self.supersededByName = supersededByName
        self.recommendation = recommendation
        self.confidenceScore = confidenceScore
        self.reasons = reasons
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedPath = try c.decode(String.self, forKey: .path)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? decodedPath
        self.sourceLabel = try c.decode(String.self, forKey: .sourceLabel)
        self.name = try c.decode(String.self, forKey: .name)
        self.path = decodedPath
        self.isDirectory = try c.decode(Bool.self, forKey: .isDirectory)
        self.isGitRepo = try c.decode(Bool.self, forKey: .isGitRepo)
        self.sizeBytes = try c.decode(Int64.self, forKey: .sizeBytes)
        self.modifiedAt = try c.decode(Date.self, forKey: .modifiedAt)
        self.suggestedAction = try c.decode(String.self, forKey: .suggestedAction)
        self.fileCount = try c.decodeIfPresent(Int.self, forKey: .fileCount) ?? 0
        self.artifactBytes = try c.decodeIfPresent(Int64.self, forKey: .artifactBytes) ?? 0
        self.matchedIndexedRepos = try c.decodeIfPresent([String].self, forKey: .matchedIndexedRepos) ?? []
        self.supersededByName = try c.decodeIfPresent(String.self, forKey: .supersededByName)
        self.recommendation = try c.decodeIfPresent(ScratchRecommendationKind.self, forKey: .recommendation) ?? .reviewManual
        self.confidenceScore = try c.decodeIfPresent(Int.self, forKey: .confidenceScore) ?? 50
        self.reasons = try c.decodeIfPresent([String].self, forKey: .reasons) ?? []
    }
}

public struct ScratchAuditSnapshot: Codable, Equatable, Sendable {
    public let scannedAt: Date
    public let items: [AgentScratchItem]

    public var totalBytes: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }

    public var reclaimableTrashBytes: Int64 {
        items.filter(\.isTrashRecommended).reduce(0) { $0 + $1.sizeBytes }
    }

    public func filtered(by option: ScratchFilterOption) -> [AgentScratchItem] {
        switch option {
        case .all:
            return items
        case .trashCandidates:
            return items.filter { $0.recommendation == .safeTrashCandidate || $0.recommendation == .supersededVersion }
        case .duplicates:
            return items.filter { $0.recommendation == .duplicateOfIndexedRepo || $0.recommendation == .supersededVersion }
        case .adoptable:
            return items.filter { $0.recommendation == .adoptToPool }
        case .activeOrReview:
            return items.filter { $0.recommendation == .keepActiveProject || $0.recommendation == .reviewManual }
        }
    }

    public func sorted(by option: ScratchSortOption) -> [AgentScratchItem] {
        Self.sortItems(items, by: option)
    }

    public static func sortItems(_ list: [AgentScratchItem], by option: ScratchSortOption) -> [AgentScratchItem] {
        switch option {
        case .junkLikelihood:
            return list.sorted {
                if $0.recommendation.sortPriority != $1.recommendation.sortPriority {
                    return $0.recommendation.sortPriority < $1.recommendation.sortPriority
                }
                if $0.confidenceScore != $1.confidenceScore {
                    return $0.confidenceScore > $1.confidenceScore
                }
                return $0.sizeBytes > $1.sizeBytes
            }
        case .sizeDescending:
            return list.sorted {
                if $0.sizeBytes != $1.sizeBytes { return $0.sizeBytes > $1.sizeBytes }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .oldestFirst:
            return list.sorted {
                if $0.modifiedAt != $1.modifiedAt { return $0.modifiedAt < $1.modifiedAt }
                return $0.sizeBytes > $1.sizeBytes
            }
        case .nameAscending:
            return list.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
    }

    public init(scannedAt: Date = .distantPast, items: [AgentScratchItem] = []) {
        self.scannedAt = scannedAt
        self.items = items
    }
}

public final class AgentScratchAuditor: @unchecked Sendable {
    public let scratchRoots: [(label: String, url: URL)]?

    private static let sourceMarkerNames: Set<String> = [
        "README.md", "src", "package.json", "Package.swift", "pyproject.toml", "Cargo.toml", "go.mod", "Dockerfile"
    ]
    private static let nestedArtifactNames: Set<String> = [
        "node_modules", ".next", "dist", ".build", ".venv", "target"
    ]

    private let fm = FileManager.default
    private let processInspector: ProcessInspector
    private let shell: ShellRunning
    private let logger: DebugLogger

    public init(
        scratchRoots: [(label: String, url: URL)]? = nil,
        processInspector: ProcessInspector = ProcessInspector(),
        shell: ShellRunning = ShellRunner.shared,
        logger: DebugLogger = DebugLogger()
    ) {
        self.scratchRoots = scratchRoots
        self.processInspector = processInspector
        self.shell = shell
        self.logger = logger
    }

    public func effectiveRoots(config: ProDockConfig) -> [(label: String, url: URL)] {
        if let scratchRoots {
            return scratchRoots
        }
        let home = fm.homeDirectoryForCurrentUser
        var roots: [(String, URL)] = [
            ("Antigravity Scratch", home.appendingPathComponent(".gemini/antigravity/scratch", isDirectory: true)),
            ("Claude Worktrees", home.appendingPathComponent(".claude/worktrees", isDirectory: true)),
            ("Codex Worktrees", home.appendingPathComponent(".codex/worktrees", isDirectory: true)),
            ("Troupe", home.appendingPathComponent(".troupe", isDirectory: true))
        ]
        for custom in config.customScratchRoots where !custom.trimmingCharacters(in: .whitespaces).isEmpty {
            let expanded = (custom as NSString).expandingTildeInPath
            roots.append(("Custom Scratch", URL(fileURLWithPath: expanded, isDirectory: true)))
        }
        return roots
    }

    public func scanScratch(
        config: ProDockConfig,
        indexedProjects: [IndexedProject] = [],
        sortBy: ScratchSortOption = .junkLikelihood
    ) -> ScratchAuditSnapshot {
        struct RawEntry {
            let label: String
            let name: String
            let parentPath: String
            let path: String
            let isDir: Bool
            let isGit: Bool
            let hasSourceMarkers: Bool
            let sizeBytes: Int64
            let fileCount: Int
            let artifactBytes: Int64
            let modifiedAt: Date
            let matchedRepos: [String]
        }

        let indexedNamesByLower: [String: String] = Dictionary(
            indexedProjects.map { ($0.name.lowercased(), $0.name) },
            uniquingKeysWith: { first, _ in first }
        )

        var raws: [RawEntry] = []
        var seenPaths = Set<String>()

        for root in effectiveRoots(config: config) {
            guard fm.fileExists(atPath: root.url.path),
                  let entries = try? fm.contentsOfDirectory(
                    at: root.url,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey],
                    options: []
                  ) else {
                continue
            }

            for entry in entries {
                let name = entry.lastPathComponent
                if name == ".DS_Store" || name == ".git" { continue }
                let resolved = entry.path
                if seenPaths.contains(resolved) { continue }
                seenPaths.insert(resolved)

                let vals = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey])
                let isDir = vals?.isDirectory == true
                if vals?.isSymbolicLink == true { continue }

                var mdate = vals?.contentModificationDate ?? .distantPast
                let isGitRepo = isDir && fm.fileExists(atPath: entry.appendingPathComponent(".git").path)
                let stats: (bytes: Int64, fileCount: Int, newestDate: Date?)
                let hasMarkers: Bool
                let matchedRepos: [String]
                let artifactBytes: Int64

                if isDir {
                    stats = boundedTreeStats(at: entry)
                    if let newest = stats.newestDate, newest > mdate {
                        mdate = newest
                    }
                    hasMarkers = detectSourceMarkers(in: entry)
                    matchedRepos = detectDuplicateChildren(in: entry, indexedNamesByLower: indexedNamesByLower)
                    artifactBytes = measureNestedArtifacts(in: entry)
                } else {
                    let sz = Int64(vals?.fileSize ?? 0)
                    stats = (sz, 1, mdate)
                    hasMarkers = false
                    matchedRepos = []
                    artifactBytes = 0
                }

                raws.append(
                    RawEntry(
                        label: root.label,
                        name: name,
                        parentPath: root.url.path,
                        path: resolved,
                        isDir: isDir,
                        isGit: isGitRepo,
                        hasSourceMarkers: hasMarkers,
                        sizeBytes: stats.bytes,
                        fileCount: stats.fileCount,
                        artifactBytes: artifactBytes,
                        modifiedAt: mdate,
                        matchedRepos: matchedRepos
                    )
                )
            }
        }

        // Pass 2: Version cluster detection among loose files in the same parent folder
        struct VersionMeta {
            let stem: String
            let versionNumber: Int?
        }
        var clusters: [String: [(path: String, name: String, version: Int?, mtime: Date)]] = [:]
        var metaByPath: [String: VersionMeta] = [:]

        for raw in raws where !raw.isDir {
            if let parsed = Self.parseVersionStem(from: raw.name) {
                metaByPath[raw.path] = VersionMeta(stem: parsed.stem, versionNumber: parsed.version)
                let key = "\(raw.parentPath)::\(parsed.stem)"
                clusters[key, default: []].append((raw.path, raw.name, parsed.version, raw.modifiedAt))
            }
        }

        var supersededByPath: [String: String] = [:]
        for (_, members) in clusters where members.count >= 2 {
            let sortedMembers = members.sorted { a, b in
                switch (a.version, b.version) {
                case let (va?, vb?) where va != vb:
                    return va > vb
                default:
                    if a.mtime != b.mtime { return a.mtime > b.mtime }
                    return a.name > b.name
                }
            }
            if let canonical = sortedMembers.first {
                for older in sortedMembers.dropFirst() {
                    supersededByPath[older.path] = canonical.name
                }
            }
        }

        // Pass 3: Deterministic triage classification
        let now = Date()
        let classified: [AgentScratchItem] = raws.map { raw in
            let ageDays = max(0, Int(now.timeIntervalSince(raw.modifiedAt) / 86_400))
            let lowerName = raw.name.lowercased()
            let supersededBy = supersededByPath[raw.path]

            var rec: ScratchRecommendationKind = .reviewManual
            var confidence = 50
            var reasons: [String] = []
            var action = ""

            if (raw.isDir && raw.fileCount == 0) || (!raw.isDir && raw.sizeBytes == 0) {
                rec = .safeTrashCandidate
                confidence = 95
                reasons.append(raw.isDir ? "Folder kosong (0 file)." : "Berkas kosong (0 byte).")
                action = "Aman dipindahkan ke Trash"
            } else if ageDays < 7 {
                rec = .keepActiveProject
                confidence = 90
                reasons.append("Masih aktif (diubah \(ageDays) hari lalu).")
                if raw.isGit {
                    reasons.append("Memiliki repositori .git lokal.")
                }
                action = "Pertahankan — baru disentuh (<7 hari)"
            } else if raw.isDir && !raw.isGit && raw.matchedRepos.count >= 2 {
                rec = .duplicateOfIndexedRepo
                confidence = 88
                reasons.append("Folder non-Git berisi salinan \(raw.matchedRepos.count) repo yang sudah ada di Repo Index (\(raw.matchedRepos.prefix(4).joined(separator: ", "))).")
                if raw.artifactBytes > 0 {
                    reasons.append("Mengandung \(DiskSpaceInfo.formatBytes(raw.artifactBytes)) build artifact.")
                }
                action = "Tinjau lalu bersihkan duplikat (Trash)"
            } else if !raw.isDir, let canonical = supersededBy {
                rec = .supersededVersion
                confidence = 85
                reasons.append("Iterasi lama; versi lebih baru tersedia (\(canonical)).")
                reasons.append("Usia \(ageDays) hari.")
                action = "Kandidat Trash — digantikan \(canonical)"
            } else if raw.isGit && indexedNamesByLower[lowerName] == nil {
                rec = .adoptToPool
                confidence = 92
                reasons.append("Repo Git lengkap belum masuk Repo Index / Storage Pool.")
                if raw.artifactBytes > 0 {
                    reasons.append("Memuat \(DiskSpaceInfo.formatBytes(raw.artifactBytes)) build artifact (bisa dirapikan setelah adopsi).")
                }
                action = "Adopsi repo ke Storage Pool"
            } else if Self.looksLikeTempOrTestName(lowerName) && !raw.isGit && ageDays >= 14 {
                rec = .safeTrashCandidate
                confidence = 84
                reasons.append("Nama eksperimen/unduhan sementara tanpa .git, tidak disentuh \(ageDays) hari.")
                action = "Kandidat Trash (eksperimen lama)"
            } else if raw.isDir && raw.hasSourceMarkers {
                rec = .adoptToPool
                confidence = 75
                reasons.append("Memiliki berkas sumber/manifes proyek namun belum ber-Git.")
                reasons.append("Tidak disentuh \(ageDays) hari.")
                action = "Adopsi ke Storage Pool (--init-git) atau bersihkan"
            } else {
                rec = .reviewManual
                confidence = 50
                reasons.append("Berkas/folder lepas di luar project Git (\(ageDays) hari).")
                action = "Tinjau manual — pindahkan atau buang ke Trash"
            }

            return AgentScratchItem(
                sourceLabel: raw.label,
                name: raw.name,
                path: raw.path,
                isDirectory: raw.isDir,
                isGitRepo: raw.isGit,
                sizeBytes: raw.sizeBytes,
                modifiedAt: raw.modifiedAt,
                suggestedAction: action,
                fileCount: raw.fileCount,
                artifactBytes: raw.artifactBytes,
                matchedIndexedRepos: raw.matchedRepos,
                supersededByName: supersededBy,
                recommendation: rec,
                confidenceScore: confidence,
                reasons: reasons
            )
        }

        let sorted = ScratchAuditSnapshot.sortItems(classified, by: sortBy)
        let snap = ScratchAuditSnapshot(scannedAt: Date(), items: sorted)
        logger.log(
            level: .info,
            category: .projection,
            action: "scan_agent_scratch",
            message: "Audit scratch agen selesai: \(sorted.count) item (\(DiskSpaceInfo.formatBytes(snap.totalBytes)), kandidat Trash \(DiskSpaceInfo.formatBytes(snap.reclaimableTrashBytes)))",
            metadata: [
                "count": "\(sorted.count)",
                "total_bytes": "\(snap.totalBytes)",
                "reclaimable_trash_bytes": "\(snap.reclaimableTrashBytes)"
            ]
        )
        return snap
    }

    public func inspectItemDetail(
        item: AgentScratchItem,
        indexedProjects: [IndexedProject]
    ) -> ScratchDetailInspection {
        let indexedLower = Set(indexedProjects.map { $0.name.lowercased() })
        guard item.isDirectory,
              let entries = try? fm.contentsOfDirectory(
                at: URL(fileURLWithPath: item.path, isDirectory: true),
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            return ScratchDetailInspection(item: item, topChildren: [], totalChildCount: item.isDirectory ? 0 : 1)
        }

        var children: [ScratchChildEntry] = []
        for entry in entries {
            let vals = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            let isDir = vals?.isDirectory == true
            let sz = isDir ? boundedTreeStats(at: entry, maxCount: 2500).bytes : Int64(vals?.fileSize ?? 0)
            let isDup = isDir && indexedLower.contains(entry.lastPathComponent.lowercased())
            children.append(
                ScratchChildEntry(
                    name: entry.lastPathComponent,
                    path: entry.path,
                    isDirectory: isDir,
                    sizeBytes: sz,
                    isIndexedDuplicate: isDup
                )
            )
        }
        children.sort { $0.sizeBytes > $1.sizeBytes }
        return ScratchDetailInspection(
            item: item,
            topChildren: Array(children.prefix(12)),
            totalChildCount: children.count
        )
    }

    public func trashScratchItems(
        itemIDs: Set<String>,
        from snapshot: ScratchAuditSnapshot,
        config: ProDockConfig,
        allowActive: Bool = false,
        dryRun: Bool = true,
        customTrashHandler: ((URL) throws -> URL)? = nil
    ) -> ScratchTrashOutcome {
        let targets = snapshot.items.filter { itemIDs.contains($0.id) }
        let allowedRoots = effectiveRoots(config: config).map {
            $0.url.resolvingSymlinksInPath().standardizedFileURL.path
        }

        var trashedCount = 0
        var skippedCount = 0
        var reclaimedBytes: Int64 = 0
        var trashedPaths: [String] = []
        var errors: [String] = []

        for item in targets {
            let itemURL = URL(fileURLWithPath: item.path)
            let canonicalPath = itemURL.resolvingSymlinksInPath().standardizedFileURL.path
            let isInsideRoot = allowedRoots.contains { rootPath in
                canonicalPath.hasPrefix(rootPath + "/") && canonicalPath != rootPath
            }
            guard isInsideRoot else {
                skippedCount += 1
                errors.append("Ditolak: '\(item.name)' berada di luar root scratch yang terdaftar.")
                continue
            }

            guard fm.fileExists(atPath: item.path) else {
                skippedCount += 1
                errors.append("'\(item.name)' sudah tidak ada.")
                continue
            }

            if let attrs = try? fm.attributesOfItem(atPath: item.path),
               (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                skippedCount += 1
                errors.append("Ditolak: '\(item.name)' adalah symlink.")
                continue
            }

            if item.recommendation == .keepActiveProject && !allowActive {
                skippedCount += 1
                errors.append("Dilindungi: '\(item.name)' baru diubah (<7 hari).")
                continue
            }

            let holders = processInspector.inspectActiveHolders(mountPoint: item.path)
            if !holders.isEmpty {
                skippedCount += 1
                let names = holders.map { "\($0.command) (\($0.pid))" }.joined(separator: ", ")
                errors.append("'\(item.name)' sedang dipakai proses aktif (\(names)).")
                continue
            }

            if dryRun {
                trashedCount += 1
                reclaimedBytes += item.sizeBytes
                trashedPaths.append(item.path)
            } else {
                do {
                    if let customTrashHandler {
                        _ = try customTrashHandler(itemURL)
                    } else {
                        var resultingURL: NSURL?
                        try fm.trashItem(at: itemURL, resultingItemURL: &resultingURL)
                    }
                    trashedCount += 1
                    reclaimedBytes += item.sizeBytes
                    trashedPaths.append(item.path)
                } catch {
                    skippedCount += 1
                    errors.append("Gagal memindahkan '\(item.name)' ke Trash: \(error.localizedDescription)")
                }
            }
        }

        let outcome = ScratchTrashOutcome(
            dryRun: dryRun,
            trashedCount: trashedCount,
            skippedCount: skippedCount,
            reclaimedBytes: reclaimedBytes,
            trashedPaths: trashedPaths,
            errors: errors
        )
        logger.log(
            level: errors.isEmpty ? .info : .warn,
            category: .storage,
            action: dryRun ? "simulate_trash_scratch" : "trash_scratch_items",
            message: outcome.summaryMessage,
            metadata: [
                "dry_run": "\(dryRun)",
                "trashed": "\(trashedCount)",
                "reclaimed_bytes": "\(reclaimedBytes)"
            ]
        )
        return outcome
    }

    public func adoptScratchItem(
        item: AgentScratchItem,
        toPool targetPool: StoragePool,
        config: ProDockConfig,
        initGit: Bool = false,
        removeOriginal: Bool = false
    ) -> ActionOutcome {
        guard fm.fileExists(atPath: item.path) else {
            return ActionOutcome(success: false, message: "Sumber scratch tidak ditemukan: \(item.path)")
        }

        let holders = processInspector.inspectActiveHolders(mountPoint: item.path)
        if !holders.isEmpty {
            let names = holders.map { "\($0.command) (PID \($0.pid))" }.joined(separator: ", ")
            return ActionOutcome(
                success: false,
                message: "Adopsi dibatalkan: '\(item.name)' masih dipakai oleh \(names).",
                blockingHolders: holders
            )
        }

        let destBase = targetPool.kind == .internalPool
            ? config.workspaceRoot
            : URL(fileURLWithPath: targetPool.mountPoint, isDirectory: true)
                .appendingPathComponent(targetPool.projectsSubpath, isDirectory: true).path
        guard fm.fileExists(atPath: destBase) else {
            return ActionOutcome(success: false, message: "Direktori tujuan di '\(targetPool.name)' belum siap: \(destBase).")
        }

        let destURL = URL(fileURLWithPath: destBase, isDirectory: true).appendingPathComponent(item.name, isDirectory: true)
        if fm.fileExists(atPath: destURL.path) {
            return ActionOutcome(success: false, message: "Di '\(targetPool.name)' sudah ada item bernama '\(item.name)'; dibatalkan agar tidak menimpa.")
        }

        if item.isDirectory {
            let rsyncRes = shell.run(
                executable: "/usr/bin/rsync",
                arguments: ["-aH", "--exclude=.build", "--exclude=.DS_Store", "\(item.path)/", "\(destURL.path)/"],
                timeout: 300.0
            )
            guard rsyncRes.exitCode == 0, fm.fileExists(atPath: destURL.path) else {
                try? fm.removeItem(at: destURL)
                let err = rsyncRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                return ActionOutcome(success: false, message: "Gagal menyalin scratch ke \(targetPool.name): \(err)")
            }
            if initGit && !fm.fileExists(atPath: destURL.appendingPathComponent(".git").path) {
                _ = shell.run(executable: "/usr/bin/git", arguments: ["-C", destURL.path, "init", "-b", "main"], timeout: 10.0)
            }
        } else {
            do {
                try fm.copyItem(at: URL(fileURLWithPath: item.path), to: destURL)
            } catch {
                return ActionOutcome(success: false, message: "Gagal menyalin berkas: \(error.localizedDescription)")
            }
        }

        let copiedBytes = item.isDirectory ? boundedTreeStats(at: destURL).bytes : fileSize(at: destURL)
        guard fm.fileExists(atPath: destURL.path), (copiedBytes > 0 || item.sizeBytes == 0) else {
            return ActionOutcome(success: false, message: "Verifikasi salinan di tujuan gagal untuk '\(item.name)'.")
        }

        if removeOriginal {
            do {
                try fm.removeItem(atPath: item.path)
            } catch {
                return ActionOutcome(
                    success: false,
                    message: "Disalin ke \(destURL.path), namun gagal menghapus sumber lama: \(error.localizedDescription)"
                )
            }
        }

        let msg = removeOriginal
            ? "Scratch '\(item.name)' dipindahkan ke \(destURL.path) dan sumber lama dibersihkan."
            : "Scratch '\(item.name)' disalin ke \(destURL.path) (sumber lama dipertahankan)."
        logger.log(
            level: .info,
            category: .projection,
            action: "adopt_scratch_item",
            message: msg,
            poolID: targetPool.id.uuidString,
            poolName: targetPool.name,
            projectName: item.name
        )
        return ActionOutcome(success: true, message: msg)
    }

    // MARK: - Helpers

    public static func parseVersionStem(from filename: String) -> (stem: String, version: Int?)? {
        let url = URL(fileURLWithPath: filename)
        let ext = url.pathExtension.lowercased()
        let base = url.deletingPathExtension().lastPathComponent
        guard !base.isEmpty else { return nil }

        let versionRegex = try? NSRegularExpression(pattern: "(?i)[_-]v(\\d+)", options: [])
        var detectedVersion: Int?
        if let versionRegex {
            let range = NSRange(base.startIndex..<base.endIndex, in: base)
            let matches = versionRegex.matches(in: base, options: [], range: range)
            if let last = matches.last, last.numberOfRanges >= 2,
               let r = Range(last.range(at: 1), in: base),
               let v = Int(base[r]) {
                detectedVersion = v
            }
        }

        let stripTokensRegex = try? NSRegularExpression(
            pattern: "(?i)([_-](v\\d+|fixed|bound|enhanced|final|copy|old|bak|draft|legacy))+$",
            options: []
        )
        var stem = base
        var matchedClusterTag = detectedVersion != nil

        // Strip trailing tags AND internal _fixed_v3 style combinations
        let middleVersionRegex = try? NSRegularExpression(
            pattern: "(?i)[_-](v\\d+|fixed|bound|enhanced|final|copy|old|bak|draft)",
            options: []
        )
        if let stripTokensRegex {
            let range = NSRange(stem.startIndex..<stem.endIndex, in: stem)
            let replaced = stripTokensRegex.stringByReplacingMatches(in: stem, options: [], range: range, withTemplate: "")
            if replaced != stem {
                matchedClusterTag = true
                stem = replaced
            }
        }
        if let middleVersionRegex {
            let range = NSRange(stem.startIndex..<stem.endIndex, in: stem)
            let replaced = middleVersionRegex.stringByReplacingMatches(in: stem, options: [], range: range, withTemplate: "")
            if replaced != stem {
                matchedClusterTag = true
                stem = replaced
            }
        }

        guard matchedClusterTag, !stem.isEmpty else { return nil }
        let fullStem = ext.isEmpty ? stem.lowercased() : "\(stem.lowercased()).\(ext)"
        return (fullStem, detectedVersion)
    }

    private static func looksLikeTempOrTestName(_ lower: String) -> Bool {
        let hints = ["_test", "-test", "test_", "download", "tmp", "temp", "fix_script", "bind_components", "scratch", ".bak"]
        return hints.contains { lower.contains($0) }
    }

    private func detectSourceMarkers(in dirURL: URL) -> Bool {
        guard let entries = try? fm.contentsOfDirectory(atPath: dirURL.path) else { return false }
        return entries.contains { Self.sourceMarkerNames.contains($0) }
    }

    private func detectDuplicateChildren(in dirURL: URL, indexedNamesByLower: [String: String]) -> [String] {
        guard !indexedNamesByLower.isEmpty,
              let entries = try? fm.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        var matched: [String] = []
        for entry in entries {
            let vals = try? entry.resourceValues(forKeys: [.isDirectoryKey])
            guard vals?.isDirectory == true else { continue }
            if let canonical = indexedNamesByLower[entry.lastPathComponent.lowercased()] {
                matched.append(canonical)
            }
        }
        return matched.sorted()
    }

    private func measureNestedArtifacts(in dirURL: URL) -> Int64 {
        guard let level1 = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var total: Int64 = 0
        for entry in level1 {
            let vals = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard vals?.isDirectory == true, vals?.isSymbolicLink != true else { continue }
            if Self.nestedArtifactNames.contains(entry.lastPathComponent) {
                total += boundedTreeStats(at: entry, maxCount: 2500).bytes
            } else if let level2 = try? fm.contentsOfDirectory(
                at: entry,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) {
                for sub in level2 where Self.nestedArtifactNames.contains(sub.lastPathComponent) {
                    let sVals = try? sub.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    if sVals?.isDirectory == true, sVals?.isSymbolicLink != true {
                        total += boundedTreeStats(at: sub, maxCount: 2500).bytes
                    }
                }
            }
        }
        return total
    }

    private func fileSize(at url: URL) -> Int64 {
        let vals = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(vals?.fileSize ?? 0)
    }

    private func boundedTreeStats(at url: URL, maxCount: Int = 5000) -> (bytes: Int64, fileCount: Int, newestDate: Date?) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else { return (0, 0, nil) }

        var total: Int64 = 0
        var fileCount = 0
        var walkCount = 0
        var newest: Date?
        for case let fileURL as URL in enumerator {
            walkCount += 1
            if walkCount > maxCount { break }
            guard let vals = try? fileURL.resourceValues(forKeys: Set(keys)),
                  vals.isSymbolicLink != true,
                  vals.isRegularFile == true else { continue }
            fileCount += 1
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
            let relComponents = fileURL.pathComponents
            let isPassiveMetadata = relComponents.contains(".git") || relComponents.contains("node_modules")
            if !isPassiveMetadata, let mdate = vals.contentModificationDate, newest == nil || mdate > newest! {
                newest = mdate
            }
        }
        return (total, fileCount, newest)
    }
}
