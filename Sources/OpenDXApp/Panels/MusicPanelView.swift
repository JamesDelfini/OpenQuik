import AppKit
import OpenDXCore
import SwiftUI

struct MusicPanelView: View {
    let session: OpenDXSession

    @State private var isAudioTargetPopoverPresented = false

    private var sourceBinding: Binding<MusicSource> {
        Binding(
            get: { session.settings.musicSrc },
            set: { newSource in
                Task { await session.selectMusicSource(newSource) }
            }
        )
    }

    private var sensitivityBinding: Binding<Double> {
        Binding(
            get: { Double(max(10, min(200, session.settings.sens))) },
            set: { session.setMusicSensitivity(Int($0.rounded())) }
        )
    }

    private var musicColorBinding: Binding<Color> {
        Binding(
            get: { session.settings.musicColor.swiftUIColor },
            set: { session.setMusicColor(LEDColor(swiftUIColor: $0)) }
        )
    }

    private var rainbowBinding: Binding<Bool> {
        Binding(
            get: { session.settings.musicRainbow },
            set: { session.setMusicRainbow($0) }
        )
    }

    private var mirrorBinding: Binding<Bool> {
        Binding(
            get: { session.settings.musicMirror },
            set: { session.setMusicMirror($0) }
        )
    }

    private var isAppRenderedSource: Bool {
        session.settings.musicSrc == .pc || session.settings.musicSrc == .mic
    }

    private var isSystemAudioSource: Bool {
        session.settings.musicSrc == .pc || session.settings.musicSrc == .pcdevice
    }

    private var isControllerEffectSource: Bool {
        session.settings.musicSrc == .device || session.settings.musicSrc == .pcdevice
    }

    private var usesSensitivity: Bool {
        session.settings.musicSrc != .device
    }

    private let styleColumns = [
        GridItem(.adaptive(minimum: 120, maximum: 170), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerRow
                statusAlertBanner
                audioSourceCard
                if isControllerEffectSource {
                    controllerEffectCard
                }
                if isAppRenderedSource {
                    stylesCard
                    MusicDimmingCard(session: session)
                }
                if usesSensitivity || isAppRenderedSource {
                    tuningCard
                }
            }
            .padding(20)
        }
        .onAppear {
            session.refreshAudioTargets()
        }
    }

    // MARK: - Header & Status Badge

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text("Music Sync")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                    statusBadge
                }
                Text("React live to Mac system audio, Mac microphone, or your controller's onboard music modes.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    Task { await session.startMusicSync(userInitiated: true) }
                } label: {
                    Label("Start", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.accentColor)

                Button {
                    Task { await session.stopMusicSync() }
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)
                .disabled(!session.isMusicSyncActive)
            }
        }
    }

    private var statusBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusBadgeColor)
                .frame(width: 7, height: 7)
            Text(session.musicSyncStatus.badgeText)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.92))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(statusBadgeColor.opacity(0.18), in: Capsule())
        .overlay(Capsule().strokeBorder(statusBadgeColor.opacity(0.45), lineWidth: 1))
    }

    private var statusBadgeColor: Color {
        switch session.musicSyncStatus {
        case .listening, .controllerMicActive:
            return .green
        case .waitingForTarget:
            return .blue
        case .permissionDenied, .unavailable:
            return .orange
        case .stopped:
            return .gray
        }
    }

    // MARK: - Permission / Unavailable Banner

    @ViewBuilder
    private var statusAlertBanner: some View {
        switch session.musicSyncStatus {
        case let .permissionDenied(kind, message):
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.title3)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Open System Settings") {
                    openPrivacySettings(for: kind)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(12)
            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.4), lineWidth: 1)
            )

        case let .unavailable(message):
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            .padding(12)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
            )

        case .stopped, .listening, .waitingForTarget, .controllerMicActive:
            EmptyView()
        }
    }

    // MARK: - Audio Source Card

    private var audioSourceCard: some View {
        cardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Text("Audio Source")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.9))

                Picker("Audio Source", selection: sourceBinding) {
                    ForEach(MusicSource.allCases) { source in
                        Text(source.displayName).tag(source)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)

                if isSystemAudioSource {
                    audioTargetRow
                }

                contextualSourceHint
            }
        }
    }

    private var audioTargetRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().overlay(Color.white.opacity(0.08))

            HStack(spacing: 10) {
                Text("Audio Target")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))

                Spacer(minLength: 8)

                Button {
                    session.refreshAudioTargets()
                    isAudioTargetPopoverPresented = true
                } label: {
                    HStack(spacing: 8) {
                        audioTargetLeadingIndicator
                        Text(session.selectedAudioTargetLabel)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.95))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(minWidth: 210, maxWidth: 280, alignment: .leading)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .popover(isPresented: $isAudioTargetPopoverPresented, arrowEdge: .bottom) {
                    AudioTargetPopoverView(
                        session: session,
                        onSelect: { target in
                            isAudioTargetPopoverPresented = false
                            Task { await session.selectAudioTarget(target) }
                        }
                    )
                }

                Button {
                    session.refreshAudioTargets()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var audioTargetLeadingIndicator: some View {
        if session.settings.musicAudioTarget.isAllSystemAudio {
            Image(systemName: "speaker.wave.2.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if !session.isSelectedAudioTargetRunning {
            Circle()
                .fill(.orange)
                .frame(width: 7, height: 7)
        } else if session.isSelectedAudioTargetPlaying {
            Circle()
                .fill(.green)
                .frame(width: 7, height: 7)
        } else {
            Image(systemName: "app.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var contextualSourceHint: some View {
        switch session.settings.musicSrc {
        case .pc:
            hintRow(
                icon: "waveform",
                color: .blue,
                text: "Captures All Mac Audio or a single running app natively via Core Audio Process Tap — works with speakers, headphones, Bluetooth, and HDMI/DisplayPort without virtual drivers. Requires Screen & System Audio Recording permission."
            )
        case .mic:
            hintRow(
                icon: "mic.fill",
                color: .blue,
                text: "Captures ambient sound from your Mac's default microphone input and renders the selected visualizer style over USB."
            )
        case .device:
            hintRow(
                icon: "cpu",
                color: .secondary,
                text: "Activates the controller's onboard microphone music mode (setLedEffect [3, #]). USB LED streaming pauses while the controller drives the strip directly."
            )
        case .pcdevice:
            let hint = session.pcDeviceCompatibilityHint
            let color: Color = {
                switch hint.kind {
                case .supported: return .green
                case .warning: return .orange
                case .info: return .blue
                }
            }()
            let icon: String = {
                switch hint.kind {
                case .supported: return "checkmark.circle.fill"
                case .warning: return "exclamationmark.triangle.fill"
                case .info: return "info.circle.fill"
                }
            }()
            hintRow(
                icon: icon,
                color: color,
                text: "\(hint.message) Streams Mac system audio loudness (0–100) every 50 ms via command 0x98."
            )
        }
    }

    private func hintRow(icon: String, color: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .font(.caption)
                .padding(.top, 2)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Controller Effect Index Card (0..255)

    private var controllerEffectCard: some View {
        cardContainer {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Controller Music Effect #")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.9))
                    Spacer()
                    Text("0 – 255")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    Button {
                        Task { await session.stepControllerMusicEffect(by: -1) }
                    } label: {
                        Label("Previous", systemImage: "chevron.left")
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.settings.devMusicIdx <= 0)

                    Text("#\(session.settings.devMusicIdx)")
                        .font(.system(.title3, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(minWidth: 60)

                    Button {
                        Task { await session.stepControllerMusicEffect(by: 1) }
                    } label: {
                        Label("Next", systemImage: "chevron.right")
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.settings.devMusicIdx >= 255)

                    Spacer()

                    Stepper(
                        "",
                        value: Binding(
                            get: { session.settings.devMusicIdx },
                            set: { newVal in
                                Task { await session.setControllerMusicEffectIndex(newVal) }
                            }
                        ),
                        in: 0...255
                    )
                    .labelsHidden()
                }

                Text("Steps through the controller's onboard music effect indices via setLedEffect [3, idx]. Changes apply immediately while active.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 5 Visualization Style Tiles

    private var stylesCard: some View {
        cardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Text("Visualization Style")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.9))

                LazyVGrid(columns: styleColumns, alignment: .leading, spacing: 10) {
                    ForEach(MusicStyle.allCases) { style in
                        let isSelected = session.settings.music == style
                        Button {
                            session.setMusicStyle(style)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: iconName(for: style))
                                    .font(.subheadline)
                                    .foregroundStyle(isSelected ? .white : .secondary)
                                    .frame(width: 18)
                                Text(style.displayName)
                                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? .white : .white.opacity(0.85))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.75) : Color.white.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? Color.white.opacity(0.45) : Color.white.opacity(0.08),
                                        lineWidth: 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func iconName(for style: MusicStyle) -> String {
        switch style {
        case .spectrum: return "chart.bar.fill"
        case .pulse: return "speaker.wave.3.fill"
        case .vu: return "gauge.with.dots.needle.67percent"
        case .beat: return "bolt.fill"
        case .flow: return "wind"
        }
    }

    // MARK: - Sensitivity, Color, Rainbow & Mirror Controls

    private var tuningCard: some View {
        cardContainer {
            VStack(alignment: .leading, spacing: 14) {
                Text("Visualizer Controls")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.9))

                if usesSensitivity {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Sensitivity")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white.opacity(0.9))
                            Spacer()
                            Text("\(max(10, min(200, session.settings.sens)))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: sensitivityBinding, in: 10...200, step: 1)
                    }
                }

                if isAppRenderedSource {
                    Divider().overlay(Color.white.opacity(0.08))

                    HStack(spacing: 14) {
                        Text("Music Color")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.9))

                        Spacer()

                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(session.settings.musicColor.swiftUIColor)
                            .frame(width: 34, height: 22)
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(.white.opacity(0.22), lineWidth: 1)
                            )
                            .opacity(session.settings.musicRainbow ? 0.45 : 1.0)

                        ColorPicker("Music Color", selection: musicColorBinding, supportsOpacity: false)
                            .labelsHidden()

                        Text(session.settings.musicColor.hexString.uppercased())
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Toggle(isOn: rainbowBinding) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Rainbow colors")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white.opacity(0.9))
                            Text("Cycle spectrum and energy hues automatically instead of using a single Music Color.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)

                    Toggle(isOn: mirrorBinding) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mirror (bass at both ends)")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white.opacity(0.9))
                            Text("Render Spectrum, VU meter, and Energy flow symmetrically across the strip.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                }
            }
        }
    }

    // MARK: - Helpers

    private func cardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .panelCard(fullWidth: true)
    }

    private func openPrivacySettings(for kind: AudioInputKind) {
        let urlString: String
        switch kind {
        case .systemAudio:
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture"
        case .microphone:
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        }
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }
}
