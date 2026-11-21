import SwiftUI
import OpenDXCore

struct HardwarePanelView: View {
    let session: OpenDXSession
    @State private var draftBrightness: Int?
    @State private var draftSpeed: Int?
    @State private var draftSoundSensitivity: Int?

    private var isConnected: Bool {
        session.connectionState.isConnected
    }

    private var isHardwareModeActive: Bool {
        session.settings.mode == .hardware
    }

    private var restoreModeName: String {
        let target = session.hardwareState.previousMode
        if let target, target != .hardware {
            return target.displayName
        }
        return LightingMode.effects.displayName
    }

    private var effectTypeBinding: Binding<Int> {
        Binding(
            get: { session.hardwareState.effectType },
            set: { session.setHardwareEffectType($0) }
        )
    }

    private var effectIndexBinding: Binding<Int> {
        Binding(
            get: { session.hardwareState.effectIndex },
            set: { session.setHardwareEffectIndex($0) }
        )
    }

    private var displayedBrightness: Int {
        draftBrightness ?? session.hardwareState.brightness
    }

    private var displayedSpeed: Int {
        draftSpeed ?? session.hardwareState.speed
    }

    private var displayedSoundSensitivity: Int {
        draftSoundSensitivity ?? session.hardwareState.soundSensitivity
    }

    private var hwBrightnessBinding: Binding<Double> {
        Binding(
            get: { Double(displayedBrightness) },
            set: { newValue in
                let intValue = Int(newValue.rounded())
                guard intValue != displayedBrightness else { return }
                draftBrightness = intValue
                Task {
                    await session.setHardwareBrightness(intValue)
                    if draftBrightness == intValue {
                        draftBrightness = nil
                    }
                }
            }
        )
    }

    private var hwSpeedBinding: Binding<Double> {
        Binding(
            get: { Double(displayedSpeed) },
            set: { newValue in
                let intValue = Int(newValue.rounded())
                guard intValue != displayedSpeed else { return }
                draftSpeed = intValue
                Task {
                    await session.setHardwareSpeed(intValue)
                    if draftSpeed == intValue {
                        draftSpeed = nil
                    }
                }
            }
        )
    }

    private var hwSoundSensitivityBinding: Binding<Double> {
        Binding(
            get: { Double(displayedSoundSensitivity) },
            set: { newValue in
                let intValue = Int(newValue.rounded())
                guard intValue != displayedSoundSensitivity else { return }
                draftSoundSensitivity = intValue
                Task {
                    await session.setHardwareSoundSensitivity(intValue)
                    if draftSoundSensitivity == intValue {
                        draftSoundSensitivity = nil
                    }
                }
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection

                if !isConnected {
                    noticeBanner(
                        icon: "cable.connector.slash",
                        tint: .orange,
                        text: "Controller disconnected — connect a controller to send raw hardware commands."
                    )
                } else if isHardwareModeActive {
                    activeHardwareBanner
                }

                ledEffectCard
                hardwareTuningCard
                powerAndControlCard
            }
            .padding(20)
        }
    }

    private var headerSection: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Hardware Modes")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                Text("Trigger raw controller animations directly. Software frame streaming pauses while hardware mode is active.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isHardwareModeActive {
                Button("Back to app control") {
                    session.returnToAppControl()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func noticeBanner(icon: String, tint: Color, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.9))
            Spacer()
        }
        .padding(12)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.35), lineWidth: 1)
        )
    }

    private var activeHardwareBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "cpu.fill")
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("Hardware mode active")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text("Software streaming is paused. Return to \(restoreModeName) whenever you're ready.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Back to app control") {
                session.returnToAppControl()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.green.opacity(0.35), lineWidth: 1)
        )
    }

    private var ledEffectCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Onboard LED Effect")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text("RB 0x85")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Effect Type (0–255)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField("Type", value: effectTypeBinding, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospacedDigit())
                            .frame(width: 72)
                        Stepper("", value: effectTypeBinding, in: 0...255)
                            .labelsHidden()
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Effect Index (0–255)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField("Index", value: effectIndexBinding, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospacedDigit())
                            .frame(width: 72)
                        Stepper("", value: effectIndexBinding, in: 0...255)
                            .labelsHidden()
                    }
                }

                Spacer()
            }

            HStack(spacing: 10) {
                Button {
                    Task { await session.previousHardwareEffect() }
                } label: {
                    Label("Prev", systemImage: "chevron.left")
                }
                .buttonStyle(.bordered)
                .disabled(!isConnected || session.hardwareState.effectIndex <= 0)

                Button {
                    Task { await session.sendHardwareEffect() }
                } label: {
                    Label("Send Effect", systemImage: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!isConnected)

                Button {
                    Task { await session.nextHardwareEffect() }
                } label: {
                    Label("Next", systemImage: "chevron.right")
                }
                .buttonStyle(.bordered)
                .disabled(!isConnected || session.hardwareState.effectIndex >= 255)

                Spacer()
            }

            Text("Tip: Type 2 selects built-in dynamic animations and Type 3 selects controller music effects. Prev/Next step the index and send immediately.")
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

    private var hardwareTuningCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Hardware Tuning")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.9))

            sliderRow(
                title: "Hardware Brightness",
                opcode: "0x87",
                valueText: "\(displayedBrightness)%",
                binding: hwBrightnessBinding,
                range: 0...100
            )

            sliderRow(
                title: "Hardware Speed",
                opcode: "0x8A",
                valueText: "\(displayedSpeed)%",
                binding: hwSpeedBinding,
                range: 0...100
            )

            sliderRow(
                title: "Hardware Sound Sensitivity",
                opcode: "0x8B",
                valueText: "\(displayedSoundSensitivity)%",
                binding: hwSoundSensitivityBinding,
                range: 0...100
            )
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .disabled(!isConnected)
        .opacity(isConnected ? 1.0 : 0.65)
    }

    private func sliderRow(
        title: String,
        opcode: String,
        valueText: String,
        binding: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                Text(opcode)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                Text(valueText)
                    .font(.subheadline.monospacedDigit().weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
            Slider(value: binding, in: range, step: 1)
        }
    }

    private var powerAndControlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Controller Power & Handback")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.9))

            HStack(spacing: 12) {
                Button(role: .destructive) {
                    Task { await session.turnOffHardwareLight() }
                } label: {
                    Label("Hardware Turn Off (0x97)", systemImage: "power")
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .disabled(!isConnected)

                Button {
                    session.returnToAppControl()
                } label: {
                    Label("Back to app control", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!isHardwareModeActive)

                Spacer()
            }

            Text("Hardware Turn Off sends RB 0x97 and pauses app streaming. Back to app control resumes \(restoreModeName) and immediately resends a frame.")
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
}
