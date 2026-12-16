import Foundation

public final class AgentSessionIndexer: @unchecked Sendable {
    public let indexURL: URL
    public let sessionRoots: [(AgentKind, URL)]

    private let fm = FileManager.default
    private let processInspector: ProcessInspector
    private let shell: ShellRunning
    private let logger: DebugLogger

    public init(
        indexURL: URL? = nil,
        sessionRoots: [(AgentKind, URL)]? = nil,
        processInspector: ProcessInspector = ProcessInspector(),
        shell: ShellRunning = ShellRunner.shared,
        logger: DebugLogger = DebugLogger()
    ) {
        let prodockDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".prodock", isDirectory: true)
            .appendingPathComponent("index", isDirectory: true)
        self.indexURL = indexURL ?? prodockDir.appendingPathComponent("session-index.json")

        let home = FileManager.default.homeDirectoryForCurrentUser
        self.sessionRoots = sessionRoots ?? [
            (.claudeCode, home.appendingPathComponent(".claude/projects", isDirectory: true)),
            (.antigravity, home.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)),
            (.codex, home.appendingPathComponent(".codex/sessions", isDirectory: true)),
            (.openCode, home.appendingPathComponent(".config/opencode", isDirectory: true))
        ]
        self.processInspector = processInspector
        self.shell = shell
        self.logger = logger
    }

    public func loadIndex() -> SessionIndexSnapshot {
        guard let data = try? Data(contentsOf: indexURL) else {
            return SessionIndexSnapshot()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(SessionIndexSnapshot.self, from: data)) ?? SessionIndexSnapshot()
    }

    public func saveIndex(_ snapshot: SessionIndexSnapshot) {
        let dir = indexURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    public func scanSessions(
        projects: [IndexedProject],
        existing: SessionIndexSnapshot? = nil
    ) -> SessionIndexSnapshot {
        let prior = existing ?? loadIndex()
        let cachedByOrigPath = Dictionary(prior.sessions.map { ($0.originalPath, $0) }, uniquingKeysWith: { first, _ in first })
        let projectNames = projects.map(\.name)

        var records: [AgentSessionRecord] = []
        var seenOrigPaths = Set<String>()

        // Keep previously archived records intact even if archive volume is offline
        for archived in prior.sessions where archived.isArchived {
            records.append(archived)
            seenOrigPaths.insert(archived.originalPath)
        }

        for (kind, rootURL) in sessionRoots {
            guard fm.fileExists(atPath: rootURL.path) else { continue }
            let candidateURLs = collectSessionUnitURLs(kind: kind, rootURL: rootURL)

            for itemURL in candidateURLs {
                if seenOrigPaths.contains(itemURL.path) { continue }
                seenOrigPaths.insert(itemURL.path)

                let mtime = latestModificationDate(at: itemURL)
                if let cached = cachedByOrigPath[itemURL.path],
                   !cached.isArchived,
                   cached.sizeBytes > 0,
                   abs(mtime.timeIntervalSince(cached.modifiedAt)) < 1.0 {
                    records.append(cached)
                    continue
                }

                let bytes = fastDirectoryOrFileSize(at: itemURL)
                let metadata = extractSessionTextMetadata(kind: kind, url: itemURL, knownProjects: projectNames)
                let record = AgentSessionRecord(
                    id: "\(kind.rawValue)::\(itemURL.lastPathComponent)",
                    agentKind: kind,
                    title: metadata.title,
                    inferredProjectName: metadata.inferredProject,
                    originalPath: itemURL.path,
                    archivePath: nil,
                    isArchived: false,
                    sizeBytes: bytes,
                    modifiedAt: mtime,
                    keywords: metadata.keywords,
                    previewExcerpt: metadata.excerpt
                )
                records.append(record)
            }
        }

        records.sort { $0.modifiedAt > $1.modifiedAt }
        let snapshot = SessionIndexSnapshot(scannedAt: Date(), sessions: records)
        saveIndex(snapshot)

        logger.log(
            level: .info,
            category: .context,
            action: "scan_agent_sessions",
            message: "Indeks sesi selesai: \(records.count) sesi (\(records.filter(\.isArchived).count) diarsipkan, aktif \(DiskSpaceInfo.formatBytes(snapshot.activeInternalBytes)))",
            metadata: ["total": "\(records.count)", "archived": "\(records.filter(\.isArchived).count)"]
        )
        return snapshot
    }

    public func archiveSessions(
        sessionIDs: Set<String>,
        from snapshot: SessionIndexSnapshot,
        targetPool: StoragePool
    ) -> (SessionIndexSnapshot, SessionArchiveOutcome) {
        guard targetPool.enabled, fm.fileExists(atPath: targetPool.mountPoint) else {
            let err = "Storage Pool tujuan '\(targetPool.name)' tidak tersedia / offline."
            return (
                snapshot,
                SessionArchiveOutcome(
                    archivedCount: 0,
                    skippedCount: sessionIDs.count,
                    reclaimedInternalBytes: 0,
                    archiveRootPath: targetPool.mountPoint,
                    errors: [err]
                )
            )
        }

        let archiveRoot = URL(fileURLWithPath: targetPool.mountPoint, isDirectory: true)
            .appendingPathComponent(".prodock-session-archive", isDirectory: true)
        do {
            try fm.createDirectory(at: archiveRoot, withIntermediateDirectories: true)
        } catch {
            return (
                snapshot,
                SessionArchiveOutcome(
                    archivedCount: 0,
                    skippedCount: sessionIDs.count,
                    reclaimedInternalBytes: 0,
                    archiveRootPath: archiveRoot.path,
                    errors: ["Gagal membuat direktori arsip: \(error.localizedDescription)"]
                )
            )
        }

        var nextSessions = snapshot.sessions
        var archivedCount = 0
        var skippedCount = 0
        var reclaimedBytes: Int64 = 0
        var errors: [String] = []

        for idx in nextSessions.indices {
            let record = nextSessions[idx]
            guard sessionIDs.contains(record.id), !record.isArchived else { continue }
            guard fm.fileExists(atPath: record.originalPath) else {
                skippedCount += 1
                errors.append("Sesi tidak ditemukan: \(record.title)")
                continue
            }

            let holders = processInspector.inspectActiveHolders(mountPoint: record.originalPath)
            if !holders.isEmpty {
                skippedCount += 1
                errors.append("Sesi '\(record.title)' sedang dipakai proses aktif.")
                continue
            }

            let kindDir = archiveRoot.appendingPathComponent(record.agentKind.rawValue, isDirectory: true)
            try? fm.createDirectory(at: kindDir, withIntermediateDirectories: true)
            let sanitizedID = record.id
                .replacingOccurrences(of: ":", with: "_")
                .replacingOccurrences(of: "/", with: "_")
            let leafName = URL(fileURLWithPath: record.originalPath).lastPathComponent
            let archiveName = "\(sanitizedID)__\(leafName)"
            let destURL = kindDir.appendingPathComponent(archiveName)
            let stagingURL = kindDir.appendingPathComponent(".\(archiveName).staging-\(UUID().uuidString.prefix(6))")

            if fm.fileExists(atPath: destURL.path) {
                skippedCount += 1
                errors.append("Arsip tujuan sudah ada untuk '\(record.title)'; dilewati agar tidak menimpa data.")
                continue
            }

            do {
                let srcStats = exactTreeStats(at: URL(fileURLWithPath: record.originalPath))
                try fm.copyItem(at: URL(fileURLWithPath: record.originalPath), to: stagingURL)
                let stagedStats = exactTreeStats(at: stagingURL)
                guard stagedStats.fileCount == srcStats.fileCount && stagedStats.logicalBytes >= srcStats.logicalBytes else {
                    try? fm.removeItem(at: stagingURL)
                    skippedCount += 1
                    errors.append("Verifikasi integritas salinan gagal untuk \(record.title) (\(stagedStats.fileCount)/\(srcStats.fileCount) berkas)")
                    continue
                }

                try fm.moveItem(at: stagingURL, to: destURL)
                try fm.removeItem(atPath: record.originalPath)
                archivedCount += 1
                reclaimedBytes += record.sizeBytes
                nextSessions[idx] = AgentSessionRecord(
                    id: record.id,
                    agentKind: record.agentKind,
                    title: record.title,
                    inferredProjectName: record.inferredProjectName,
                    originalPath: record.originalPath,
                    archivePath: destURL.path,
                    isArchived: true,
                    sizeBytes: record.sizeBytes,
                    modifiedAt: record.modifiedAt,
                    keywords: record.keywords,
                    previewExcerpt: record.previewExcerpt
                )
            } catch {
                try? fm.removeItem(at: stagingURL)
                skippedCount += 1
                errors.append("Gagal mengarsipkan \(record.title): \(error.localizedDescription)")
            }
        }

        let updatedSnapshot = SessionIndexSnapshot(scannedAt: Date(), sessions: nextSessions)
        saveIndex(updatedSnapshot)

        let outcome = SessionArchiveOutcome(
            archivedCount: archivedCount,
            skippedCount: skippedCount,
            reclaimedInternalBytes: reclaimedBytes,
            archiveRootPath: archiveRoot.path,
            errors: errors
        )
        logger.log(
            level: errors.isEmpty ? .info : .warn,
            category: .context,
            action: "archive_agent_sessions",
            message: outcome.summaryMessage,
            poolID: targetPool.id.uuidString,
            poolName: targetPool.name,
            metadata: [
                "archived": "\(archivedCount)",
                "reclaimed_bytes": "\(reclaimedBytes)"
            ]
        )
        return (updatedSnapshot, outcome)
    }

    public func search(
        query: String,
        projectName: String? = nil,
        in snapshot: SessionIndexSnapshot,
        includeArchived: Bool = true,
        limit: Int = 8
    ) -> [SessionSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = trimmed
            .lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "_" })
            .map(String.init)
            .filter { $0.count >= 2 }

        let projLower = projectName?.lowercased()
        var hits: [SessionSearchHit] = []

        for session in snapshot.sessions {
            if !includeArchived && session.isArchived { continue }

            var score = 0
            if let projLower, !projLower.isEmpty {
                if session.inferredProjectName?.lowercased() == projLower {
                    score += 8
                } else if session.title.lowercased().contains(projLower) || session.previewExcerpt.lowercased().contains(projLower) {
                    score += 4
                }
            }

            if tokens.isEmpty {
                if score > 0 || trimmed.isEmpty {
                    score += session.isArchived ? 1 : 2
                }
            } else {
                let titleLower = session.title.lowercased()
                let kwLower = session.keywords.joined(separator: " ").lowercased()
                let excerptLower = session.previewExcerpt.lowercased()
                let projField = session.inferredProjectName?.lowercased() ?? ""

                var matchedTokens = 0
                for tok in tokens {
                    var hit = false
                    if projField.contains(tok) { score += 5; hit = true }
                    if titleLower.contains(tok) { score += 4; hit = true }
                    if kwLower.contains(tok) { score += 3; hit = true }
                    if excerptLower.contains(tok) { score += 2; hit = true }
                    if hit { matchedTokens += 1 }
                }
                if matchedTokens == 0 { continue }
            }

            if score == 0 && !tokens.isEmpty { continue }
            let snippet = session.previewExcerpt.isEmpty ? session.title : session.previewExcerpt
            hits.append(
                SessionSearchHit(
                    sessionID: session.id,
                    agentKind: session.agentKind,
                    title: session.title,
                    inferredProjectName: session.inferredProjectName,
                    isArchived: session.isArchived,
                    matchedSnippet: DebugLogger.redact(snippet),
                    modifiedAt: session.modifiedAt,
                    score: score
                )
            )
        }

        hits.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.modifiedAt > $1.modifiedAt
        }
        return Array(hits.prefix(limit))
    }

    // MARK: - Helpers

    private func collectSessionUnitURLs(kind: AgentKind, rootURL: URL) -> [URL] {
        switch kind {
        case .codex:
            guard let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { return [] }
            var files: [URL] = []
            for case let fileURL as URL in enumerator {
                if fileURL.pathExtension.lowercased() == "jsonl" || fileURL.pathExtension.lowercased() == "json" {
                    files.append(fileURL)
                    if files.count >= 120 { break }
                }
            }
            return files
        default:
            guard let entries = try? fm.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { return [] }
            return entries.filter { $0.lastPathComponent != ".DS_Store" }
        }
    }

    private func latestModificationDate(at url: URL) -> Date {
        let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        return vals?.contentModificationDate ?? Date.distantPast
    }

    public func restoreSession(
        sessionID: String,
        from snapshot: SessionIndexSnapshot
    ) -> (SessionIndexSnapshot, ActionOutcome) {
        guard let idx = snapshot.sessions.firstIndex(where: { $0.id == sessionID }) else {
            return (snapshot, ActionOutcome(success: false, message: "Sesi tidak ditemukan di indeks."))
        }
        let record = snapshot.sessions[idx]
        guard record.isArchived, let archivePath = record.archivePath else {
            return (snapshot, ActionOutcome(success: false, message: "Sesi '\(record.title)' tidak berstatus arsip."))
        }
        guard fm.fileExists(atPath: archivePath) else {
            return (snapshot, ActionOutcome(success: false, message: "Berkas arsip belum tersedia (pastikan Storage Pool ter-mount): \(archivePath)"))
        }
        let origURL = URL(fileURLWithPath: record.originalPath)
        if fm.fileExists(atPath: origURL.path) {
            return (snapshot, ActionOutcome(success: false, message: "Lokasi asal sudah terisi; pemulihan dibatalkan agar tidak menimpa data."))
        }

        let parentDir = origURL.deletingLastPathComponent()
        let stagingURL = parentDir.appendingPathComponent(".\(origURL.lastPathComponent).restore-\(UUID().uuidString.prefix(6))")
        do {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
            let archiveStats = exactTreeStats(at: URL(fileURLWithPath: archivePath))
            try fm.copyItem(at: URL(fileURLWithPath: archivePath), to: stagingURL)
            let restoredStats = exactTreeStats(at: stagingURL)
            guard restoredStats.fileCount == archiveStats.fileCount && restoredStats.logicalBytes >= archiveStats.logicalBytes else {
                try? fm.removeItem(at: stagingURL)
                return (snapshot, ActionOutcome(success: false, message: "Verifikasi integritas pemulihan sesi gagal."))
            }

            try fm.moveItem(at: stagingURL, to: origURL)
            try? fm.removeItem(atPath: archivePath)

            var nextSessions = snapshot.sessions
            nextSessions[idx] = AgentSessionRecord(
                id: record.id,
                agentKind: record.agentKind,
                title: record.title,
                inferredProjectName: record.inferredProjectName,
                originalPath: record.originalPath,
                archivePath: nil,
                isArchived: false,
                sizeBytes: record.sizeBytes,
                modifiedAt: record.modifiedAt,
                keywords: record.keywords,
                previewExcerpt: record.previewExcerpt
            )
            let nextSnapshot = SessionIndexSnapshot(scannedAt: Date(), sessions: nextSessions)
            saveIndex(nextSnapshot)
            logger.log(
                level: .info,
                category: .context,
                action: "restore_agent_session",
                message: "Sesi '\(record.title)' dipulihkan kembali ke penyimpanan internal",
                projectName: record.inferredProjectName
            )
            return (nextSnapshot, ActionOutcome(success: true, message: "Sesi '\(record.title)' berhasil dipulihkan ke internal."))
        } catch {
            try? fm.removeItem(at: stagingURL)
            return (snapshot, ActionOutcome(success: false, message: "Gagal memulihkan sesi: \(error.localizedDescription)"))
        }
    }

    private func exactTreeStats(at url: URL) -> (logicalBytes: Int64, fileCount: Int) {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return (0, 0) }
        if !isDir.boolValue {
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey])
            return (Int64(vals?.fileSize ?? 0), 1)
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else { return (0, 0) }

        var total: Int64 = 0
        var count = 0
        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(forKeys: Set(keys)),
                  vals.isSymbolicLink != true,
                  vals.isRegularFile == true else { continue }
            total += Int64(vals.fileSize ?? 0)
            count += 1
        }
        return (total, count)
    }

    private func fastDirectoryOrFileSize(at url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let vals = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            return Int64(vals?.totalFileAllocatedSize ?? vals?.fileSize ?? 0)
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else { return 0 }

        var total: Int64 = 0
        var count = 0
        for case let fileURL as URL in enumerator {
            count += 1
            if count > 4000 { break }
            guard let vals = try? fileURL.resourceValues(forKeys: Set(keys)),
                  vals.isSymbolicLink != true,
                  vals.isRegularFile == true else { continue }
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
        }
        return total
    }

    private func extractSessionTextMetadata(
        kind: AgentKind,
        url: URL,
        knownProjects: [String]
    ) -> (title: String, inferredProject: String?, keywords: [String], excerpt: String) {
        let rawName = url.lastPathComponent
        var sampleText = ""

        var isDir: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDir) {
            if !isDir.boolValue {
                sampleText = readTailSample(at: url, maxBytes: 4096)
            } else {
                let candidateNames = [
                    "task.md", "implementation_plan.md", "walkthrough.md",
                    ".system_generated/logs/transcript.jsonl", "transcript.jsonl"
                ]
                for rel in candidateNames {
                    let cand = url.appendingPathComponent(rel)
                    if fm.fileExists(atPath: cand.path) {
                        sampleText = readTailSample(at: cand, maxBytes: 4096)
                        if !sampleText.isEmpty { break }
                    }
                }
                if sampleText.isEmpty,
                   let topFiles = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
                    let sorted = topFiles.filter { !$0.hasDirectoryPath }
                    if let first = sorted.first(where: { ["md", "jsonl", "json", "txt"].contains($0.pathExtension.lowercased()) }) {
                        sampleText = readTailSample(at: first, maxBytes: 4096)
                    }
                }
            }
        }

        let cleaned = DebugLogger.redact(sampleText)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        let excerpt = String(cleaned.prefix(280))

        let inferredProject = inferProject(rawName: rawName, sample: sampleText, knownProjects: knownProjects)
        let title: String
        let homeSlug = FileManager.default.homeDirectoryForCurrentUser.path.replacingOccurrences(of: "/", with: "-")
        if kind == .claudeCode, rawName.hasPrefix("-") {
            title = rawName
                .replacingOccurrences(of: "\(homeSlug)-Code-", with: "")
                .replacingOccurrences(of: "\(homeSlug)-", with: "~/")
                .replacingOccurrences(of: "-", with: "/")
        } else if let proj = inferredProject {
            title = "\(proj) (\(rawName.prefix(12)))"
        } else {
            title = rawName
        }

        let kw = Array(
            Set(
                cleaned.lowercased()
                    .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "_" })
                    .map(String.init)
                    .filter { $0.count >= 4 }
            )
        ).sorted().prefix(16)

        return (title, inferredProject, Array(kw), excerpt)
    }

    private func inferProject(rawName: String, sample: String, knownProjects: [String]) -> String? {
        let lowerRaw = rawName.lowercased()
        let lowerSample = sample.lowercased()
        for name in knownProjects.sorted(by: { $0.count > $1.count }) {
            let n = name.lowercased()
            if n.count >= 3 && (lowerRaw.contains(n) || lowerSample.contains(n)) {
                return name
            }
        }
        return nil
    }

    private func readTailSample(at url: URL, maxBytes: Int) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let fileSize = (try? handle.seekToEnd()) ?? 0
        let offset = fileSize > UInt64(maxBytes) ? fileSize - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: offset)
        let data = handle.readData(ofLength: maxBytes)
        return String(data: data, encoding: .utf8) ?? ""
    }
}
