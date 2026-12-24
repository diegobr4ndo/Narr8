import Foundation
import Security
import Darwin

/// One local app-server per call. Only Sound sees the payload. No model turn,
/// shell command, or credentials from the ChatGPT account enter Narr8.
final class CodexTransport: @unchecked Sendable {
    private typealias Object = [String: Any]
    private struct Reply: @unchecked Sendable { let value: Object }
    private enum Failure: LocalizedError {
        case missing, invalid, signIn, approval, unavailable, timeout, disconnected
        var errorDescription: String? {
            switch self {
            case .missing: "Install or update the ChatGPT Mac app or the official Codex CLI to use ChatGPT Sound."
            case .invalid: "Narr8 couldn’t prepare the Sound request."
            case .signIn: "Sign in to Codex with your ChatGPT account to use Sound."
            case .approval: "Codex requires your approval. Check Sound access in ChatGPT before using Narr8."
            case .unavailable: "Codex couldn’t access Sound. Check the Sound plugin and your ChatGPT plan."
            case .timeout: "ChatGPT Sound timed out. A submitted recording may still finish in your Sound history."
            case .disconnected: "Narr8 lost its connection to Codex. Check Sound history for any submitted recording."
            }
        }
    }

    /// Finder launches have a minimal PATH. Restrict discovery to official
    /// install locations and verify the signer before handing over a passage.
    static func executable() -> URL? {
        let resources = "/Contents/Resources/"
        let embedded = "codex-cli/CodexCLI.app/Contents/MacOS/codex"
        let paths = ["/Applications/ChatGPT.app", "/Applications/Codex.app"].flatMap {
            [$0 + resources + embedded, $0 + resources + "codex"]
        } + ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
        let rule = #"anchor apple generic and certificate leaf[subject.OU] = "2DC432GLL2""#
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return nil }
        for path in paths where FileManager.default.isExecutableFile(atPath: path) {
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            var code: SecStaticCode?
            if SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
               let code, SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess {
                return url
            }
        }
        return nil
    }

    static func call(_ tool: String, arguments: [String: Any]) async throws -> [String: Any] {
        try Task.checkCancellation()
        let session = try CodexTransport(tool, arguments)
        let reply: Reply = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // Pipe I/O must not block the UI or the Swift concurrency pool.
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try session.run() })
                }
            }
        } onCancel: {
            session.lock.withLock { session.cancelled = true }
        }
        try Task.checkCancellation()
        return reply.value
    }

    // Only cancellation is shared across threads. One worker owns all I/O and JSON.
    private let lock = NSLock()
    private var cancelled = false
    private let tool: String
    private let arguments: Object
    private var buffer = Data()
    private var deadline = ContinuousClock.now
    private let input = Pipe()
    private let output = Pipe()

    private init(_ tool: String, _ args: Object) throws {
        let keys = Set(args.keys)
        let allowed: Bool
        switch tool {
        case "sound.list_voices":
            allowed = keys == ["source"] && args["source"] as? String == "voicecaster"
        case "sound.get_voice":
            allowed = keys == ["voice_id", "include_preview"] && args["voice_id"] is String
                && args["include_preview"] as? Bool == true
        case "sound.extend_audio":
            allowed = args["voice_id"] is String && args["transcript"] is [Object]
                && keys.isSubset(of: ["voice_id", "seconds", "caption", "transcript", "transcript_mode", "seed", "retry_task_id"])
        case "sound.get_audio_result":
            allowed = keys == ["task_id"] && args["task_id"] is String
        default:
            allowed = false
        }
        guard allowed, JSONSerialization.isValidJSONObject(args) else { throw Failure.invalid }
        self.tool = tool
        arguments = args
    }

    private func run() throws -> Reply {
        guard let executable = Self.executable() else { throw Failure.missing }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Narr8-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let process = Process()
        process.executableURL = executable
        // A forced login method can clear other Codex sessions. Check the
        // account type below before creating any thread or sending text.
        process.arguments = ["app-server", "--stdio"]
        process.currentDirectoryURL = directory
        let keep = ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "CODEX_HOME"]
        var environment = ProcessInfo.processInfo.environment.filter { keep.contains($0.key) }
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting.fileDescriptor
        guard fcntl(writer, F_SETNOSIGPIPE, 1) == 0,
              fcntl(writer, F_SETFL, O_NONBLOCK) == 0 else { throw Failure.disconnected }
        do { try process.run() } catch { throw Failure.missing }
        defer {
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            if process.isRunning {
                process.terminate()
                for _ in 0..<25 where process.isRunning { usleep(10_000) }
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        deadline = .now.advanced(by: .seconds(40))
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.1"
        _ = try rpc(1, "initialize", [
            "clientInfo": ["name": "narr8", "title": "Narr8", "version": version],
            "capabilities": ["experimentalApi": true]
        ])
        try send(["method": "initialized", "params": Object()])
        let account = try rpc(2, "account/read", ["refreshToken": false])
        guard (account["account"] as? Object)?["type"] as? String == "chatgpt" else { throw Failure.signIn }
        let opened = try rpc(3, "thread/start", [
            "cwd": directory.path, "ephemeral": true, "sandbox": "read-only", "approvalPolicy": "never",
            "config": ["web_search": "disabled", "features.shell_tool": false, "features.multi_agent": false] as Object
        ])
        guard let thread = (opened["thread"] as? Object)?["id"] as? String, !thread.isEmpty else {
            throw Failure.disconnected
        }
        deadline = .now.advanced(by: .seconds(180))
        return try Reply(value: rpc(4, "mcpServer/tool/call", [
            "server": "codex_apps", "threadId": thread, "tool": tool, "arguments": arguments
        ]))
    }

    private func rpc(_ id: Int, _ method: String, _ parameters: Object) throws -> Object {
        try send(["id": id, "method": method, "params": parameters])
        while true {
            let message = try nextMessage()
            if message["method"] != nil {
                guard message["id"] == nil else { throw Failure.approval }
                continue // Server notification
            }
            guard message["id"] as? Int == id else { throw Failure.disconnected }
            if message["error"] != nil { throw id == 2 ? Failure.signIn : Failure.unavailable }
            guard let reply = message["result"] as? Object else { throw Failure.disconnected }
            return reply
        }
    }

    private func wait(_ fd: Int32, for event: Int32) throws {
        var descriptor = pollfd(fd: fd, events: Int16(event), revents: 0)
        while true {
            if lock.withLock({ cancelled }) { throw CancellationError() }
            guard ContinuousClock.now < deadline else { throw Failure.timeout }
            let count = poll(&descriptor, 1, 150)
            if count > 0 {
                guard descriptor.revents & Int16(event) != 0 else { throw Failure.disconnected }
                return
            }
            if count < 0 && errno != EINTR { throw Failure.disconnected }
        }
    }

    private func send(_ message: Object) throws {
        var data = try JSONSerialization.data(withJSONObject: message)
        guard data.count <= 1_048_576 else { throw Failure.invalid }
        data.append(10)
        let fd = input.fileHandleForWriting.fileDescriptor
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                try wait(fd, for: POLLOUT)
                let count = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0 && (errno == EAGAIN || errno == EINTR) { continue }
                guard count > 0 else { throw Failure.disconnected }
                offset += count
            }
        }
    }

    private func nextMessage() throws -> Object {
        let fd = output.fileHandleForReading.fileDescriptor
        var start = buffer.startIndex
        while true {
            if let end = buffer[start...].firstIndex(of: 10) {
                let line = buffer[..<end]
                buffer = Data(buffer[(end + 1)...])
                guard let object = try? JSONSerialization.jsonObject(with: line) as? Object else {
                    throw Failure.disconnected
                }
                return object
            }
            start = buffer.endIndex
            try wait(fd, for: POLLIN)
            var chunk = [UInt8](repeating: 0, count: 65_536)
            let count = Darwin.read(fd, &chunk, chunk.count)
            if count < 0 && (errno == EAGAIN || errno == EINTR) { continue }
            guard count > 0, buffer.count + count <= 64 * 1024 * 1024 else { throw Failure.disconnected }
            buffer.append(contentsOf: chunk.prefix(count))
        }
    }
}
