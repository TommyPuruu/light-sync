#if DEBUG
import Foundation
import os

/// Debug-only (`--check-spotify`): the session logic against a fake Spotify. No network, no Keychain.
enum SpotifyChecks {
    struct World {
        var validRefresh = "r1", validAccess = "a1", counter = 1
        var refreshes = 0, rotate = true
        var tokenFailure: Int?          // HTTP status, or 0 for a lost connection
        var always401 = false
        var vault: SpotifyTokens?, vaultWorks = true
    }
    static let world = OSAllocatedUnfairLock(initialState: World())

    final class FakeServer: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let url = request.url!
            let (status, body): (Int, String)
            if url.host == "accounts.spotify.com" {
                Thread.sleep(forTimeInterval: 0.05)   // long enough for requests to overlap
                let form = Self.body(request)
                (status, body) = SpotifyChecks.world.withLock { w in
                    w.refreshes += 1
                    if let f = w.tokenFailure { return (f, "{}") }
                    guard form.contains("refresh_token=\(w.validRefresh)&") || form.hasSuffix("refresh_token=\(w.validRefresh)")
                    else { return (400, #"{"error":"invalid_grant"}"#) }
                    w.counter += 1
                    w.validAccess = "a\(w.counter)"
                    if w.rotate { w.validRefresh = "r\(w.counter)" }
                    let refresh = w.rotate ? #","refresh_token":"\#(w.validRefresh)""# : ""
                    return (200, #"{"access_token":"\#(w.validAccess)","expires_in":3600\#(refresh)}"#)
                }
            } else {
                let auth = request.value(forHTTPHeaderField: "Authorization")
                status = SpotifyChecks.world.withLock { !$0.always401 && auth == "Bearer \($0.validAccess)" ? 204 : 401 }
                body = ""
            }
            guard status != 0 else { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)); return }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        private static func body(_ r: URLRequest) -> String {
            if let d = r.httpBody { return String(decoding: d, as: UTF8.self) }
            guard let s = r.httpBodyStream else { return "" }
            s.open(); defer { s.close() }
            var buf = [UInt8](repeating: 0, count: 4096)
            let n = s.read(&buf, maxLength: buf.count)
            return String(decoding: buf.prefix(max(0, n)), as: UTF8.self)
        }
    }

    private static func client(expired: Bool, _ change: @Sendable (inout World) -> Void = { _ in }) -> SpotifyClient {
        world.withLock { w in
            w = World()
            w.vault = SpotifyTokens(accessToken: "a1", refreshToken: "r1", expiresAt: expired ? .distantPast : .distantFuture)
            change(&w)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [FakeServer.self]
        return SpotifyClient(clientID: "id", vault: TokenVault(
            load: { world.withLock { $0.vault } },
            save: { t in world.withLock { w in if w.vaultWorks { w.vault = t }; return w.vaultWorks } }), configuration: cfg)
    }

    private static func result(_ c: SpotifyClient) async -> String {
        do { _ = try await c.currentlyPlaying(); return "ok" }
        catch SpotifyAuthError.revoked { return "revoked" }
        catch SpotifyError.notLoggedIn { return "notLoggedIn" }
        catch SpotifyError.network { return "network" }
        catch SpotifyError.http(let c) { return "http\(c)" }
        catch { return "other" }
    }
    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") { print("\(ok ? "ok  " : "FAIL") \(name) \(ok ? "" : detail)") }

    static func run() async {
        var c = client(expired: true)
        var r = await result(c)
        check("expired token renewed and the new refresh token saved", r == "ok" && world.withLock { $0.vault?.refreshToken == "r2" }, r)

        c = client(expired: true)
        let many = await withTaskGroup(of: String.self) { g in
            for _ in 0..<8 { g.addTask { [c] in await result(c) } }
            return await g.reduce(into: []) { $0.append($1) }
        }
        check("8 requests at once renew only once", many.allSatisfy { $0 == "ok" } && world.withLock { $0.refreshes == 1 }, "\(many)")

        c = client(expired: false) { $0.validAccess = "other" }
        r = await result(c)
        check("early 401 renewed", r == "ok", r)

        for (name, status, expected) in [("connection lost", 0, "network"), ("Spotify down", 503, "other"), ("too many requests", 429, "other")] {
            c = client(expired: true) { $0.tokenFailure = status }
            r = await result(c)
            world.withLock { $0.tokenFailure = nil }
            let kept = await c.isLoggedIn, again = await result(c)
            check("\(name) while renewing: session kept, then recovers", r == expected && kept && again == "ok", "\(r) \(kept) \(again)")
        }

        c = client(expired: false) { $0.always401 = true }
        r = await result(c)
        let kept = await c.isLoggedIn
        check("repeated 401 does not delete the session", r == "http401" && kept, "\(r) \(kept)")

        c = client(expired: true) { $0.vaultWorks = false }
        _ = await result(c)
        world.withLock { $0.vaultWorks = true }
        _ = await result(c)
        check("failed save is repeated", world.withLock { $0.vault?.refreshToken == "r2" })

        c = client(expired: true) { $0.validRefresh = "r9"; $0.validAccess = "a9" }
        world.withLock { $0.vault = SpotifyTokens(accessToken: "a9", refreshToken: "r9", expiresAt: .distantFuture) }
        r = await result(c)
        check("token renewed by another copy is picked up", r == "ok", r)

        c = client(expired: true)
        let job = Task { [c] in await result(c) }
        try? await Task.sleep(for: .milliseconds(15))
        job.cancel()
        _ = await job.value
        try? await Task.sleep(for: .milliseconds(200))
        check("cancelled request still saves the new token", world.withLock { $0.vault?.refreshToken == $0.validRefresh && $0.refreshes == 1 })

        c = client(expired: true) { $0.validRefresh = "gone" }
        _ = try? await c.nextInQueue()   // a background request finds out first
        r = await result(c)
        let logged = await c.isLoggedIn
        check("ended session is reported, not left hanging", r == "notLoggedIn" && !logged, "\(r) \(logged)")
    }
}
#endif
