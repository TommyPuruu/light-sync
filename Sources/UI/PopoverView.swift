import SwiftUI

struct PopoverView: View {
    @EnvironmentObject private var state: AppState
    enum Page { case main, settings, calibration }
    @State private var page: Page

    init(startPage: Page = .main) { _page = State(initialValue: startPage) }

    static let margin: CGFloat = 14
    static let contentWidth: CGFloat = 330 - 2 * margin
    /// Fits the smallest built-in displays with the menu bar and Dock visible.
    static let settingsHeight: CGFloat = 480

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            switch page {
            case .main:
                NowPlayingCard()
                ControlsCard()
                StatusCard()
            case .settings:
                // The scroll view needs a definite size: with a flexible one, MenuBarExtra laid
                // it out as wide as the window (content shifted left and clipped) and did not
                // grow the window when this page opened. No scroll bar: with a mouse attached
                // it is always visible and would take ~15 pt from the content.
                ScrollView {
                    SettingsView(openCalibration: { page = .calibration })
                        .frame(width: Self.contentWidth)
                }
                .scrollIndicators(.never)
                .frame(width: Self.contentWidth, height: Self.settingsHeight)
            case .calibration:
                CalibrationView(done: { page = .settings })
            }
        }
        .frame(width: Self.contentWidth)
        .padding(Self.margin)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        HStack(spacing: 8) {
            if page != .main {
                IconButton(symbol: "chevron.backward", help: "Indietro") {
                    page = page == .calibration ? .settings : .main
                }
            }
            Text(title).font(.headline)
            Spacer()
            if page == .main {
                IconButton(symbol: "arrow.clockwise", help: "Aggiorna e applica le modifiche") { state.refresh() }
                IconButton(symbol: "gearshape", help: "Impostazioni") { page = .settings }
            }
            IconButton(symbol: "power", help: "Esci da TapoTune") { NSApp.terminate(nil) }
        }
    }

    private var title: String {
        switch page {
        case .main: "TapoTune"
        case .settings: "Impostazioni"
        case .calibration: "Calibrazione colori"
        }
    }
}

// MARK: - Cards

private struct NowPlayingCard: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HStack(spacing: 12) {
            artwork
            VStack(alignment: .leading, spacing: 3) {
                Text(state.track?.title ?? "Nessun brano")
                    .font(.system(size: 13, weight: .semibold)).lineLimit(2)
                Text(state.track?.artist ?? "Avvia la musica su Spotify")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                colorChip
            }
            Spacer(minLength: 0)
        }
        .frame(height: 76)
        .card()
    }

    private var artwork: some View {
        Group {
            if let art = state.artwork {
                Image(nsImage: art).resizable().interpolation(.medium).aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.primary.opacity(0.06)
                    Image(systemName: "music.note").font(.system(size: 24)).foregroundStyle(.tertiary)
                }
            }
        }
        .frame(width: 76, height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.primary.opacity(0.08)))
    }

    private var colorChip: some View {
        HStack(spacing: 5) {
            Image(systemName: state.color == nil ? "lightbulb" : "lightbulb.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(state.color.map { Color(nsColor: $0.nsColor) } ?? Color.secondary)
            Text(colorLabel).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private var colorLabel: String {
        switch state.color {
        case let .hsv(h, s, _)?: "\(Int(h))° · \(Int(s * 100))%"
        case .warmWhite?: "Bianco caldo"
        case nil: "Nessun colore"
        }
    }
}

private struct ControlsCard: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Label("Sincronizzazione", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13))
                Spacer()
                Toggle("", isOn: $state.syncEnabled).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            HStack(spacing: 8) {
                Image(systemName: "sun.min").foregroundStyle(.secondary)
                Slider(value: $state.maxBrightness, in: 1...100)
                Image(systemName: "sun.max").foregroundStyle(.secondary)
                Text("\(Int(state.maxBrightness))%")
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
            }
            .help("Luminosità massima della lampadina")
            Picker("", selection: $state.effect) {
                Label("Fisso", systemImage: "circle.fill").tag(LightEffect.none)
                Label("Respiro", systemImage: "wind").tag(LightEffect.breathe)
                Label("Ciclo", systemImage: "circle.hexagongrid.fill").tag(LightEffect.cycle)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .help("Effetto della luce")
        }
        .card()
    }
}

private struct StatusCard: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            StatusRow(symbol: "music.note", title: "Spotify", status: state.spotifyStatus)
            StatusRow(symbol: "lightbulb", title: "Lampadina", status: state.bulbStatus)
            if !state.isLoggedIn || !state.helperInstalled {
                HStack {
                    if !state.isLoggedIn {
                        Button { state.login() } label: { Label("Accedi a Spotify", systemImage: "person.crop.circle") }
                            .disabled(state.clientID.isEmpty)
                    }
                    if !state.helperInstalled {
                        Button { state.installHelper() } label: {
                            Label(state.isInstallingHelper ? "Installazione…" : "Installa Python", systemImage: "arrow.down.circle")
                        }
                        .disabled(state.isInstallingHelper)
                    }
                }
                .controlSize(.small)
                if state.clientID.isEmpty {
                    Text("Inserisci il Client ID nelle impostazioni.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

struct StatusRow: View {
    let symbol: String
    let title: String
    let status: ConnectionStatus

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).frame(width: 16).foregroundStyle(.secondary)
            Text(title).font(.system(size: 12, weight: .medium))
            Spacer(minLength: 6)
            Text(status.text).font(.system(size: 12)).foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing).lineLimit(2)
            stateIcon
        }
    }

    @ViewBuilder private var stateIcon: some View {
        switch status {
        case .off: Image(systemName: "minus.circle").foregroundStyle(.tertiary)
        case .connecting: Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .error: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }
}

// MARK: - Building blocks

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

extension View {
    /// Subtle grouped background, like the cards in Control Center.
    func card() -> some View {
        padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.06)))
    }
}
