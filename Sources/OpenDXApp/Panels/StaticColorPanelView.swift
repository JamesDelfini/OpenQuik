import SwiftUI
import OpenDXCore

struct StaticColorPanelView: View {
    let session: OpenDXSession

    private var colorBinding: Binding<Color> {
        Binding(
            get: { session.settings.color.swiftUIColor },
            set: { newColor in
                session.setStaticColor(LEDColor(swiftUIColor: newColor))
            }
        )
    }

    private let columns = [
        GridItem(.adaptive(minimum: 54, maximum: 76), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Static Color")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(.white)
                        Text("Pick a custom ambient color or tap any preset swatch to apply immediately.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if session.settings.mode != .staticColor {
                        Button("Activate Static Mode") {
                            session.setStaticColor(session.settings.color)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                // Custom color picker card
                VStack(alignment: .leading, spacing: 14) {
                    Text("Custom Color")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.9))

                    HStack(spacing: 16) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(session.settings.color.swiftUIColor)
                            .frame(width: 56, height: 36)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(.white.opacity(0.2), lineWidth: 1)
                            )

                        ColorPicker("Strip Color", selection: colorBinding, supportsOpacity: false)
                            .labelsHidden()

                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.settings.color.hexString.uppercased())
                                .font(.system(.body, design: .monospaced).weight(.medium))
                                .foregroundStyle(.white)
                            Text("R \(session.settings.color.r) · G \(session.settings.color.g) · B \(session.settings.color.b)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
                .padding(16)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )

                // 11 OpenDX preset swatches
                VStack(alignment: .leading, spacing: 14) {
                    Text("Preset Swatches")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.9))

                    LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                        ForEach(StaticColorSwatch.presets) { swatch in
                            let isSelected = session.settings.mode == .staticColor
                                && session.settings.color == swatch.color
                            Button {
                                session.selectStaticSwatch(swatch)
                            } label: {
                                VStack(spacing: 6) {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(swatch.color.swiftUIColor)
                                        .frame(height: 40)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(
                                                    isSelected ? Color.white : Color.white.opacity(0.18),
                                                    lineWidth: isSelected ? 2.5 : 1
                                                )
                                        )
                                        .shadow(
                                            color: isSelected ? swatch.color.swiftUIColor.opacity(0.55) : .clear,
                                            radius: 6
                                        )
                                    Text(swatch.name)
                                        .font(.caption2)
                                        .foregroundStyle(isSelected ? .white : .secondary)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                            .help("\(swatch.name) (\(swatch.color.hexString.uppercased()))")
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
            .padding(20)
        }
    }
}
