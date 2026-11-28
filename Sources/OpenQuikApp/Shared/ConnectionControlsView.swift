import SwiftUI
import OpenQuikCore

extension ConnectionState {
    var isConnecting: Bool {
        if case .connecting = self { return true }
        return false
    }

    var actionButtonTitle: String {
        switch self {
        case .connected: return "Disconnect"
        case .connecting: return "Connecting…"
        case .disconnected: return "Connect"
        }
    }

    var statusDotColor: Color {
        switch self {
        case .connected: return .green
        case .connecting: return .orange
        case .disconnected: return .gray
        }
    }
}

struct ConnectionStatusDot: View {
    let connectionState: ConnectionState

    var body: some View {
        Circle()
            .fill(connectionState.statusDotColor)
            .frame(width: 8, height: 8)
    }
}

struct ConnectionActionButton: View {
    let session: OpenQuikSession

    var body: some View {
        Button(session.connectionState.actionButtonTitle) {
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
        .disabled(
            session.connectionState.isConnecting
                || (!session.connectionState.isConnected && session.attachedDevices.isEmpty)
        )
    }
}

struct DeviceSwitcherMenu<Label: View>: View {
    let session: OpenQuikSession
    @ViewBuilder let label: () -> Label

    var body: some View {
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
            label()
        }
        .disabled(session.connectionState.isConnecting)
    }
}

struct PanelCardModifier: ViewModifier {
    var fullWidth: Bool = false

    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: fullWidth ? .infinity : nil, alignment: .leading)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
            )
    }
}

extension View {
    func panelCard(fullWidth: Bool = false) -> some View {
        modifier(PanelCardModifier(fullWidth: fullWidth))
    }
}
