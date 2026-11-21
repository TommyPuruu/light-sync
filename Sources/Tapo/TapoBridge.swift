import Foundation

enum BulbEvent: Sendable, Equatable {
    case ready(bulb: String)
    case applied
    /// `bulb` is nil for errors that concern the helper rather than one bulb.
    case error(bulb: String?, kind: String, message: String)
    case exited(code: Int32)
}

struct TapoConfig: Equatable, Sendable {
    var id: String
    var host: String
    var username: String
    var password: String
    var isComplete: Bool { !host.isEmpty && !username.isEmpty && !password.isEmpty }
}

/// A Tapo device found on the local network (no credentials involved).
struct DiscoveredBulb: Identifiable, Equatable, Sendable {
    var id: String { host }
    let host: String
    let model: String
    /// md5 of the owner account announced by TPAP bulbs.
    let ownerHash: String?
}

/// Owns the long-lived Python helper process (JSON lines over pipes).
///
/// The process only exists while sync is on; while idle it sleeps on its stdin,
/// so it costs no CPU. Credentials are written to the pipe, never to argv/env/logs.
actor TapoBridge {
    private var process: Process?
    private var stdin: FileHandle?
    private var config: [TapoConfig]?
    private let events: AsyncStream<BulbEvent>.Continuation
    nonisolated let eventStream: AsyncStream<BulbEvent>

    init() {
        (eventStream, events) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(16))
    }

    var isRunning: Bool { process?.isRunning == true }

    /// Starts the helper if needed and (re)sends the bulb list.
    func start(bulbs: [TapoConfig]) throws {
        if isRunning, config == bulbs { return }
        if !isRunning { try launch() }
        config = bulbs
        send(["cmd": "config", "bulbs": bulbs.map {
            ["id": $0.id, "host": $0.host, "username": $0.username, "password": $0.password]
        }])
    }

    func stop() {
        guard let p = process else { return }
        try? stdin?.close()           // helper exits on EOF and closes the bulb session
        stdin = nil
        process = nil
        config = nil
        let deadline = DispatchTime.now() + 2
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: deadline) { if p.isRunning { p.terminate() } }
    }

    /// `palette` holds extra [h, s, v] colours for the "cycle" effect.
    /// `fadeTime` is the transition length in seconds, `fadeRate` the steps per second.
    func setHSV(hue: Int, saturation: Int, brightness: Int, fade: Bool = true,
                fadeTime: Double = 1, fadeRate: Double = 5,
                effect: String = "none", flash: Bool = false, palette: [[Int]] = [],
                flashLevel: Double = 1, breathePeriod: Double = 12, cycleHold: Double = 12,
                spread: Bool = false) {
        send(["cmd": "hsv", "h": hue, "s": saturation, "v": brightness, "fade": fade,
              "fade_time": fadeTime, "fade_rate": fadeRate, "flash_level": flashLevel,
              "breathe_period": breathePeriod, "cycle_hold": cycleHold, "spread": spread,
              "effect": effect, "flash": flash, "palette": palette])
    }

    func setWarmWhite(brightness: Int) { send(["cmd": "white", "temp": 2700, "v": brightness]) }

    /// With `fade` the bulbs dim down to 1 % before switching off.
    func turnOff(fade: Bool = true, fadeTime: Double = 1, fadeRate: Double = 5) {
        send(["cmd": "off", "fade": fade, "fade_time": fadeTime, "fade_rate": fadeRate])
    }

    /// Lists the bulbs on the local network (a separate short-lived helper run, ~4 s).
    static func discover() async throws -> [DiscoveredBulb] {
        let python = try HelperInstaller.pythonExecutable()
        guard let script = Bundle.main.url(forResource: "tapo_helper", withExtension: "py") else {
            throw HelperInstaller.InstallError.scriptMissing
        }
        let data: Data = try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = python
            p.arguments = ["-I", script.path, "discover", "--timeout", "4"]
            p.environment = ["PYTHONUNBUFFERED": "1", "PATH": "/usr/bin:/bin"]
            p.qualityOfService = .userInitiated
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { @Sendable _ in
                cont.resume(returning: out.fileHandleForReading.readDataToEndOfFile())
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["devices"] as? [[String: Any]] else { return [] }
        return list.compactMap { d in
            guard let host = d["host"] as? String else { return nil }
            return DiscoveredBulb(host: host, model: d["model"] as? String ?? "?", ownerHash: d["owner"] as? String)
        }
    }

    /// ~/Library/Logs/Light Sync/helper.log, restarted at every helper launch (stays small).
    static var logURL: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Light Sync/helper.log")
    }

    private static func logHandle() -> FileHandle? {
        let url = logURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return try? FileHandle(forWritingTo: url)
    }

    // MARK: - Private

    private func launch() throws {
        let python = try HelperInstaller.pythonExecutable()
        guard let script = Bundle.main.url(forResource: "tapo_helper", withExtension: "py") else {
            throw HelperInstaller.InstallError.scriptMissing
        }
        let p = Process()
        p.executableURL = python
        p.arguments = ["-I", script.path, "serve"]   // -I: isolated mode, ignores env/user site
        p.environment = ["PYTHONUNBUFFERED": "1", "PATH": "/usr/bin:/bin"]
        p.qualityOfService = .utility
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = Self.logHandle() ?? FileHandle.nullDevice   // diagnostics, never credentials

        let events = self.events
        let buffer = LineBuffer()
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil; return }
            for line in buffer.append(chunk) {
                if let e = Self.decode(line) { events.yield(e) }
            }
        }
        p.terminationHandler = { proc in
            events.yield(.exited(code: proc.terminationStatus))
        }
        try p.run()
        process = p
        stdin = inPipe.fileHandleForWriting
    }

    private func send(_ obj: [String: Any]) {
        guard isRunning, let stdin,
              var data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        data.append(0x0A)
        do { try stdin.write(contentsOf: data) } catch { events.yield(.exited(code: -1)) }
    }

    private static func decode(_ line: Data) -> BulbEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let event = obj["event"] as? String else { return nil }
        switch event {
        case "ready": return .ready(bulb: obj["bulb"] as? String ?? "")
        case "applied": return .applied
        case "error", "fatal":
            return .error(bulb: obj["bulb"] as? String, kind: obj["kind"] as? String ?? "device",
                          message: obj["message"] as? String ?? "")
        default: return nil
        }
    }
}

/// Splits pipe output into lines; called from the pipe's background queue.
private final class LineBuffer: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()

    func append(_ chunk: Data) -> [Data] {
        lock.lock(); defer { lock.unlock() }
        data.append(chunk)
        var lines: [Data] = []
        while let nl = data.firstIndex(of: 0x0A) {
            lines.append(data[data.startIndex..<nl])
            data.removeSubrange(data.startIndex...nl)
        }
        return lines
    }
}
