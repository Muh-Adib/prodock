import Foundation

public final class DebugLogger: @unchecked Sendable {
    public let logsDirectory: URL
    public let activeLogURL: URL
    public let maxFileBytes: UInt64
    public let maxRotatedFiles: Int

    private let fm = FileManager.default
    private let lock = NSLock()

    public init(
        logsDirectory: URL? = nil,
        maxFileBytes: UInt64 = 5 * 1024 * 1024,
        maxRotatedFiles: Int = 5
    ) {
        let defaultDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".prodock", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
        let dir = logsDirectory ?? defaultDir
        self.logsDirectory = dir
        self.activeLogURL = dir.appendingPathComponent("prodock.jsonl")
        self.maxFileBytes = maxFileBytes
        self.maxRotatedFiles = max(1, maxRotatedFiles)
    }

    public func log(
        level: LogLevel,
        category: LogCategory,
        action: String,
        message: String,
        poolID: String? = nil,
        poolName: String? = nil,
        projectName: String? = nil,
        metadata: [String: String] = [:]
    ) {
        lock.lock()
        defer { lock.unlock() }

        try? fm.createDirectory(at: logsDirectory, withIntermediateDirectories: true)

        var sanitizedMeta: [String: String] = [:]
        for (k, v) in metadata {
            let lowerK = k.lowercased()
            if lowerK.contains("token") || lowerK.contains("secret") || lowerK.contains("password") || lowerK.contains("api_key") {
                sanitizedMeta[k] = "[REDACTED]"
            } else {
                sanitizedMeta[k] = Self.redact(v)
            }
        }

        let entry = DebugLogEntry(
            level: level,
            category: category,
            action: Self.redact(action),
            message: Self.redact(message),
            poolID: poolID,
            poolName: poolName,
            projectName: projectName,
            metadata: sanitizedMeta
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard var lineData = try? encoder.encode(entry),
              let nl = "\n".data(using: .utf8) else {
            return
        }
        lineData.append(nl)

        rotateIfNeededUnlocked(incomingBytes: UInt64(lineData.count))

        if fm.fileExists(atPath: activeLogURL.path),
           let handle = try? FileHandle(forWritingTo: activeLogURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: lineData)
        } else {
            try? lineData.write(to: activeLogURL, options: .atomic)
        }
    }

    public func query(
        level: LogLevel? = nil,
        category: LogCategory? = nil,
        poolName: String? = nil,
        projectName: String? = nil,
        search: String? = nil,
        limit: Int = 200
    ) -> [DebugLogEntry] {
        lock.lock()
        defer { lock.unlock() }

        var candidateFiles: [URL] = []
        if fm.fileExists(atPath: activeLogURL.path) {
            candidateFiles.append(activeLogURL)
        }
        for idx in 1...maxRotatedFiles {
            let rotated = logsDirectory.appendingPathComponent("prodock.\(idx).jsonl")
            if fm.fileExists(atPath: rotated.path) {
                candidateFiles.append(rotated)
            }
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let searchNeedle = search?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        var results: [DebugLogEntry] = []

        for fileURL in candidateFiles {
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let lines = content.components(separatedBy: .newlines).reversed()
            for line in lines where !line.isEmpty {
                guard let data = line.data(using: .utf8),
                      let entry = try? decoder.decode(DebugLogEntry.self, from: data) else {
                    continue
                }
                if let level, entry.level != level { continue }
                if let category, entry.category != category { continue }
                if let poolName, !poolName.isEmpty, entry.poolName != poolName { continue }
                if let projectName, !projectName.isEmpty, entry.projectName != projectName { continue }
                if !searchNeedle.isEmpty {
                    let haystack = [
                        entry.action,
                        entry.message,
                        entry.poolName ?? "",
                        entry.projectName ?? "",
                        entry.metadata.values.joined(separator: " ")
                    ].joined(separator: " ").lowercased()
                    if !haystack.contains(searchNeedle) { continue }
                }
                results.append(entry)
                if results.count >= limit {
                    return results
                }
            }
        }

        return results
    }

    private func rotateIfNeededUnlocked(incomingBytes: UInt64) {
        guard fm.fileExists(atPath: activeLogURL.path),
              let attrs = try? fm.attributesOfItem(atPath: activeLogURL.path),
              let currentSize = (attrs[.size] as? NSNumber)?.uint64Value,
              currentSize + incomingBytes > maxFileBytes else {
            return
        }

        let oldest = logsDirectory.appendingPathComponent("prodock.\(maxRotatedFiles).jsonl")
        if fm.fileExists(atPath: oldest.path) {
            try? fm.removeItem(at: oldest)
        }

        if maxRotatedFiles >= 2 {
            for idx in stride(from: maxRotatedFiles - 1, through: 1, by: -1) {
                let src = logsDirectory.appendingPathComponent("prodock.\(idx).jsonl")
                let dst = logsDirectory.appendingPathComponent("prodock.\(idx + 1).jsonl")
                if fm.fileExists(atPath: src.path) {
                    try? fm.moveItem(at: src, to: dst)
                }
            }
        }

        let firstRotated = logsDirectory.appendingPathComponent("prodock.1.jsonl")
        try? fm.moveItem(at: activeLogURL, to: firstRotated)
    }

    public static func redact(_ text: String) -> String {
        let patterns = [
            "ghp_[A-Za-z0-9_]+",
            "gho_[A-Za-z0-9_]+",
            "ghu_[A-Za-z0-9_]+",
            "ghs_[A-Za-z0-9_]+",
            "github_pat_[A-Za-z0-9_]+",
            "sk-[A-Za-z0-9\\-_]{8,}",
            "(?i)Bearer\\s+[A-Za-z0-9\\-._~+/]+=*",
            "(?i)(token|password|secret|api_key)\\s*[:=]\\s*[^\\s,;\"']+"
        ]

        var result = text
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "[REDACTED]")
            }
        }
        return result
    }
}
