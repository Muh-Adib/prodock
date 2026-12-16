import Foundation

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

    public init(
        sourceLabel: String,
        name: String,
        path: String,
        isDirectory: Bool,
        isGitRepo: Bool,
        sizeBytes: Int64,
        modifiedAt: Date,
        suggestedAction: String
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
    }
}

public struct ScratchAuditSnapshot: Codable, Equatable, Sendable {
    public let scannedAt: Date
    public let items: [AgentScratchItem]

    public var totalBytes: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }

    public init(scannedAt: Date = .distantPast, items: [AgentScratchItem] = []) {
        self.scannedAt = scannedAt
        self.items = items
    }
}

public final class AgentScratchAuditor: @unchecked Sendable {
    public let scratchRoots: [(label: String, url: URL)]?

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

    public func scanScratch(config: ProDockConfig) -> ScratchAuditSnapshot {
        var found: [AgentScratchItem] = []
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
                let isSymlink = vals?.isSymbolicLink == true
                if isSymlink { continue }

                let mdate = vals?.contentModificationDate ?? .distantPast
                let isGitRepo = isDir && fm.fileExists(atPath: entry.appendingPathComponent(".git").path)
                let bytes = isDir ? boundedDirectorySize(at: entry) : Int64(vals?.fileSize ?? 0)
                let action: String
                if isDir && isGitRepo {
                    action = "Adopsi repo ke Storage Pool"
                } else if isDir {
                    action = "Adopsi folder (init Git) atau bersihkan"
                } else {
                    action = "Berkas lepas — pindahkan ke Project atau hapus"
                }

                found.append(
                    AgentScratchItem(
                        sourceLabel: root.label,
                        name: name,
                        path: resolved,
                        isDirectory: isDir,
                        isGitRepo: isGitRepo,
                        sizeBytes: bytes,
                        modifiedAt: mdate,
                        suggestedAction: action
                    )
                )
            }
        }

        found.sort { $0.sizeBytes > $1.sizeBytes }
        let snap = ScratchAuditSnapshot(scannedAt: Date(), items: found)
        logger.log(
            level: .info,
            category: .projection,
            action: "scan_agent_scratch",
            message: "Audit scratch agen selesai: \(found.count) item (\(DiskSpaceInfo.formatBytes(snap.totalBytes)))",
            metadata: ["count": "\(found.count)", "total_bytes": "\(snap.totalBytes)"]
        )
        return snap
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

        let copiedBytes = item.isDirectory ? boundedDirectorySize(at: destURL) : fileSize(at: destURL)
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

    private func fileSize(at url: URL) -> Int64 {
        let vals = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(vals?.fileSize ?? 0)
    }

    private func boundedDirectorySize(at url: URL) -> Int64 {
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
            if count > 5000 { break }
            guard let vals = try? fileURL.resourceValues(forKeys: Set(keys)),
                  vals.isSymbolicLink != true,
                  vals.isRegularFile == true else { continue }
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
        }
        return total
    }
}
