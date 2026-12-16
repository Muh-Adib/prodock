import Foundation

public final class PreflightChecker: @unchecked Sendable {
    private let shell: ShellRunning
    private let logger: DebugLogger
    private let gitSearchPaths: [String]
    private let ghSearchPaths: [String]

    public init(
        shell: ShellRunning = ShellRunner.shared,
        logger: DebugLogger = DebugLogger(),
        gitSearchPaths: [String] = ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"],
        ghSearchPaths: [String] = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
    ) {
        self.shell = shell
        self.logger = logger
        self.gitSearchPaths = gitSearchPaths
        self.ghSearchPaths = ghSearchPaths
    }

    public func runCheck() -> PreflightReport {
        let gitStatus = checkGit()
        let ghStatus = checkGh()
        let report = PreflightReport(git: gitStatus, gh: ghStatus)

        logger.log(
            level: report.isAllReady ? .info : .warn,
            category: .preflight,
            action: "preflight_check",
            message: "Pre-flight git=\(gitStatus.installed ? "ok" : "missing") gh=\(ghStatus.isReady ? "ok" : "needs_attention")",
            metadata: [
                "git_version": gitStatus.version ?? "none",
                "gh_version": ghStatus.version ?? "none",
                "gh_auth": ghStatus.authenticated ? "true" : "false"
            ]
        )

        return report
    }

    private func findExecutable(in candidates: [String]) -> String? {
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private func checkGit() -> DependencyCheckStatus {
        guard let gitPath = findExecutable(in: gitSearchPaths) else {
            return DependencyCheckStatus(
                toolName: "git",
                installed: false,
                authenticated: false,
                remediationHint: "Pasang Xcode Command Line Tools dengan menjalankan: xcode-select --install"
            )
        }

        let res = shell.run(executable: gitPath, arguments: ["--version"], timeout: 5.0)
        let versionLine = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard res.exitCode == 0, !versionLine.isEmpty else {
            return DependencyCheckStatus(
                toolName: "git",
                installed: false,
                executablePath: gitPath,
                authenticated: false,
                remediationHint: "Verifikasi instalasi git dengan: xcode-select --install"
            )
        }

        return DependencyCheckStatus(
            toolName: "git",
            installed: true,
            executablePath: gitPath,
            version: versionLine,
            authenticated: true,
            remediationHint: ""
        )
    }

    private func checkGh() -> DependencyCheckStatus {
        guard let ghPath = findExecutable(in: ghSearchPaths) else {
            return DependencyCheckStatus(
                toolName: "gh",
                installed: false,
                authenticated: false,
                remediationHint: "Pasang GitHub CLI lalu login: brew install gh && gh auth login"
            )
        }

        let verRes = shell.run(executable: ghPath, arguments: ["--version"], timeout: 5.0)
        let versionLine = verRes.stdout
            .components(separatedBy: .newlines)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let authRes = shell.run(executable: ghPath, arguments: ["auth", "status"], timeout: 8.0)
        let combinedAuth = authRes.stdout + "\n" + authRes.stderr
        let isLoggedIn = authRes.exitCode == 0
        let account = isLoggedIn ? Self.parseGhAccount(from: combinedAuth) : nil

        return DependencyCheckStatus(
            toolName: "gh",
            installed: verRes.exitCode == 0,
            executablePath: ghPath,
            version: versionLine,
            authenticated: isLoggedIn,
            accountName: account,
            remediationHint: isLoggedIn ? "" : "Login GitHub CLI agar tracer repo aktif: gh auth login"
        )
    }

    public static func parseGhAccount(from output: String) -> String? {
        for line in output.components(separatedBy: .newlines) {
            if let range = line.range(of: "account ") {
                let tail = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if let firstToken = tail.split(separator: " ").first {
                    return String(firstToken)
                }
            }
        }
        return nil
    }
}
