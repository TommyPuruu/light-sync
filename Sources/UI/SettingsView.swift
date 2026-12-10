import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    var openCalibration: () -> Void = {}
    @State private var password = ""
    private static let placeholder = String(repeating: "•", count: 8)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            section("Spotify", symbol: "music.note") {
                TextField("Client ID", text: $state.clientID).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                Text("Redirect URI: \(SpotifyAuth.redirectURI)")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    if state.isLoggedIn {
                        Label("Connesso", systemImage: "checkmark.circle.fill")
                            .font(.callout).foregroundStyle(.green)
                        Spacer()
                        Button("Esci") { state.logout() }
                    } else {
                        Button { state.login() } label: { Label("Accedi a Spotify", systemImage: "person.crop.circle") }
                            .disabled(state.clientID.isEmpty)
                    }
                }
                .controlSize(.small)
            }

            section("Account Tapo", symbol: "person.crop.circle") {
                TextField("Email account Tapo", text: $state.tapoEmail).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                SecureField("Password Tapo", text: $password).textFieldStyle(.roundedBorder)
                HStack {
                    Button {
                        if password != Self.placeholder { state.tapoPassword = password }
                        state.reconnectBulb()
                    } label: { Label("Salva e connetti", systemImage: "link") }
                    .keyboardShortcut(.defaultAction)
                    Spacer()
                    Button { state.installHelper() } label: {
                        // Short label: this row sets the minimum width of the whole panel.
                        Label(state.isInstallingHelper ? "Installo…" : "Python",
                              systemImage: state.helperInstalled ? "arrow.clockwise.circle" : "arrow.down.circle")
                    }
                    .help(state.helperInstalled ? "Reinstalla le dipendenze Python" : "Installa le dipendenze Python")
                    .disabled(state.isInstallingHelper)
                }
                .controlSize(.small)
                Label("La password è salvata nel Portachiavi", systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(.secondary)
            }

            section("Lampadine", symbol: "lightbulb.2") {
                if state.bulbs.isEmpty {
                    Text("Nessuna lampadina. Cercale in rete o aggiungine una con il suo IP.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach($state.bulbs) { $bulb in
                    BulbRow(bulb: $bulb)
                    if bulb.id != state.bulbs.last?.id { Divider() }
                }
                HStack {
                    Button { state.discoverBulbs() } label: {
                        Label(state.isDiscovering ? "Ricerca…" : "Cerca in rete",
                              systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .disabled(state.isDiscovering || !state.helperInstalled)
                    .help(state.helperInstalled ? "Trova le lampadine Tapo nella rete locale"
                                                : "Installa prima le dipendenze Python")
                    Spacer()
                    Button { state.addBulb() } label: { Label("Aggiungi", systemImage: "plus") }
                }
                .controlSize(.small)
                if !state.discovered.isEmpty { discoveredList }
                Text("Spunta le lampadine da usare: si accendono tutte insieme con il colore della copertina.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            section("Effetti", symbol: "sparkles") {
                Toggle("Transizione morbida tra i colori", isOn: $state.fadeEnabled)
                if state.fadeEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label("Durata cambio colore", systemImage: "timer")
                            Spacer()
                            Text("\(state.fadeDuration.formatted(.number.precision(.fractionLength(1)))) s")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        HStack(spacing: 6) {
                            Image(systemName: "hare").foregroundStyle(.secondary).help("Veloce")
                            Slider(value: stepped($state.fadeDuration, 0.1), in: 0.2...5)
                            Image(systemName: "tortoise").foregroundStyle(.secondary).help("Lento")
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Morbidezza", systemImage: "wand.and.rays").font(.callout)
                        Picker("Morbidezza", selection: $state.fadeSmoothness) {
                            ForEach(FadeSmoothness.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        // Live NSSegmentedControl does not shrink below its labels' width:
                        // short labels + small size keep it well inside the 282 pt column.
                        .controlSize(.small)
                        .fixedSize()
                        Text("Più morbida = più passaggi intermedi al secondo.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if state.bulbs.count > 1 {
                    Toggle("Colori diversi per ogni lampadina", isOn: $state.spreadColors)
                        .help("Ogni lampadina prende un colore diverso della copertina")
                }
                Toggle("Lampo al cambio brano", isOn: $state.flashOnChange)
                if state.flashOnChange {
                    tuning("Intensità lampo", symbol: "bolt.fill",
                           value: "\(Int((state.flashIntensity * 100).rounded()))%",
                           low: "sun.min", high: "sun.max") {
                        Slider(value: stepped($state.flashIntensity, 0.05), in: 0.1...1)
                    }
                }
                Picker("Effetto", selection: $state.effect) {
                    ForEach(LightEffect.allCases) { Text($0.label).tag($0) }
                }
                if state.effect == .breathe {
                    tuning("Velocità respiro", symbol: "wind",
                           value: "un respiro ogni \(Int(state.breathePeriod.rounded())) s",
                           low: "hare", high: "tortoise") {
                        Slider(value: stepped($state.breathePeriod, 1), in: 3...30)
                    }
                }
                if state.effect == .cycle {
                    tuning("Velocità ciclo colori", symbol: "arrow.triangle.2.circlepath",
                           value: "cambia ogni \(Int(state.cycleHold.rounded())) s",
                           low: "hare", high: "tortoise") {
                        Slider(value: stepped($state.cycleHold, 1), in: 2...60)
                    }
                }
                Button(action: openCalibration) { Label("Calibra colori…", systemImage: "slider.horizontal.3") }
                    .controlSize(.small)
            }

            section("Comportamento", symbol: "gearshape") {
                Picker("In pausa", selection: $state.pauseBehavior) {
                    ForEach(PauseBehavior.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Avvia al login", isOn: $state.launchAtLogin)
            }
        }
        .onAppear {
            // Never load the secret into the UI: show a fixed placeholder if one is stored.
            password = state.tapoPassword.isEmpty ? "" : Self.placeholder
        }
    }

    /// Bulbs found by "Cerca in rete", with who owns them and a button to add them.
    private var discoveredList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Trovate in rete").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(state.discovered) { found in
                HStack(spacing: 6) {
                    Image(systemName: "lightbulb").foregroundStyle(.secondary).frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(found.host).font(.callout.monospacedDigit())
                        Text(ownerText(found)).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if state.bulbs.contains(where: { $0.host == found.host }) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("Già aggiunta")
                    } else {
                        Button { state.addBulb(host: found.host, model: found.model) } label: {
                            Image(systemName: "plus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Aggiungi \(found.host)")
                    }
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
    }

    private func ownerText(_ found: DiscoveredBulb) -> String {
        switch state.isOwnedByMainAccount(found) {
        case true?: "\(found.model) · del tuo account"
        case false?: "\(found.model) · di un altro account"
        case nil: found.model
        }
    }

    /// Rounds slider values without `Slider(step:)`, whose tick marks make the slider
    /// wider than the popover (the panel then grew and clipped its sides).
    private func stepped(_ value: Binding<Double>, _ step: Double) -> Binding<Double> {
        Binding(get: { value.wrappedValue },
                set: { new in
                    let r = (new / step).rounded() * step
                    if abs(r - value.wrappedValue) > step / 2 { value.wrappedValue = r }
                })
    }

    /// A labelled slider row: title and current value on top, SF Symbols at both ends.
    private func tuning(_ title: String, symbol: String, value: String, low: String, high: String,
                        @ViewBuilder slider: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Text(value).monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.callout)
            HStack(spacing: 6) {
                Image(systemName: low).foregroundStyle(.secondary)
                slider()
                Image(systemName: high).foregroundStyle(.secondary)
            }
        }
    }

    private func section(_ title: String, symbol: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
        .card()
    }
}

/// One bulb in the list: checkbox to use it, name/IP, live status, details on demand.
private struct BulbRow: View {
    @EnvironmentObject private var state: AppState
    @Binding var bulb: BulbEntry
    @State private var expanded = false
    @State private var password = ""
    private static let placeholder = String(repeating: "•", count: 8)

    private var status: ConnectionStatus { state.bulbStates[bulb.id] ?? .off }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Toggle("", isOn: $bulb.enabled).labelsHidden().toggleStyle(.checkbox)
                    .help(bulb.enabled ? "Usata: togli la spunta per escluderla" : "Esclusa: spunta per usarla")
                VStack(alignment: .leading, spacing: 1) {
                    Text(bulb.name.isEmpty ? "Senza nome" : bulb.name).font(.callout).lineLimit(1)
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                StatusIcon(status: bulb.enabled ? status : .off).help(status.text)
                Button { expanded.toggle() } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(.borderless)
                .help(expanded ? "Chiudi" : "Modifica")
            }
            if expanded { details }
        }
        .onChange(of: bulb.enabled) { _ in state.reconnectBulb() }
        .onAppear { password = state.bulbPassword(bulb.id).isEmpty ? "" : Self.placeholder }
    }

    private var subtitle: String {
        let ip = bulb.host.isEmpty ? "IP mancante" : bulb.host
        guard bulb.enabled else { return "\(ip) · esclusa" }
        switch status {
        case .error(let m), .warning(let m): return "\(ip) · \(m)"
        default: return ip
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Nome", text: $bulb.name).textFieldStyle(.roundedBorder)
            TextField("IP (es. 192.168.1.50)", text: $bulb.host).textFieldStyle(.roundedBorder).autocorrectionDisabled()
            Toggle("Usa un altro account Tapo", isOn: $bulb.ownAccount)
                .help("Per lampadine registrate su un account diverso da quello principale")
            if bulb.ownAccount {
                TextField("Email di quell'account", text: $bulb.email).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                SecureField("Password di quell'account", text: $password).textFieldStyle(.roundedBorder)
            }
            HStack {
                Button(role: .destructive) { state.removeBulb(bulb.id) } label: {
                    Label("Rimuovi", systemImage: "trash")
                }
                Spacer()
                Button {
                    if bulb.ownAccount, password != Self.placeholder { state.setBulbPassword(password, for: bulb.id) }
                    state.reconnectBulb()
                    expanded = false
                } label: { Label("Salva e connetti", systemImage: "link") }
            }
            .controlSize(.small)
        }
        .padding(.leading, 24)
    }
}
