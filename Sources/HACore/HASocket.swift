import Foundation

/// One authenticated connection to /api/websocket. Short-lived: open per Assist run.
public final class HASocket {
    private let task: URLSessionWebSocketTask
    private var nextID = 1

    public init(baseURL: URL) {
        var c = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        c.scheme = baseURL.scheme == "https" ? "wss" : "ws"
        c.path = "/api/websocket"
        task = URLSession.shared.webSocketTask(with: c.url!)
        task.resume()
    }

    public func close() { task.cancel(with: .normalClosure, reason: nil) }

    public func authenticate(token: String) async throws {
        guard try await receive()["type"] as? String == "auth_required" else {
            throw HAError.server("unexpected handshake")
        }
        try await send(["type": "auth", "access_token": token])
        switch try await receive()["type"] as? String {
        case "auth_ok": return
        case "auth_invalid": throw HAError.authInvalid
        default: throw HAError.server("unexpected auth reply")
        }
    }

    public func pipelines() async throws -> (list: [Pipeline], preferred: String?) {
        let r = try await call(["type": "assist_pipeline/pipeline/list"])
        let list = (dig(r, "pipelines") as? [[String: Any]] ?? []).compactMap { p -> Pipeline? in
            guard let id = p["id"] as? String, let name = p["name"] as? String else { return nil }
            return Pipeline(id: id, name: name)
        }
        return (list, dig(r, "preferred_pipeline") as? String)
    }

    /// All `media_player` entities, for the "room speaker" picker and ducking.
    public func mediaPlayers() async throws -> [MediaPlayer] {
        let states = try await callRaw(["type": "get_states"]) as? [[String: Any]] ?? []
        return states.compactMap { s in
            guard let id = s["entity_id"] as? String, id.hasPrefix("media_player.") else { return nil }
            let name = dig(s, "attributes", "friendly_name") as? String ?? id
            return MediaPlayer(id: id, name: name, playing: s["state"] as? String == "playing",
                               volume: dig(s, "attributes", "volume_level") as? Double,
                               available: s["state"] as? String != "unavailable",
                               musicAssistant: dig(s, "attributes", "mass_player_type") != nil)
        }
    }

    public func setVolume(_ entityID: String, _ level: Double) async throws {
        _ = try await callRaw(["type": "call_service", "domain": "media_player", "service": "volume_set",
                               "service_data": ["volume_level": level], "target": ["entity_id": entityID]])
    }

    /// Runs one Assist pipeline. Text mode: intent only. Audio mode: stt → tts, streaming `audio` (16 kHz PCM16).
    /// Returns at `run-end`; throws on pipeline `error` events.
    public func run(pipelineID: String?, text: String?, audio: AsyncStream<Data>?, conversationID: String? = nil,
                    onEvent: (AssistEvent) async -> Void) async throws {
        var cmd: [String: Any] = [
            "type": "assist_pipeline/run",
            "start_stage": text == nil ? "stt" : "intent",
            "end_stage": text == nil ? "tts" : "intent",
            "input": text.map { ["text": $0] } ?? ["sample_rate": 16000],
        ]
        if let pipelineID { cmd["pipeline"] = pipelineID }
        if let conversationID { cmd["conversation_id"] = conversationID }  // continues an earlier exchange ("and in the bedroom?")
        try await send(cmd)

        var pump: Task<Void, Never>?
        defer { pump?.cancel() }
        while true {
            let msg = try await receive()
            if msg["type"] as? String == "result", msg["success"] as? Bool == false {
                throw HAError.server(dig(msg, "error", "message") as? String ?? "command failed")
            }
            guard let event = AssistEvent.parse(msg) else { continue }
            await onEvent(event)
            switch event {
            case .runStart(let handler?):
                if let audio {  // binary frame = handler id byte + PCM; a bare id byte ends the stream
                    pump = Task {
                        for await chunk in audio { try? await self.sendBinary(Data([handler]) + chunk) }
                        try? await self.sendBinary(Data([handler]))
                    }
                }
            case .error(let code, let message): throw HAError.pipeline(code: code, message: message)
            case .runEnd: return
            default: break
            }
        }
    }

    // MARK: plumbing

    /// Sends a command and waits for its `result`.
    func call(_ payload: [String: Any]) async throws -> [String: Any] {
        try await callRaw(payload) as? [String: Any] ?? [:]
    }

    /// Like `call`, for commands whose result is not an object (for example a list).
    func callRaw(_ payload: [String: Any]) async throws -> Any? {
        let id = nextID
        try await send(payload)
        while true {
            let msg = try await receive()
            guard msg["type"] as? String == "result", msg["id"] as? Int == id else { continue }
            if msg["success"] as? Bool == false {
                throw HAError.server(dig(msg, "error", "message") as? String ?? "command failed")
            }
            return msg["result"]
        }
    }

    private func send(_ payload: [String: Any]) async throws {
        var p = payload
        if p["type"] as? String != "auth" { p["id"] = nextID; nextID += 1 }
        let json = String(data: try JSONSerialization.data(withJSONObject: p), encoding: .utf8)!
        try await wrap { try await self.task.send(.string(json)) }
    }

    private func sendBinary(_ data: Data) async throws {
        try await wrap { try await self.task.send(.data(data)) }
    }

    private func receive() async throws -> [String: Any] {
        while true {
            let message = try await wrap { try await self.task.receive() }
            let data: Data
            switch message {
            case .string(let s): data = Data(s.utf8)
            case .data(let d): data = d
            @unknown default: continue
            }
            if let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] { return obj }
        }
    }

    private func wrap<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() }
        catch let e as HAError { throw e }
        catch { throw HAError.unreachable(error.localizedDescription) }
    }
}
