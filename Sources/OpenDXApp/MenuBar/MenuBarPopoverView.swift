import SwiftUI
import OpenDXCore

struct MenuBarPopoverView: View {
    let session: OpenDXSession
    let onOpenMainWindow: () -> Void
    let onQuit: () -> Void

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
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 8, height: 8)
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
                Button(session.connectionState.isConnected ? "Disconnect" : "Connect") {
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
                .disabled(!session.connectionState.isConnected && session.attachedDevices.isEmpty)
            }

            if session.attachedDevices.count > 1 {
                Picker("Controller", selection: Binding(
                    get: { session.connectionState.connectedDevice?.id ?? session.attachedDevices.first?.id ?? "" },
                    set: { newID in
                        if let device = session.attachedDevices.first(where: { $0.id == newID }) {
                            Task { try? await session.connect(to: device) }
                        }
                    }
                )) {
                    ForEach(session.attachedDevices) { device in
                        Text("\(device.name) (\(device.transportKind.displayName))")
                            .tag(device.id)
                    }
                }
                .pickerStyle(.menu)
                .controlSize(.small)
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

            // Brightness Slider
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
                Slider(value: brightnessBinding, in: 0...100, step: 1)
                    .controlSize(.small)
            }

            Divider().overlay(Color.white.opacity(0.1))

            // Mode Switcher
            VStack(alignment: .leading, spacing: 8) {
                Text("Mode")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 6),
                        GridItem(.flexible(), spacing: 6),
                        GridItem(.flexible(), spacing: 6)
                    ],
                    spacing: 6
                ) {
                    ForEach(LightingMode.quickSwitchModes) { mode in
                        let isActive = session.settings.mode == mode
                        Button {
                            session.setMode(mode)
                        } label: {
                            Text(mode.shortName)
                                .font(.caption.weight(isActive ? .semibold : .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    isActive ? Color.accentColor.opacity(0.85) : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Contextual Quick Start/Stop for Music Sync & Screen Sync
            if session.settings.mode == .music || session.isMusicSyncActive {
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

                    switch session.musicSyncStatus {
                    case let .permissionDenied(_, message), let .unavailable(message):
                        Text(message)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    case .stopped, .listening, .controllerMicActive:
                        EmptyView()
                    }
                }
            } else if session.settings.mode == .screen {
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
        .frame(width: 288)
        .background(Color(red: 0.10, green: 0.11, blue: 0.14))
        .preferredColorScheme(.dark)
    }

    private var statusDotColor: Color {
        switch session.connectionState {
        case .connected: return .green
        case .connecting: return .orange
        case .disconnected: return .gray
        }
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
