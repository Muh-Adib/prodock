import Foundation

public final class ArtifactCleaner: @unchecked Sendable {
    public static let allowedArtifactNames: Set<String> = [
        "node_modules", ".next", "dist", "target", ".build", ".turbo", ".nuxt", ".venv", "DerivedData"
    ]
    private static let workspaceSubroots: Set<String> = ["apps", "packages"]

    private let fm = FileManager.default
    private let processInspector: ProcessInspector
    private let logger: DebugLogger
    private let shell: ShellRunning

    public init(
        processInspector: ProcessInspector = ProcessInspector(),
        logger: DebugLogger = DebugLogger(),
        shell: ShellRunning = ShellRunner.shared
    ) {
        self.processInspector = processInspector
        self.logger = logger
        self.shell = shell
    }

    public func scanArtifacts(
        index: RepoIndexSnapshot,
        config: ProDockConfig,
        previousArtifacts: [BuildArtifactItem] = [],
        internalTimeout: TimeInterval = 8.0,
        externalTimeout: TimeInterval = 2.5,
        forceDeep: Bool = false
    ) -> [BuildArtifactItem] {
        let previousByPath = Dictionary(previousArtifacts.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var found: [BuildArtifactItem] = []

        for project in index.projects {
            guard project.projectionStatus != .offline else { continue }
            let projectURL = URL(fileURLWithPath: project.physicalPath, isDirectory: true)
            guard fm.fileExists(atPath: projectURL.path) else { continue }

            let isStale = project.isStale(defaultThresholdDays: config.staleThresholdDays)
            var candidateURLs: [(name: String, url: URL)] = []

            if let topEntries = try? fm.contentsOfDirectory(
                at: projectURL,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []
            ) {
                for entry in topEntries {
                    let name = entry.lastPathComponent
                    let vals = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard vals?.isDirectory == true, vals?.isSymbolicLink != true else { continue }

                    if Self.allowedArtifactNames.contains(name) {
                        candidateURLs.append((name, entry))
                    } else if Self.workspaceSubroots.contains(name) {
                        if let subPackages = try? fm.contentsOfDirectory(
                            at: entry,
                            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                            options: [.skipsHiddenFiles]
                        ) {
                            for sub in subPackages {
                                let subVals = try? sub.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                                guard subVals?.isDirectory == true, subVals?.isSymbolicLink != true else { continue }
                                for artName in ["node_modules", ".next", "dist", ".turbo"] {
                                    let artURL = sub.appendingPathComponent(artName, isDirectory: true)
                                    var isDir: ObjCBool = false
                                    if fm.fileExists(atPath: artURL.path, isDirectory: &isDir), isDir.boolValue {
                                        candidateURLs.append(("\(name)/\(sub.lastPathComponent)/\(artName)", artURL))
                                    }
                                }
                            }
                        }
                    }
                }
            }

            for candidate in candidateURLs {
                let mtime = (try? candidate.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                let cached = previousByPath[candidate.url.path]

                let measuredBytes: Int64
                let didTimeout: Bool
                if !forceDeep,
                   let cached,
                   let prevMtime = cached.directoryMtime,
                   let currMtime = mtime,
                   abs(currMtime.timeIntervalSince(prevMtime)) < 1.0,
                   (cached.sizeBytes > 0 || cached.measurementTimedOut) {
                    measuredBytes = cached.sizeBytes
                    didTimeout = cached.measurementTimedOut
                } else {
                    let itemTimeout = project.isExternal ? externalTimeout : internalTimeout
                    let status = Self.measureDirectoryBytesWithStatus(
                        at: candidate.url,
                        shell: shell,
                        timeout: itemTimeout
                    )
                    if status.timedOut {
                        logger.log(
                            level: .warn,
                            category: .storage,
                            action: "measure_artifact_timeout",
                            message: "Pengukuran Build Artifact melewati batas waktu: \(candidate.url.path)",
                            metadata: ["path": candidate.url.path]
                        )
                        measuredBytes = cached?.sizeBytes ?? 0
                        didTimeout = true
                    } else {
                        measuredBytes = status.bytes
                        didTimeout = false
                    }
                }

                guard didTimeout || measuredBytes > 0 else { continue }
                found.append(
                    BuildArtifactItem(
                        projectID: project.id,
                        projectName: project.name,
                        storagePoolID: project.storagePoolID,
                        storagePoolName: project.storagePoolName,
                        isExternal: project.isExternal,
                        isProjectStale: isStale,
                        artifactName: candidate.name,
                        path: candidate.url.path,
                        sizeBytes: measuredBytes,
                        directoryMtime: mtime,
                        measurementTimedOut: didTimeout
                    )
                )
            }
        }

        let sorted = found.sorted { $0.sizeBytes > $1.sizeBytes }
        let total = sorted.reduce(Int64(0)) { $0 + $1.sizeBytes }
        logger.log(
            level: .info,
            category: .storage,
            action: "scan_build_artifacts",
            message: "Pemindaian Build Artifact: \(sorted.count) folder (\(DiskSpaceInfo.formatBytes(total)))",
            metadata: ["count": "\(sorted.count)", "total_bytes": "\(total)"]
        )
        return sorted
    }

    public func cleanArtifacts(
        selectedIDs: Set<String>,
        from items: [BuildArtifactItem]
    ) -> ArtifactCleanOutcome {
        let targets = items.filter { selectedIDs.contains($0.id) }
        var deletedCount = 0
        var skippedCount = 0
        var reclaimedBytes: Int64 = 0
        var errors: [String] = []

        for item in targets {
            let leafName = URL(fileURLWithPath: item.path).lastPathComponent
            let homePath = fm.homeDirectoryForCurrentUser.path
            let parentOfVols = URL(fileURLWithPath: item.path).deletingLastPathComponent().path
            guard Self.allowedArtifactNames.contains(leafName),
                  leafName != ".git",
                  item.path != "/",
                  item.path != homePath,
                  parentOfVols != "/Volumes" else {
                skippedCount += 1
                errors.append("Ditolak: \(item.path) bukan Build Artifact resmi.")
                continue
            }

            if let attrs = try? fm.attributesOfItem(atPath: item.path),
               (attrs[.type] as? FileAttributeType) != .typeDirectory {
                skippedCount += 1
                errors.append("Ditolak: \(item.path) bukan direktori nyata (kemungkinan symlink).")
                continue
            }

            let holders = processInspector.inspectActiveHolders(mountPoint: item.path)
            if !holders.isEmpty {
                skippedCount += 1
                let names = holders.map { "\($0.command) (\($0.pid))" }.joined(separator: ", ")
                errors.append("\(item.projectName)/\(item.artifactName) sedang dipakai (\(names)).")
                continue
            }

            do {
                try fm.removeItem(atPath: item.path)
                deletedCount += 1
                reclaimedBytes += item.sizeBytes
            } catch {
                skippedCount += 1
                errors.append("Gagal menghapus \(item.projectName)/\(item.artifactName): \(error.localizedDescription)")
            }
        }

        logger.log(
            level: errors.isEmpty ? .info : .warn,
            category: .storage,
            action: "clean_build_artifacts",
            message: "Membersihkan \(deletedCount) Build Artifact, dibebaskan \(DiskSpaceInfo.formatBytes(reclaimedBytes))",
            metadata: [
                "deleted": "\(deletedCount)",
                "skipped": "\(skippedCount)",
                "reclaimed_bytes": "\(reclaimedBytes)"
            ]
        )

        return ArtifactCleanOutcome(
            deletedCount: deletedCount,
            skippedCount: skippedCount,
            reclaimedBytes: reclaimedBytes,
            errors: errors
        )
    }

    public static func measureDirectoryBytes(at url: URL, shell: ShellRunning) -> Int64 {
        measureDirectoryBytesWithStatus(at: url, shell: shell, timeout: 15.0).bytes
    }

    public static func measureDirectoryBytesWithStatus(
        at url: URL,
        shell: ShellRunning,
        timeout: TimeInterval = 8.0
    ) -> (bytes: Int64, timedOut: Bool) {
        let res = shell.run(executable: "/usr/bin/du", arguments: ["-sk", url.path], timeout: timeout)
        if !res.timedOut,
           let firstToken = res.stdout.split(whereSeparator: { $0.isWhitespace }).first,
           let kb = Int64(firstToken) {
            return (kb * 1024, false)
        }

        if res.timedOut {
            return (0, true)
        }

        // Fallback enumerator hanya jika du gagal tanpa timeout, dibatasi maksimal 5 detik
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else {
            return (0, false)
        }
        let deadline = Date().addingTimeInterval(5.0)
        var total: Int64 = 0
        var hitDeadline = false
        for case let fileURL as URL in enumerator {
            if Date() >= deadline {
                hitDeadline = true
                break
            }
            guard let vals = try? fileURL.resourceValues(forKeys: Set(keys)),
                  vals.isSymbolicLink != true,
                  vals.isRegularFile == true else { continue }
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
        }
        return (total, hitDeadline)
    }
}
