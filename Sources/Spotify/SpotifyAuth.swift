import AppKit
import AuthenticationServices
import CryptoKit
import Foundation

struct SpotifyTokens: Codable, Sendable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
}

enum SpotifyAuthError: LocalizedError {
    case missingClientID, cancelled, stateMismatch, noCode, tokenRequest(String), revoked

    var errorDescription: String? {
        switch self {
        case .missingClientID: "Inserisci il Client ID Spotify nelle impostazioni."
        case .cancelled: "Accesso a Spotify annullato."
        case .stateMismatch: "Risposta di login non valida (state)."
        case .noCode: "Spotify non ha restituito un codice di autorizzazione."
        case .tokenRequest(let msg): "Richiesta token fallita: \(msg)"
        case .revoked: "Sessione Spotify scaduta: accedi di nuovo."
        }
    }
}

/// OAuth 2.0 Authorization Code + PKCE (no client secret).
enum SpotifyAuth {
    static let redirectURI = "tapotune://callback"
    static let callbackScheme = "tapotune"
    static let scopes = "user-read-currently-playing user-read-playback-state"
    static let tokenURL = URL(string: "https://accounts.spotify.com/api/token")!

    /// Runs the browser login and exchanges the code for tokens.
    @MainActor
    static func login(clientID: String, session: URLSession) async throws -> SpotifyTokens {
        guard !clientID.isEmpty else { throw SpotifyAuthError.missingClientID }
        let verifier = randomURLSafe(bytes: 64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded()
        let state = randomURLSafe(bytes: 16)

        var comps = URLComponents(string: "https://accounts.spotify.com/authorize")!
        comps.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: redirectURI),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "scope", value: scopes),
            .init(name: "state", value: state),
        ]

        let callback = try await WebAuth.run(url: comps.url!, scheme: callbackScheme)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state else { throw SpotifyAuthError.stateMismatch }
        if let err = items.first(where: { $0.name == "error" })?.value {
            throw err == "access_denied" ? SpotifyAuthError.cancelled : SpotifyAuthError.tokenRequest(err)
        }
        guard let code = items.first(where: { $0.name == "code" })?.value else { throw SpotifyAuthError.noCode }

        return try await tokenRequest([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "client_id": clientID,
            "code_verifier": verifier,
        ], previousRefresh: nil, session: session)
    }

    static func refresh(_ tokens: SpotifyTokens, clientID: String, session: URLSession) async throws -> SpotifyTokens {
        try await tokenRequest([
            "grant_type": "refresh_token",
            "refresh_token": tokens.refreshToken,
            "client_id": clientID,
        ], previousRefresh: tokens.refreshToken, session: session)
    }

    private static func tokenRequest(_ form: [String: String], previousRefresh: String?,
                                     session: URLSession) async throws -> SpotifyTokens {
        var req = URLRequest(url: tokenURL)
        // Generous: if the answer is lost after Spotify replaced the refresh token, the session is gone.
        req.timeoutInterval = 30
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var comps = URLComponents()
        comps.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        req.httpBody = comps.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)

        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        struct Body: Decodable {
            let access_token: String?; let refresh_token: String?; let expires_in: Double?
            let error: String?; let error_description: String?
        }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        guard status == 200, let access = body?.access_token else {
            if body?.error == "invalid_grant" { throw SpotifyAuthError.revoked }
            throw SpotifyAuthError.tokenRequest(body?.error_description ?? body?.error ?? "HTTP \(status)")
        }
        // Spotify may or may not rotate the refresh token.
        guard let refresh = body?.refresh_token ?? previousRefresh else { throw SpotifyAuthError.noCode }
        return SpotifyTokens(accessToken: access, refreshToken: refresh,
                             expiresAt: Date().addingTimeInterval((body?.expires_in ?? 3600) - 60))
    }

    private static func randomURLSafe(bytes: Int) -> String {
        var buf = [UInt8](repeating: 0, count: bytes)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes, &buf)
        return Data(buf).base64URLEncoded()
    }
}

/// ASWebAuthenticationSession wrapper: the callback goes straight back to us,
/// so no other app can intercept the tapotune:// redirect.
@MainActor
private final class WebAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    private static var current: WebAuth?
    private var session: ASWebAuthenticationSession?

    static func run(url: URL, scheme: String) async throws -> URL {
        let auth = WebAuth()
        current = auth
        defer { current = nil }
        return try await withCheckedThrowingContinuation { cont in
            // @Sendable: AuthenticationServices calls this on an XPC queue, not the main thread.
            // Without it the closure inherits @MainActor and Swift 6 traps at runtime.
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { @Sendable url, error in
                if let url { cont.resume(returning: url) }
                else if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin {
                    cont.resume(throwing: SpotifyAuthError.cancelled)
                } else { cont.resume(throwing: error ?? SpotifyAuthError.noCode) }
            }
            s.presentationContextProvider = auth
            s.prefersEphemeralWebBrowserSession = false
            auth.session = s
            NSApp.activate(ignoringOtherApps: true)
            if !s.start() { cont.resume(throwing: SpotifyAuthError.tokenRequest("impossibile aprire il browser")) }
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow() }
    }
}

extension Data {
    func base64URLEncoded() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
