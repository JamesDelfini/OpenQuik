import Foundation
import Observation
import os

@MainActor
@Observable
public final class OpenDXSession {
    public internal(set) var settings: AppSettings
    public private(set) var connectionState: ConnectionState = .disconnected
    public private(set) var attachedDevices: [USBDeviceDescriptor] = []
    public private(set) var deviceInfo: DeviceInfo?
    public private(set) var previewColors: [LEDColor]
    public private(set) var stats = TelemetryStats()
    public internal(set) var debugLog: [DebugLogEntry] = []
    public internal(set) var statusMessage: String?
    public internal(set) var isMusicCaptureRunning: Bool = false
    public internal(set) var musicSyncStatus: MusicSyncStatus = .stopped
    public private(set) var isScreenCaptureRunning: Bool = false
    public internal(set) var hardwareState = HardwareModeState()
    public internal(set) var isReadingDeviceInfo: Bool = false
    public internal(set) var deviceInfoStatus: String?

    internal let environment: PlatformEnvironment
    internal let musicSyncEngine = MusicSyncEngine()
    private let rxBuffer = OSAllocatedUnfairLock(initialState: [UInt8]())
    private var sequence = SequenceGenerator()
    private var renderers: [LightingMode: any ModeRenderer] = [
        .staticColor: StaticColorRenderer(),
        .gradient: GradientRenderer(),
        .effects: SoftwareEffectsRenderer()
    ]
    private var elapsedTime: Double = 0
    private var lastTickTime: TimeInterval?
    private var orientationTestUntil: TimeInterval?
    internal var isStreamingPaused: Bool = false
    internal var isWriteInFlight: Bool = false
    private var lastSentOutput: [UInt8]?
    private var lastSendTime: TimeInterval = 0
    private var sendGeneration: UInt64 = 0
    private var fpsWindowStart: TimeInterval?
    private var sentFramesInWindow: Int = 0
    private var renderTimerToken: (any CancellableToken)?
    private var isRenderLoopRunning: Bool = false
    private var saveDebounceToken: (any CancellableToken)?
    private var nextLogID: UInt64 = 1
    private static let maxDebugLogEntries = 200
    private static let settingsSaveDebounceMs = 300

    public var isOrientationTestActive: Bool {
        guard let until = orientationTestUntil else { return false }
        return environment.clock.now < until
    }

    public init(environment: PlatformEnvironment) {
        self.environment = environment
        let loaded: AppSettings
        if let data = environment.settingsStore.load(),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            loaded = decoded
        } else {
            loaded = .default
        }
        self.settings = loaded
        self.previewColors = Array(repeating: .black, count: loaded.clampedLEDCount)
        self.attachedDevices = environment.controllerTransport.attachedDevices

        let rxLock = self.rxBuffer
        environment.controllerTransport.setEventHandler { [weak self] event in
            switch event {
            case let .receivedHIDInputReport(raw):
                let trimmed = WireProtocol.trimHIDInputReport(raw)
                guard !trimmed.isEmpty else { return }
                Self.appendRX(trimmed, to: rxLock)
                Task { @MainActor [weak self] in
                    self?.logRXBytes(trimmed)
                }
            case let .receivedSerialBytes(bytes):
                guard !bytes.isEmpty else { return }
                Self.appendRX(bytes, to: rxLock)
                Task { @MainActor [weak self] in
                    self?.logRXBytes(bytes)
                }
            case let .devicesChanged(devices):
                Task { @MainActor [weak self] in
                    self?.attachedDevices = devices
                }
            case let .disconnected(deviceID, errorDescription):
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.connectionState.connectedDevice?.id == deviceID {
                        self.connectionState = .disconnected
                        self.deviceInfo = nil
                        self.stats = TelemetryStats()
                        self.sentFramesInWindow = 0
                        self.fpsWindowStart = nil
                        if self.musicSyncStatus.isControllerMicActive {
                            self.musicSyncStatus = .stopped
                        }
                        self.invalidateFrameCache()
                        self.environment.systemLifecycle.endStreamingActivity()
                        self.statusMessage = errorDescription
                        if let errorDescription {
                            self.appendDebugLog("Disconnected: \(errorDescription)")
                        } else {
                            self.appendDebugLog("Disconnected")
                        }
                    }
                }
            }
        }
    }

    private nonisolated static func appendRX(_ bytes: [UInt8], to lock: OSAllocatedUnfairLock<[UInt8]>) {
        lock.withLock { buf in
            buf.append(contentsOf: bytes)
            if buf.count > WireProtocol.rxBufferMaxBytes {
                buf.removeFirst(buf.count - WireProtocol.rxBufferMaxBytes)
            }
        }
    }

    internal func invalidateFrameCache() {
        lastSentOutput = nil
        sendGeneration &+= 1
    }

    internal func scheduleSettingsSave() {
        saveDebounceToken?.cancel()
        let snapshot = settings
        let store = environment.settingsStore
        saveDebounceToken = environment.clock.scheduleOnce(delayMilliseconds: Self.settingsSaveDebounceMs) {
            if let data = try? JSONEncoder().encode(snapshot) {
                store.save(data)
            }
        }
    }

    public func flushPendingSettingsSave() {
        saveDebounceToken?.cancel()
        saveDebounceToken = nil
        if let data = try? JSONEncoder().encode(settings) {
            environment.settingsStore.save(data)
        }
    }

    public func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        mutate(&settings)
        scheduleSettingsSave()
    }

    public func appendDebugLog(_ message: String) {
        guard settings.log else { return }
        let entry = DebugLogEntry(
            id: nextLogID,
            timestamp: environment.clock.now,
            message: message
        )
        nextLogID &+= 1
        debugLog.append(entry)
        if debugLog.count > Self.maxDebugLogEntries {
            debugLog.removeFirst(debugLog.count - Self.maxDebugLogEntries)
        }
    }

    private func logTXFrame(_ frame: [UInt8]) {
        guard settings.log else { return }
        if frame.count <= 64 {
            let hex = frame.map { String(format: "%02x", $0) }.joined(separator: " ")
            appendDebugLog("TX \(hex)")
        } else {
            let prefix = frame.prefix(24).map { String(format: "%02x", $0) }.joined(separator: " ")
            appendDebugLog("TX \(prefix) … (\(frame.count) bytes)")
        }
    }

    private func logRXBytes(_ bytes: [UInt8]) {
        guard settings.log else { return }
        let hex = bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
        appendDebugLog("RX \(hex)")
    }

    public func setDebugLogEnabled(_ enabled: Bool) {
        settings.log = enabled
        if !enabled {
            debugLog.removeAll()
        }
        scheduleSettingsSave()
    }

    public func startDiscovery() {
        environment.controllerTransport.startDiscovery()
    }

    public func stopDiscovery() {
        environment.controllerTransport.stopDiscovery()
    }

    public func startRenderLoop() {
        isRenderLoopRunning = true
        rescheduleRenderTimer()
        if connectionState.isConnected {
            environment.systemLifecycle.beginStreamingActivity(
                reason: "Streaming real-time LED frames to USB controller"
            )
        }
    }

    public func stopRenderLoop() {
        isRenderLoopRunning = false
        renderTimerToken?.cancel()
        renderTimerToken = nil
        environment.systemLifecycle.endStreamingActivity()
    }

    private func rescheduleRenderTimer() {
        renderTimerToken?.cancel()
        renderTimerToken = nil
        guard isRenderLoopRunning else { return }
        let intervalMs = max(1, Int((1000.0 / Double(settings.clampedFPS)).rounded()))
        renderTimerToken = environment.clock.scheduleRepeating(intervalMilliseconds: intervalMs) { [weak self] in
            Task { @MainActor [weak self] in
                await self?.renderTick()
            }
        }
    }

    public func connect(to device: USBDeviceDescriptor, queryDeviceInfo: Bool = true) async throws {
        if connectionState.isConnected {
            await environment.controllerTransport.close()
            deviceInfo = nil
        }
        connectionState = .connecting(device)
        do {
            try await environment.controllerTransport.open(device: device)
        } catch {
            connectionState = .disconnected
            throw error
        }
        connectionState = .connected(device)
        settings.connType = device.transportKind
        scheduleSettingsSave()
        invalidateFrameCache()
        fpsWindowStart = environment.clock.now
        sentFramesInWindow = 0
        if isRenderLoopRunning {
            environment.systemLifecycle.beginStreamingActivity(
                reason: "Streaming real-time LED frames to USB controller"
            )
        }
        if queryDeviceInfo {
            _ = await readDeviceInfo()
        }
    }

    @discardableResult
    public func connectPreferredDevice(queryDeviceInfo: Bool = true) async -> Bool {
        let candidates = attachedDevices
        let preferred = candidates.first(where: { $0.transportKind == settings.connType })
            ?? candidates.first(where: { $0.transportKind == settings.connType.opposite })
        guard let target = preferred else { return false }
        do {
            try await connect(to: target, queryDeviceInfo: queryDeviceInfo)
            return true
        } catch {
            statusMessage = "Could not connect to \(target.name): \(error.localizedDescription)"
            appendDebugLog("Connect failed: \(error.localizedDescription)")
            return false
        }
    }

    public func disconnect() async {
        await environment.controllerTransport.close()
        connectionState = .disconnected
        deviceInfo = nil
        stats = TelemetryStats()
        sentFramesInWindow = 0
        fpsWindowStart = nil
        if musicSyncStatus.isControllerMicActive {
            musicSyncStatus = .stopped
        }
        invalidateFrameCache()
        environment.systemLifecycle.endStreamingActivity()
    }

    @discardableResult
    public func readDeviceInfo() async -> DeviceInfo? {
        guard let device = connectionState.connectedDevice else { return nil }
        isStreamingPaused = true
        defer { isStreamingPaused = false }

        rxBuffer.withLock { $0.removeAll(keepingCapacity: true) }
        let reqFrame = WireProtocol.rbFrame(action: .readDeviceInfo, seq: sequence.next())
        let reqSeq = reqFrame[3]

        do {
            try await sendWireFrame(reqFrame, to: device)
        } catch {
            return nil
        }

        let deadline = environment.clock.now + Double(WireProtocol.deviceInfoTimeoutMilliseconds) / 1000.0
        var resolved: DeviceInfo?

        while true {
            let snapshot = rxBuffer.withLock { $0 }
            let match = WireProtocol.findDeviceInfoReply(in: snapshot, expectedSeq: reqSeq)
            if let exact = match.exact {
                resolved = exact
                break
            }
            let remaining = deadline - environment.clock.now
            if remaining <= 0 {
                resolved = match.fallback
                break
            }
            let stepMs = max(1, min(10, Int((remaining * 1000.0).rounded(.up))))
            await environment.clock.sleep(milliseconds: stepMs)
        }

        if let info = resolved {
            deviceInfo = info
            if (1...253).contains(info.ledCount) {
                settings.ledCount = info.ledCount
            }
            settings.transport = info.recommendedTransport
            invalidateFrameCache()
            scheduleSettingsSave()
            appendDebugLog("Device info: id=\(info.deviceID) leds=\(info.ledCount) fw=\(info.firmwareVersion)")
        }
        return resolved
    }

    public func sendRawRBCommand(action: ProtocolAction, payload: [UInt8] = []) async throws {
        guard let device = connectionState.connectedDevice else { return }
        let frame = WireProtocol.rbFrame(action: action, payload: payload, seq: sequence.next())
        try await sendWireFrame(frame, to: device)
    }

    public func registerRenderer(_ renderer: any ModeRenderer, for mode: LightingMode) {
        renderers[mode] = renderer
    }

    public func resetRenderer(for mode: LightingMode) {
        renderers[mode]?.reset()
    }

    public func setMode(_ mode: LightingMode) {
        if mode == .hardware && settings.mode != .hardware {
            hardwareState.previousMode = settings.mode
        }
        settings.mode = mode
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setPower(_ power: Bool) {
        settings.power = power
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func togglePower() {
        setPower(!settings.power)
    }

    public func setBrightness(_ brightness: Int) {
        settings.brightness = max(0, min(100, brightness))
        scheduleSettingsSave()
    }

    public func setSpeed(_ speed: Int) {
        settings.speed = max(1, min(100, speed))
        scheduleSettingsSave()
    }

    public func setFPS(_ fps: Int) {
        let clamped = max(1, min(60, fps))
        if settings.fps != clamped {
            settings.fps = clamped
            if isRenderLoopRunning {
                rescheduleRenderTimer()
            }
            scheduleSettingsSave()
        }
    }

    public func setColorOrder(_ order: ColorOrder) {
        settings.order = order
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setReverse(_ reverse: Bool) {
        settings.reverse = reverse
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setLEDCount(_ count: Int) {
        let clamped = max(1, min(253, count))
        let changed = settings.ledCount != clamped
        settings.ledCount = clamped
        if previewColors.count != clamped {
            previewColors = Array(repeating: .black, count: clamped)
        }
        if changed {
            for mode in renderers.keys {
                renderers[mode]?.reset()
            }
        }
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setTransport(_ transport: SendTransport) {
        settings.transport = transport
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setStaticColor(_ color: LEDColor) {
        settings.color = color
        settings.mode = .staticColor
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func selectStaticSwatch(_ swatch: StaticColorSwatch) {
        setStaticColor(swatch.color)
    }

    public func startScreenSync() async {
        settings.mode = .screen
        isScreenCaptureRunning = true
        scheduleSettingsSave()
    }

    public func stopScreenSync() async {
        await environment.screenCapture.stopCapture()
        isScreenCaptureRunning = false
    }

    public func triggerOrientationTest(duration: TimeInterval = 3.0) {
        orientationTestUntil = environment.clock.now + duration
        invalidateFrameCache()
    }

    private func renderModeColors(context: RenderContext) -> [LEDColor] {
        if var renderer = renderers[settings.mode] {
            let result = renderer.render(context: context)
            renderers[settings.mode] = renderer
            return result
        }
        // Fallback for modes whose renderers are implemented in downstream tickets (03-05)
        switch settings.mode {
        case .staticColor:
            return Array(repeating: settings.color, count: context.ledCount)
        case .gradient:
            return Array(repeating: settings.grad1, count: context.ledCount)
        case .effects:
            return Array(repeating: settings.eff1, count: context.ledCount)
        case .music:
            return renderMusicColors(context: context)
        case .screen, .hardware:
            return Array(repeating: .black, count: context.ledCount)
        }
    }

    private func sendWireFrame(_ frame: [UInt8], to device: USBDeviceDescriptor) async throws {
        logTXFrame(frame)
        switch device.transportKind {
        case .hid:
            let reports = WireProtocol.splitHIDOutputReports(frame)
            for (idx, report) in reports.enumerated() {
                try await environment.controllerTransport.sendHIDOutputReport(report)
                if idx + 1 < reports.count {
                    await environment.clock.sleep(milliseconds: WireProtocol.hidContinuationDelayMilliseconds)
                }
            }
        case .serial:
            try await environment.controllerTransport.sendSerialBytes(frame)
        }
    }

    public func renderTick() async {
        let now = environment.clock.now
        let dt: Double
        if let last = lastTickTime {
            dt = min(0.25, max(0, now - last))
        } else {
            dt = 0
        }
        lastTickTime = now
        elapsedTime += dt

        let n = settings.clampedLEDCount
        var overrideActive = false
        let rawColors: [LEDColor]
        if let until = orientationTestUntil {
            if now < until {
                overrideActive = true
                rawColors = RenderPipeline.orientationTestColors(ledCount: n)
            } else {
                orientationTestUntil = nil
                invalidateFrameCache()
                let ctx = RenderContext(ledCount: n, time: elapsedTime, dt: dt, settings: settings)
                rawColors = renderModeColors(context: ctx)
            }
        } else {
            let ctx = RenderContext(ledCount: n, time: elapsedTime, dt: dt, settings: settings)
            rawColors = renderModeColors(context: ctx)
        }

        let finalized = RenderPipeline.finalize(
            colors: rawColors,
            ledCount: n,
            power: settings.power,
            brightness: settings.clampedBrightness,
            reverse: settings.reverse,
            colorOrder: settings.order
        )
        previewColors = finalized.previewColors

        updateFPSWindowIfNeeded(now: now)

        guard let device = connectionState.connectedDevice,
              !isStreamingPaused,
              !isWriteInFlight else {
            return
        }

        if settings.mode == .hardware && !overrideActive {
            await tickMusicHardwareFeedIfNeeded(now: now)
            return
        }

        if let lastSent = lastSentOutput,
           lastSent == finalized.wireRGB,
           (now - lastSendTime) < 1.0 {
            return
        }

        let groups = WireProtocol.toGroups(rgb: finalized.wireRGB, ledCount: n)
        let frames: [[UInt8]]
        let interFrameDelayMs: Int
        switch settings.transport {
        case .sc:
            frames = [WireProtocol.scFrame(groups: groups, seq: sequence.next())]
            interFrameDelayMs = 0
        case .rb:
            frames = WireProtocol.rbSectionLEDFrames(groups: groups, sequence: &sequence)
            interFrameDelayMs = WireProtocol.rbChunkDelayMilliseconds
        }

        let capturedGeneration = sendGeneration
        isWriteInFlight = true
        defer { isWriteInFlight = false }

        var totalBytes = 0
        do {
            for (idx, frame) in frames.enumerated() {
                try await sendWireFrame(frame, to: device)
                totalBytes += frame.count
                if interFrameDelayMs > 0 && idx + 1 < frames.count {
                    await environment.clock.sleep(milliseconds: interFrameDelayMs)
                }
            }
        } catch {
            return
        }

        let sentAt = environment.clock.now
        if sendGeneration == capturedGeneration {
            lastSentOutput = finalized.wireRGB
            lastSendTime = sentAt
        }
        stats.bytesPerFrame = totalBytes
        sentFramesInWindow += 1
        updateFPSWindowIfNeeded(now: sentAt)
    }

    private func updateFPSWindowIfNeeded(now: TimeInterval) {
        guard let start = fpsWindowStart else {
            fpsWindowStart = now
            return
        }
        if now - start >= 1.0 {
            stats.sentFPS = sentFramesInWindow
            sentFramesInWindow = 0
            fpsWindowStart = now
        }
    }
}
