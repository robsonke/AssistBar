import Foundation

public struct TokenResponse: Decodable {
    public let access_token: String
    public let refresh_token: String?
    public let expires_in: TimeInterval
}

/// Refresh slightly early so a token never expires mid-request.
public func needsRefresh(expiresAt: Date?, now: Date = .now, skew: TimeInterval = 60) -> Bool {
    guard let expiresAt else { return true }
    return now.addingTimeInterval(skew) >= expiresAt
}

public func parseTokenResponse(status: Int, data: Data) throws -> TokenResponse {
    if status == 200 { return try JSONDecoder().decode(TokenResponse.self, from: data) }
    let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
    if error == "invalid_grant" { throw HAError.authExpired }
    throw HAError.server("token endpoint returned \(status) \(error ?? "")")
}

private let formSafe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

public func formEncode(_ params: [String: String]) -> Data {
    params.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: formSafe)!)" }
        .joined(separator: "&").data(using: .utf8)!
}

/// POST /auth/token (authorization_code or refresh_token grant).
public func tokenRequest(base: URL, params: [String: String]) async throws -> TokenResponse {
    var req = URLRequest(url: base.appendingPathComponent("auth/token"))
    req.httpMethod = "POST"
    req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    req.httpBody = formEncode(params)
    req.timeoutInterval = 10
    do {
        let (data, resp) = try await URLSession.shared.data(for: req)
        return try parseTokenResponse(status: (resp as? HTTPURLResponse)?.statusCode ?? 0, data: data)
    } catch let e as URLError {
        throw HAError.unreachable(e.localizedDescription)
    }
}
