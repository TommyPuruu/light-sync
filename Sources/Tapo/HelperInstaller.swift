import Foundation

/// Creates the Python venv for the helper in Application Support (once).
enum HelperInstaller {
    enum InstallError: LocalizedError {
        case noPython, scriptMissing, notInstalled, failed(String)
        var errorDescription: String? {
            switch self {
            case .noPython: "Python 3 non trovato. Installa gli strumenti da riga di comando (xcode-select --install) o Python da Homebrew."
            case .scriptMissing: "Script helper mancante nel bundle dell'app."
            case .notInstalled: "Dipendenze Python non installate."
            case .failed(let m): "Installazione fallita: \(m)"
            }
        }
    }

    static var venvURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TapoTune/venv", isDirectory: true)
    }

    static var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: venvURL.appendingPathComponent("bin/python3").path)
            && FileManager.default.fileExists(atPath: venvURL.appendingPathComponent(".tapotune-ok").path)
    }

    static func pythonExecutable() throws -> URL {
        guard isInstalled else { throw InstallError.notInstalled }
        return venvURL.appendingPathComponent("bin/python3")
    }

    /// Newest interpreter first: python-kasa >= 0.10 needs Python 3.11+, macOS ships 3.9 (-> 0.7.x).
    static func basePython() -> URL? {
        let candidates = ["3.14", "3.13", "3.12", "3.11"].flatMap {
            ["/opt/homebrew/bin/python\($0)", "/usr/local/bin/python\($0)",
             "/Library/Frameworks/Python.framework/Versions/\($0)/bin/python\($0)"]
        } + ["/usr/bin/python3"]
        return candidates.lazy.map(URL.init(fileURLWithPath:))
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// venv + pip install -r requirements.txt. Runs off the main thread; takes ~30 s the first time.
    static func install() async throws {
        guard let python = basePython() else { throw InstallError.noPython }
        guard let req = Bundle.main.url(forResource: "requirements", withExtension: "txt") else {
            throw InstallError.scriptMissing
        }
        let venv = venvURL
        try? FileManager.default.removeItem(at: venv)
        try FileManager.default.createDirectory(at: venv.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await run(python, ["-m", "venv", venv.path])
        let pip = venv.appendingPathComponent("bin/python3")
        try await run(pip, ["-m", "pip", "install", "--quiet", "--disable-pip-version-check", "--upgrade", "pip"])
        try await run(pip, ["-m", "pip", "install", "--quiet", "--disable-pip-version-check", "-r", req.path])
        FileManager.default.createFile(atPath: venv.appendingPathComponent(".tapotune-ok").path, contents: nil)
    }

    private static func run(_ exe: URL, _ args: [String]) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let p = Process()
            p.executableURL = exe
            p.arguments = args
            let err = Pipe()
            p.standardError = err
            p.standardOutput = FileHandle.nullDevice
            p.terminationHandler = { proc in
                if proc.terminationStatus == 0 { cont.resume() }
                else {
                    let msg = String(data: err.fileHandleForReading.availableData, encoding: .utf8) ?? ""
                    cont.resume(throwing: InstallError.failed(msg.split(separator: "\n").last.map(String.init) ?? "codice \(proc.terminationStatus)"))
                }
            }
            do { try p.run() } catch { cont.resume(throwing: InstallError.failed(error.localizedDescription)) }
        }
    }
}
