import SwiftUI

private func seconds(_ v: Double) -> String {
    "\(v.formatted(.number.precision(.fractionLength(0...1)))) s"
}

extension LightEffect {
    var shortLabel: String {
        switch self {
        case .none: "Fisso"
        case .breathe: "Respiro"
        case .cycle: "Ciclo"
        }
    }
    var symbol: String {
        switch self {
        case .none: "circle.fill"
        case .breathe: "wind"
        case .cycle: "circle.hexagongrid.fill"
        }
    }
}

// MARK: - Altro

struct MorePage: View {
    @EnvironmentObject private var state: AppState
    let back: () -> Void
    let open: (Page) -> Void

    var body: some View {
        PageLayout(title: "Altro", back: back) {
            Card {
                LinkRow(symbol: "lightbulb.2", title: "Lampadine", value: bulbs) { open(.bulbs) }
                Separator()
                LinkRow(symbol: "wand.and.rays", title: "Effetti", value: state.effect.shortLabel) { open(.effects) }
                Separator()
                LinkRow(symbol: "timer", title: "Transizione",
                        value: state.fadeEnabled ? seconds(state.fadeDuration) : "No") { open(.transition) }
                Separator()
                LinkRow(symbol: "paintpalette", title: "Calibrazione") { open(.calibration) }
            }
            Card {
                LinkRow(symbol: "person.crop.circle", title: "Account",
                        value: state.isLoggedIn ? "" : "Da collegare") { open(.account) }
                Separator()
                LinkRow(symbol: "gearshape", title: "Generale") { open(.general) }
            }
        } footer: {
            CapsuleButton(symbol: "power", title: "Esci da Light Sync") { NSApp.terminate(nil) }
        }
    }

    private var bulbs: String {
        state.bulbs.isEmpty ? "Nessuna" : "\(state.enabledBulbCount) di \(state.bulbs.count)"
    }
}

// MARK: - Effetti

struct EffectsPage: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    let back: () -> Void

    var body: some View {
        PageLayout(title: "Effetti", back: back) {
            HStack(alignment: .top) {
                ForEach(LightEffect.allCases) { effect in
                    let isOn = state.effect == effect
                    VStack(spacing: 4) {
                        RoundButton(symbol: effect.symbol, label: effect.shortLabel, size: 40, isOn: isOn) {
                            state.effect = effect
                        }
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        Text(effect.shortLabel).font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isOn ? theme.text : theme.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            switch state.effect {
            case .none: EmptyView()
            case .breathe:
                Card { SliderRow(title: "Un respiro ogni", display: seconds(state.breathePeriod),
                                 value: $state.breathePeriod, range: 3...30) }
            case .cycle:
                Card { SliderRow(title: "Cambia colore ogni", display: seconds(state.cycleHold),
                                 value: $state.cycleHold, range: 2...60) }
            }
            Card {
                Row(title: "Lampo al cambio brano") { Switch(label: "Lampo al cambio brano", isOn: $state.flashOnChange) }
                if state.flashOnChange {
                    Separator()
                    SliderRow(title: "Intensità", display: "\(Int((state.flashIntensity * 100).rounded()))%",
                              value: $state.flashIntensity, range: 0.1...1, step: 0.05)
                }
            }
        }
    }
}

// MARK: - Transizione

struct TransitionPage: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    let back: () -> Void

    var body: some View {
        PageLayout(title: "Transizione", back: back) {
            Card {
                Row(title: "Cambio morbido", detail: "Sfuma da un colore all'altro") {
                    Switch(label: "Cambio morbido", isOn: $state.fadeEnabled)
                }
            }
            if state.fadeEnabled {
                Card {
                    SliderRow(title: "Durata", display: seconds(state.fadeDuration),
                              value: $state.fadeDuration, range: 0.2...5, step: 0.1)
                }
                Caption("Morbidezza")
                Segments(options: FadeSmoothness.allCases.map { ($0, $0.label) }, selection: $state.fadeSmoothness)
                preview.help("Ogni fascia è un passaggio intermedio inviato alla lampadina")
            }
        }
    }

    /// The real steps the bulb goes through, from one colour to another.
    private var preview: some View {
        let steps = max(1, Int((state.fadeDuration * state.fadeSmoothness.stepsPerSecond).rounded()))
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Canvas { context, size in
            let from = (r: 1.0, g: 0.45, b: 0.32), to = (r: 0.25, g: 0.5, b: 1.0)
            for i in 0...steps {
                let x = Double(i) / Double(steps), t = x * x * (3 - 2 * x)
                let w = size.width / Double(steps + 1)
                context.fill(Path(CGRect(x: Double(i) * w, y: 0, width: w + 0.5, height: size.height)),
                             with: .color(Color(red: from.r + (to.r - from.r) * t, green: from.g + (to.g - from.g) * t,
                                                blue: from.b + (to.b - from.b) * t)))
            }
        }
        .frame(height: 26)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8))
        .accessibilityHidden(true)
    }
}

// MARK: - Lampadine

struct BulbsPage: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    let back: () -> Void
    let open: (Page) -> Void

    var body: some View {
        PageLayout(title: "Lampadine", back: back) {
            // A scroll view has no height of its own, so it is used only for long lists.
            if state.bulbs.count + state.discovered.count > 8 {
                ScrollView(.vertical, showsIndicators: false) { VStack(spacing: 8) { lists }.frame(width: PopoverView.contentWidth) }
                    .frame(width: PopoverView.contentWidth, height: 340)
            } else {
                lists
            }
        } footer: {
            HStack(spacing: 8) {
                CapsuleButton(symbol: "magnifyingglass", title: state.isDiscovering ? "Cerco…" : "Cerca") { state.discoverBulbs() }
                    .disabled(state.isDiscovering || !state.helperInstalled)
                    .help(state.helperInstalled ? "Trova le lampadine Tapo nella rete locale" : "Installa prima i componenti Python")
                CapsuleButton(symbol: "plus", title: "Aggiungi") {
                    state.addBulb()
                    if let id = state.bulbs.last?.id { open(.bulb(id)) }
                }
            }
        }
    }

    @ViewBuilder private var lists: some View {
            if state.bulbs.isEmpty {
                Caption("Nessuna lampadina. Cercale nella rete di casa o aggiungine una con il suo IP.")
            } else {
                Card {
                    ForEach($state.bulbs) { $bulb in
                        row($bulb)
                        if bulb.id != state.bulbs.last?.id { Separator() }
                    }
                }
            }
            if state.bulbs.count > 1 {
                Card {
                    Row(title: "Colori diversi", detail: "Uno per ogni lampadina") {
                        Switch(label: "Colori diversi", isOn: $state.spreadColors)
                    }
                }
            }
            if !state.discovered.isEmpty {
                Caption("Trovate in rete")
                Card {
                    ForEach(state.discovered) { found in
                        foundRow(found)
                        if found.id != state.discovered.last?.id { Separator() }
                    }
                }
            }
    }

    private func row(_ bulb: Binding<BulbEntry>) -> some View {
        let b = bulb.wrappedValue
        return HStack(spacing: 8) {
            Button {
                bulb.wrappedValue.enabled.toggle()
                state.reconnectBulb()
            } label: {
                Image(systemName: b.enabled ? "lightbulb.fill" : "lightbulb").font(.system(size: 11))
                    .foregroundStyle(b.enabled ? theme.onInk : theme.text)
                    .frame(width: 25, height: 25)
                    .background(Circle().fill(b.enabled ? theme.on : theme.track))
            }
            .buttonStyle(PressStyle())
            .help(b.enabled ? "Clic per escluderla" : "Clic per usarla")
            .accessibilityRepresentation { Toggle("Usa \(b.name)", isOn: bulb.enabled) }
            Button { open(.bulb(b.id)) } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(b.name.isEmpty ? "Senza nome" : b.name).font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.text)
                        Text(subtitle(b)).font(.system(size: 10)).foregroundStyle(theme.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    if let problem = problem(b) { StatusIcon(status: problem) }
                    Chevron()
                }
                .frame(height: 37)
            }
            .buttonStyle(PressStyle())
        }
        .padding(.leading, 8).padding(.trailing, 10)
    }

    private func problem(_ b: BulbEntry) -> ConnectionStatus? {
        guard b.enabled, let s = state.bulbStates[b.id] else { return nil }
        switch s { case .error, .warning: return s; default: return nil }
    }

    private func subtitle(_ b: BulbEntry) -> String {
        guard b.enabled else { return "Esclusa" }
        guard !b.host.isEmpty else { return "Manca l'indirizzo IP" }
        guard state.syncEnabled, let s = state.bulbStates[b.id], s != .off else { return b.host }
        return s.text
    }

    private func foundRow(_ found: DiscoveredBulb) -> some View {
        let added = state.bulbs.contains { $0.host == found.host }
        let owner: String? = state.isOwnedByMainAccount(found).map { $0 ? "Del tuo account" : "Di un altro account" }
        return Row(symbol: "lightbulb", title: found.host, detail: [found.model, owner].compactMap { $0 }.joined(separator: " · ")) {
            if added {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).help("Già aggiunta")
            } else {
                Button { state.addBulb(host: found.host, model: found.model); state.reconnectBulb() } label: {
                    Image(systemName: "plus.circle").font(.system(size: 15)).foregroundStyle(theme.text)
                }
                .buttonStyle(PressStyle())
                .help("Aggiungi \(found.host)")
                .accessibilityLabel("Aggiungi \(found.host)")
            }
        }
    }
}

/// Name, address and (optionally) its own Tapo account for one bulb.
struct BulbPage: View {
    @EnvironmentObject private var state: AppState
    let id: String
    let back: () -> Void
    @State private var password = ""

    var body: some View {
        // Looked up by id: the row may already be gone while this page animates out.
        if let i = state.bulbs.firstIndex(where: { $0.id == id }) {
            let bulb = Binding(get: { state.bulbs.first { $0.id == id } ?? state.bulbs[i] },
                               set: { new in if let k = state.bulbs.firstIndex(where: { $0.id == id }) { state.bulbs[k] = new } })
            PageLayout(title: bulb.wrappedValue.name.isEmpty ? "Lampadina" : bulb.wrappedValue.name, back: back) {
                if let text = problem { Card { Row(symbol: "exclamationmark.triangle.fill", title: "Non connessa", detail: text) { EmptyView() } } }
                Card {
                    FieldRow(title: "Nome", prompt: "Scrivania", text: bulb.name)
                    Separator()
                    FieldRow(title: "IP", prompt: "192.168.1.50", text: bulb.host)
                }
                Card {
                    Row(title: "Altro account Tapo") { Switch(label: "Altro account Tapo", isOn: bulb.ownAccount) }
                    if bulb.wrappedValue.ownAccount {
                        Separator()
                        FieldRow(title: "Email", prompt: "tuamail@mail.com", text: bulb.email)
                        Separator()
                        FieldRow(title: "Password", prompt: "Password Tapo", text: $password, secure: true)
                    }
                }
            } footer: {
                HStack(spacing: 8) {
                    CapsuleButton(symbol: "trash", title: "Rimuovi") { back(); state.removeBulb(id) }
                    CapsuleButton(symbol: "checkmark", title: "Connetti") {
                        if bulb.wrappedValue.ownAccount, password != savedPassword { state.setBulbPassword(password, for: id) }
                        state.reconnectBulb()
                        back()
                    }
                }
            }
            .onAppear { password = state.bulbPassword(id).isEmpty ? "" : savedPassword }
        }
    }

    private var problem: String? {
        switch state.bulbStates[id] {
        case .error(let m)?, .warning(let m)?: m
        default: nil
        }
    }
}

/// Stands in for a stored password: the secret itself is never loaded into the UI.
private let savedPassword = String(repeating: "•", count: 8)

// MARK: - Account

struct AccountPage: View {
    @EnvironmentObject private var state: AppState
    let back: () -> Void
    let open: (Page) -> Void

    var body: some View {
        PageLayout(title: "Account", back: back) {
            Card {
                LinkRow(symbol: "music.note", title: "Spotify", detail: state.isLoggedIn ? "Collegato" : "Da collegare") { open(.spotify) }
                Separator()
                LinkRow(symbol: "lightbulb", title: "Tapo",
                        detail: state.tapoEmail.isEmpty ? "Da collegare" : state.tapoEmail) { open(.tapo) }
            }
            Card {
                Row(title: "Python") {
                    Button { state.installHelper() } label: {
                        Text(state.isInstallingHelper ? "Installo…" : state.helperInstalled ? "Reinstalla" : "Installa")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8).frame(height: 20)
                            .glass(Capsule())
                    }
                    .buttonStyle(PressStyle())
                    .disabled(state.isInstallingHelper)
                }
            }
            Caption("Componenti che parlano con le lampadine.")
        }
    }
}

struct SpotifyPage: View {
    @EnvironmentObject private var state: AppState
    let back: () -> Void

    var body: some View {
        PageLayout(title: "Spotify", back: back) {
            if case .error(let m) = state.spotifyStatus {
                Card { Row(symbol: "exclamationmark.triangle.fill", title: "Problema", detail: m) { EmptyView() } }
            }
            Card { FieldRow(title: "Client ID", prompt: "Dalla dashboard", text: $state.clientID) }
            Caption("Nella dashboard usa questo Redirect URI:")
            Card {
                Row(title: SpotifyAuth.redirectURI) {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(SpotifyAuth.redirectURI, forType: .string)
                    } label: { Image(systemName: "doc.on.doc").font(.system(size: 12)) }
                    .buttonStyle(PressStyle()).help("Copia").accessibilityLabel("Copia il Redirect URI")
                }
            }
        } footer: {
            if state.isLoggedIn {
                CapsuleButton(symbol: "rectangle.portrait.and.arrow.right", title: "Scollega Spotify") { state.logout() }
            } else {
                CapsuleButton(symbol: "person.crop.circle", title: "Accedi a Spotify") { state.login() }
                    .disabled(state.clientID.isEmpty)
            }
        }
    }
}

struct TapoPage: View {
    @EnvironmentObject private var state: AppState
    let back: () -> Void
    @State private var password = ""

    var body: some View {
        PageLayout(title: "Tapo", back: back) {
            Card {
                FieldRow(title: "Email", prompt: "tuamail@mail.com", text: $state.tapoEmail)
                Separator()
                FieldRow(title: "Password", prompt: "Password Tapo", text: $password, secure: true)
            }
            Caption("La password è salvata nel Portachiavi.")
        } footer: {
            CapsuleButton(symbol: "checkmark", title: "Salva e connetti") {
                if password != savedPassword { state.tapoPassword = password }
                state.reconnectBulb()
                back()
            }
        }
        .onAppear { password = state.tapoPassword.isEmpty ? "" : savedPassword }
    }
}

// MARK: - Generale

struct GeneralPage: View {
    @EnvironmentObject private var state: AppState
    let back: () -> Void

    var body: some View {
        PageLayout(title: "Generale", back: back) {
            Card {
                Row(title: "Sfondo colorato", detail: "Segue la copertina") {
                    Switch(label: "Sfondo colorato", isOn: $state.coloredBackground)
                }
                Separator()
                Row(title: "Avvia al login") { Switch(label: "Avvia al login", isOn: $state.launchAtLogin) }
            }
            Caption("Quando la musica è in pausa")
            Card {
                ForEach(PauseBehavior.allCases) { option in
                    let isOn = state.pauseBehavior == option
                    Button { state.pauseBehavior = option } label: {
                        Row(title: option.label) {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).opacity(isOn ? 1 : 0)
                        }
                    }
                    .buttonStyle(PressStyle(radius: 12))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    if option != PauseBehavior.allCases.last { Separator() }
                }
            }
        }
    }
}
