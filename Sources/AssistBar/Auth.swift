import AuthenticationServices
import HACore
import Network
import Security

struct Credentials: Codable {
    var baseURL: URL
    var clientID: String
    var refreshToken: String
}

/// Credentials live in the login keychain, but are read and written through Apple's `security` tool.
/// A self-signed app gets a new code hash on every build and the keychain pins that hash, so reading the item
/// directly prompts again after each rebuild. The tool's identity never changes, so it never prompts.
/// The secret goes over stdin (never argv) as base64.
enum Keychain {
    private static let service = "nl.tigrou.AssistBar"
    private static let account = "credentials"

    private static func security(_ command: String) -> (out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["-i"]
        let (inp, out, err) = (Pipe(), Pipe(), Pipe())
        (p.standardInput, p.standardOutput, p.standardError) = (inp, out, err)
        guard (try? p.run()) != nil else { return ("", "cannot run /usr/bin/security") }
        inp.fileHandleForWriting.write(Data((command + "\n").utf8))
        try? inp.fileHandleForWriting.close()
        let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (String(decoding: o, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                String(decoding: e, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func load() -> Credentials? {
        migrateLegacyItem()
        guard let data = Data(base64Encoded: security("find-generic-password -s \(service) -a \(account) -w").out) else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }

    static func save(_ creds: Credentials) throws {
        let secret = try JSONEncoder().encode(creds).base64EncodedString()
        let r = security("add-generic-password -U -s \(service) -a \(account) -w \(secret)")
        guard r.err.isEmpty else { throw HAError.server("Keychain error: \(r.err)") }
    }

    static func delete() { _ = security("delete-generic-password -s \(service) -a \(account)") }

    /// Older builds stored the item through SecItem (plain JSON, ACL pinned to that build). Move it once;
    /// this read can prompt one last time.
    private static func migrateLegacyItem() {
        guard !UserDefaults.standard.bool(forKey: "keychainViaTool") else { return }
        UserDefaults.standard.set(true, forKey: "keychainViaTool")
        let legacy: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                     kSecAttrAccount as String: account]
        var q = legacy
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let creds = try? JSONDecoder().decode(Credentials.self, from: data) else { return }
        SecItemDelete(legacy as CFDictionary)
        try? save(creds)
    }
}

/// Owns the refresh token (Keychain) and the short-lived access token.
@MainActor
final class Session {
    private var creds = Keychain.load()
    private var access: (token: String, expires: Date)?

    var baseURL: URL? { creds?.baseURL }
    var isSignedIn: Bool { creds != nil }

    func accessToken(force: Bool = false) async throws -> String {
        guard let creds else { throw HAError.notSignedIn }
        if !force, let access, !needsRefresh(expiresAt: access.expires) { return access.token }
        do {
            let t = try await tokenRequest(base: creds.baseURL, params: [
                "grant_type": "refresh_token", "refresh_token": creds.refreshToken, "client_id": creds.clientID,
            ])
            access = (t.access_token, .now.addingTimeInterval(t.expires_in))
            return t.access_token
        } catch HAError.authExpired {
            signOut()  // invalid_grant: refresh token revoked or expired
            throw HAError.authExpired
        }
    }

    func signOut() {
        if let creds {  // best-effort revoke on the HA side
            Task { _ = try? await tokenRequest(base: creds.baseURL, params: ["token": creds.refreshToken, "action": "revoke"]) }
        }
        Keychain.delete()
        creds = nil
        access = nil
    }

    /// IndieAuth-style login: HA login page in a web auth session, code returned to a loopback listener.
    func signIn(baseURL: URL) async throws {
        let server = try LoopbackServer()
        let port = try await server.start()
        defer { server.stop() }
        // client_id and redirect_uri share scheme+host+port, so HA accepts them without fetching client_id.
        let origin = "http://127.0.0.1:\(port)"
        let clientID = origin + "/"
        var c = URLComponents(url: baseURL.appendingPathComponent("auth/authorize"), resolvingAgainstBaseURL: false)!
        c.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: origin + "/callback"),
            .init(name: "state", value: server.state),
        ]
        let web = WebAuth()
        web.start(url: c.url!) { server.cancel() }
        let code = try await server.code()
        web.cancel()
        let t = try await tokenRequest(base: baseURL, params: [
            "grant_type": "authorization_code", "code": code, "client_id": clientID,
        ])
        guard let refresh = t.refresh_token else { throw HAError.server("no refresh token returned") }
        let new = Credentials(baseURL: baseURL, clientID: clientID, refreshToken: refresh)
        try Keychain.save(new)
        creds = new
        access = (t.access_token, .now.addingTimeInterval(t.expires_in))
    }
}

final class WebAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func start(url: URL, onCancel: @escaping () -> Void) {
        // The scheme is a dummy: the real redirect is http://127.0.0.1 and is caught by LoopbackServer.
        let s = ASWebAuthenticationSession(url: url, callbackURLScheme: "havoicebar") { _, error in
            if error != nil { onCancel() }  // user closed the window (or we cancelled after success: harmless)
        }
        s.presentationContextProvider = self
        session = s
        NSApp.activate()
        s.start()
    }

    func cancel() { session?.cancel() }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSWindow()
    }
}

/// Finds Home Assistant via Bonjour; the TXT record carries its URL.
func discoverHA(timeout: TimeInterval = 4) async -> URL? {
    await withCheckedContinuation { cont in
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_home-assistant._tcp", domain: nil), using: .tcp)
        var done = false
        func finish(_ url: URL?) {
            guard !done else { return }
            done = true
            browser.cancel()
            cont.resume(returning: url)
        }
        browser.browseResultsChangedHandler = { results, _ in
            for r in results {
                if case .bonjour(let txt) = r.metadata,
                   let s = txt["internal_url"] ?? txt["base_url"], let url = URL(string: s) { return finish(url) }
            }
        }
        browser.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(nil) }
    }
}
