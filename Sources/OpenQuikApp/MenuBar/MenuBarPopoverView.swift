import SwiftUI
import OpenQuikCore

struct MenuBarPopoverView: View {
    let session: OpenQuikSession
    let onOpenMainWindow: () -> Void
    let onQuit: () -> Void

    private static let gridColumnCount = 3
    private static let gridSpacing: CGFloat = 6

    private var brightnessBinding: Binding<Double> {
        Binding(
            get: { Double(session.settings.clampedBrightness) },
            set: { session.setBrightness(Int($0.rounded())) }
        )
    }

    private var powerBinding: Binding<Bool> {
        Binding(
            get: { session.settings.power },
            set: { session.setPower($0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header & connection pill
            HStack(spacing: 8) {
                ConnectionStatusDot(connectionState: session.connectionState)
                VStack(alignment: .leading, spacing: 1) {
                    Text(AppBranding.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(connectionSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                ConnectionActionButton(session: session)
            }

            if session.attachedDevices.count > 1 {
                HStack(spacing: 8) {
                    Text("Controller")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    DeviceSwitcherMenu(session: session) {
                        HStack(spacing: 4) {
                            Text(activeControllerMenuTitle)
                                .font(.caption)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                        }
                        .foregroundStyle(.white.opacity(0.9))
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                }
            }

            if let statusMessage = session.statusMessage, !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }

            Divider().overlay(Color.white.opacity(0.1))

            // Master Power Toggle
            HStack {
                Label("Power", systemImage: "power")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                Spacer()
                Toggle("", isOn: powerBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            // Brightness Slider (flat, tick-free track; snaps to integer 0...100 via binding)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Brightness", systemImage: "sun.max.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("\(session.settings.clampedBrightness)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: brightnessBinding, in: 0...100)
                    .controlSize(.small)
            }

            Divider().overlay(Color.white.opacity(0.1))

            // Mode Switcher
            VStack(alignment: .leading, spacing: 8) {
                Text("Mode")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                pillGrid(items: LightingMode.quickSwitchModes) { mode in
                    compactPillButton(
                        title: mode.shortName,
                        isActive: session.settings.mode == mode
                    ) {
                        session.setMode(mode)
                    }
                }
            }

            // Quick Start/Stop for Music Sync & Screen Sync (independent, never mutually exclusive)
            if showMusicQuickControl || showScreenQuickControl {
                VStack(alignment: .leading, spacing: 8) {
                    if showMusicQuickControl {
                        musicQuickControl
                    }
                    if showScreenQuickControl {
                        screenQuickControl
                    }
                }
            }

            Divider().overlay(Color.white.opacity(0.1))

            // Footer actions
            HStack {
                Button("Open Full Window") {
                    onOpenMainWindow()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("Quit") {
                    onQuit()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 310)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(red: 0.10, green: 0.11, blue: 0.14))
        .preferredColorScheme(.dark)
    }

    private var showMusicQuickControl: Bool {
        session.settings.mode == .music || session.isMusicSyncActive
    }

    private var showMusicTuningControls: Bool {
        session.settings.mode == .music && session.settings.musicSrc.isAppRendered
    }

    private var showScreenQuickControl: Bool {
        session.settings.mode == .screen || session.isScreenCaptureRunning
    }

    private var musicQuickControl: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showMusicTuningControls {
                musicStyleGrid
                musicDimmingPresetGrid
            }

            VStack(alignment: .leading, spacing: 6) {
                Button {
                    Task {
                        if session.isMusicSyncActive {
                            await session.stopMusicSync()
                        } else {
                            await session.startMusicSync(userInitiated: true)
                        }
                    }
                } label: {
                    Label(
                        session.isMusicSyncActive ? "Stop Music Sync" : "Start Music Sync",
                        systemImage: session.isMusicSyncActive ? "stop.fill" : "play.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(session.isMusicSyncActive ? .red : .accentColor)
                .controlSize(.small)

                musicStatusText
            }
        }
    }

    private var musicStyleGrid: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Visualization Style")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            pillGrid(items: MusicStyle.allCases) { style in
                compactPillButton(
                    title: style.displayName,
                    isActive: session.settings.music == style
                ) {
                    session.setMusicStyle(style)
                }
            }
        }
    }

    private var musicDimmingPresetGrid: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Dimming & Dynamics")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if session.musicDimmingCompareClassic {
                    Text("Comparing Classic")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                } else if session.settings.musicDimming.preset == .custom {
                    Text(MusicDimmingPreset.custom.displayName)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.10), in: Capsule())
                }
            }

            pillGrid(items: MusicDimmingPreset.selectablePresets) { preset in
                let isSelected = !session.musicDimmingCompareClassic
                    && session.settings.musicDimming.preset == preset
                compactPillButton(
                    title: preset.displayName,
                    isActive: isSelected
                ) {
                    session.setMusicDimmingPreset(preset)
                }
            }
        }
    }

    @ViewBuilder
    private func pillGrid<Item: Identifiable, Cell: View>(
        items: [Item],
        @ViewBuilder cell: @escaping (Item) -> Cell
    ) -> some View {
        let cols = Self.gridColumnCount
        let rowCount = (items.count + cols - 1) / cols
        VStack(alignment: .leading, spacing: Self.gridSpacing) {
            ForEach(0..<rowCount, id: \.self) { row in
                HStack(spacing: Self.gridSpacing) {
                    ForEach(0..<cols, id: \.self) { col in
                        let idx = row * cols + col
                        if idx < items.count {
                            cell(items[idx])
                        } else {
                            Color.clear
                                .frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var musicStatusText: some View {
        switch session.musicSyncStatus {
        case let .permissionDenied(_, message), let .unavailable(message):
            Text(message)
                .font(.caption2)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        case .stopped:
            EmptyView()
        case .waitingForTarget:
            HStack(spacing: 5) {
                Circle()
                    .fill(.blue)
                    .frame(width: 6, height: 6)
                Text(session.musicSyncStatus.badgeText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        case .listening, .controllerMicActive:
            Text(session.musicSyncStatus.badgeText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private func compactPillButton(
        title: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isActive ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
                .background(
                    isActive ? Color.accentColor.opacity(0.85) : Color.white.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private var screenQuickControl: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Task {
                    if session.isScreenCaptureRunning {
                        await session.stopScreenSync()
                    } else {
                        await session.startScreenSync()
                    }
                }
            } label: {
                Label(
                    session.isScreenCaptureRunning ? "Stop Screen Sync" : "Start Screen Sync",
                    systemImage: session.isScreenCaptureRunning ? "stop.fill" : "play.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(session.isScreenCaptureRunning ? .red : .accentColor)
            .controlSize(.small)

            if let error = session.screenSyncError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            } else if session.isScreenCaptureRunning {
                Text(session.screenSyncStatus)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var activeControllerMenuTitle: String {
        if let active = session.connectionState.connectedDevice {
            return active.menuLabel(among: session.attachedDevices)
        }
        return "Select controller…"
    }

    private var connectionSubtitle: String {
        switch session.connectionState {
        case .disconnected:
            return session.attachedDevices.isEmpty ? "Disconnected" : "\(session.attachedDevices.count) controller ready"
        case let .connecting(device):
            return "Connecting \(device.transportKind.displayName)…"
        case let .connected(device):
            if let info = session.deviceInfo {
                return "\(device.transportKind.displayName) · \(info.ledCount) LEDs · fw \(info.firmwareVersion)"
            }
            return "\(device.transportKind.displayName) connected"
        }
    }
}
