import AppKit
import Network

/// Short-lived loopback listener. Only the browser's matching transaction can end the wait.
@MainActor
final class ChatGPTCallback {
    struct Result {
        let code: String
        let clientID: String?
        let redirectURI: String
    }

    private var waiting: CheckedContinuation<Result, Error>?
    private var listener: NWListener?
    private var timeout: Task<Void, Never>?

    func open(state: String, makeURL: @escaping @Sendable (String) throws -> URL) async throws -> Result {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting = continuation
                listener.stateUpdateHandler = { [weak self] status in
                    Task { @MainActor in
                        guard let self, self.waiting != nil else { return }
                        switch status {
                        case .ready:
                            do {
                                guard let port = self.listener?.port else { throw ChatGPTError.browser }
                                let url = try makeURL(Self.redirect(port))
                                if !NSWorkspace.shared.open(url) { throw ChatGPTError.browser }
                            } catch { self.finish(.failure(error)) }
                        case .failed: self.finish(.failure(ChatGPTError.browser))
                        default: break
                        }
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    Task { @MainActor in
                        guard let self, self.waiting != nil else { connection.cancel(); return }
                        connection.start(queue: .main)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { connection.cancel() }
                        self.receive(connection, state: state, buffer: Data())
                    }
                }
                listener.start(queue: .main)
                timeout = Task {
                    do { try await Task.sleep(for: .seconds(600)) } catch { return }
                    finish(.failure(ChatGPTError.timeout))
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }

    private nonisolated static func redirect(_ port: NWEndpoint.Port) -> String {
        "http://127.0.0.1:\(port.rawValue)/auth/callback"
    }

    func cancel() { finish(.failure(CancellationError())) }

    private func finish(_ result: Swift.Result<Result, Error>) {
        listener?.cancel()
        listener = nil
        timeout?.cancel()
        timeout = nil
        waiting?.resume(with: result)
        waiting = nil
    }

    private func receive(_ connection: NWConnection, state: String, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] bytes, _, ended, error in
            Task { @MainActor in
                guard let self, let port = self.listener?.port, let bytes, error == nil else {
                    connection.cancel()
                    return
                }
                let data = buffer + bytes
                guard data.count <= 32_768 else { connection.cancel(); return }
                guard data.range(of: Data("\r\n\r\n".utf8)) != nil else {
                    if ended { connection.cancel() }
                    else { self.receive(connection, state: state, buffer: data) }
                    return
                }

                let result = Self.parse(data, state: state, port: port)
                let status = result == nil ? "400 Bad Request" : "200 OK"
                let body = result == nil ? "Invalid callback." : "Return to Narr8 to finish connecting. You can close this tab."
                let headers = [
                    "HTTP/1.1 " + status, "Content-Type: text/plain; charset=utf-8",
                    "Content-Length: \(body.utf8.count)", "Cache-Control: no-store",
                    "Referrer-Policy: no-referrer", "Connection: close", "", body
                ]
                connection.send(content: Data(headers.joined(separator: "\r\n").utf8),
                                completion: .contentProcessed { _ in connection.cancel() })
                if let result { self.finish(result) }
            }
        }
    }

    nonisolated static func parse(_ data: Data, state: String, port: NWEndpoint.Port) -> Swift.Result<Result, Error>? {
        let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ")
        let hosts = lines.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
        guard request.count == 3, request[0] == "GET", request[1].hasPrefix("/auth/callback?"),
              hosts.count == 1, hosts[0].dropFirst(5).trimmingCharacters(in: .whitespaces) == "127.0.0.1:\(port.rawValue)",
              let fields = URLComponents(string: String(request[1]))?.queryItems else { return nil }

        var query: [String: String] = [:]
        for field in fields {
            guard query[field.name] == nil else { return nil }
            query[field.name] = field.value ?? ""
        }
        guard query["state"] == state else { return nil }
        if query["error"] != nil { return .failure(ChatGPTError.declined) }
        guard let code = query["code"], !code.isEmpty else { return .failure(ChatGPTError.invalid) }
        return .success(Result(code: code, clientID: query["client_id"], redirectURI: redirect(port)))
    }
}
