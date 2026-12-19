import SwiftUI

enum Page: Hashable {
    case home, effects, more, bulbs, bulb(String), transition, calibration, account, spotify, tapo, general
}

/// The menu bar popover: one fixed size for every page, so it never resizes or clips.
struct PopoverView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.colorScheme) private var systemScheme
    @State private var path: [Page]

    init(path: [Page] = []) { _path = State(initialValue: path) }

    static let size = CGSize(width: 280, height: 432)
    static let margin: CGFloat = 16
    static let contentWidth = size.width - 2 * margin

    var body: some View {
        let theme = Theme(colored: state.coloredBackground, palette: state.palette)
        content
            .frame(width: Self.size.width, height: Self.size.height)
            .background {
                if theme.colored {
                    LinearGradient(colors: theme.gradient, startPoint: .topLeading, endPoint: .bottomTrailing)
                        .ignoresSafeArea()
                }
            }
            .background {
                // ⌘R: check Spotify now and re-send the colour.
                Button("Aggiorna") { state.refresh() }.keyboardShortcut("r").opacity(0).accessibilityHidden(true)
            }
            .environment(\.theme, theme)
            .environment(\.colorScheme, theme.colored ? .dark : systemScheme)
            .tint(theme.colored ? .white : .accentColor)
            .animation(.easeInOut(duration: 0.18), value: path)
    }

    @ViewBuilder private var content: some View {
        let open: (Page) -> Void = { path.append($0) }
        let back: () -> Void = { if !path.isEmpty { path.removeLast() } }
        switch path.last ?? .home {
        case .home: HomePage(open: open)
        case .effects: EffectsPage(back: back)
        case .more: MorePage(back: back, open: open)
        case .bulbs: BulbsPage(back: back, open: open)
        case .bulb(let id): BulbPage(id: id, back: back).id(id)
        case .transition: TransitionPage(back: back)
        case .calibration: CalibrationPage(back: back)
        case .account: AccountPage(back: back, open: open)
        case .spotify: SpotifyPage(back: back)
        case .tapo: TapoPage(back: back)
        case .general: GeneralPage(back: back)
        }
    }
}

/// Page with a back button, scrolling content and optional buttons pinned at the bottom.
struct PageLayout<Content: View, Footer: View>: View {
    @Environment(\.theme) private var theme
    let title: String
    let back: () -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.text)
                    .lineLimit(1).padding(.horizontal, 38).accessibilityAddTraits(.isHeader)
                HStack {
                    RoundButton(symbol: "chevron.left", label: "Indietro", size: 30, action: back)
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                }
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) { content }.frame(width: PopoverView.contentWidth)
            }
            .frame(width: PopoverView.contentWidth)
            .frame(maxHeight: .infinity)
            footer
        }
        .padding(PopoverView.margin)
    }
}

extension PageLayout where Footer == EmptyView {
    init(title: String, back: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.init(title: title, back: back, content: content, footer: { EmptyView() })
    }
}

// MARK: - Home

struct HomePage: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    let open: (Page) -> Void

    var body: some View {
        let notice = Notice(state)
        VStack(spacing: 0) {
            // The notice takes its room from the cover: the popover keeps its size.
            artwork(side: notice == nil ? 188 : 132).padding(.top, 22)
            Text(state.track?.title ?? "Nessun brano")
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.text)
                .padding(.top, 16)
            Text(state.track?.artist ?? "Avvia la musica su Spotify")
                .font(.system(size: 13)).foregroundStyle(theme.secondary)
                .padding(.top, 1)
            ColorPill().padding(.top, 9)
            HStack(spacing: 10) {
                Image(systemName: "sun.min.fill").accessibilityHidden(true)
                BarSlider(label: "Luminosità", value: $state.maxBrightness, range: 1...100)
                Text("\(Int(state.maxBrightness.rounded()))%").monospacedDigit().frame(width: 34, alignment: .trailing)
            }
            .font(.system(size: 12)).foregroundStyle(theme.secondary)
            .padding(.horizontal, 8).padding(.top, 10)
            .help("Luminosità delle lampadine, come nell'app Tapo")
            Spacer(minLength: 0)
            if let notice { NoticeView(notice: notice) { open(notice.page) } }
            Spacer(minLength: 0)
            HStack(spacing: 18) {
                RoundButton(symbol: "wand.and.rays", label: "Effetti") { open(.effects) }
                RoundButton(symbol: state.syncEnabled ? "lightbulb.fill" : "lightbulb",
                            label: state.syncEnabled ? "Spegni la sincronizzazione" : "Accendi la sincronizzazione",
                            size: 52, isOn: state.syncEnabled) { state.syncEnabled.toggle() }
                RoundButton(symbol: "ellipsis", label: "Altro") { open(.more) }
            }
            .padding(.bottom, 20)
        }
        .lineLimit(1)
        .padding(.horizontal, PopoverView.margin)
    }

    private func artwork(side: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack {
            if let art = state.artwork {
                Image(nsImage: art).resizable().interpolation(.medium).aspectRatio(contentMode: .fill)
            } else {
                theme.surface
                Image(systemName: "music.note").font(.system(size: 44)).foregroundStyle(theme.secondary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(state.artwork == nil ? 0 : theme.colored ? 0.35 : 0.22), radius: 14, y: 7)
        .accessibilityHidden(true)
    }
}

/// Colour on the bulb: HEX, copied with a click. RGB and the bulb's values are in the tooltip.
private struct ColorPill: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    @State private var copied = false

    var body: some View {
        if let color = state.color, let rgb = Self.rgb(color) {
            let hex = String(format: "#%02X%02X%02X", rgb.r, rgb.g, rgb.b)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(hex, forType: .string)
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.2)); copied = false }
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(Color(nsColor: color.nsColor)).frame(width: 10, height: 10)
                        .overlay(Circle().strokeBorder(theme.text.opacity(0.5), lineWidth: 0.8))
                    Text(copied ? "Copiato" : hex).font(.system(size: 11, weight: .medium).monospaced())
                        .foregroundStyle(theme.text)
                }
                .padding(.horizontal, 9).frame(height: 22)
                .glass(Capsule())
            }
            .buttonStyle(PressStyle())
            .help("RGB \(rgb.r) · \(rgb.g) · \(rgb.b)\nLampadina: \(bulbText(color))\nClic per copiare il codice HEX")
            .accessibilityLabel("Colore \(hex), copia")
        } else {
            Color.clear.frame(height: 22)
        }
    }

    private static func rgb(_ color: LightColor) -> (r: Int, g: Int, b: Int)? {
        guard let c = color.nsColor.usingColorSpace(.sRGB) else { return nil }
        return (Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                Int((c.blueComponent * 255).rounded()))
    }

    private func bulbText(_ color: LightColor) -> String {
        if let v = state.bulbHSV(color) { return "H \(v[0])° · S \(v[1])% · L \(v[2])%" }
        return "bianco caldo 2700 K · \(Int(min(50, state.maxBrightness)))%"
    }
}

/// The one problem worth showing, with the page that fixes it. Nothing when all is well.
@MainActor
struct Notice {
    let text: String
    let page: Page

    init?(_ state: AppState) {
        if !state.isLoggedIn { self.init("Accedi a Spotify", .spotify); return }
        if state.isInstallingHelper { self.init("Installazione dei componenti Python…", .account); return }
        if !state.helperInstalled { self.init("Installa i componenti Python", .account); return }
        guard state.syncEnabled else { return nil }
        switch (state.bulbStatus, state.spotifyStatus) {
        case (.error(let m), _), (.warning(let m), _):
            self.init(m, m.contains("email o password") || m.contains("Credenziali") ? .tapo : .bulbs)
        case (_, .error(let m)), (_, .warning(let m)): self.init(m, .spotify)
        default: return nil
        }
    }

    private init(_ text: String, _ page: Page) { self.text = text; self.page = page }
}

private struct NoticeView: View {
    @Environment(\.theme) private var theme
    let notice: Notice
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(theme.colored ? .yellow : .orange)
                Text(notice.text).font(.system(size: 11, weight: .medium)).foregroundStyle(theme.text)
                    .lineLimit(4).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Chevron()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .glass(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .help(notice.text)
    }
}
