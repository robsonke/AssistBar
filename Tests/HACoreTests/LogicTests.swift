import AVFoundation
import Foundation
import Testing
@testable import HACore

struct LogicTests {
    @Test func pCMConversion48kStereoTo16kMono() throws {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4800)!
        buf.frameLength = 4800
        for ch in 0..<2 { for i in 0..<4800 { buf.floatChannelData![ch][i] = 0.5 * sin(Float(i) * 0.1) } }
        let converter = PCMConverter()
        let data = try converter.convert(buf)
        let samples = data.count / 2
        #expect(abs(Double(samples) - 1600) < 300)  // 0.1 s at 16 kHz; the resampler holds back a few ms on the first buffer
        let peak = data.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { abs(Int($0)) }.max()! }
        let second = try converter.convert(buf).count / 2
        #expect(abs(Double(second) - 1600) < 100)  // steady state: no further loss
        #expect(peak > 10000)  // 0.5 amplitude ≈ 16384
    }

    @Test func parseEvents() {
        func ev(_ type: String, _ data: [String: Any] = [:]) -> [String: Any] {
            ["id": 1, "type": "event", "event": ["type": type, "data": data]]
        }
        #expect(AssistEvent.parse(ev("run-start", ["runner_data": ["stt_binary_handler_id": 3]])) == .runStart(handlerID: 3))
        #expect(AssistEvent.parse(ev("stt-vad-end")) == .sttVadEnd)
        #expect(AssistEvent.parse(ev("stt-end", ["stt_output": ["text": "lights on"]])) == .sttEnd(text: "lights on"))
        #expect(AssistEvent.parse(ev("intent-end", ["intent_output": ["response": ["speech": ["plain": ["speech": "Done"]]]]])) == .intentEnd(reply: "Done"))
        #expect(AssistEvent.parse(ev("intent-end", ["intent_output": ["conversation_id": "c9", "response": ["speech": ["plain": ["speech": "Hi"]]]]])) == .intentEnd(reply: "Hi", conversationID: "c9"))
        #expect(AssistEvent.parse(ev("tts-end", ["tts_output": ["url": "/api/tts_proxy/x.mp3"]])) == .ttsEnd(url: "/api/tts_proxy/x.mp3"))
        #expect(AssistEvent.parse(ev("error", ["code": "stt-no-text-recognized", "message": "No text"])) == .error(code: "stt-no-text-recognized", message: "No text"))
        #expect(AssistEvent.parse(ev("run-end")) == .runEnd)
        #expect(nil == AssistEvent.parse(["id": 1, "type": "result", "success": true]))
    }

    @Test func tokenRefreshDecision() {
        let now = Date()
        #expect(needsRefresh(expiresAt: nil, now: now))
        #expect(needsRefresh(expiresAt: now.addingTimeInterval(30), now: now))   // inside skew
        #expect(needsRefresh(expiresAt: now.addingTimeInterval(-5), now: now))
        #expect(!needsRefresh(expiresAt: now.addingTimeInterval(1800), now: now))
    }

    @Test func tokenResponseParsing() throws {
        let ok = Data(#"{"access_token":"a","refresh_token":"r","expires_in":1800,"token_type":"Bearer"}"#.utf8)
        #expect(try parseTokenResponse(status: 200, data: ok).access_token == "a")
        let bad = Data(#"{"error":"invalid_grant"}"#.utf8)
        do { _ = try parseTokenResponse(status: 400, data: bad); Issue.record("should throw") }
        catch HAError.authExpired {}
    }

    @Test func baseURLNormalization() {
        #expect(normalizeBaseURL("homeassistant.local:8123")?.absoluteString == "http://homeassistant.local:8123")
        #expect(normalizeBaseURL(" https://ha.example.com/lovelace/0 ")?.absoluteString == "https://ha.example.com")
        #expect(nil == normalizeBaseURL(""))
    }

    @Test func formEncodeEscapesReservedCharacters() {
        #expect(String(decoding: formEncode(["code": "a+b&c="]), as: UTF8.self) == "code=a%2Bb%26c%3D")
    }
}

@Suite struct LoopbackServerTests {
    private func get(_ port: UInt16, _ query: String) async throws -> Int {
        let (_, resp) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/callback?\(query)")!)
        return (resp as! HTTPURLResponse).statusCode
    }

    @Test func rejectsWrongStateAndAcceptsRightOne() async throws {
        let server = try LoopbackServer()
        let port = try await server.start()
        defer { server.stop() }
        let bad = try await get(port, "code=evil&state=wrong")
        #expect(bad == 400)
        let good = try await get(port, "code=abc&state=\(server.state)")
        #expect(good == 200)
        #expect(try await server.code() == "abc")
    }
}
