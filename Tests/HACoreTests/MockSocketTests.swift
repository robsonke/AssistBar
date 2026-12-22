import Network
import Foundation
import Testing
@testable import HACore

/// Tiny fake HA WebSocket server (Network.framework) that plays the Assist protocol.
final class MockHA {
    let listener: NWListener
    let queue = DispatchQueue(label: "mock")
    var binaryFrames: [Data] = []   // touched only on `queue`
    var commands: [[String: Any]] = []
    var rejectToken = false

    init() throws {
        let params = NWParameters.tcp
        params.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        listener = try NWListener(using: params)
        listener.newConnectionHandler = { [self] conn in
            conn.start(queue: queue)
            send(conn, ["type": "auth_required"])
            receive(conn)
        }
    }

    func start() async -> URL {
        await withCheckedContinuation { cont in
            var resumed = false
            listener.stateUpdateHandler = { [self] s in
                if case .ready = s, !resumed { resumed = true; cont.resume(returning: URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")!) }
            }
            listener.start(queue: queue)
        }
    }

    func send(_ conn: NWConnection, _ obj: [String: Any]) {
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        let ctx = NWConnection.ContentContext(identifier: "m", metadata: [meta])
        conn.send(content: try! JSONSerialization.data(withJSONObject: obj), contentContext: ctx, isComplete: true, completion: .idempotent)
    }

    func event(_ conn: NWConnection, _ id: Int, _ type: String, _ data: [String: Any] = [:]) {
        send(conn, ["id": id, "type": "event", "event": ["type": type, "data": data]])
    }

    func receive(_ conn: NWConnection) {
        conn.receiveMessage { [self] data, context, _, error in
            guard error == nil, let data else { return }
            let op = (context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata)?.opcode
            if op == .binary {
                binaryFrames.append(data)
                if binaryFrames.count == 1 { event(conn, 1, "stt-vad-end") }
                if data.count == 1 {  // end-of-audio marker
                    event(conn, 1, "stt-end", ["stt_output": ["text": "turn on the lights"]])
                    event(conn, 1, "intent-end", ["intent_output": ["response": ["speech": ["plain": ["speech": "Lights on"]]]]])
                    event(conn, 1, "tts-end", ["tts_output": ["url": "/api/tts_proxy/x.mp3"]])
                    event(conn, 1, "run-end")
                }
            } else if let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                handle(conn, msg)
            }
            receive(conn)
        }
    }

    func handle(_ conn: NWConnection, _ msg: [String: Any]) {
        commands.append(msg)
        let id = msg["id"] as? Int ?? 0
        switch msg["type"] as? String {
        case "auth": send(conn, ["type": rejectToken ? "auth_invalid" : "auth_ok"])
        case "assist_pipeline/pipeline/list":
            send(conn, ["id": id, "type": "result", "success": true,
                        "result": ["pipelines": [["id": "p1", "name": "Home"], ["id": "p2", "name": "Fast"]], "preferred_pipeline": "p1"]])
        case "get_states":
            send(conn, ["id": id, "type": "result", "success": true, "result": [
                ["entity_id": "light.x", "state": "on", "attributes": [:]],
                ["entity_id": "media_player.kitchen", "state": "playing", "attributes": ["friendly_name": "Kitchen", "volume_level": 0.4, "mass_player_type": "unknown"]],
                ["entity_id": "media_player.tv", "state": "off", "attributes": [:]],
            ]])
        case "call_service": send(conn, ["id": id, "type": "result", "success": true, "result": ["context": [:]]])
        case "assist_pipeline/run":
            send(conn, ["id": id, "type": "result", "success": true, "result": NSNull()])
            event(conn, id, "run-start", ["runner_data": ["stt_binary_handler_id": 7]])
            if let text = dig(msg, "input", "text") as? String {
                event(conn, id, "intent-end", ["intent_output": ["response": ["speech": ["plain": ["speech": "You said \(text)"]]]]])
                event(conn, id, "run-end")
            }
        default: break
        }
    }
}

struct MockSocketTests {
    @Test func pipelineList() async throws {
        let mock = try MockHA()
        let socket = HASocket(baseURL: await mock.start())
        defer { socket.close() }
        try await socket.authenticate(token: "t")
        let r = try await socket.pipelines()
        #expect(r.list.map(\.name) == ["Home", "Fast"])
        #expect(r.preferred == "p1")
    }

    @Test func mediaPlayersAndVolume() async throws {
        let mock = try MockHA()
        let socket = HASocket(baseURL: await mock.start())
        defer { socket.close() }
        try await socket.authenticate(token: "t")
        let players = try await socket.mediaPlayers()
        #expect(players.map(\.id) == ["media_player.kitchen", "media_player.tv"])
        #expect(players[0].playing && players[0].volume == 0.4 && players[0].name == "Kitchen")
        #expect(players[0].musicAssistant && players[0].available && !players[1].musicAssistant)
        #expect(!players[1].playing && players[1].volume == nil)
        try await socket.setVolume("media_player.kitchen", 0.1)
        let cmd = mock.commands.first { $0["type"] as? String == "call_service" }!
        #expect(cmd["service"] as? String == "volume_set")
        #expect(dig(cmd, "service_data", "volume_level") as? Double == 0.1)
        #expect(dig(cmd, "target", "entity_id") as? String == "media_player.kitchen")
    }

    @Test func textRun() async throws {
        let mock = try MockHA()
        let socket = HASocket(baseURL: await mock.start())
        defer { socket.close() }
        try await socket.authenticate(token: "t")
        var events: [AssistEvent] = []
        try await socket.run(pipelineID: "p2", text: "hello", audio: nil, conversationID: "c1") { events.append($0) }
        #expect(events.last == .runEnd)
        #expect(events.contains(.intentEnd(reply: "You said hello")))
        let run = mock.commands.first { $0["type"] as? String == "assist_pipeline/run" }!
        #expect(run["start_stage"] as? String == "intent")
        #expect(run["end_stage"] as? String == "intent")
        #expect(run["pipeline"] as? String == "p2")
        #expect(run["conversation_id"] as? String == "c1")
    }

    @Test func audioRunStreamsFramesWithHandlerByte() async throws {
        let mock = try MockHA()
        let socket = HASocket(baseURL: await mock.start())
        defer { socket.close() }
        try await socket.authenticate(token: "t")
        let (audio, sink) = AsyncStream<Data>.makeStream()
        var events: [AssistEvent] = []
        try await socket.run(pipelineID: nil, text: nil, audio: audio) { e in
            events.append(e)
            if e == .runStart(handlerID: 7) { sink.yield(Data([1, 2, 3, 4])) }
            if e == .sttVadEnd { sink.finish() }  // what the app does: stop the mic on vad-end
        }
        #expect(events.filter { $0 != .other } == [
            .runStart(handlerID: 7), .sttVadEnd, .sttEnd(text: "turn on the lights"),
            .intentEnd(reply: "Lights on"), .ttsEnd(url: "/api/tts_proxy/x.mp3"), .runEnd,
        ])
        let frames = mock.queue.sync { mock.binaryFrames }
        #expect(frames == [Data([7, 1, 2, 3, 4]), Data([7])])
        let run = mock.commands.first { $0["type"] as? String == "assist_pipeline/run" }!
        #expect(run["start_stage"] as? String == "stt")
        #expect(run["end_stage"] as? String == "tts")
        #expect(dig(run, "input", "sample_rate") as? Int == 16000)
    }

    @Test func authInvalid() async throws {
        let mock = try MockHA()
        mock.rejectToken = true
        let socket = HASocket(baseURL: await mock.start())
        defer { socket.close() }
        do { try await socket.authenticate(token: "bad"); Issue.record("should throw") }
        catch HAError.authInvalid {}
    }

    @Test func unreachable() async throws {
        let socket = HASocket(baseURL: URL(string: "http://127.0.0.1:1")!)
        do { try await socket.authenticate(token: "t"); Issue.record("should throw") }
        catch HAError.unreachable {}
    }
}
