import OpenQuikCore
import SwiftUI

struct MusicDimmingCard: View {
    let session: OpenQuikSession

    @State private var showAdvancedKnobs: Bool = true

    private var config: MusicDimmingSettings {
        session.settings.musicDimming
    }

    private var activeConfig: MusicDimmingSettings {
        session.effectiveMusicDimming
    }

    private var telemetry: MusicDimmingTelemetry {
        session.musicDimmingTelemetry
    }

    private var dimmingBinding: Binding<Double> {
        Binding(
            get: { Double(config.dimmingPercent) },
            set: { session.setMusicDimmingPercent(Int($0.rounded())) }
        )
    }

    private var liveMusicTelemetryBinding: Binding<Bool> {
        Binding(
            get: { session.settings.showLiveMusicTelemetry },
            set: { session.setShowLiveMusicTelemetry($0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerRow
            actionRow
            presetRow
            Divider().overlay(Color.white.opacity(0.08))
            dimmingSliderSection
            Divider().overlay(Color.white.opacity(0.08))
            liveTelemetrySection
            Divider().overlay(Color.white.opacity(0.08))
            advancedControlsSection
        }
        .panelCard(fullWidth: true)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    session.musicDimmingCompareClassic
                        ? Color.orange.opacity(0.5)
                        : Color.white.opacity(0.08),
                    lineWidth: 1
                )
        )
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Dimming & Dynamics")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.92))
                Text("Shape quiet-passage dimming, noise floor, and physical-strip LED gamma across all visualizer styles.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Text(session.musicDimmingCompareClassic ? "Comparing Classic" : config.preset.displayName)
                .font(.caption.monospaced().weight(.medium))
                .foregroundStyle(session.musicDimmingCompareClassic ? .orange : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    (session.musicDimmingCompareClassic ? Color.orange : Color.white).opacity(0.10),
                    in: Capsule()
                )
        }
    }

    // MARK: - Quick Actions

    private var actionRow: some View {
        HStack(spacing: 8) {
            Button {
                session.setMusicDimmingCompareClassic(!session.musicDimmingCompareClassic)
            } label: {
                Label(
                    session.musicDimmingCompareClassic
                        ? "Showing Classic (Return to \(config.preset.displayName))"
                        : "Compare Classic",
                    systemImage: session.musicDimmingCompareClassic
                        ? "arrow.uturn.backward.circle.fill"
                        : "arrow.left.arrow.right"
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(session.musicDimmingCompareClassic ? .orange : .accentColor)
            .controlSize(.small)

            Button {
                session.resetMusicDimmingPeak()
            } label: {
                Label("Reset Peak", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Reset the auto-gain peak tracker immediately (useful when switching between loud and quiet tracks)")

            Spacer()
        }
    }

    // MARK: - Preset Pills

    private var presetRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(MusicDimmingPreset.selectablePresets) { preset in
                    let isSelected = !session.musicDimmingCompareClassic && config.preset == preset
                    Button {
                        session.setMusicDimmingPreset(preset)
                    } label: {
                        Text(preset.displayName)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.82))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.75) : Color.white.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? Color.white.opacity(0.45) : Color.white.opacity(0.08),
                                        lineWidth: 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            Text(activeConfig.preset.shortDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Dimming Macro Slider

    private var dimmingSliderSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Dimming")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                Text(
                    session.musicDimmingCompareClassic
                        ? "Classic (0%)"
                        : "\(config.dimmingPercent)%"
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(session.musicDimmingCompareClassic ? .orange : .secondary)
            }

            Slider(value: dimmingBinding, in: 0...100, step: 1)

            HStack {
                Text("0% · Classic")
                Spacer()
                Text("50% · Balanced")
                Spacer()
                Text("100% · Deep Contrast")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Live Music Telemetry

    private var liveTelemetrySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Live Music Telemetry")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.92))
                    Text("Real-time audio input, auto-gain state, and physical wire output meters.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Toggle("Live Music Telemetry", isOn: liveMusicTelemetryBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if session.settings.showLiveMusicTelemetry {
                liveTelemetryPanel
            }
        }
    }

    private var liveTelemetryPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Live Signal & Physical Wire Output")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                if !session.isMusicCaptureRunning {
                    Text(session.musicSyncStatus.isWaitingForTarget ? session.musicSyncStatus.badgeText : "Stopped")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8)
                ],
                spacing: 8
            ) {
                telemetryCell(
                    title: "Raw Audio",
                    value: "\(Int((telemetry.rawFrameMax * 100).rounded()))%",
                    detail: "Gated: \(Int((telemetry.gatedLevel * 100).rounded()))%"
                )
                telemetryCell(
                    title: "Auto-Gain Peak",
                    value: String(format: "%.2f", telemetry.autoGainPeak),
                    detail: String(format: "Boost: %.2fx", telemetry.effectiveBoost)
                )
                telemetryCell(
                    title: "Wire Output",
                    value: "Peak \(telemetry.wireMaxChannel)",
                    detail: String(format: "Avg %.0f · Off %d/%d", telemetry.wireMeanChannel, telemetry.darkLEDCount, telemetry.totalLEDCount)
                )
            }

            VStack(alignment: .leading, spacing: 4) {
                meterBar(label: "Audio In", fraction: telemetry.rawFrameMax, tint: .blue)
                meterBar(label: "Wire Out", fraction: Double(telemetry.wireMaxChannel) / 255.0, tint: .green)
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    private func telemetryCell(title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                .foregroundStyle(.white)
            Text(detail)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func meterBar(label: String, fraction: Double, tint: Color) -> some View {
        let clamped = min(1.0, max(0.0, fraction))
        return HStack(spacing: 8) {
            Text(label)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(tint.opacity(0.85))
                        .frame(width: max(0, geo.size.width * clamped))
                }
            }
            .frame(height: 6)
        }
    }

    // MARK: - Advanced DSP & LED Controls

    private var advancedControlsSection: some View {
        DisclosureGroup(isExpanded: $showAdvancedKnobs) {
            VStack(alignment: .leading, spacing: 12) {
                tuningSlider(
                    title: "Auto-Gain Floor",
                    valueText: String(format: "%.2f", activeConfig.autoGainFloor) + (activeConfig.autoGainFloor >= 0.99 ? " (Off)" : ""),
                    hint: "Higher prevents auto-gain from boosting quiet verses back to 100% (0.12 = classic, 1.00 = fixed reference).",
                    value: Binding(
                        get: { config.autoGainFloor },
                        set: { val in session.updateMusicDimming { $0.autoGainFloor = val } }
                    ),
                    range: 0.12...1.00,
                    step: 0.02
                )

                tuningSlider(
                    title: "Peak Memory Decay",
                    valueText: String(format: "%.2f /s", activeConfig.peakDecayRate),
                    hint: "Lower remembers loud choruses longer so quiet passages stay dimmer (0.25 = classic ~4s, 0.06 = ~16s).",
                    value: Binding(
                        get: { config.peakDecayRate },
                        set: { val in session.updateMusicDimming { $0.peakDecayRate = val } }
                    ),
                    range: 0.02...0.50,
                    step: 0.01
                )

                tuningSlider(
                    title: "Noise Gate",
                    valueText: "\(Int((activeConfig.noiseGate * 100).rounded()))%",
                    hint: "Quiet audio below this threshold drops cleanly to true black (0% = off).",
                    value: Binding(
                        get: { config.noiseGate * 100.0 },
                        set: { val in session.updateMusicDimming { $0.noiseGate = val / 100.0 } }
                    ),
                    range: 0...55,
                    step: 1
                )

                tuningSlider(
                    title: "Response Curve",
                    valueText: String(format: "%.2f", activeConfig.curveExponent),
                    hint: "Higher deepens loud-vs-quiet brightness separation (1.50 = classic spectrum, 2.1–2.8 = dynamic).",
                    value: Binding(
                        get: { config.curveExponent },
                        set: { val in session.updateMusicDimming { $0.curveExponent = val } }
                    ),
                    range: 1.0...4.0,
                    step: 0.05
                )

                tuningSlider(
                    title: "LED Gamma (physical strip)",
                    valueText: String(format: "%.2f", activeConfig.ledGamma),
                    hint: "Compensates for linear-PWM WS2812 LEDs so dim levels look perceptually dim on hardware (1.00 = linear, 2.20 = perceptual).",
                    value: Binding(
                        get: { config.ledGamma },
                        set: { val in session.updateMusicDimming { $0.ledGamma = val } }
                    ),
                    range: 1.0...3.0,
                    step: 0.05
                )

                tuningSlider(
                    title: "Idle Glow Floor (Pulse & Beat)",
                    valueText: "\(Int((activeConfig.idleFloor * 100).rounded()))%",
                    hint: "Minimum brightness on Bass pulse & Beat flash during silence (0% = true black).",
                    value: Binding(
                        get: { config.idleFloor * 100.0 },
                        set: { val in session.updateMusicDimming { $0.idleFloor = val / 100.0 } }
                    ),
                    range: 0...20,
                    step: 1
                )

                tuningSlider(
                    title: "Release / Falloff Speed",
                    valueText: String(format: "%.2fx", activeConfig.releaseMultiplier),
                    hint: "Higher lets dark gaps open cleanly between notes and beats (1.00x = classic).",
                    value: Binding(
                        get: { config.releaseMultiplier },
                        set: { val in session.updateMusicDimming { $0.releaseMultiplier = val } }
                    ),
                    range: 0.5...2.5,
                    step: 0.05
                )
            }
            .padding(.top, 8)
            .opacity(session.musicDimmingCompareClassic ? 0.55 : 1.0)
        } label: {
            Text("Advanced DSP & LED Controls")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))
        }
    }

    private func tuningSlider(
        title: String,
        valueText: String,
        hint: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
                .controlSize(.small)
            Text(hint)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
