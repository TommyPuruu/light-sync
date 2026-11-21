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

            section("Lampadina Tapo", symbol: "lightbulb") {
                TextField("IP (es. 192.168.1.71)", text: $state.bulbIP).textFieldStyle(.roundedBorder).autocorrectionDisabled()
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
                        Label(state.isInstallingHelper ? "Installazione…" : (state.helperInstalled ? "Reinstalla Python" : "Installa Python"),
                              systemImage: "arrow.down.circle")
                    }
                    .disabled(state.isInstallingHelper)
                }
                .controlSize(.small)
                Label("La password è salvata nel Portachiavi", systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(.secondary)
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
                            Slider(value: $state.fadeDuration, in: 0.2...5, step: 0.1)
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
                        Text("Più morbida = più passaggi intermedi al secondo.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle("Lampo al cambio brano", isOn: $state.flashOnChange)
                Picker("Effetto", selection: $state.effect) {
                    ForEach(LightEffect.allCases) { Text($0.label).tag($0) }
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

    private func section(_ title: String, symbol: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
        .card()
    }
}
