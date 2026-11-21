import Foundation

struct SpotifyTrack: Equatable, Sendable {
    let id: String
    let title: String
    let artist: String
    let imageURL: URL?
}

enum PlaybackState: Equatable, Sendable {
    case playing(SpotifyTrack)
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

/// Talks to the Spotify Web API. Tokens live in the Keychain and are refreshed
/// transparently (before expiry, and once more on a 401).
actor SpotifyClient {
    private let session: URLSession
    private var tokens: SpotifyTokens?
    private var refreshTask: Task<SpotifyTokens, Error>?
    private var clientID: String

    init(clientID: String) {
        self.clientID = clientID
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.httpMaximumConnectionsPerHost = 2   // reuse one HTTP/2 connection: fewer radio wake-ups
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
        tokens = Keychain.data(for: .spotifyTokens).flatMap { try? JSONDecoder().decode(SpotifyTokens.self, from: $0) }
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
        var (data, http) = try await get(url, token: try await validToken())
        if http.statusCode == 401 {               // token revoked/expired early: refresh once
            (data, http) = try await get(url, token: try await refreshedToken())
        }
        switch http.statusCode {
        case 200: return Self.parse(data)
        case 204: return .nothing
        case 429:
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 30
            return .rateLimited(retryAfter: max(1, retry))
        case 401: logout(); throw SpotifyAuthError.revoked
        default: throw SpotifyError.http(http.statusCode)
        }
    }

    func downloadImage(_ url: URL) async throws -> Data {
        let (data, _) = try await session.data(from: url)
        return data
    }

    // MARK: - Private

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
        if t.expiresAt > Date() { return t.accessToken }
        return try await refreshedToken()
    }

    /// Coalesces concurrent refreshes into one request.
    private func refreshedToken() async throws -> String {
        guard let t = tokens else { throw SpotifyError.notLoggedIn }
        if let task = refreshTask { return try await task.value.accessToken }
        let id = clientID, s = session
        let task = Task { try await SpotifyAuth.refresh(t, clientID: id, session: s) }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let new = try await task.value
            store(new)
            return new.accessToken
        } catch SpotifyAuthError.revoked {
            store(nil)
            throw SpotifyAuthError.revoked
        } catch let e as URLError {
            throw SpotifyError.network(e.localizedDescription)
        }
    }

    private func store(_ t: SpotifyTokens?) {
        tokens = t
        Keychain.set(t.flatMap { try? JSONEncoder().encode($0) }, for: .spotifyTokens)
    }

    static func parse(_ data: Data) -> PlaybackState {
        struct Image: Decodable { let url: URL; let width: Int? }
        struct Named: Decodable { let name: String }
        struct Album: Decodable { let images: [Image] }
        struct Show: Decodable { let name: String; let images: [Image] }
        struct Item: Decodable {
            let id: String?; let name: String; let uri: String?
            let album: Album?; let artists: [Named]?
            let images: [Image]?; let show: Show?
        }
        struct Body: Decodable { let is_playing: Bool; let item: Item? }

        guard let body = try? JSONDecoder().decode(Body.self, from: data), let item = body.item else { return .nothing }
        let images = item.album?.images ?? item.images ?? item.show?.images ?? []
        // Prefer ~300 px: big enough for the popover, small download; extraction only needs 64 px.
        let image = images.min(by: { abs(($0.width ?? 300) - 300) < abs(($1.width ?? 300) - 300) })
        let track = SpotifyTrack(
            id: item.id ?? item.uri ?? item.name,
            title: item.name,
            artist: item.artists?.map(\.name).joined(separator: ", ") ?? item.show?.name ?? "",
            imageURL: image?.url)
        return body.is_playing ? .playing(track) : .paused(track)
    }
}
