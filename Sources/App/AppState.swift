import AppKit
import Combine
import CryptoKit
import Network
import ServiceManagement

enum PauseBehavior: String, CaseIterable, Identifiable, Sendable {
    case keepLast, warmWhite, turnOff
    var id: String { rawValue }
    var label: String {
        switch self {
        case .keepLast: "Lascia l'ultimo colore"
        case .warmWhite: "Luce bianca calda"
        case .turnOff: "Spegni"
        }
    }
}

enum LightEffect: String, CaseIterable, Identifiable, Sendable {
    case none, breathe, cycle
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: "Nessuno"
        case .breathe: "Respiro"
        case .cycle: "Ciclo colori copertina"
        }
    }
}

/// How many intermediate colours a transition uses (steps per second).
enum FadeSmoothness: String, CaseIterable, Identifiable, Sendable {
    case low, medium, high, max
    var id: String { rawValue }
    var label: String {
        switch self {
        case .low: "Bassa"
        case .medium: "Media"
        case .high: "Alta"
        case .max: "Max"
        }
    }
    var stepsPerSecond: Double {
        switch self {
        case .low: 3
        case .medium: 5
        case .high: 8
        case .max: 12
        }
    }
}

enum ConnectionStatus: Equatable {
    case off, connecting, ok(String), warning(String), error(String)

    var isError: Bool { if case .error = self { true } else { false } }

    var text: String {
        switch self {
        case .off: "Inattivo"
        case .connecting: "Connessione…"
        case .ok(let s), .warning(let s), .error(let s): s
        }
    }
}

/// One bulb in the user's list. Its password (only when it uses its own Tapo account)
/// lives in the Keychain under `Keychain.Account.tapoPassword(bulb:)`.
struct BulbEntry: Codable, Identifiable, Equatable, Sendable {
    var id = UUID().uuidString
    var name: String
    var host: String
    var enabled = true
    /// Bulbs registered to another Tapo account (e.g. a family member's) use their own login.
    var ownAccount = false
    var email = ""
}

/// Central state + the polling loop. Everything here runs on the main actor; the
/// network work happens in `SpotifyClient` / `TapoBridge` actors.
@MainActor
final class AppState: ObservableObject {
    // UI state
    @Published private(set) var track: SpotifyTrack?
    // These change only rarely but are assigned on every poll: notify SwiftUI only on real changes.
    private(set) var isPlaying = false {
        willSet { if newValue != isPlaying { objectWillChange.send() } }
    }
    @Published private(set) var artwork: NSImage?
    @Published private(set) var color: LightColor?
    @Published private(set) var palette: [LightColor] = []
    private(set) var spotifyStatus: ConnectionStatus = .off {
        willSet { if newValue != spotifyStatus { objectWillChange.send() } }
    }
    private(set) var bulbStatus: ConnectionStatus = .off {
        willSet { if newValue != bulbStatus { objectWillChange.send() } }
    }
    @Published private(set) var isLoggedIn = false
    @Published private(set) var isInstallingHelper = false
    @Published private(set) var helperInstalled = HelperInstaller.isInstalled

    // Settings (UserDefaults; the Tapo password lives in the Keychain)
    @Published var syncEnabled: Bool { didSet { defaults.set(syncEnabled, forKey: "syncEnabled"); syncEnabled ? startSync() : stopSync() } }
    @Published var maxBrightness: Double { didSet { defaults.set(maxBrightness, forKey: "maxBrightness") } }
    @Published var pauseBehavior: PauseBehavior { didSet { defaults.set(pauseBehavior.rawValue, forKey: "pauseBehavior") } }
    @Published var fadeEnabled: Bool { didSet { defaults.set(fadeEnabled, forKey: "fadeEnabled"); reapply() } }
    /// Seconds a colour change lasts (only with `fadeEnabled`).
    @Published var fadeDuration: Double { didSet { defaults.set(fadeDuration, forKey: "fadeDuration") } }
    @Published var fadeSmoothness: FadeSmoothness { didSet { defaults.set(fadeSmoothness.rawValue, forKey: "fadeSmoothness") } }
    @Published var effect: LightEffect { didSet { defaults.set(effect.rawValue, forKey: "effect"); reapply() } }
    @Published var flashOnChange: Bool { didSet { defaults.set(flashOnChange, forKey: "flashOnChange") } }
    /// 0.1 = barely brighter than the colour, 1 = full brightness.
    @Published var flashIntensity: Double { didSet { defaults.set(flashIntensity, forKey: "flashIntensity") } }
    /// Seconds for one breath (in and out).
    @Published var breathePeriod: Double { didSet { defaults.set(breathePeriod, forKey: "breathePeriod") } }
    /// Seconds each cover colour stays on in the cycle effect.
    @Published var cycleHold: Double { didSet { defaults.set(cycleHold, forKey: "cycleHold") } }
    @Published var calibration: BulbCalibration {
        didSet {
            defaults.set(calibration.offsets, forKey: "calibration")
            defaults.set(calibration.lowOffsets, forKey: "calibrationLow")
        }
    }
    @Published var clientID: String { didSet { defaults.set(clientID, forKey: "clientID") } }
    @Published var bulbs: [BulbEntry] {
        didSet { if let data = try? JSONEncoder().encode(bulbs) { defaults.set(data, forKey: "bulbs") } }
    }
    /// Per-bulb connection state, keyed by `BulbEntry.id`.
    @Published private(set) var bulbStates: [String: ConnectionStatus] = [:]
    /// With several bulbs: each one takes a different colour of the cover.
    @Published var spreadColors: Bool { didSet { defaults.set(spreadColors, forKey: "spreadColors"); reapply() } }
    @Published private(set) var discovered: [DiscoveredBulb] = []
    @Published private(set) var isDiscovering = false
    @Published var tapoEmail: String { didSet { defaults.set(tapoEmail, forKey: "tapoEmail") } }
    /// Popover background made from the cover's colours (off = standard macOS material).
    @Published var coloredBackground: Bool { didSet { defaults.set(coloredBackground, forKey: "coloredBackground") } }
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do { launchAtLogin ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { launchAtLogin = SMAppService.mainApp.status == .enabled }
        }
    }

    private let defaults = AppState.store
    /// The user's settings; `--snapshot` uses throwaway ones so it never touches the real ones.
    private static var store: UserDefaults {
        #if DEBUG
        if CommandLine.arguments.contains("--snapshot") { return UserDefaults(suiteName: snapshotSuite)! }
        #endif
        return .standard
    }
    private let spotify: SpotifyClient
    private let bridge = TapoBridge()
    private var pollTask: Task<Void, Never>?
    private var eventsTask: Task<Void, Never>?
    private var brightnessDebounce: AnyCancellable?
    private var effectSpeedDebounce: AnyCancellable?
    private var observers: [NSObjectProtocol] = []
    private let pathMonitor = NWPathMonitor()
    private var networkUp = true
    private var systemAsleep = false

    // Per-track caches so a pause/resume or a repeated track costs nothing.
    private var lastTrackID: String?
    private var colorCache: [URL: [LightColor]] = [:]
    private var imageCache: [URL: NSImage] = [:]
    private var knownTracks: [String: SpotifyTrack] = [:]   // prefetched from the queue
    private var prefetchTask: Task<Void, Never>?
    private var pendingFlash = false
    private var lastBulbCommand: String?
    private var idleSince: Date?
    private var helperRestarts = 0
    private var helperParked = false            // helper stopped on purpose after a long idle
    private var artworkURL: URL?
    private var lastSpotifyNotification: Date?  // Spotify desktop announces changes itself
    /// For a few seconds after a desktop notification the app is right and the Web API is
    /// stale (it still reports the previous track): polls in that window are ignored.
    static let trustAppFor: TimeInterval = 6
    static let parkHelperAfter: TimeInterval = 600

    init() {
        let d = Self.store
        syncEnabled = d.object(forKey: "syncEnabled") as? Bool ?? false
        maxBrightness = d.object(forKey: "maxBrightness") as? Double ?? 80
        pauseBehavior = PauseBehavior(rawValue: d.string(forKey: "pauseBehavior") ?? "") ?? .keepLast
        fadeEnabled = d.object(forKey: "fadeEnabled") as? Bool ?? true
        fadeDuration = d.object(forKey: "fadeDuration") as? Double ?? 1.0
        fadeSmoothness = FadeSmoothness(rawValue: d.string(forKey: "fadeSmoothness") ?? "") ?? .medium
        effect = LightEffect(rawValue: d.string(forKey: "effect") ?? "") ?? .none
        flashOnChange = d.bool(forKey: "flashOnChange")
        flashIntensity = d.object(forKey: "flashIntensity") as? Double ?? 1
        breathePeriod = d.object(forKey: "breathePeriod") as? Double ?? 12
        cycleHold = d.object(forKey: "cycleHold") as? Double ?? 12
        calibration = BulbCalibration(offsets: d.array(forKey: "calibration") as? [Double] ?? [],
                                      lowOffsets: d.array(forKey: "calibrationLow") as? [Double] ?? [])
        clientID = d.string(forKey: "clientID") ?? ""
        if let data = d.data(forKey: "bulbs"), let list = try? JSONDecoder().decode([BulbEntry].self, from: data) {
            bulbs = list
        } else if let ip = d.string(forKey: "bulbIP"), !ip.isEmpty {
            bulbs = [BulbEntry(name: "Lampadina 1", host: ip)]   // single-bulb settings from older versions
        } else {
            bulbs = []
        }
        spreadColors = d.bool(forKey: "spreadColors")
        tapoEmail = d.string(forKey: "tapoEmail") ?? ""
        launchAtLogin = SMAppService.mainApp.status == .enabled
        coloredBackground = d.object(forKey: "coloredBackground") as? Bool ?? true
        spotify = SpotifyClient(clientID: d.string(forKey: "clientID") ?? "")

        Task { isLoggedIn = await spotify.isLoggedIn }
        listenToBridge()
        observeSystem()

        // Re-send the current colour when the max brightness slider settles.
        brightnessDebounce = $maxBrightness.dropFirst().removeDuplicates()
            .debounce(for: .milliseconds(600), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.applyCurrentColor() }

        // Restart a running effect with its new speed once the slider settles.
        effectSpeedDebounce = $breathePeriod.combineLatest($cycleHold).dropFirst()
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.effect != .none else { return }
                self.reapply()
            }

        if syncEnabled, !CommandLine.arguments.contains("--snapshot") { startSync() }
    }

    // MARK: - Public actions

    var tapoPassword: String {
        get { Keychain.string(for: .tapoPassword) ?? "" }
        set { Keychain.setString(newValue, for: .tapoPassword); objectWillChange.send() }
    }

    func login() {
        Task {
            await spotify.setClientID(clientID.trimmingCharacters(in: .whitespaces))
            spotifyStatus = .connecting
            do {
                try await spotify.login()
                isLoggedIn = true
                spotifyStatus = .ok("Connesso")
                if syncEnabled { restartPolling() }
            } catch {
                spotifyStatus = .error(error.localizedDescription)
            }
        }
    }

    func logout() {
        Task { await spotify.logout() }
        isLoggedIn = false
        track = nil; artwork = nil; lastTrackID = nil
        spotifyStatus = .off
    }

    func installHelper() {
        guard !isInstallingHelper else { return }
        isInstallingHelper = true
        bulbStatus = .connecting
        Task {
            do {
                try await HelperInstaller.install()
                helperInstalled = true
                bulbStatus = .ok("Dipendenze installate")
                if syncEnabled { await connectBulb() }
            } catch {
                bulbStatus = .error(error.localizedDescription)
            }
            isInstallingHelper = false
        }
    }

    /// Called after the user edits bulb settings.
    func reconnectBulb() {
        guard syncEnabled else { return }
        lastBulbCommand = nil
        Task { await connectBulb() }
    }

    /// "Aggiorna": checks Spotify now and re-sends the colour (brightness, effects…),
    /// reconnecting the bulb first if it is not connected.
    func refresh() {
        lastBulbCommand = nil
        guard syncEnabled else { Task { isLoggedIn = await spotify.isLoggedIn }; return }
        Task {
            if !(await bridge.isRunning) || bulbStatus.isError { helperParked = false; await connectBulb() }
            else { applyCurrentColor() }
        }
        restartPolling()
    }

    func shutdown() {
        pollTask?.cancel()
        let bridge = self.bridge
        Task { await bridge.stop() }
    }

    // MARK: - Sync lifecycle

    private func startSync() {
        Task { await connectBulb() }
        restartPolling()
    }

    private func stopSync() {
        pollTask?.cancel(); pollTask = nil
        Task { await bridge.stop() }   // no helper process while sync is off
        bulbStatus = .off
        bulbStates = [:]
        spotifyStatus = isLoggedIn ? .ok("Connesso (sincronizzazione spenta)") : .off
        lastBulbCommand = nil
    }

    private func connectBulb() async {
        guard HelperInstaller.isInstalled else { bulbStatus = .warning("Installa le dipendenze Python"); return }
        var states: [String: ConnectionStatus] = [:]
        var configs: [TapoConfig] = []
        for b in bulbs {
            guard b.enabled else { states[b.id] = .off; continue }
            let cfg = TapoConfig(id: b.id, host: b.host.trimmingCharacters(in: .whitespaces),
                                 username: b.ownAccount ? b.email : tapoEmail,
                                 password: b.ownAccount ? bulbPassword(b.id) : tapoPassword)
            guard !cfg.host.isEmpty else { states[b.id] = .warning("Manca l'indirizzo IP"); continue }
            guard cfg.isComplete else { states[b.id] = .warning("Mancano email o password Tapo"); continue }
            states[b.id] = .connecting
            configs.append(cfg)
        }
        bulbStates = states
        guard !configs.isEmpty else {
            bulbStatus = bulbs.isEmpty ? .warning("Aggiungi una lampadina") : summary()
            if bulbs.contains(where: \.enabled) == false { await bridge.stop() }
            return
        }
        bulbStatus = .connecting
        do { try await bridge.start(bulbs: configs) }
        catch { bulbStatus = .error(error.localizedDescription) }
    }

    // MARK: - Bulb list

    func bulbPassword(_ id: String) -> String { Keychain.string(for: .tapoPassword(bulb: id)) ?? "" }

    func setBulbPassword(_ value: String, for id: String) {
        Keychain.setString(value, for: .tapoPassword(bulb: id))
        objectWillChange.send()
    }

    func addBulb(host: String = "", model: String? = nil) {
        guard host.isEmpty || !bulbs.contains(where: { $0.host == host }) else { return }
        let name = model.map { "\($0) \(host.split(separator: ".").last ?? "")" } ?? "Lampadina \(bulbs.count + 1)"
        bulbs.append(BulbEntry(name: name, host: host))
    }

    func removeBulb(_ id: String) {
        bulbs.removeAll { $0.id == id }
        Keychain.setString(nil, for: .tapoPassword(bulb: id))
        reconnectBulb()
    }

    var enabledBulbCount: Int { bulbs.filter(\.enabled).count }

    /// Owner hash a TPAP bulb announces, compared with the main account's email.
    func isOwnedByMainAccount(_ bulb: DiscoveredBulb) -> Bool? {
        guard let owner = bulb.ownerHash, !tapoEmail.isEmpty else { return nil }
        return Self.ownerHashes(for: tapoEmail).contains(owner)
    }

    nonisolated static func ownerHashes(for email: String) -> Set<String> {
        let e = email.trimmingCharacters(in: .whitespaces)
        var candidates: Set<String> = [e, e.lowercased()]
        if !e.contains("@") { candidates.insert("\(e)@tplink.id") }
        return Set(candidates.map { Insecure.MD5.hash(data: Data($0.utf8)).map { String(format: "%02x", $0) }.joined() })
    }

    /// Looks for Tapo bulbs on the local network (~4 s, no credentials sent).
    func discoverBulbs() {
        guard !isDiscovering, HelperInstaller.isInstalled else { return }
        isDiscovering = true
        Task {
            discovered = (try? await TapoBridge.discover()) ?? []
            isDiscovering = false
        }
    }

    /// One line for the popover: "Connessa", "2/3 connesse", or the error of the only bulb.
    private func summary() -> ConnectionStatus {
        let active = bulbs.filter(\.enabled)
        let states = active.map { bulbStates[$0.id] ?? .off }
        guard !active.isEmpty else { return .warning("Nessuna lampadina attiva") }
        if active.count == 1 { return states[0] }
        let ok = states.filter { if case .ok = $0 { true } else { false } }.count
        if ok == active.count { return .ok("\(ok) connesse") }
        if states.contains(.connecting) { return .connecting }
        return ok == 0 ? .error("Nessuna lampadina raggiungibile") : .warning("\(ok)/\(active.count) connesse")
    }

    private func setBulbState(_ id: String, _ status: ConnectionStatus) {
        bulbStates[id] = status
        bulbStatus = summary()
    }

    private func describe(kind: String, message: String, bulb id: String?) -> String {
        let host = bulbs.first { $0.id == id }?.host ?? ""
        switch kind {
        case "auth":
            return message.contains("another TP-Link account")
                ? "Associata a un altro account Tapo" : "Credenziali Tapo rifiutate"
        case "unreachable":
            // Errno 65 with the bulb online = macOS Local Network privacy is blocking us.
            if message.contains("No route to host") || message.contains("Errno 65") {
                return "macOS blocca la rete locale: Impostazioni di Sistema → Privacy e sicurezza → Rete locale → attiva Light Sync"
            }
            return "Non risponde\(host.isEmpty ? "" : " (\(host))"). È accesa? Controlla anche Privacy e sicurezza → Rete locale → Light Sync. Riprovo ogni 30 s"
        case "unsupported": return "Firmware non supportato da python-kasa"
        case "missing_dependency": return "python-kasa mancante: reinstalla le dipendenze"
        default:
            if message.localizedCaseInsensitiveContains("unsupported") || message.contains("TPAP") {
                return "Firmware non supportato da python-kasa"
            }
            return "Errore: \(message)"
        }
    }

    private func listenToBridge() {
        let stream = bridge.eventStream
        eventsTask = Task { [weak self] in
            for await event in stream { self?.handle(event) }
        }
    }

    private func handle(_ event: BulbEvent) {
        switch event {
        case .ready(let id):
            setBulbState(id, .ok("Connessa"))
            helperRestarts = 0
            lastBulbCommand = nil
            applyCurrentColor()     // a bulb that (re)connects picks up the current colour
        case .applied:
            break
        case .error(let id, let kind, let message):
            lastBulbCommand = nil   // retry the colour on the next change
            let text = describe(kind: kind, message: message, bulb: id)
            if let id, !id.isEmpty { setBulbState(id, .error(text)) } else { bulbStatus = .error(text) }
        case .exited:
            guard syncEnabled, !helperParked else { return }
            // Crashed helper: restart with backoff, at most 3 times in a row.
            helperRestarts += 1
            guard helperRestarts <= 3 else { bulbStatus = .error("Helper Python terminato"); return }
            let delay = UInt64(helperRestarts * 5) * 1_000_000_000
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: delay)
                guard let self, self.syncEnabled, !(await self.bridge.isRunning) else { return }
                await self.connectBulb()
            }
        }
    }

    // MARK: - Polling (adaptive, to save battery)

    private func restartPolling(after delay: Double = 0) {
        pollTask?.cancel()
        guard syncEnabled, !systemAsleep else { return }
        pollTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(1)) }
            while !Task.isCancelled {
                guard let self else { return }
                let next = await self.poll()
                // Tolerance lets macOS coalesce our wake-ups with other timers.
                try? await Task.sleep(for: .seconds(next), tolerance: .seconds(max(0.5, next * 0.2)))
            }
        }
    }

    /// One poll; returns seconds until the next one.
    private func poll() async -> Double {
        guard networkUp else { spotifyStatus = .error("Rete assente"); return 60 }  // path monitor wakes us earlier
        guard isLoggedIn else {
            // Without login only the Spotify app on this Mac (notifications) drives the bulb.
            if lastSpotifyNotification == nil { spotifyStatus = .warning("Accedi a Spotify") }
            return 3600
        }
        do {
            let state = try await spotify.currentlyPlaying()
            guard !Task.isCancelled else { return 3 }
            if let last = lastSpotifyNotification, Date().timeIntervalSince(last) < Self.trustAppFor {
                return playingInterval()   // the desktop app just told us; this answer may be stale
            }
            switch state {
            case .playing(let t, let remaining):
                spotifyStatus = .ok("In riproduzione")
                idleSince = nil
                let wasPlaying = isPlaying
                isPlaying = true
                if helperParked {                       // wake the helper parked during a long idle
                    helperParked = false
                    await connectBulb()                 // .ready re-applies the colour
                }
                if t.id != lastTrackID { await trackChanged(t) }
                else if !wasPlaying { applyCurrentColor() }   // resumed after pause
                // Poll right after the track ends instead of up to 3 s later.
                let next = playingInterval()
                if let remaining, remaining + 0.6 < next { return max(0.5, remaining + 0.6) }
                return next
            case .paused(let t):
                spotifyStatus = .ok("In pausa")
                if track?.id != t.id { track = t; lastTrackID = nil; await loadArtwork(for: t, applyColor: false) }
                enterIdle()
                return idleInterval()
            case .nothing:
                spotifyStatus = .ok("Nessuna riproduzione")
                enterIdle()
                return idleInterval()
            case .rateLimited(let retry):
                spotifyStatus = .warning("Limite richieste Spotify: riprovo tra \(Int(retry)) s")
                return retry
            }
        } catch SpotifyAuthError.revoked, SpotifyError.notLoggedIn {
            // Also notLoggedIn: a background request (queue, track info) may have found out first.
            isLoggedIn = false
            spotifyStatus = .error("Sessione Spotify scaduta: accedi di nuovo")
            return 3600
        } catch is CancellationError {
            return 3
        } catch let e as SpotifyError {
            if case .network = e { spotifyStatus = .error("Rete assente o Spotify non raggiungibile") }
            else { spotifyStatus = .error(e.localizedDescription) }
            return 30
        } catch {
            spotifyStatus = .error(error.localizedDescription)
            return 30
        }
    }

    /// 3 s while playing. If the Spotify app on this Mac is announcing changes itself
    /// (it did in the last 10 minutes), polling is only a 15 s safety net.
    private func playingInterval() -> Double {
        if let last = lastSpotifyNotification, Date().timeIntervalSince(last) < 600 { return 15 }
        return 3
    }

    /// Slower when nothing plays (10 s, then 30 s after 5 minutes). After 10 minutes the Python
    /// helper is stopped too (no process, no Wi-Fi traffic); it restarts when music plays.
    private func idleInterval() -> Double {
        guard let since = idleSince else { return 10 }
        let idle = Date().timeIntervalSince(since)
        if idle > Self.parkHelperAfter, !helperParked {
            helperParked = true
            Task { await bridge.stop() }
            bulbStatus = .ok("In attesa: si riconnette quando riparte la musica")
        }
        return idle > 300 ? 30 : 10
    }

    private func enterIdle() {
        guard isPlaying || idleSince == nil else { return }
        let wasPlaying = isPlaying
        isPlaying = false
        idleSince = Date()
        guard wasPlaying else { return }
        switch pauseBehavior {
        case .keepLast:
            // Keep the colour but stop breathing/cycling while nothing plays.
            if effect != .none, let color { sendToBulb(color, effectOverride: LightEffect.none) }
        case .warmWhite: sendToBulb(.warmWhite)
        case .turnOff: sendOff()
        }
    }

    private func trackChanged(_ t: SpotifyTrack) async {
        lastTrackID = t.id
        track = t
        await loadArtwork(for: t, applyColor: true)
        prefetchNext()
    }

    // MARK: - Instant path: the Spotify app on this Mac

    /// Spotify desktop posts this the moment a track changes (skip, natural end, pause).
    /// We act on it directly instead of waiting for the Web API to catch up.
    private func spotifyAppChanged(state: String?, uri: String?, title: String?, artist: String?) {
        lastSpotifyNotification = Date()
        guard syncEnabled, !systemAsleep else { return }
        switch state {
        case "Playing":
            // Ads, local files and podcasts go through the normal poll, right now.
            guard let uri, uri.hasPrefix("spotify:track:"), let id = uri.split(separator: ":").last.map(String.init)
            else { lastSpotifyNotification = nil; restartPolling(); return }
            spotifyStatus = .ok("In riproduzione")
            idleSince = nil
            let wasPlaying = isPlaying
            isPlaying = true
            if helperParked { helperParked = false; Task { await connectBulb() } }
            if id != lastTrackID {
                lastTrackID = id
                let known = knownTracks[id]
                let t = SpotifyTrack(id: id, title: title ?? known?.title ?? "", artist: artist ?? known?.artist ?? "",
                                     imageURL: known?.imageURL)
                track = t
                Task { await resolveAndShow(t) }
            } else if !wasPlaying {
                applyCurrentColor()
            }
        case "Paused":
            spotifyStatus = .ok("In pausa")
            enterIdle()
        case "Stopped":
            spotifyStatus = .ok("Nessuna riproduzione")
            enterIdle()
        default:
            break
        }
        restartPolling(after: Self.trustAppFor + 2)   // the later poll is only a safety net
    }

    /// Finds the cover (prefetched, or one quick lookup) and applies its colour.
    private func resolveAndShow(_ t: SpotifyTrack) async {
        var t = t
        if t.imageURL == nil, let info = try? await spotify.track(id: t.id) {
            t = SpotifyTrack(id: t.id, title: t.title.isEmpty ? info.title : t.title,
                             artist: t.artist.isEmpty ? info.artist : t.artist, imageURL: info.imageURL)
        }
        guard lastTrackID == t.id else { return }   // skipped again meanwhile
        guard t.imageURL != nil else {
            lastTrackID = nil                        // let the next poll retry
            restartPolling(after: 1)
            return
        }
        track = t
        await loadArtwork(for: t, applyColor: true)
        prefetchNext()
    }

    /// Prepares the next queued track's cover and colours, so its change costs no network.
    private func prefetchNext() {
        guard isLoggedIn else { return }
        prefetchTask?.cancel()
        prefetchTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3), tolerance: .seconds(2))   // let this change settle
            guard let self, !Task.isCancelled,
                  let next = try? await self.spotify.nextInQueue(), let url = next.imageURL else { return }
            if self.knownTracks.count > 30 { self.knownTracks.removeAll() }
            self.knownTracks[next.id] = next
            _ = await self.prepareArtwork(url)
        }
    }

    private func loadArtwork(for t: SpotifyTrack, applyColor: Bool) async {
        guard let url = t.imageURL else {
            artwork = nil
            if applyColor { color = .warmWhite; palette = [.warmWhite]; applyCurrentColor() }
            return
        }
        guard let (image, found) = await prepareArtwork(url) else { artwork = nil; return }
        guard track?.id == t.id else { return }
        palette = found
        color = found.first
        if applyColor { pendingFlash = flashOnChange; applyCurrentColor() }   // bulb first, then UI
        artwork = image
        artworkURL = url
    }

    /// Cover image + palette for a URL, from the cache or downloaded and extracted once.
    private func prepareArtwork(_ url: URL) async -> (NSImage?, [LightColor])? {
        if let colors = colorCache[url], let image = imageCache[url] { return (image, colors) }
        guard let data = try? await spotify.downloadImage(url) else { return nil }
        let colors = await Task.detached(priority: .userInitiated) { ColorExtractor.extractPalette(from: data) }.value
            ?? [.warmWhite]
        let image = NSImage(data: data)
        if colorCache.count > 50 { colorCache.removeAll() }
        if imageCache.count > 6 { imageCache.removeAll() }
        colorCache[url] = colors
        imageCache[url] = image
        return (image, colors)
    }

    // MARK: - Bulb output

    private func applyCurrentColor() {
        guard syncEnabled, !helperParked else { return }
        if isPlaying, let color {
            sendToBulb(color)
        } else if track != nil {
            // Paused: honour the pause setting, so changes made now (brightness…) still show.
            switch pauseBehavior {
            case .keepLast: if let color { sendToBulb(color, effectOverride: LightEffect.none) }
            case .warmWhite: sendToBulb(.warmWhite)
            case .turnOff: break
            }
        }
    }

    /// Re-sends the current colour after an effect/fade/calibration change.
    private func reapply() {
        lastBulbCommand = nil
        applyCurrentColor()
    }

    /// Screen colour → what the bulb receives. Brightness is exactly the slider value (so 15 %
    /// here is 15 % in the Tapo app); the hue is calibrated for that brightness.
    func bulbHSV(_ c: LightColor) -> [Int]? {
        guard case let .hsv(h, s, _) = c else { return nil }
        let bri = min(100, max(1, Int(maxBrightness.rounded())))
        let hue = Int(calibration.bulbHue(for: h, brightness: Double(bri)).rounded()) % 360
        let sat = Int((min(1, s * 1.1) * 100).rounded())
        return [hue, sat, bri]
    }

    /// `effectOverride` lets a pause freeze the colour without changing the user's setting.
    private func sendToBulb(_ c: LightColor, effectOverride: LightEffect? = nil) {
        let effect = effectOverride ?? self.effect
        let cmd: String
        switch c {
        case .hsv:
            guard let hsv = bulbHSV(c) else { return }
            let spread = spreadColors && enabledBulbCount > 1
            let extra = effect == .cycle || spread ? palette.compactMap(bulbHSV) : []
            let flash = pendingFlash
            pendingFlash = false
            let speed = effect == .breathe ? breathePeriod : effect == .cycle ? cycleHold : 0
            cmd = "hsv:\(hsv):\(effect.rawValue):\(speed):\(fadeEnabled):\(spread):\(extra)"
            guard cmd != lastBulbCommand else { return }
            let fx = effect.rawValue, fade = fadeEnabled
            let time = fadeDuration, rate = fadeSmoothness.stepsPerSecond
            let flashLevel = flashIntensity, breathe = breathePeriod, hold = cycleHold
            Task { await bridge.setHSV(hue: hsv[0], saturation: hsv[1], brightness: hsv[2], fade: fade,
                                       fadeTime: time, fadeRate: rate, effect: fx, flash: flash, palette: extra,
                                       flashLevel: flashLevel, breathePeriod: breathe, cycleHold: hold,
                                       spread: spread) }
        case .warmWhite:
            let bri = max(1, Int(min(50, maxBrightness).rounded()))
            cmd = "white:\(bri)"
            guard cmd != lastBulbCommand else { return }
            Task { await bridge.setWarmWhite(brightness: bri) }
        }
        lastBulbCommand = cmd
    }

    // MARK: - Live calibration

    /// Brightness used to preview a calibration set on the bulb.
    func calibrationBrightness(low: Bool) -> Int {
        // Low set: preview at the user's own brightness when it is already ≤ 5 %.
        low ? min(Int(BulbCalibration.lowReference), max(1, Int(maxBrightness.rounded()))) : max(Int(BulbCalibration.normalFrom) + 15, Int(maxBrightness.rounded()))
    }

    /// Shows a calibration anchor on the bulb right away (no fade, no effect).
    func previewCalibration(anchor index: Int, low: Bool = false) {
        guard syncEnabled, BulbCalibration.anchors.indices.contains(index) else { return }
        let bri = calibrationBrightness(low: low)
        let hue = Int(calibration.bulbHue(for: BulbCalibration.anchors[index].hue, brightness: Double(bri)).rounded()) % 360
        lastBulbCommand = nil
        Task { await bridge.setHSV(hue: hue, saturation: 100, brightness: bri, fade: false) }
    }

    func endCalibration() { reapply() }

    func resetCalibration() { calibration = .default }

    private func sendOff() {
        guard lastBulbCommand != "off" else { return }
        lastBulbCommand = "off"
        let fade = fadeEnabled, time = fadeDuration, rate = fadeSmoothness.stepsPerSecond
        Task { await bridge.turnOff(fade: fade, fadeTime: time, fadeRate: rate) }
    }

    // MARK: - System events

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemAsleep = true; self?.pollTask?.cancel() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemAsleep = false; self?.restartPolling() }
        })
        // The Spotify desktop app announces changes: poll right away instead of waiting.
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo
            let state = info?["Player State"] as? String, uri = info?["Track ID"] as? String
            let title = info?["Name"] as? String, artist = info?["Artist"] as? String
            MainActor.assumeIsolated {
                self?.spotifyAppChanged(state: state, uri: uri, title: title, artist: artist)
            }
        })

        pathMonitor.pathUpdateHandler = { @Sendable [weak self] path in   // called on the monitor queue
            let up = path.status == .satisfied
            Task { @MainActor in
                guard let self, self.networkUp != up else { return }
                self.networkUp = up
                if up { self.restartPolling() } else { self.spotifyStatus = .error("Rete assente") }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "app.tapotune.path", qos: .utility))
    }
}

extension LightColor {
    var nsColor: NSColor {
        switch self {
        case let .hsv(h, s, v): NSColor(hue: h / 360, saturation: s, brightness: max(0.35, v), alpha: 1)
        case .warmWhite: NSColor(red: 1, green: 0.82, blue: 0.58, alpha: 1)
        }
    }
}

#if DEBUG
extension AppState {
    static let snapshotSuite = "app.tapotune.snapshot"

    /// Fake content for `--snapshot`.
    func loadDemo(artwork: NSImage?, palette: [LightColor], bulb: ConnectionStatus) {
        track = artwork == nil ? nil : SpotifyTrack(id: "demo", title: "Titolo del brano", artist: "Artista", imageURL: nil)
        self.artwork = artwork
        self.palette = palette
        color = palette.first
        isLoggedIn = true
        helperInstalled = true
        spotifyStatus = .ok("In riproduzione")
        bulbStatus = bulb
        bulbStates = Dictionary(uniqueKeysWithValues: bulbs.map { ($0.id, $0.enabled ? bulb : .off) })
    }
}
#endif
