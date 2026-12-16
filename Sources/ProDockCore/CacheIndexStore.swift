import Foundation

public final class CacheIndexStore: @unchecked Sendable {
    public let baseDirectory: URL
    public let cacheFileURL: URL

    private let fm = FileManager.default
    private let lock = NSLock()

    public init(baseDirectory: URL? = nil) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let root = baseDirectory ?? home.appendingPathComponent(".prodock", isDirectory: true)
        self.baseDirectory = root
        self.cacheFileURL = root
            .appendingPathComponent("index", isDirectory: true)
            .appendingPathComponent("cache-scan.json")
    }

    public func load() -> CacheScanSnapshot {
        lock.lock()
        defer { lock.unlock() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if fm.fileExists(atPath: cacheFileURL.path),
           let data = try? Data(contentsOf: cacheFileURL),
           let decoded = try? decoder.decode(CacheScanSnapshot.self, from: data) {
            return decoded
        }
        return CacheScanSnapshot()
    }

    public func save(_ snapshot: CacheScanSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        try? fm.createDirectory(at: cacheFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: cacheFileURL, options: .atomic)
        }
    }
}
