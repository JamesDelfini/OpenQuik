import ServiceManagement
import SwiftUI
import OpenDXCore

struct SettingsPanelView: View {
    let session: OpenDXSession

    private static let logTimeFormat: Date.FormatStyle = Date.FormatStyle()
        .hour(.twoDigits(amPM: .omitted))
        .minute(.twoDigits)
        .second(.twoDigits)
        .secondFraction(.fractional(3))

    private var brightnessBinding: Binding<Double> {
        Binding(
            get: { Double(session.settings.clampedBrightness) },
            set: { session.setBrightness(Int($0.rounded())) }
        )
    }

    private var speedBinding: Binding<Double> {
        Binding(
            get: { Double(session.settings.clampedSpeed) },
            set: { session.setSpeed(Int($0.rounded())) }
        )
    }

    private var fpsBinding: Binding<Double> {
        Binding(
            get: { Double(session.settings.clampedFPS) },
            set: { session.setFPS(Int($0.rounded())) }
        )
    }

    private var ledCountBinding: Binding<Int> {
        Binding(
            get: { session.settings.clampedLEDCount },
            set: { session.setLEDCount($0) }
        )
    }

    private var colorOrderBinding: Binding<ColorOrder> {
        Binding(
            get: { session.settings.order },
            set: { session.setColorOrder($0) }
        )
    }

    private var reverseBinding: Binding<Bool> {
        Binding(
            get: { session.settings.reverse },
            set: { session.setReverse($0) }
        )
    }

    private var transportBinding: Binding<SendTransport> {
        Binding(
            get: { session.settings.transport },
            set: { session.setTransport($0) }
        )
    }

    private var debugLogBinding: Binding<Bool> {
        Binding(
            get: { session.settings.log },
            set: { session.setDebugLogEnabled($0) }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { session.settings.launchAtLogin },
            set: { session.setLaunchAtLogin($0) }
        )
    }

    private var autoOffOnSleepBinding: Binding<Bool> {
        Binding(
            get: { session.settings.autoOffOnSleep },
            set: { session.setAutoOffOnSleep($0) }
        )
    }

    private var turnOffOnQuitBinding: Binding<Bool> {
        Binding(
            get: { session.settings.turnOffOnQuit },
            set: { session.setTurnOffOnQuit($0) }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                globalOutputCard
                stripConfigurationCard
                macOSLifecycleSection
                deviceInfoCard
                debugLogCard
            }
            .padding(20)
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Settings & Diagnostics")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
            Text("Configure global strip parameters, query controller hardware info, and inspect live TX/RX protocol logs.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var globalOutputCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Global Output")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.9))

            sliderRow(
                title: "Brightness",
                valueText: "\(session.settings.clampedBrightness)%",
                binding: brightnessBinding,
                range: 0...100
            )

            sliderRow(
                title: "Speed",
                valueText: "\(session.settings.clampedSpeed)%",
                binding: speedBinding,
                range: 1...100
            )

            sliderRow(
                title: "Frame Rate (FPS)",
                valueText: "\(session.settings.clampedFPS) fps",
                binding: fpsBinding,
                range: 1...60
            )
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func sliderRow(
        title: String,
        valueText: String,
        binding: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                Spacer()
                Text(valueText)
                    .font(.subheadline.monospacedDigit().weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
            Slider(value: binding, in: range, step: 1)
        }
    }

    private var stripConfigurationCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Strip Hardware & Transport")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.9))

            // Number of LEDs (1-253)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Number of LEDs")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Text("Valid range 1–253 (auto-detected on connect when reported by controller).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    TextField("LEDs", value: ledCountBinding, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospacedDigit())
                        .frame(width: 72)
                    Stepper("", value: ledCountBinding, in: 1...253)
                        .labelsHidden()
                }
            }

            Divider().overlay(Color.white.opacity(0.08))

            // Color order (6 options)
            VStack(alignment: .leading, spacing: 8) {
                Text("Color Order")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                Picker("Color Order", selection: colorOrderBinding) {
                    ForEach(ColorOrder.allCases) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Divider().overlay(Color.white.opacity(0.08))

            // Reverse strip toggle
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reverse Strip")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Text("Mirrors LED order on the USB wire without flipping the live preview bar.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: reverseBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            Divider().overlay(Color.white.opacity(0.08))

            // Send method (SC vs RB)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Send Method")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Spacer()
                }
                Picker("Send Method", selection: transportBinding) {
                    ForEach(SendTransport.allCases) { transport in
                        Text(transport.displayName).tag(transport)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text("SC streams per-LED ranges in one frame (firmware > 1.0.2). RB uses chunked 0x86 frames for older firmware.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - macOS Lifecycle Section

    private var macOSLifecycleSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("macOS & Startup")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.9))

            // Launch at Login (SMAppService)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("Launch at Login")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white)
                            launchAtLoginStatusBadge
                        }
                        Text("Start \(AppBranding.displayName) quietly in the menu bar whenever you log into your Mac.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: launchAtLoginBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(session.launchAtLoginStatus == .unavailable)
                }

                if let message = session.launchAtLoginMessage, !message.isEmpty {
                    HStack(alignment: .center, spacing: 8) {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(session.launchAtLoginStatus == .unavailable ? Color.secondary : Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        if session.launchAtLoginStatus == .requiresApproval {
                            Button("Open Login Items…") {
                                SMAppService.openSystemSettingsLoginItems()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("Refresh") {
                                session.refreshLaunchAtLoginStatus()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }

            Divider().overlay(Color.white.opacity(0.08))

            // Auto-off on Mac/display sleep & resume on wake
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-off on Mac/display sleep & resume on wake")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Text("Turn off the LED strip and pause audio/screen capture on sleep, then restore your previous mode on wake.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: autoOffOnSleepBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            Divider().overlay(Color.white.opacity(0.08))

            // Turn strip off on Quit
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Turn strip off on Quit")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Text("Flush an all-black frame to power down the LED strip cleanly before exiting the app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: turnOffOnQuitBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .onAppear {
            session.refreshLaunchAtLoginStatus()
        }
    }

    @ViewBuilder
    private var launchAtLoginStatusBadge: some View {
        let (label, color): (String, Color) = {
            switch session.launchAtLoginStatus {
            case .enabled:
                return ("Enabled", .green)
            case .requiresApproval:
                return ("Approval Needed", .orange)
            case .disabled:
                return ("Off", .secondary)
            case .unavailable:
                return ("App Bundle Only", .secondary)
            }
        }()

        Text(label)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
    }

    private var deviceInfoCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Controller Info")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.9))
                    Text("Manually query RB 0x82 to refresh LED count, firmware version, and controller ID.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await session.requestDeviceInfo() }
                } label: {
                    HStack(spacing: 6) {
                        if session.isReadingDeviceInfo {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "info.circle")
                        }
                        Text("Read device info")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(session.isReadingDeviceInfo)
            }

            if let info = session.deviceInfo {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                    GridRow {
                        infoLabel("Device ID")
                        infoValue(info.deviceID)
                        infoLabel("Firmware")
                        infoValue("\(info.firmwareVersion) (\(info.recommendedTransport.rawValue))")
                    }
                    GridRow {
                        infoLabel("Reported LEDs")
                        infoValue("\(info.ledCount)")
                        infoLabel("Display Size")
                        infoValue("\(info.displaySizeInches)\"")
                    }
                    GridRow {
                        infoLabel("UUID")
                        infoValue(info.uuidHex)
                            .gridCellColumns(3)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if let status = session.deviceInfoStatus {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(session.deviceInfo != nil && session.connectionState.isConnected ? Color.secondary : Color.orange)
                    .textSelection(.enabled)
            } else if session.deviceInfo == nil {
                Text(session.connectionState.isConnected ? "No device info queried yet." : "Connect a controller to query device info.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func infoLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func infoValue(_ text: String) -> some View {
        Text(text)
            .font(.caption.monospaced().weight(.medium))
            .foregroundStyle(.white.opacity(0.95))
            .textSelection(.enabled)
    }

    private var debugLogCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Debug Log")
                            .font(.headline)
                            .foregroundStyle(.white.opacity(0.9))
                        if session.settings.log {
                            Text("\(session.debugLog.count) / 200")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.08), in: Capsule())
                        }
                    }
                    Text("Rolling 200-line TX/RX hex and event log. Turning off clears all recorded lines.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if session.settings.log && !session.debugLog.isEmpty {
                    Button("Clear") {
                        session.clearDebugLog()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Toggle("", isOn: debugLogBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            if session.settings.log {
                ScrollViewReader { proxy in
                    ScrollView {
                        if session.debugLog.isEmpty {
                            Text("Listening for TX/RX frames and controller events…")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 3) {
                                ForEach(session.debugLog) { entry in
                                    debugLogRow(entry)
                                        .id(entry.id)
                                }
                            }
                            .padding(10)
                        }
                    }
                    .frame(minHeight: 160, maxHeight: 240)
                    .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    )
                    .onChange(of: session.debugLog.last?.id) { _, lastID in
                        if let lastID {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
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

    private func debugLogRow(_ entry: DebugLogEntry) -> some View {
        let timestampText = Date(timeIntervalSince1970: entry.timestamp).formatted(Self.logTimeFormat)
        return HStack(alignment: .top, spacing: 8) {
            Text(timestampText)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(entry.message)
                .font(.caption2.monospaced())
                .foregroundStyle(logColor(for: entry.message))
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func logColor(for message: String) -> Color {
        if message.hasPrefix("TX ") {
            return Color.cyan.opacity(0.9)
        } else if message.hasPrefix("RX ") {
            return Color.green.opacity(0.9)
        } else {
            return Color.white.opacity(0.88)
        }
    }
}
