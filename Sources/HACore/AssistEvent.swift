import Foundation

/// Walks nested JSON dictionaries: dig(d, "a", "b") == d["a"]["b"].
func dig(_ value: Any?, _ keys: String...) -> Any? {
    keys.reduce(value) { ($0 as? [String: Any])?[$1] }
}

public struct Pipeline: Identifiable, Hashable {
    public let id: String
    public let name: String
}

public struct MediaPlayer: Identifiable, Hashable {
    public let id: String
    public let name: String
    public let playing: Bool
    public let volume: Double?  // nil when the player has no volume control
    public let available: Bool
    public let musicAssistant: Bool
}

public enum AssistEvent: Equatable {
    case runStart(handlerID: UInt8?)
    case sttVadEnd
    case sttEnd(text: String)
    case intentEnd(reply: String, conversationID: String? = nil)
    case ttsEnd(url: String)
    case runEnd
    case error(code: String, message: String)
    case other

    /// Parses one HA WebSocket message. Returns nil when it is not an event.
    public static func parse(_ msg: [String: Any]) -> AssistEvent? {
        guard msg["type"] as? String == "event",
              let type = dig(msg, "event", "type") as? String else { return nil }
        let data = dig(msg, "event", "data")
        switch type {
        case "run-start":
            let id = dig(data, "runner_data", "stt_binary_handler_id") as? Int
            return .runStart(handlerID: id.flatMap { UInt8(exactly: $0) })
        case "stt-vad-end": return .sttVadEnd
        case "stt-end": return .sttEnd(text: dig(data, "stt_output", "text") as? String ?? "")
        case "intent-end":
            return .intentEnd(reply: dig(data, "intent_output", "response", "speech", "plain", "speech") as? String ?? "",
                              conversationID: dig(data, "intent_output", "conversation_id") as? String)
        case "tts-end": return .ttsEnd(url: dig(data, "tts_output", "url") as? String ?? "")
        case "run-end": return .runEnd
        case "error":
            return .error(code: dig(data, "code") as? String ?? "unknown",
                          message: dig(data, "message") as? String ?? "")
        default: return .other
        }
    }
}

/// "homeassistant.local:8123" → http://homeassistant.local:8123. Keeps scheme and port, drops any path.
public func normalizeBaseURL(_ text: String) -> URL? {
    var s = text.trimmingCharacters(in: .whitespaces)
    guard !s.isEmpty else { return nil }
    if !s.contains("://") { s = "http://" + s }
    guard var c = URLComponents(string: s), let host = c.host, !host.isEmpty else { return nil }
    c.path = ""; c.query = nil; c.fragment = nil
    return c.url
}
