import AppKit
import Combine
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
    @Published var effect: LightEffect { didSet { defaults.set(effect.rawValue, forKey: "effect"); reapply() } }
    @Published var flashOnChange: Bool { didSet { defaults.set(flashOnChange, forKey: "flashOnChange") } }
    @Published var calibration: BulbCalibration {
        didSet { defaults.set(calibration.offsets, forKey: "calibration") }
    }
    @Published var clientID: String { didSet { defaults.set(clientID, forKey: "clientID") } }
    @Published var bulbIP: String { didSet { defaults.set(bulbIP, forKey: "bulbIP") } }
    @Published var tapoEmail: String { didSet { defaults.set(tapoEmail, forKey: "tapoEmail") } }
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do { launchAtLogin ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { launchAtLogin = SMAppService.mainApp.status == .enabled }
        }
    }

    private let defaults = UserDefaults.standard
    private let spotify: SpotifyClient
    private let bridge = TapoBridge()
    private var pollTask: Task<Void, Never>?
    private var eventsTask: Task<Void, Never>?
    private var brightnessDebounce: AnyCancellable?
    private var observers: [NSObjectProtocol] = []
    private let pathMonitor = NWPathMonitor()
    private var networkUp = true
    private var systemAsleep = false

    // Per-track caches so a pause/resume or a repeated track costs nothing.
    private var lastTrackID: String?
    private var colorCache: [URL: [LightColor]] = [:]
    private var pendingFlash = false
    private var lastBulbCommand: String?
    private var idleSince: Date?
    private var helperRestarts = 0
    private var helperParked = false            // helper stopped on purpose after a long idle
    private var artworkURL: URL?
    private var lastSpotifyNotification: Date?  // Spotify desktop announces changes itself
    static let parkHelperAfter: TimeInterval = 600

    init() {
        let d = UserDefaults.standard
        syncEnabled = d.object(forKey: "syncEnabled") as? Bool ?? false
        maxBrightness = d.object(forKey: "maxBrightness") as? Double ?? 80
        pauseBehavior = PauseBehavior(rawValue: d.string(forKey: "pauseBehavior") ?? "") ?? .keepLast
        fadeEnabled = d.object(forKey: "fadeEnabled") as? Bool ?? true
        effect = LightEffect(rawValue: d.string(forKey: "effect") ?? "") ?? .none
        flashOnChange = d.bool(forKey: "flashOnChange")
        calibration = BulbCalibration(offsets: d.array(forKey: "calibration") as? [Double] ?? [])
        clientID = d.string(forKey: "clientID") ?? ""
        bulbIP = d.string(forKey: "bulbIP") ?? ""
        tapoEmail = d.string(forKey: "tapoEmail") ?? ""
        launchAtLogin = SMAppService.mainApp.status == .enabled
        spotify = SpotifyClient(clientID: d.string(forKey: "clientID") ?? "")

        Task { isLoggedIn = await spotify.isLoggedIn }
        listenToBridge()
        observeSystem()

        // Re-send the current colour when the max brightness slider settles.
        brightnessDebounce = $maxBrightness.dropFirst().removeDuplicates()
            .debounce(for: .milliseconds(600), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.applyCurrentColor() }

        if syncEnabled { startSync() }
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
        spotifyStatus = isLoggedIn ? .ok("Connesso (sincronizzazione spenta)") : .off
        lastBulbCommand = nil
    }

    private func connectBulb() async {
        let cfg = TapoConfig(host: bulbIP.trimmingCharacters(in: .whitespaces), username: tapoEmail, password: tapoPassword)
        guard cfg.isComplete else { bulbStatus = .warning("Configura IP, email e password Tapo"); return }
        guard HelperInstaller.isInstalled else { bulbStatus = .warning("Installa le dipendenze Python"); return }
        bulbStatus = .connecting
        do { try await bridge.start(config: cfg) }
        catch { bulbStatus = .error(error.localizedDescription) }
    }

    private func listenToBridge() {
        let stream = bridge.eventStream
        eventsTask = Task { [weak self] in
            for await event in stream { self?.handle(event) }
        }
    }

    private func handle(_ event: BulbEvent) {
        switch event {
        case .ready:
            bulbStatus = .ok("Connessa")
            helperRestarts = 0
            lastBulbCommand = nil
            applyCurrentColor()
        case .applied:
            bulbStatus = .ok("Connessa")
        case .error(let kind, let message):
            lastBulbCommand = nil   // retry the colour on the next change
            switch kind {
            case "auth":
                bulbStatus = .error(message.contains("another TP-Link account")
                    ? "La lampadina è associata a un altro account Tapo"
                    : "Credenziali Tapo rifiutate")
            case "unreachable": bulbStatus = .error("Lampadina non raggiungibile (\(bulbIP))")
            case "unsupported": bulbStatus = .error("Firmware non supportato da python-kasa (vedi README)")
            case "missing_dependency": bulbStatus = .error("python-kasa mancante: reinstalla le dipendenze")
            default:
                if message.localizedCaseInsensitiveContains("unsupported") || message.contains("TPAP") {
                    bulbStatus = .error("Firmware lampadina non supportato da python-kasa")
                } else {
                    bulbStatus = .error("Errore lampadina: \(message)")
                }
            }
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

    private func restartPolling() {
        pollTask?.cancel()
        guard syncEnabled, !systemAsleep else { return }
        pollTask = Task { [weak self] in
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
        guard isLoggedIn else { spotifyStatus = .warning("Accedi a Spotify"); return 3600 }
        do {
            let state = try await spotify.currentlyPlaying()
            guard !Task.isCancelled else { return 3 }
            switch state {
            case .playing(let t):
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
                return playingInterval()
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
        } catch SpotifyAuthError.revoked {
            isLoggedIn = false
            spotifyStatus = .error("Token scaduto: accedi di nuovo")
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
    }

    private func loadArtwork(for t: SpotifyTrack, applyColor: Bool) async {
        guard let url = t.imageURL else {
            artwork = nil
            if applyColor { color = .warmWhite; palette = [.warmWhite]; applyCurrentColor() }
            return
        }
        if url == artworkURL, artwork != nil, let cached = colorCache[url] {
            palette = cached
            color = cached.first
            if applyColor { pendingFlash = flashOnChange; applyCurrentColor() }
            return
        }
        do {
            let data = try await spotify.downloadImage(url)
            guard track?.id == t.id else { return }
            artwork = NSImage(data: data)
            artworkURL = url
            var extracted = colorCache[url]
            if extracted == nil {
                extracted = await Task.detached(priority: .utility) { ColorExtractor.extractPalette(from: data) }.value
            }
            let found = extracted ?? [.warmWhite]
            if colorCache.count > 50 { colorCache.removeAll() }
            colorCache[url] = found
            palette = found
            color = found.first
            if applyColor { pendingFlash = flashOnChange; applyCurrentColor() }
        } catch {
            artwork = nil
        }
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

    /// Screen colour → what the bulb receives: calibrated hue, brightness capped by the slider.
    func bulbHSV(_ c: LightColor) -> [Int]? {
        guard case let .hsv(h, s, v) = c else { return nil }
        let bri = max(1, Int((maxBrightness * (0.6 + 0.4 * v)).rounded()))
        let hue = Int(calibration.bulbHue(for: h).rounded()) % 360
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
            let extra = effect == .cycle ? palette.compactMap(bulbHSV) : []
            let flash = pendingFlash
            pendingFlash = false
            cmd = "hsv:\(hsv):\(effect.rawValue):\(fadeEnabled):\(extra)"
            guard cmd != lastBulbCommand else { return }
            let fx = effect.rawValue, fade = fadeEnabled
            Task { await bridge.setHSV(hue: hsv[0], saturation: hsv[1], brightness: hsv[2], fade: fade,
                                       effect: fx, flash: flash, palette: extra) }
        case .warmWhite:
            let bri = max(1, Int(min(50, maxBrightness).rounded()))
            cmd = "white:\(bri)"
            guard cmd != lastBulbCommand else { return }
            Task { await bridge.setWarmWhite(brightness: bri) }
        }
        lastBulbCommand = cmd
    }

    // MARK: - Live calibration

    /// Shows a calibration anchor on the bulb right away (no fade, no effect).
    func previewCalibration(anchor index: Int) {
        guard syncEnabled, BulbCalibration.anchors.indices.contains(index) else { return }
        let hue = Int(calibration.bulbHue(for: BulbCalibration.anchors[index].hue).rounded()) % 360
        let bri = max(1, Int(maxBrightness.rounded()))
        lastBulbCommand = nil
        Task { await bridge.setHSV(hue: hue, saturation: 100, brightness: bri, fade: false) }
    }

    func endCalibration() { reapply() }

    func resetCalibration() { calibration = .default }

    private func sendOff() {
        guard lastBulbCommand != "off" else { return }
        lastBulbCommand = "off"
        Task { await bridge.turnOff() }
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
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lastSpotifyNotification = Date()
                self?.restartPolling()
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
