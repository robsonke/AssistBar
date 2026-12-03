import Foundation
import Network

/// Minimal HTTP listener on 127.0.0.1 that receives /callback?code=…&state=… once.
public final class LoopbackServer {
    public let state = UUID().uuidString
    private let queue = DispatchQueue(label: "LoopbackServer")
    private let listener: NWListener
    private let codes: AsyncThrowingStream<String, Error>
    private let sink: AsyncThrowingStream<String, Error>.Continuation
    private var started = false

    public init() throws {
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback  // unreachable from the LAN
        listener = try NWListener(using: params)
        (codes, sink) = AsyncThrowingStream<String, Error>.makeStream()
    }

    public func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] in self?.handle($0) }
        return try await withCheckedThrowingContinuation { cont in
            listener.stateUpdateHandler = { [weak self] s in
                guard let self, !self.started else { return }
                switch s {
                case .ready: self.started = true; cont.resume(returning: self.listener.port!.rawValue)
                case .failed(let e): self.started = true; cont.resume(throwing: e)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    public func code() async throws -> String {
        for try await c in codes { return c }
        throw HAError.server("Sign-in cancelled.")
    }

    public func cancel() { sink.finish() }
    public func stop() { listener.cancel(); sink.finish() }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self, let data,
                  let line = String(decoding: data, as: UTF8.self).split(separator: "\r\n").first,
                  let target = line.split(separator: " ").dropFirst().first,
                  let url = URLComponents(string: String(target)), url.path == "/callback" else {
                return self?.reply(conn, status: "404 Not Found", body: "Not found") ?? conn.cancel()
            }
            func param(_ n: String) -> String? { url.queryItems?.first { $0.name == n }?.value }
            guard param("state") == self.state else {
                return self.reply(conn, status: "400 Bad Request", body: "State mismatch")
            }
            if let code = param("code") {
                self.sink.yield(code)
                self.sink.finish()
                self.reply(conn, status: "200 OK", body: "Signed in to AssistBar. You can close this window.")
            } else {
                self.sink.finish(throwing: HAError.server(param("error") ?? "authorization failed"))
                self.reply(conn, status: "400 Bad Request", body: "Authorization failed")
            }
        }
    }

    private func reply(_ conn: NWConnection, status: String, body: String) {
        let html = "<html><body style=\"font-family:-apple-system;padding:3em\">\(body)</body></html>"
        let resp = "HTTP/1.1 \(status)\r\nContent-Type: text/html\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
        conn.send(content: Data(resp.utf8), completion: .contentProcessed { _ in conn.cancel() })
    }
}

