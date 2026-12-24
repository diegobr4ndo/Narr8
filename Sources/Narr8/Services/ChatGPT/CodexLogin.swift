import Foundation
import Darwin

/// Only an explicit Sign In action may start this flow. Codex handles browser
/// launch, the localhost callback and credential storage entirely on its own.
actor CodexLogin {
    private enum Failure: LocalizedError {
        case missing, busy, unknownStatus, otherAccount, timedOut, failed

        var errorDescription: String? {
            switch self {
            case .missing: "Install or update the ChatGPT Mac app or Codex CLI to sign in."
            case .busy: "A ChatGPT sign-in is already in progress."
            case .unknownStatus: "Narr8 couldn’t verify your sign-in. Check your account in Codex and try again."
            case .otherAccount: "Codex is using another sign-in method. Switch to ChatGPT in Codex, then try again."
            case .timedOut: "ChatGPT sign-in timed out. Try again and complete sign-in in your browser."
            case .failed: "ChatGPT sign-in didn’t finish. Try again, or sign in directly in Codex."
            }
        }
    }

    private static let shared = CodexLogin()
    private var inProgress = false

    static func signIn() async throws {
        try await shared.start()
    }

    private func start() async throws {
        guard !inProgress else { throw Failure.busy }
        inProgress = true
        defer { inProgress = false }
        try Task.checkCancellation()
        guard let executable = CodexTransport.executable() else { throw Failure.missing }
        // "codex login" can replace an active session. Only run it after an
        // explicit signed-out response. A failed status check is ambiguous.
        if try await run(executable, checkingStatus: true) { return }
        _ = try await run(executable, checkingStatus: false)
        guard try await run(executable, checkingStatus: true) else { throw Failure.failed }
    }

    private func run(_ executable: URL, checkingStatus: Bool) async throws -> Bool {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executable
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.arguments = checkingStatus ? ["login", "status"] : ["login"]
        let keep = ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "CODEX_HOME"]
        var environment = ProcessInfo.processInfo.environment.filter { keep.contains($0.key) }
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        // Login can print a one-time URL. Never receive its output.
        let status = checkingStatus ? Pipe() : nil
        process.standardError = status ?? (FileHandle.nullDevice as Any)
        do { try process.run() } catch { throw Failure.missing }
        defer {
            if process.isRunning {
                process.terminate()
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
            }
        }

        let deadline = ContinuousClock.now.advanced(by: .seconds(checkingStatus ? 15 : 300))
        while process.isRunning {
            guard ContinuousClock.now < deadline else { throw Failure.timedOut }
            try await Task.sleep(for: .milliseconds(100))
        }
        try Task.checkCancellation()
        guard process.terminationReason == .exit else { throw Failure.failed }
        guard let status else {
            guard process.terminationStatus == 0 else { throw Failure.failed }
            return true
        }

        // Compare only the CLI's public status labels. Never log or surface
        // arbitrary diagnostics. Bound this read even if a child kept stderr.
        let fd = status.fileHandleForReading.fileDescriptor
        var bytes = [UInt8](repeating: 0, count: 8192)
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw Failure.unknownStatus }
        let count = Darwin.read(fd, &bytes, bytes.count)
        guard count > 0, count < bytes.count,
              let line = bytes.prefix(count).split(separator: 10).last else { throw Failure.unknownStatus }
        if process.terminationStatus == 0 {
            guard line.elementsEqual("Logged in using ChatGPT".utf8) else { throw Failure.otherAccount }
            return true
        }
        guard process.terminationStatus == 1, line.elementsEqual("Not logged in".utf8)
        else { throw Failure.unknownStatus }
        return false
    }
}
