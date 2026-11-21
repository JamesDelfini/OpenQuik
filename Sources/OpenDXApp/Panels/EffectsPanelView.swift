import SwiftUI
import OpenDXCore

struct EffectsPanelView: View {
    let session: OpenDXSession

    private var color1Binding: Binding<Color> {
        Binding(
            get: { session.settings.eff1.swiftUIColor },
            set: { session.setEffectColor1(LEDColor(swiftUIColor: $0)) }
        )
    }

    private var color2Binding: Binding<Color> {
        Binding(
            get: { session.settings.eff2.swiftUIColor },
            set: { session.setEffectColor2(LEDColor(swiftUIColor: $0)) }
        )
    }

    private var speedBinding: Binding<Double> {
        Binding(
            get: { Double(session.settings.clampedSpeed) },
            set: { session.setSpeed(Int($0.rounded())) }
        )
    }

    private let tileColumns = [
        GridItem(.adaptive(minimum: 126, maximum: 170), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerRow
                effectsGridCard
                colorsCard
                speedCard
            }
            .padding(20)
        }
    }

    private var headerRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Effects")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                Text("Select any of the 17 OpenDX software animations and tune primary & secondary colors live.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if session.settings.mode != .effects {
                Button("Activate Effects Mode") {
                    session.setMode(.effects)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var effectsGridCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Animations")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text(session.settings.effect.displayName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: tileColumns, alignment: .leading, spacing: 10) {
                ForEach(EffectID.allCases) { effect in
                    effectTile(for: effect)
                }
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func effectTile(for effect: EffectID) -> some View {
        let isSelected = session.settings.effect == effect
        let isActivelyRunning = session.settings.mode == .effects && isSelected
        let tint = Self.accentColor(for: effect)

        return Button {
            session.selectEffect(effect)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: Self.symbolName(for: effect))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isActivelyRunning ? .white : tint)
                    .frame(width: 22, height: 22)
                    .background(
                        (isActivelyRunning ? tint.opacity(0.85) : tint.opacity(0.18)),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )

                Text(effect.displayName)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                isActivelyRunning
                    ? Color.accentColor.opacity(0.28)
                    : (isSelected ? Color.white.opacity(0.10) : Color.white.opacity(0.04)),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isActivelyRunning
                            ? Color.accentColor
                            : (isSelected ? Color.white.opacity(0.32) : Color.white.opacity(0.08)),
                        lineWidth: isActivelyRunning ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var colorsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Effect Colors")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.9))
                Text("Editing Color 1 or Color 2 switches to Effects mode and updates color-customizable animations live.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 24) {
                colorPickerBlock(
                    title: "Color 1",
                    color: session.settings.eff1,
                    selection: color1Binding
                )
                colorPickerBlock(
                    title: "Color 2",
                    color: session.settings.eff2,
                    selection: color2Binding
                )
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var speedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Speed")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text("\(session.settings.clampedSpeed)")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Slider(value: speedBinding, in: 1...100, step: 1)
            Text("Global animation speed shared across Effects, Gradient Flow, and Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func colorPickerBlock(
        title: String,
        color: LEDColor,
        selection: Binding<Color>
    ) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(color.swiftUIColor)
                .frame(width: 44, height: 32)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.white.opacity(0.2), lineWidth: 1)
                )

            ColorPicker(title, selection: selection, supportsOpacity: false)
                .labelsHidden()

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text(color.hexString.uppercased())
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private static func symbolName(for effect: EffectID) -> String {
        switch effect {
        case .rainbowWave: return "rainbow"
        case .rainbowCycle: return "arrow.triangle.2.circlepath"
        case .breathing: return "wind"
        case .colorFade: return "paintpalette.fill"
        case .wipe: return "arrow.right.to.line"
        case .comet: return "sparkle"
        case .dualComet: return "arrow.left.and.right"
        case .chase: return "film"
        case .scanner: return "dot.radiowaves.left.and.right"
        case .twinkle: return "star.fill"
        case .sparkle: return "sparkles"
        case .fire: return "flame.fill"
        case .police: return "bolt.fill"
        case .aurora: return "moon.stars.fill"
        case .ocean: return "water.waves"
        case .candle: return "flame"
        case .ripple: return "drop.fill"
        }
    }

    private static func accentColor(for effect: EffectID) -> Color {
        switch effect {
        case .rainbowWave, .rainbowCycle: return .pink
        case .breathing, .colorFade: return .purple
        case .wipe, .comet: return .cyan
        case .dualComet: return .indigo
        case .chase: return .yellow
        case .scanner: return .red
        case .twinkle: return .mint
        case .sparkle: return .white
        case .fire: return .orange
        case .police: return .blue
        case .aurora: return .green
        case .ocean: return .teal
        case .candle: return Color(red: 1.0, green: 0.65, blue: 0.2)
        case .ripple: return .cyan
        }
    }
}
