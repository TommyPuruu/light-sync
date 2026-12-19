import SwiftUI

/// Live calibration: the bulb shows one reference colour at a time and the user moves the
/// slider until it matches the swatch on screen.
struct CalibrationPage: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    let back: () -> Void
    @State private var selected = 6   // start from "Viola", the colour that drifts most
    @State private var low = false    // which set is being tuned: normal or low brightness

    private var anchors: [BulbCalibration.Anchor] { BulbCalibration.anchors }

    var body: some View {
        PageLayout(title: "Calibrazione", back: back) {
            Segments(options: [(false, "Normale"), (true, "Bassa ≤ \(Int(BulbCalibration.lowReference))%")], selection: $low)
                .onChange(of: low) { _ in preview() }
                .help("La serie Bassa vale al 5% e sotto; fino al 25% si mescola con quella normale")
            HStack(spacing: 10) {
                Circle().fill(swatch(selected)).frame(width: 40, height: 40)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.5), lineWidth: 1))
                VStack(alignment: .leading, spacing: 1) {
                    Text(anchors[selected].name).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                    Text(state.syncEnabled ? "Muovi finché la luce somiglia al cerchio"
                                           : "Accendi la sincronizzazione per vedere i colori")
                        .font(.system(size: 10)).foregroundStyle(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            HStack(spacing: 4) {
                ForEach(anchors.indices, id: \.self) { i in
                    Button { selected = i; preview() } label: {
                        Circle().fill(swatch(i)).frame(width: 16, height: 16).padding(2)
                            .overlay(Circle().strokeBorder(theme.text.opacity(i == selected ? 1 : 0), lineWidth: 1.6))
                    }
                    .buttonStyle(PressStyle())
                    .help(anchors[i].name)
                    .accessibilityLabel(anchors[i].name)
                    .accessibilityAddTraits(i == selected ? .isSelected : [])
                }
            }
            Card {
                SliderRow(title: "Tonalità lampadina", display: "\(bulbHue)°", value: offset, range: BulbCalibration.offsetRange)
                HStack {
                    // Lower offset = hue moves toward the previous colour on the wheel.
                    Text(anchors[(selected + anchors.count - 1) % anchors.count].name)
                    Spacer()
                    Text(anchors[(selected + 1) % anchors.count].name)
                }
                .font(.system(size: 9)).foregroundStyle(theme.secondary)
                .padding(.horizontal, 10).padding(.bottom, 6)
            }
        } footer: {
            HStack(spacing: 8) {
                CapsuleButton(symbol: "arrow.uturn.backward", title: "Ripristina") { state.resetCalibration(); preview() }
                CapsuleButton(symbol: "checkmark", title: "Fine", action: back)
            }
        }
        .onAppear(perform: preview)
        .onDisappear { state.endCalibration() }   // however the page is left, the cover colour returns
    }

    private func preview() { state.previewCalibration(anchor: selected, low: low) }

    private var offset: Binding<Double> {
        Binding(get: { low ? state.calibration.lowOffsets[selected] : state.calibration.offsets[selected] },
                set: { value in
                    if low { state.calibration.lowOffsets[selected] = value }
                    else { state.calibration.offsets[selected] = value }
                    preview()
                })
    }

    private func swatch(_ i: Int) -> Color { Color(hue: anchors[i].hue / 360, saturation: 1, brightness: 1) }

    private var bulbHue: Int {
        let bri = Double(state.calibrationBrightness(low: low))
        return Int(state.calibration.bulbHue(for: anchors[selected].hue, brightness: bri).rounded()) % 360
    }
}
