import AppKit
import CoreGraphics
import OpenDXCore
import SwiftUI

struct ScreenSyncPanelView: View {
    let session: OpenDXSession

    private var selectedDisplayBinding: Binding<UInt32> {
        Binding(
            get: {
                session.selectedDisplayID ?? session.availableDisplays.first?.displayID ?? 0
            },
            set: { newID in
                Task { await session.selectDisplay(id: newID) }
            }
        )
    }

    private var syncStyleBinding: Binding<ScreenSyncStyle> {
        Binding(
            get: { session.settings.syncStyle },
            set: { session.setScreenSyncStyle($0) }
        )
    }

    private var smoothBinding: Binding<Double> {
        Binding(
            get: { Double(session.settings.smooth) },
            set: { session.setScreenSmoothing(Int($0.rounded())) }
        )
    }

    private var satBoostBinding: Binding<Double> {
        Binding(
            get: { Double(session.settings.satBoost) },
            set: { session.setScreenSaturationBoost(Int($0.rounded())) }
        )
    }

    private var depthBinding: Binding<Double> {
        Binding(
            get: { Double(session.settings.depth) },
            set: { session.setScreenEdgeDepth(Int($0.rounded())) }
        )
    }

    private var blackCutBinding: Binding<Double> {
        Binding(
            get: { Double(session.settings.blackCut) },
            set: { session.setScreenBlackCutoff(Int($0.rounded())) }
        )
    }

    private var startCornerBinding: Binding<StartCorner> {
        Binding(
            get: { session.settings.screenLayout.start },
            set: { session.setScreenLayoutStartCorner($0) }
        )
    }

    private var walkDirectionBinding: Binding<WalkDirection> {
        Binding(
            get: { session.settings.screenLayout.direction },
            set: { session.setScreenLayoutDirection($0) }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerRow
                if let bannerMessage = activeBannerMessage {
                    statusBanner(message: bannerMessage)
                }
                displaySelectorCard
                monitorPreviewCard
                tuningCard
                layoutCard
            }
            .padding(20)
        }
        .task {
            await session.refreshDisplays()
        }
    }

    private var activeBannerMessage: String? {
        if let err = session.screenSyncError {
            return err
        }
        if !session.hasScreenRecordingPermission {
            return OpenDXSession.screenRecordingPermissionMessage
        }
        return nil
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Screen Sync")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                Text("Capture a macOS display at 128×72 via ScreenCaptureKit for low-latency ambilight.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            statusPill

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
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(session.isScreenCaptureRunning ? .red : .accentColor)
        }
    }

    private var statusPill: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 8, height: 8)
            Text(session.screenSyncStatus)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.06), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
    }

    private var statusDotColor: Color {
        if session.isScreenCaptureRunning { return .green }
        if session.screenSyncError != nil || !session.hasScreenRecordingPermission { return .orange }
        return .gray
    }

    private func statusBanner(message: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if !session.hasScreenRecordingPermission {
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }

    private var displaySelectorCard: some View {
        panelCard(title: "Display") {
            HStack(spacing: 10) {
                if session.availableDisplays.isEmpty {
                    Text("No connected displays detected.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    Picker("Target Display", selection: selectedDisplayBinding) {
                        ForEach(session.availableDisplays) { display in
                            Text(displayLabel(for: display))
                                .tag(display.displayID)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button {
                    Task { await session.refreshDisplays() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func displayLabel(for display: DisplayDescriptor) -> String {
        let mainSuffix = display.isMain ? " · Main" : ""
        return "\(display.name) (\(display.width)×\(display.height)\(mainSuffix))"
    }

    private var monitorPreviewCard: some View {
        panelCard(title: "Monitor Preview & LED Mapping") {
            VStack(alignment: .leading, spacing: 12) {
                ScreenSyncMonitorPreview(
                    frame: session.latestScreenFrame,
                    placements: session.screenLEDPlacements,
                    previewColors: session.previewColors,
                    syncStyle: session.settings.syncStyle,
                    depthPercent: session.settings.depth,
                    isOrientationTestActive: session.isOrientationTestActive
                )
                .frame(maxWidth: .infinity)
                .frame(height: 230)

                HStack(spacing: 12) {
                    Button {
                        session.triggerOrientationTest()
                    } label: {
                        Label(
                            session.isOrientationTestActive
                                ? "Testing LEDs 1–5 White…"
                                : "Light LEDs 1–5 white",
                            systemImage: "flashlight.on.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(session.isOrientationTestActive ? .orange : Color.white.opacity(0.18))
                    .controlSize(.small)

                    Text("Lights LEDs 1–5 white and the last LED red for 3 seconds to confirm strip start & direction.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var tuningCard: some View {
        panelCard(title: "Sampling & Color Tuning") {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Style")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.9))
                    Spacer()
                    Picker("Sync Style", selection: syncStyleBinding) {
                        ForEach(ScreenSyncStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 320)
                }

                tuningSlider(
                    title: "Smoothing",
                    valueText: "\(session.settings.smooth)%",
                    binding: smoothBinding,
                    range: 0...95
                )

                tuningSlider(
                    title: "Saturation boost",
                    valueText: "\(session.settings.satBoost)%",
                    binding: satBoostBinding,
                    range: 0...100
                )

                tuningSlider(
                    title: "Edge depth",
                    valueText: "\(session.settings.depth)%",
                    binding: depthBinding,
                    range: 3...40
                )
                .opacity(session.settings.syncStyle == .edges ? 1.0 : 0.45)

                tuningSlider(
                    title: "Black cutoff",
                    valueText: "\(session.settings.blackCut)",
                    binding: blackCutBinding,
                    range: 0...60
                )
            }
        }
    }

    private func tuningSlider(
        title: String,
        valueText: String,
        binding: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Slider(value: binding, in: range, step: 1)
                .controlSize(.small)
        }
    }

    private var layoutCard: some View {
        panelCard(title: "Perimeter LED Layout") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Button("3 sides (L/T/R)") {
                        session.applyAutoScreenLayout(sides: 3)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("4 sides") {
                        session.applyAutoScreenLayout(sides: 4)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Text("Total: \(session.settings.screenLayout.totalLEDs) / \(session.settings.clampedLEDCount) LEDs")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(
                            session.screenLayoutMismatchWarning == nil ? Color.secondary : Color.orange
                        )
                }

                if let warning = session.screenLayoutMismatchWarning {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(warning)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12)
                    ],
                    spacing: 10
                ) {
                    sideCountField(
                        title: "Left",
                        value: Binding(
                            get: { session.settings.screenLayout.left },
                            set: { session.setScreenLayoutSides(left: $0) }
                        )
                    )
                    sideCountField(
                        title: "Top",
                        value: Binding(
                            get: { session.settings.screenLayout.top },
                            set: { session.setScreenLayoutSides(top: $0) }
                        )
                    )
                    sideCountField(
                        title: "Right",
                        value: Binding(
                            get: { session.settings.screenLayout.right },
                            set: { session.setScreenLayoutSides(right: $0) }
                        )
                    )
                    sideCountField(
                        title: "Bottom",
                        value: Binding(
                            get: { session.settings.screenLayout.bottom },
                            set: { session.setScreenLayoutSides(bottom: $0) }
                        )
                    )
                }

                Divider().overlay(Color.white.opacity(0.08))

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("First LED corner")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Picker("First LED corner", selection: startCornerBinding) {
                            ForEach(StartCorner.allCases) { corner in
                                Text(corner.displayName).tag(corner)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: 180, alignment: .leading)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Walking direction")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Picker("Walking direction", selection: walkDirectionBinding) {
                            ForEach(WalkDirection.allCases) { dir in
                                Text(dir.displayName).tag(dir)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 260)
                    }

                    Spacer()
                }
            }
        }
    }

    private func sideCountField(title: String, value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField(
                    title,
                    value: value,
                    format: .number.grouping(.never)
                )
                .textFieldStyle(.roundedBorder)
                .font(.body.monospacedDigit())
                .frame(minWidth: 44)

                Stepper("", value: value, in: 0...253)
                    .labelsHidden()
                    .controlSize(.small)
            }
        }
    }

    private func panelCard<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.white.opacity(0.9))
            content()
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct ScreenSyncMonitorPreview: View {
    let frame: ScreenFrame?
    let placements: [ScreenLEDPlacement]
    let previewColors: [LEDColor]
    let syncStyle: ScreenSyncStyle
    let depthPercent: Int
    let isOrientationTestActive: Bool

    var body: some View {
        Canvas { context, size in
            let insetX: CGFloat = 24
            let insetY: CGFloat = 22
            let availW = max(1, size.width - insetX * 2)
            let availH = max(1, size.height - insetY * 2)
            let aspect: CGFloat = 16.0 / 9.0
            let screenW = min(availW, availH * aspect)
            let screenH = screenW / aspect
            let screenRect = CGRect(
                x: (size.width - screenW) / 2.0,
                y: (size.height - screenH) / 2.0,
                width: screenW,
                height: screenH
            )

            // Monitor outer bezel shadow / frame
            let bezelRect = screenRect.insetBy(dx: -8, dy: -8)
            let bezelPath = Path(roundedRect: bezelRect, cornerRadius: 10)
            context.fill(bezelPath, with: .color(Color(red: 0.05, green: 0.06, blue: 0.08)))
            context.stroke(bezelPath, with: .color(.white.opacity(0.14)), lineWidth: 1.5)

            // Captured frame or dark placeholder screen interior
            let screenClip = Path(roundedRect: screenRect, cornerRadius: 4)
            context.drawLayer { layerCtx in
                layerCtx.clip(to: screenClip)
                if let frame, let cgImage = Self.makeCGImage(from: frame) {
                    layerCtx.draw(Image(decorative: cgImage, scale: 1.0), in: screenRect)
                } else {
                    layerCtx.fill(
                        Path(screenRect),
                        with: .linearGradient(
                            Gradient(colors: [
                                Color(red: 0.10, green: 0.12, blue: 0.16),
                                Color(red: 0.07, green: 0.08, blue: 0.11)
                            ]),
                            startPoint: CGPoint(x: screenRect.minX, y: screenRect.minY),
                            endPoint: CGPoint(x: screenRect.maxX, y: screenRect.maxY)
                        )
                    )
                    let hint = Text("Start Screen Sync to preview captured display")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.45))
                    layerCtx.draw(hint, at: CGPoint(x: screenRect.midX, y: screenRect.midY))
                }

                // Subtle sampling-depth boundary guide in edges mode
                if syncStyle == .edges {
                    let d = CGFloat(max(3, min(40, depthPercent))) / 100.0
                    let innerRect = CGRect(
                        x: screenRect.minX + screenRect.width * d,
                        y: screenRect.minY + screenRect.height * d,
                        width: max(0, screenRect.width * (1 - 2 * d)),
                        height: max(0, screenRect.height * (1 - 2 * d))
                    )
                    layerCtx.stroke(
                        Path(innerRect),
                        with: .color(.white.opacity(0.22)),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                    )
                }
            }
            context.stroke(screenClip, with: .color(.white.opacity(0.2)), lineWidth: 1)

            // Perimeter LED dots
            let dotRadius: CGFloat = placements.count > 80 ? 3.5 : 5.0
            for placement in placements {
                let pt = CGPoint(
                    x: screenRect.minX + CGFloat(placement.x) * screenRect.width,
                    y: screenRect.minY + CGFloat(placement.y) * screenRect.height
                )
                let fillColor: Color
                if placement.index < previewColors.count {
                    fillColor = previewColors[placement.index].swiftUIColor
                } else {
                    fillColor = Color.gray.opacity(0.45)
                }

                let isFirst = placement.index == 0
                let isLast = placement.index == previewColors.count - 1 && previewColors.count > 5
                let r = isFirst ? dotRadius + 2.0 : dotRadius
                let dotRect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                let dotPath = Path(ellipseIn: dotRect)

                context.fill(dotPath, with: .color(fillColor))
                context.stroke(
                    dotPath,
                    with: .color(
                        isFirst
                            ? Color.yellow
                            : (isOrientationTestActive && isLast ? Color.red : Color.white.opacity(0.7))
                    ),
                    lineWidth: isFirst ? 2.0 : 1.0
                )
            }

            // Highlight LED #1 with a crisp "#1" badge & direction indicator toward LED #2
            if let first = placements.first {
                let p1 = CGPoint(
                    x: screenRect.minX + CGFloat(first.x) * screenRect.width,
                    y: screenRect.minY + CGFloat(first.y) * screenRect.height
                )

                // Draw direction line from LED #1 toward LED #2
                if placements.count > 1 {
                    let second = placements[1]
                    let p2 = CGPoint(
                        x: screenRect.minX + CGFloat(second.x) * screenRect.width,
                        y: screenRect.minY + CGFloat(second.y) * screenRect.height
                    )
                    var dirPath = Path()
                    dirPath.move(to: p1)
                    dirPath.addLine(to: p2)
                    context.stroke(dirPath, with: .color(.yellow.opacity(0.85)), lineWidth: 2)
                }

                // Anchor "#1" badge slightly inward toward center of screen so it's always readable
                let dx: CGFloat = first.x < 0.2 ? 18 : (first.x > 0.8 ? -18 : 0)
                let dy: CGFloat = first.y < 0.2 ? 16 : (first.y > 0.8 ? -16 : 0)
                let badgeCenter = CGPoint(x: p1.x + dx, y: p1.y + dy)
                let badgeRect = CGRect(x: badgeCenter.x - 13, y: badgeCenter.y - 9, width: 26, height: 18)
                let badgePath = Path(roundedRect: badgeRect, cornerRadius: 5)
                context.fill(badgePath, with: .color(Color.yellow))
                let label = Text("#1")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.black)
                context.draw(label, at: badgeCenter)
            }
        }
    }

    private static func makeCGImage(from frame: ScreenFrame) -> CGImage? {
        let width = frame.width
        let height = frame.height
        let pixelCount = width * height
        let expectedBytes = pixelCount * 3
        guard width > 0, height > 0, frame.rgbBytes.count >= expectedBytes else {
            return nil
        }

        var rgba = [UInt8](repeating: 255, count: pixelCount * 4)
        frame.rgbBytes.withUnsafeBufferPointer { src in
            rgba.withUnsafeMutableBufferPointer { dst in
                guard let s = src.baseAddress, let d = dst.baseAddress else { return }
                for i in 0..<pixelCount {
                    let sIdx = i * 3
                    let dIdx = i * 4
                    d[dIdx] = s[sIdx]
                    d[dIdx + 1] = s[sIdx + 1]
                    d[dIdx + 2] = s[sIdx + 2]
                    d[dIdx + 3] = 255
                }
            }
        }

        let data = Data(rgba)
        guard let provider = CGDataProvider(data: data as CFData) else {
            return nil
        }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}
