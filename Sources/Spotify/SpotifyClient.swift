import Foundation
import os

struct SpotifyTrack: Equatable, Sendable {
    let id: String
    let title: String
    let artist: String
    let imageURL: URL?
}

enum PlaybackState: Equatable, Sendable {
    /// `remaining`: seconds left in the track, used to poll right when it ends.
    case playing(SpotifyTrack, remaining: TimeInterval?)
    case paused(SpotifyTrack)
    case nothing
    case rateLimited(retryAfter: TimeInterval)
}

enum SpotifyError: LocalizedError {
    case notLoggedIn, network(String), http(Int)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: "Non hai effettuato l'accesso a Spotify."
        case .network(let m): "Rete non disponibile: \(m)"
        case .http(let c): "Errore Spotify (HTTP \(c))."
        }
    }
}

/// Where the tokens are kept; replaced by a fake one in the checks.
struct TokenVault: Sendable {
    var load: @Sendable () -> SpotifyTokens?
    var save: @Sendable (SpotifyTokens?) -> Bool

    static let keychain = TokenVault(
        load: { Keychain.data(for: .spotifyTokens).flatMap { try? JSONDecoder().decode(SpotifyTokens.self, from: $0) } },
        save: { Keychain.set($0.flatMap { try? JSONEncoder().encode($0) }, for: .spotifyTokens) })
}

/// Talks to the Spotify Web API. Tokens live in the Keychain and are refreshed
/// transparently (before expiry, and once more on a 401).
actor SpotifyClient {
    private let session: URLSession
    private var tokens: SpotifyTokens?
    private var refreshTask: Task<SpotifyTokens, Error>?
    private var clientID: String
    private let vault: TokenVault
    private var unsaved = false   // the vault refused the last write: try again
    private let log = Logger(subsystem: "app.tapotune.TapoTune", category: "spotify")   // never logs tokens

    init(clientID: String, vault: TokenVault = .keychain, configuration cfg: URLSessionConfiguration = .ephemeral) {
        self.clientID = clientID.trimmingCharacters(in: .whitespaces)
        self.vault = vault
        cfg.timeoutIntervalForRequest = 10
        cfg.httpMaximumConnectionsPerHost = 2   // reuse one HTTP/2 connection: fewer radio wake-ups
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
        tokens = vault.load()
    }

    var isLoggedIn: Bool { tokens != nil }

    func setClientID(_ id: String) { clientID = id }

    func login() async throws {
        let id = clientID
        let s = session
        let new = try await SpotifyAuth.login(clientID: id, session: s)
        store(new)
    }

    func logout() {
        refreshTask?.cancel()
        refreshTask = nil
        store(nil)
    }

    func currentlyPlaying() async throws -> PlaybackState {
        let url = URL(string: "https://api.spotify.com/v1/me/player/currently-playing?additional_types=track,episode")!
        let (data, http) = try await getAuthorized(url)
        switch http.statusCode {
        case 200: return Self.parse(data)
        case 204: return .nothing
        case 429:
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 30
            return .rateLimited(retryAfter: max(1, retry))
        default: throw SpotifyError.http(http.statusCode)
        }
    }

    /// Full track info (artwork included) for a Spotify track ID: used when the desktop app
    /// announces a change, so we never wait for `currently-playing` to catch up.
    func track(id: String) async throws -> SpotifyTrack? {
        guard isLoggedIn, let url = URL(string: "https://api.spotify.com/v1/tracks/\(id)") else {
            return try await oembed(id: id)
        }
        let (data, http) = try await getAuthorized(url)
        guard http.statusCode == 200 else { return try await oembed(id: id) }
        return Self.parseItem(data)
    }

    /// The next track in the user's queue, so its colour can be prepared in advance.
    func nextInQueue() async throws -> SpotifyTrack? {
        guard isLoggedIn else { return nil }
        let url = URL(string: "https://api.spotify.com/v1/me/player/queue")!
        let (data, http) = try await getAuthorized(url)
        guard http.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (obj["queue"] as? [Any])?.first,
              let item = try? JSONSerialization.data(withJSONObject: first) else { return nil }
        return Self.parseItem(item)
    }

    /// Public, token-free endpoint: gives the cover even when not logged in.
    private func oembed(id: String) async throws -> SpotifyTrack? {
        var c = URLComponents(string: "https://open.spotify.com/oembed")!
        c.queryItems = [.init(name: "url", value: "https://open.spotify.com/track/\(id)")]
        guard let url = c.url else { return nil }
        let (data, resp) = try await session.data(from: url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return SpotifyTrack(id: id, title: obj["title"] as? String ?? "", artist: "",
                            imageURL: (obj["thumbnail_url"] as? String).flatMap(URL.init(string:)))
    }

    func downloadImage(_ url: URL) async throws -> Data {
        let (data, _) = try await session.data(from: url)
        return data
    }

    // MARK: - Private

    /// GET with a valid token; on a 401 renews it and tries once more. A second 401 is reported
    /// as an ordinary error: only the token endpoint can say that the session is over.
    private func getAuthorized(_ url: URL) async throws -> (Data, HTTPURLResponse) {
        let token = try await validToken()
        let first = try await get(url, token: token)
        guard first.1.statusCode == 401 else { return first }
        return try await get(url, token: try await refreshedToken(rejected: token))
    }

    private func get(_ url: URL, token: String) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw SpotifyError.http(0) }
            return (data, http)
        } catch let e as URLError {
            if e.code == .cancelled { throw CancellationError() }
            throw SpotifyError.network(e.localizedDescription)
        }
    }

    private func validToken() async throws -> String {
        guard let t = tokens else { throw SpotifyError.notLoggedIn }
        if unsaved { store(t) }
        if t.expiresAt > Date() { return t.accessToken }
        return try await refreshedToken()
    }

    /// Coalesces concurrent refreshes into one request: each one may replace the refresh token,
    /// and using the old one afterwards ends the session.
    private func refreshedToken(rejected: String? = nil) async throws -> String {
        if let task = refreshTask { return try await task.value.accessToken }
        guard let t = tokens else { throw SpotifyError.notLoggedIn }
        if let rejected, t.accessToken != rejected { return t.accessToken }   // renewed in the meantime
        let task = Task { try await renew(t) }
        refreshTask = task
        defer { if refreshTask == task { refreshTask = nil } }
        return try await task.value.accessToken
    }

    /// Runs to the end even if whoever asked for it is cancelled, so a new refresh token is always saved.
    private func renew(_ t: SpotifyTokens) async throws -> SpotifyTokens {
        // No idle sleep or sudden termination between Spotify's answer and the save.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .suddenTerminationDisabled, .automaticTerminationDisabled], reason: "Rinnovo accesso Spotify")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        do {
            let new = try await SpotifyAuth.refresh(t, clientID: clientID, session: session)
            if !Task.isCancelled, tokens == t { store(new) }   // not after a logout or a new login
            return new
        } catch SpotifyAuthError.revoked {
            guard tokens == t else { throw CancellationError() }
            // Another copy of the app may have renewed it: its token is in the Keychain.
            if let saved = vault.load(), saved.refreshToken != t.refreshToken {
                log.notice("refresh token replaced elsewhere, using the saved one")
                tokens = saved
                return saved.expiresAt > Date() ? saved : try await renew(saved)
            }
            log.error("session ended by Spotify (invalid_grant)")
            store(nil)
            throw SpotifyAuthError.revoked
        } catch let e as URLError {
            log.notice("refresh failed, will retry: network \(e.code.rawValue)")
            throw SpotifyError.network(e.localizedDescription)
        } catch {
            log.notice("refresh failed, will retry: \(error.localizedDescription)")
            throw error
        }
    }

    private func store(_ t: SpotifyTokens?) {
        tokens = t
        unsaved = !vault.save(t) && t != nil
        if unsaved { log.error("could not save the tokens to the Keychain, will retry") }
    }

    private struct Image: Decodable { let url: URL; let width: Int? }
    private struct Named: Decodable { let name: String }
    private struct Album: Decodable { let images: [Image] }
    private struct Show: Decodable { let name: String; let images: [Image] }
    private struct Item: Decodable {
        let id: String?; let name: String; let uri: String?
        let album: Album?; let artists: [Named]?
        let images: [Image]?; let show: Show?
        let duration_ms: Double?

        var track: SpotifyTrack {
            let images = album?.images ?? self.images ?? show?.images ?? []
            // Prefer ~300 px: big enough for the popover, small download; extraction only needs 64 px.
            let image = images.min(by: { abs(($0.width ?? 300) - 300) < abs(($1.width ?? 300) - 300) })
            return SpotifyTrack(
                id: id ?? uri ?? name,
                title: name,
                artist: artists?.map(\.name).joined(separator: ", ") ?? show?.name ?? "",
                imageURL: image?.url)
        }
    }

    static func parseItem(_ data: Data) -> SpotifyTrack? {
        (try? JSONDecoder().decode(Item.self, from: data))?.track
    }

    static func parse(_ data: Data) -> PlaybackState {
        struct Body: Decodable { let is_playing: Bool; let item: Item?; let progress_ms: Double? }
        guard let body = try? JSONDecoder().decode(Body.self, from: data), let item = body.item else { return .nothing }
        var remaining: TimeInterval?
        if let d = item.duration_ms, let p = body.progress_ms { remaining = max(0, (d - p) / 1000) }
        return body.is_playing ? .playing(item.track, remaining: remaining) : .paused(item.track)
    }
}
