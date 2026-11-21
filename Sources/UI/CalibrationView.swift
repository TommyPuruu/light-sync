import SwiftUI

/// Live calibration: the bulb shows one reference colour at a time and the user moves the
/// slider until it matches the swatch on screen.
struct CalibrationView: View {
    @EnvironmentObject private var state: AppState
    let done: () -> Void
    @State private var selected = 6   // start from "Viola", the colour that drifts most

    private var anchors: [BulbCalibration.Anchor] { BulbCalibration.anchors }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Scegli un colore: la lampadina lo mostra subito. Sposta il cursore finché la luce somiglia al quadrato qui sotto.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !state.syncEnabled {
                Label("Attiva la sincronizzazione per vedere i colori sulla lampadina.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }

            HStack(spacing: 6) {
                ForEach(anchors.indices, id: \.self) { i in
                    Button { select(i) } label: {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(swatch(i))
                            .frame(width: 26, height: 26)
                            .overlay(RoundedRectangle(cornerRadius: 5)
                                .stroke(Color.primary, lineWidth: selected == i ? 2 : 0))
                    }
                    .buttonStyle(.plain)
                    .help(anchors[i].name)
                }
            }

            HStack(alignment: .center, spacing: 12) {
                RoundedRectangle(cornerRadius: 8).fill(swatch(selected)).frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(anchors[selected].name).font(.body.weight(.medium))
                    Text("Schermo \(Int(anchors[selected].hue))° → lampadina \(bulbHue(selected))°")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }

            HStack {
                // Lower offset = hue moves toward the previous colour on the wheel.
                Text("← \(anchors[(selected + anchors.count - 1) % anchors.count].name)")
                    .font(.caption2).foregroundStyle(.secondary)
                Slider(value: offsetBinding, in: BulbCalibration.offsetRange)
                Text("\(anchors[(selected + 1) % anchors.count].name) →")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Text("La lampadina si aggiorna al massimo ogni 2 secondi.")
                .font(.caption2).foregroundStyle(.secondary)

            HStack {
                Button {
                    state.resetCalibration()
                    state.previewCalibration(anchor: selected)
                } label: { Label("Ripristina", systemImage: "arrow.uturn.backward") }
                Spacer()
                Button("Fine") { state.endCalibration(); done() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear { state.previewCalibration(anchor: selected) }
    }

    private func select(_ i: Int) {
        selected = i
        state.previewCalibration(anchor: i)
    }

    private var offsetBinding: Binding<Double> {
        Binding(
            get: { state.calibration.offsets[selected] },
            set: { value in
                let rounded = value.rounded()
                guard rounded != state.calibration.offsets[selected] else { return }
                state.calibration.offsets[selected] = rounded
                state.previewCalibration(anchor: selected)
            })
    }

    private func swatch(_ i: Int) -> Color {
        Color(hue: anchors[i].hue / 360, saturation: 1, brightness: 1)
    }

    private func bulbHue(_ i: Int) -> Int {
        Int(state.calibration.bulbHue(for: anchors[i].hue).rounded()) % 360
    }
}
