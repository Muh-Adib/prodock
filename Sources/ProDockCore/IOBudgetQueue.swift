import Foundation

public final class IOBudgetQueue: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.prodock.io-budget", qos: .utility)
    private let logger: DebugLogger
    private let lock = NSLock()

    private var activeJobName: String?
    private var pendingCount: Int = 0
    private var completedCount: Int = 0

    public var onStateChange: (@Sendable (IOBudgetState) -> Void)?

    public init(logger: DebugLogger) {
        self.logger = logger
    }

    public var currentState: IOBudgetState {
        lock.lock()
        defer { lock.unlock() }
        return IOBudgetState(
            activeJobName: activeJobName,
            pendingCount: pendingCount,
            completedCount: completedCount
        )
    }

    public func submit<T: Sendable>(
        name: String,
        poolName: String? = nil,
        silentIfFast: Bool = false,
        work: @escaping @Sendable () -> T,
        completion: (@Sendable (T) -> Void)? = nil
    ) {
        incrementPending()
        queue.async { [weak self] in
            guard let self else { return }
            self.beginJob(name: name)
            let start = Date()
            let result = work()
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            self.endJob(name: name, poolName: poolName, elapsedMs: elapsedMs, silentIfFast: silentIfFast)
            completion?(result)
        }
    }

    public func runSync<T: Sendable>(
        name: String,
        poolName: String? = nil,
        work: @Sendable () -> T
    ) -> T {
        incrementPending()
        return queue.sync {
            beginJob(name: name)
            let start = Date()
            let result = work()
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            endJob(name: name, poolName: poolName, elapsedMs: elapsedMs)
            return result
        }
    }

    private func incrementPending() {
        lock.lock()
        pendingCount += 1
        let state = IOBudgetState(activeJobName: activeJobName, pendingCount: pendingCount, completedCount: completedCount)
        let cb = onStateChange
        lock.unlock()
        cb?(state)
    }

    private func beginJob(name: String) {
        lock.lock()
        pendingCount = max(0, pendingCount - 1)
        activeJobName = name
        let state = IOBudgetState(activeJobName: activeJobName, pendingCount: pendingCount, completedCount: completedCount)
        let cb = onStateChange
        lock.unlock()
        cb?(state)
    }

    private func endJob(name: String, poolName: String?, elapsedMs: Int, silentIfFast: Bool = false) {
        lock.lock()
        activeJobName = nil
        completedCount += 1
        let state = IOBudgetState(activeJobName: activeJobName, pendingCount: pendingCount, completedCount: completedCount)
        let cb = onStateChange
        lock.unlock()

        if !(silentIfFast && elapsedMs < 1000) {
            logger.log(
                level: .debug,
                category: .ioBudget,
                action: "io_job_complete",
                message: "Tugas serial '\(name)' selesai dalam \(elapsedMs) ms",
                poolName: poolName,
                metadata: ["duration_ms": "\(elapsedMs)"]
            )
        }
        cb?(state)
    }
}
