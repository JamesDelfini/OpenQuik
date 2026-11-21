import SwiftUI
import OpenDXCore

struct GradientPanelView: View {
    let session: OpenDXSession

    private var color1Binding: Binding<Color> {
        Binding(
            get: { session.settings.grad1.swiftUIColor },
            set: { session.setGradientColor1(LEDColor(swiftUIColor: $0)) }
        )
    }

    private var color2Binding: Binding<Color> {
        Binding(
            get: { session.settings.grad2.swiftUIColor },
            set: { session.setGradientColor2(LEDColor(swiftUIColor: $0)) }
        )
    }

    private var color3Binding: Binding<Color> {
        Binding(
            get: { session.settings.grad3.swiftUIColor },
            set: { session.setGradientColor3(LEDColor(swiftUIColor: $0)) }
        )
    }

    private var thirdColorEnabledBinding: Binding<Bool> {
        Binding(
            get: { session.settings.grad3on },
            set: { session.setGradientThirdColorEnabled($0) }
        )
    }

    private var flowEnabledBinding: Binding<Bool> {
        Binding(
            get: { session.settings.gradAnim },
            set: { session.setGradientFlowEnabled($0) }
        )
    }

    private var speedBinding: Binding<Double> {
        Binding(
            get: { Double(session.settings.clampedSpeed) },
            set: { session.setSpeed(Int($0.rounded())) }
        )
    }

    private var mirroredPreviewColors: [Color] {
        let c1 = session.settings.grad1.swiftUIColor
        let c2 = session.settings.grad2.swiftUIColor
        if session.settings.grad3on {
            let c3 = session.settings.grad3.swiftUIColor
            return [c1, c2, c3, c2, c1]
        }
        return [c1, c2, c1]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerRow
                gradientStopsCard
                animationCard
            }
            .padding(20)
        }
    }

    private var headerRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Gradient")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                Text("Blend 2 or 3 colors smoothly across the strip with seamless mirrored wrapping.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if session.settings.mode != .gradient {
                Button("Activate Gradient Mode") {
                    session.setMode(.gradient)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var gradientStopsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Gradient Colors")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text(session.settings.grad3on ? "3-color mirrored" : "2-color mirrored")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Mirrored gradient ramp preview
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: mirroredPreviewColors,
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 22)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 1)
                )

            colorPickerRow(
                title: "Color 1",
                color: session.settings.grad1,
                selection: color1Binding
            )

            colorPickerRow(
                title: "Color 2",
                color: session.settings.grad2,
                selection: color2Binding
            )

            Divider().overlay(Color.white.opacity(0.08))

            Toggle(isOn: thirdColorEnabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use 3rd color")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Text("Adds a third stop at the center of the mirrored gradient.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            colorPickerRow(
                title: "Color 3",
                color: session.settings.grad3,
                selection: color3Binding
            )
            .disabled(!session.settings.grad3on)
            .opacity(session.settings.grad3on ? 1.0 : 0.45)
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var animationCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Animation")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.9))

            Toggle(isOn: flowEnabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Flow")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Text("Continuously scrolls the mirrored gradient seamlessly along the strip.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            Divider().overlay(Color.white.opacity(0.08))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Speed")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("\(session.settings.clampedSpeed)")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Slider(value: speedBinding, in: 1...100, step: 1)
                    .disabled(!session.settings.gradAnim)
                Text("Global animation speed shared across Gradient, Effects, and Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .opacity(session.settings.gradAnim ? 1.0 : 0.55)
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func colorPickerRow(
        title: String,
        color: LEDColor,
        selection: Binding<Color>
    ) -> some View {
        HStack(spacing: 14) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 62, alignment: .leading)

            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(color.swiftUIColor)
                .frame(width: 48, height: 30)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.white.opacity(0.2), lineWidth: 1)
                )

            ColorPicker(title, selection: selection, supportsOpacity: false)
                .labelsHidden()

            VStack(alignment: .leading, spacing: 1) {
                Text(color.hexString.uppercased())
                    .font(.system(.subheadline, design: .monospaced).weight(.medium))
                    .foregroundStyle(.white)
                Text("R \(color.r) · G \(color.g) · B \(color.b)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }
}
