import SwiftUI

// Building blocks of the popover. They are drawn here instead of using the AppKit-backed
// controls so they follow the theme and never impose their own minimum width.

// MARK: - Surfaces

private struct GlassSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.theme) private var theme
    let shape: S
    let interactive: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26, *), interactive {
            if theme.colored {
                // Clear glass alone gets lost on the gradient: light it up like the cards.
                content.background(shape.fill(theme.surface)).overlay(edge).glassEffect(.clear.interactive(), in: shape)
            } else {
                content.glassEffect(.regular.interactive(), in: shape)
            }
        } else {
            content.background(shape.fill(theme.surface)).overlay(edge)
        }
    }

    /// Faint light on the rim; none on the plain background, where it reads as an outline.
    private var edge: some View {
        shape.strokeBorder(
            LinearGradient(colors: theme.colored ? [.white.opacity(0.16), .white.opacity(0.03), .white.opacity(0.08)] : [.clear],
                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
            .allowsHitTesting(false)
    }
}

extension View {
    /// Liquid Glass for buttons on macOS 26+, a translucent surface elsewhere.
    func glass(_ shape: some InsettableShape, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: shape, interactive: interactive))
    }
}

/// Plain button that dims while pressed and lights up slightly under the pointer.
struct PressStyle: ButtonStyle {
    var radius: CGFloat = 0
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration, radius: radius) }

    private struct Label: View {
        let configuration: Configuration
        let radius: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.primary.opacity(radius > 0 && hovering ? 0.07 : 0)))
                .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.6 : 1)
                .onHover { hovering = $0 }
        }
    }
}

// MARK: - Buttons

struct RoundButton: View {
    @Environment(\.theme) private var theme
    let symbol: String
    let label: String
    var size: CGFloat = 40
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            let icon = Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .medium))
                .foregroundStyle(isOn ? theme.onInk : theme.text)
                .frame(width: size, height: size)
            if isOn { icon.background(Circle().fill(theme.on)) } else { icon.glass(Circle(), interactive: true) }
        }
        .buttonStyle(PressStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

struct CapsuleButton: View {
    @Environment(\.theme) private var theme
    let symbol: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) { Image(systemName: symbol); Text(title) }
                .font(.system(size: 11, weight: .medium)).lineLimit(1)
                .foregroundStyle(theme.text)
                .frame(maxWidth: .infinity).frame(height: 26)
                .glass(Capsule(), interactive: true)
        }
        .buttonStyle(PressStyle())
    }
}

// MARK: - Controls

struct Switch: View {
    @Environment(\.theme) private var theme
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            Capsule().fill(isOn ? theme.on : theme.track)
                .frame(width: 30, height: 18)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Capsule().fill(isOn ? theme.onInk : .white).frame(width: 17, height: 14).padding(2)
                }
                .animation(.easeOut(duration: 0.15), value: isOn)
        }
        .buttonStyle(PressStyle())
        .accessibilityRepresentation { Toggle(label, isOn: $isOn) }
    }
}

/// Slim slider without a knob, like the volume bar of the media player. Drag or click anywhere.
struct BarSlider: View {
    @Environment(\.theme) private var theme
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    @State private var active = false

    var body: some View {
        GeometryReader { geo in
            let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            ZStack(alignment: .leading) {
                theme.track
                // Never empty: at the minimum a dot still shows where the bar starts.
                Capsule().fill(theme.bar).frame(width: max(active ? 8 : 5, geo.size.width * min(1, max(0, fraction))))
            }
            .frame(height: active ? 8 : 5)
            .clipShape(Capsule())
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    active = true
                    let x = min(1, max(0, drag.location.x / max(1, geo.size.width)))
                    set(range.lowerBound + x * (range.upperBound - range.lowerBound))
                }
                .onEnded { _ in active = false })
            .onHover { active = $0 }
            .animation(.easeOut(duration: 0.15), value: active)
        }
        .frame(height: 16)
        .accessibilityRepresentation { Slider(value: $value, in: range, step: step) { Text(label) } }
    }

    private func set(_ new: Double) {
        let rounded = min(range.upperBound, max(range.lowerBound, (new / step).rounded() * step))
        if abs(rounded - value) > step / 100 { value = rounded }
    }
}

struct Segments<T: Hashable>: View {
    @Environment(\.theme) private var theme
    let options: [(value: T, title: String)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let isOn = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        .foregroundStyle(isOn ? theme.onInk : theme.text)
                        .frame(maxWidth: .infinity).frame(height: 21)
                        .background(Capsule().fill(isOn ? theme.on : .clear))
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(theme.surface))
    }
}

// MARK: - Lists

/// Rounded group of rows; put `Separator()` between them.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .glass(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

struct Separator: View {
    @Environment(\.theme) private var theme
    var body: some View { Rectangle().fill(theme.line).frame(height: 0.5).padding(.horizontal, 10) }
}

struct Row<Trailing: View>: View {
    @Environment(\.theme) private var theme
    var symbol: String?
    let title: String
    var detail: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12)).frame(width: 18) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                if let detail {
                    Text(detail).font(.system(size: 10)).foregroundStyle(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            trailing
        }
        .foregroundStyle(theme.text)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .frame(minHeight: 30)
    }
}

/// Row that opens another page, with the current value on the right.
struct LinkRow: View {
    @Environment(\.theme) private var theme
    var symbol: String?
    let title: String
    var detail: String?
    var value = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Row(symbol: symbol, title: title, detail: detail) {
                HStack(spacing: 5) {
                    Text(value).font(.system(size: 11)).foregroundStyle(theme.secondary).lineLimit(1)
                    Chevron()
                }
            }
        }
        .buttonStyle(PressStyle(radius: 12))
    }
}

struct Chevron: View {
    @Environment(\.theme) private var theme
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(theme.secondary)
    }
}

struct SliderRow: View {
    @Environment(\.theme) private var theme
    let title: String
    let display: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1

    var body: some View {
        VStack(spacing: 1) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(theme.text)
                Spacer()
                Text(display).font(.system(size: 11).monospacedDigit()).foregroundStyle(theme.secondary)
            }
            BarSlider(label: title, value: $value, range: range, step: step)
        }
        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 4)
    }
}

/// Label and plain text field on one line.
struct FieldRow: View {
    @Environment(\.theme) private var theme
    let title: String
    let prompt: String
    @Binding var text: String
    var secure = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 11)).foregroundStyle(theme.secondary).frame(width: 58, alignment: .leading)
            Group {
                if secure { SecureField(title, text: $text, prompt: promptText) }
                else { TextField(title, text: $text, prompt: promptText).autocorrectionDisabled() }
            }
            .textFieldStyle(.plain).labelsHidden()
            .font(.system(size: 12)).foregroundStyle(theme.text)
        }
        .padding(.horizontal, 10).frame(height: 30)
    }

    private var promptText: Text { Text(prompt).foregroundColor(theme.text.opacity(0.45)) }
}

struct Caption: View {
    @Environment(\.theme) private var theme
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 10)).foregroundStyle(theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
    }
}

struct StatusIcon: View {
    @Environment(\.theme) private var theme
    let status: ConnectionStatus

    var body: some View {
        Group {
            switch status {
            case .off: Image(systemName: "minus.circle").foregroundStyle(theme.secondary)
            case .connecting: Image(systemName: "ellipsis.circle").foregroundStyle(theme.secondary)
            case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.colored ? .white : .green)
            case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(theme.colored ? .yellow : .orange)
            case .error: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(theme.colored ? .yellow : .red)
            }
        }
        .font(.system(size: 13))
        .accessibilityLabel(status.text)
    }
}
