import Foundation

public struct ShellResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool

    public init(exitCode: Int32, stdout: String, stderr: String, timedOut: Bool = false) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }
}

public protocol ShellRunning: Sendable {
    func run(executable: String, arguments: [String], timeout: TimeInterval) -> ShellResult
    func run(executable: String, arguments: [String], timeout: TimeInterval, environment: [String: String]?) -> ShellResult
}

public extension ShellRunning {
    func run(executable: String, arguments: [String], timeout: TimeInterval, environment: [String: String]?) -> ShellResult {
        run(executable: executable, arguments: arguments, timeout: timeout)
    }
}

public final class ShellRunner: ShellRunning, @unchecked Sendable {
    public static let shared = ShellRunner()

    public init() {}

    public func run(executable: String, arguments: [String], timeout: TimeInterval = 30.0) -> ShellResult {
        run(executable: executable, arguments: arguments, timeout: timeout, environment: nil)
    }

    public func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval = 30.0,
        environment: [String: String]?
    ) -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            var merged = ProcessInfo.processInfo.environment
            for (k, v) in environment {
                merged[k] = v
            }
            process.environment = merged
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let outLock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()

        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            outLock.lock()
            stdoutData = data
            outLock.unlock()
            readGroup.leave()
        }

        readGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            outLock.lock()
            stderrData = data
            outLock.unlock()
            readGroup.leave()
        }

        do {
            try process.run()
        } catch {
            try? stdoutPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForReading.close()
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
            return ShellResult(exitCode: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        let sem = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            sem.signal()
        }

        var timedOut = false
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            _ = sem.wait(timeout: .now() + 0.5)
        }

        _ = readGroup.wait(timeout: .now() + (timedOut ? 0.3 : 2.0))
        try? stdoutPipe.fileHandleForReading.close()
        try? stderrPipe.fileHandleForReading.close()

        outLock.lock()
        let outStr = String(data: stdoutData, encoding: .utf8) ?? ""
        let errStr = String(data: stderrData, encoding: .utf8) ?? ""
        outLock.unlock()

        return ShellResult(
            exitCode: timedOut ? 124 : process.terminationStatus,
            stdout: outStr,
            stderr: errStr,
            timedOut: timedOut
        )
    }
}
