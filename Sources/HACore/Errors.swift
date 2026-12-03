import Foundation

public enum HAError: LocalizedError {
    case notSignedIn, authExpired, authInvalid, micDenied
    case unreachable(String)
    case server(String)
    case pipeline(code: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .notSignedIn: "Not signed in to Home Assistant."
        case .authExpired: "Sign-in expired. Please sign in again."
        case .authInvalid: "Home Assistant rejected the access token."
        case .micDenied: "Microphone access denied. Enable it in System Settings → Privacy & Security."
        case .unreachable(let why): "Home Assistant unreachable: \(why)"
        case .server(let why): "Home Assistant error: \(why)"
        case .pipeline(let code, let message): "Assist error (\(code)): \(message)"
        }
    }
}
