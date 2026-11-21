import SwiftUI
import OpenDXCore

struct MainWindowView: View {
    let session: OpenDXSession
    @State private var selectedSection: SidebarSection = .staticColor

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Color.white.opacity(0.08))
            previewAndTelemetryBar
            Divider().overlay(Color.white.opacity(0.08))
            HStack(spacing: 0) {
                sidebar
                Divider().overlay(Color.white.opacity(0.08))
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(red: 0.08, green: 0.09, blue: 0.11))
        .preferredColorScheme(.dark)
        .frame(minWidth: 780, minHeight: 540)
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: session.settings.power ? "lightbulb.fill" : "lightbulb.slash")
                    .font(.title3)
                    .foregroundStyle(session.settings.power ? Color.yellow : Color.secondary)
                Text(AppBranding.displayName)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
            }

            Spacer()

            connectionPill

            Button {
                session.togglePower()
            } label: {
                Label(session.settings.power ? "Power On" : "Power Off", systemImage: "power")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(session.settings.power ? Color.green.opacity(0.85) : Color.gray.opacity(0.4))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(red: 0.10, green: 0.11, blue: 0.14))
    }

    private var isConnecting: Bool {
        if case .connecting = session.connectionState { return true }
        return false
    }

    @ViewBuilder
    private var connectionPill: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 8, height: 8)

            Text(connectionSummaryText)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)

            if session.attachedDevices.count > 1 {
                Menu {
                    ForEach(session.attachedDevices) { device in
                        Button {
                            Task { try? await session.connect(to: device) }
                        } label: {
                            HStack {
                                Text(device.menuLabel(among: session.attachedDevices))
                                if session.connectionState.connectedDevice?.id == device.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    if session.connectionState.isConnected {
                        Divider()
                        Button("Disconnect", role: .destructive) {
                            Task { await session.disconnect() }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                }
                .menuStyle(.borderlessButton)
                .frame(width: 18)
                .disabled(isConnecting)
                .help("Switch active USB controller")
            }

            Button(connectButtonTitle) {
                Task {
                    if session.connectionState.isConnected {
                        await session.disconnect()
                    } else {
                        await session.connectPreferredDevice()
                    }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isConnecting || (!session.connectionState.isConnected && session.attachedDevices.isEmpty))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.06), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
    }

    private var connectButtonTitle: String {
        switch session.connectionState {
        case .connected: return "Disconnect"
        case .connecting: return "Connecting…"
        case .disconnected: return "Connect"
        }
    }

    private var statusDotColor: Color {
        switch session.connectionState {
        case .connected: return .green
        case .connecting: return .orange
        case .disconnected: return .gray
        }
    }

    private var connectionSummaryText: String {
        switch session.connectionState {
        case .disconnected:
            return session.attachedDevices.isEmpty ? "Disconnected" : "Ready (\(session.attachedDevices.count) found)"
        case let .connecting(device):
            return "Connecting \(device.transportKind.displayName)…"
        case let .connected(device):
            if let info = session.deviceInfo {
                return "\(device.transportKind.displayName) · \(info.ledCount) LEDs · fw \(info.firmwareVersion)"
            }
            return "\(device.transportKind.displayName) · \(session.settings.clampedLEDCount) LEDs"
        }
    }

    private var previewAndTelemetryBar: some View {
        VStack(spacing: 8) {
            StripPreviewBar(colors: session.previewColors)

            HStack(spacing: 16) {
                telemetryItem(label: "FPS", value: "\(session.stats.sentFPS)")
                telemetryItem(label: "Bytes/frame", value: "\(session.stats.bytesPerFrame) B")
                telemetryItem(label: "Mode", value: session.settings.mode.displayName)
                telemetryItem(label: "Brightness", value: "\(session.settings.clampedBrightness)%")
                Spacer()
                if let statusMessage = session.statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(red: 0.09, green: 0.10, blue: 0.12))
    }

    private func telemetryItem(label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(SidebarSection.allCases) { section in
                let isSelected = selectedSection == section
                let isActiveMode = section.associatedMode == session.settings.mode
                Button {
                    selectedSection = section
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.systemImage)
                            .frame(width: 18)
                            .foregroundStyle(isSelected ? .white : .secondary)
                        Text(section.title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.8))
                        Spacer()
                        if isActiveMode {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        isSelected ? Color.white.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(10)
        .frame(width: 196)
        .background(Color(red: 0.09, green: 0.10, blue: 0.13))
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selectedSection {
        case .staticColor:
            StaticColorPanelView(session: session)
        case .gradient:
            PlaceholderPanelView(
                title: "Gradient",
                systemImage: "rectangle.fill.on.rectangle.angled.fill",
                description: "2-color and 3-color flowing gradients will appear here."
            )
        case .effects:
            PlaceholderPanelView(
                title: "Effects",
                systemImage: "sparkles",
                description: "All 17 OpenDX software lighting effects will appear here."
            )
        case .music:
            PlaceholderPanelView(
                title: "Music Sync",
                systemImage: "music.note",
                description: "Native macOS Core Audio Process Tap & microphone music sync will appear here."
            )
        case .screenSync:
            PlaceholderPanelView(
                title: "Screen Sync",
                systemImage: "display",
                description: "ScreenCaptureKit ambilight and perimeter LED layout editor will appear here."
            )
        case .hardware:
            PlaceholderPanelView(
                title: "Hardware Modes",
                systemImage: "cpu",
                description: "Direct controller onboard effects and hardware tuning will appear here."
            )
        case .settings:
            PlaceholderPanelView(
                title: "Settings & Diagnostics",
                systemImage: "gearshape",
                description: "Global strip settings, macOS lifecycle options, and protocol debug log will appear here."
            )
        }
    }
}
