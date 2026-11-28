import Foundation
import Observation
import os

@MainActor
@Observable
public final class OpenQuikSession {
    public internal(set) var settings: AppSettings
    public internal(set) var connectionState: ConnectionState = .disconnected
    public internal(set) var attachedDevices: [USBDeviceDescriptor] = []
    public internal(set) var deviceInfo: DeviceInfo?
    public internal(set) var previewColors: [LEDColor]
    public internal(set) var stats = TelemetryStats()
    public internal(set) var debugLog: [DebugLogEntry] = []
    public internal(set) var statusMessage: String?
    public internal(set) var isMusicCaptureRunning: Bool = false
    public internal(set) var musicSyncStatus: MusicSyncStatus = .stopped
    public internal(set) var availableAudioTargets: [AudioTargetApplication] = []
    public internal(set) var isScreenCaptureRunning: Bool = false
    public internal(set) var hardwareState = HardwareModeState()
    public internal(set) var isReadingDeviceInfo: Bool = false
    public internal(set) var deviceInfoStatus: String?
    public internal(set) var shouldOpenMainWindowOnLaunch: Bool = false
    public internal(set) var launchAtLoginStatus: LaunchAtLoginStatus = .disabled
    public internal(set) var launchAtLoginMessage: String?
    public internal(set) var isSystemAsleep: Bool = false
    public internal(set) var musicDimmingCompareClassic: Bool = false
    public internal(set) var musicDimmingTelemetry: MusicDimmingTelemetry = .empty

    internal var lastMusicTelemetryUpdateTime: TimeInterval = -1
    internal var musicCaptureGeneration: UInt64 = 0
    internal var desiredMusicCaptureGeneration: UInt64?
    internal var armedMusicWaitUserInitiated: Bool = false
    internal var activeAudioTargetReconcileGeneration: UInt64?
    internal var pendingAudioTargetReconcile: Bool = false

    internal let environment: PlatformEnvironment
    internal let screenSyncState = ScreenSyncState()
    internal let renderKernel: RenderKernel
    internal var isLifecycleObserving: Bool = false
    internal var isTerminating: Bool = false
    internal var pendingDeviceMusicAutoResume: Bool = false
    internal var pendingHardwareEffectRestore: HardwareEffectSnapshot?
    internal var isHardwareLightTurnedOff: Bool = false
    internal var hardwarePowerGeneration: UInt64 = 0
    internal var preSleepSnapshot: PreSleepSnapshot?
    internal var sleepSuspendedStreaming: Bool = false
    internal var isStreamingActivityAsserted: Bool = false
    internal let rxBuffer = OSAllocatedUnfairLock(initialState: [UInt8]())
    internal var sequence = SequenceGenerator()
    private let liveTickInFlight = OSAllocatedUnfairLock(initialState: false)
    private var elapsedTime: Double = 0
    private var lastTickTime: TimeInterval?
    private var orientationTestUntil: TimeInterval?
    internal var streamingPauseCount: Int = 0 {
        didSet { updateStreamingActivityAssertion() }
    }
    internal var isStreamingPaused: Bool { streamingPauseCount > 0 }
    internal var isWriteInFlight: Bool = false
    private var writeGateWaiters: [CheckedContinuation<Void, Never>] = []
    private var lastSentOutput: [UInt8]?
    private var lastSendTime: TimeInterval = 0
    private var sendGeneration: UInt64 = 0
    var fpsWindowStart: TimeInterval?
    var sentFramesInWindow: Int = 0
    private var renderTimerToken: (any CancellableToken)?
    var isRenderLoopRunning: Bool = false
    private var saveDebounceToken: (any CancellableToken)?
    private var nextLogID: UInt64 = 1
    var isDiscoveryActive: Bool = false
    var userDisconnectedManually: Bool = false
    var connectionGeneration: UInt64 = 0
    var consecutiveWriteErrors: Int = 0
    var autoConnectTask: Task<Void, Never>?
    private static let maxDebugLogEntries = 200
    private static let settingsSaveDebounceMs = 300

    public var isOrientationTestActive: Bool {
        guard let until = orientationTestUntil else { return false }
        return environment.clock.now < until
    }

    public init(environment: PlatformEnvironment) {
        self.environment = environment
        self.renderKernel = RenderKernel(screenFrameBox: screenSyncState.frameBox)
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
        self.launchAtLoginStatus = environment.systemLifecycle.launchAtLoginStatus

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
                    await self?.handleDevicesChanged(devices)
                }
            case let .disconnected(deviceID, errorDescription):
                Task { @MainActor [weak self] in
                    await self?.handleTransportDisconnected(deviceID: deviceID, errorDescription: errorDescription)
                }
            case let .diagnostic(message):
                Task { @MainActor [weak self] in
                    self?.appendDebugLog(message)
                }
            }
        }

        configureAudioTargets()
        configureScreenSync()
        configureLifecycle()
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
            timestamp: environment.clock.wallClockNow(),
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

    public func startRenderLoop() {
        isRenderLoopRunning = true
        rescheduleRenderTimer()
        updateStreamingActivityAssertion()
    }

    public func stopRenderLoop() {
        isRenderLoopRunning = false
        renderTimerToken?.cancel()
        renderTimerToken = nil
        updateStreamingActivityAssertion()
    }

    private func rescheduleRenderTimer() {
        renderTimerToken?.cancel()
        renderTimerToken = nil
        guard isRenderLoopRunning else { return }
        let intervalMs = max(1, Int((1000.0 / Double(settings.clampedFPS)).rounded()))
        let tickGuard = liveTickInFlight
        renderTimerToken = environment.clock.scheduleRepeating(intervalMilliseconds: intervalMs) { [weak self] in
            let acquired = tickGuard.withLock { busy -> Bool in
                if busy { return false }
                busy = true
                return true
            }
            guard acquired else { return }
            Task { @MainActor [weak self] in
                defer { tickGuard.withLock { $0 = false } }
                await self?.performRenderTick(offloadCompute: true)
            }
        }
    }

    internal func tryWithSerializedWireWrite<T>(_ body: @MainActor () async throws -> T) async rethrows -> T? {
        guard !isWriteInFlight else { return nil }
        isWriteInFlight = true
        defer { releaseWriteGate() }
        return try await body()
    }

    internal func withSerializedWireWrite<T>(_ body: @MainActor () async throws -> T) async rethrows -> T {
        await acquireWriteGate()
        defer { releaseWriteGate() }
        return try await body()
    }

    private func acquireWriteGate() async {
        if !isWriteInFlight {
            isWriteInFlight = true
            return
        }
        await withCheckedContinuation { continuation in
            writeGateWaiters.append(continuation)
        }
    }

    private func releaseWriteGate() {
        if !writeGateWaiters.isEmpty {
            let next = writeGateWaiters.removeFirst()
            next.resume()
        } else {
            isWriteInFlight = false
        }
    }

    public func sendRawRBCommand(action: ProtocolAction, payload: [UInt8] = []) async throws {
        guard let device = connectionState.connectedDevice else { return }
        let capturedGeneration = connectionGeneration
        try await withSerializedWireWrite {
            guard connectionGeneration == capturedGeneration,
                  connectionState.connectedDevice?.id == device.id else {
                return
            }
            let frame = WireProtocol.rbFrame(action: action, payload: payload, seq: sequence.next())
            try await sendWireFrame(frame, to: device)
        }
    }

    public func registerRenderer(_ renderer: any ModeRenderer, for mode: LightingMode) {
        renderKernel.registerRenderer(renderer, for: mode)
    }

    public func resetRenderer(for mode: LightingMode) {
        renderKernel.resetRenderer(for: mode)
    }

    public func setMode(_ mode: LightingMode) {
        if mode == .hardware && settings.mode != .hardware {
            hardwareState.previousMode = settings.mode
        }
        if mode != .music {
            disarmWaitingMusicSyncIfNeeded()
        }
        settings.mode = mode
        settings.hardwareMusicSyncActive = false
        pendingDeviceMusicAutoResume = false
        pendingHardwareEffectRestore = nil
        hardwarePowerGeneration &+= 1
        if mode != .hardware {
            isHardwareLightTurnedOff = false
        }
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setPower(_ power: Bool) {
        let changed = settings.power != power
        settings.power = power
        invalidateFrameCache()
        scheduleSettingsSave()

        guard settings.mode == .hardware,
              changed || (power && isHardwareLightTurnedOff) else {
            return
        }
        hardwarePowerGeneration &+= 1
        let targetGen = hardwarePowerGeneration
        let shouldRestoreMusic = settings.hardwareMusicSyncActive
        let musicIdx = settings.devMusicIdx
        let effectType = hardwareState.effectType
        let effectIndex = hardwareState.effectIndex
        isHardwareLightTurnedOff = !power

        guard connectionState.isConnected, !isSystemAsleep, !isTerminating else {
            return
        }
        Task { @MainActor [weak self] in
            guard let self,
                  self.hardwarePowerGeneration == targetGen,
                  self.settings.mode == .hardware,
                  self.settings.power == power,
                  !self.isSystemAsleep,
                  !self.isTerminating else {
                return
            }
            if power {
                let payload: [UInt8] = shouldRestoreMusic
                    ? [3, UInt8(max(0, min(255, musicIdx)) & 0xFF)]
                    : [UInt8(max(0, min(255, effectType))), UInt8(max(0, min(255, effectIndex)))]
                do {
                    try await self.sendRawRBCommand(action: .setLedEffect, payload: payload)
                } catch {
                    let message = "Failed to restore hardware light on power-on: \(error.localizedDescription)"
                    self.statusMessage = message
                    self.appendDebugLog(message)
                }
            } else {
                do {
                    try await self.sendRawRBCommand(action: .turnOffLight, payload: [])
                } catch {
                    let message = "Failed to turn off hardware light: \(error.localizedDescription)"
                    self.statusMessage = message
                    self.appendDebugLog(message)
                }
            }
        }
    }

    public func togglePower() {
        setPower(!settings.power)
    }

    public func setBrightness(_ brightness: Int) {
        let clamped = max(0, min(100, brightness))
        guard settings.brightness != clamped else { return }
        settings.brightness = clamped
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
            renderKernel.resetAllRenderers()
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
        disarmWaitingMusicSyncIfNeeded()
        settings.color = color
        settings.mode = .staticColor
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func selectStaticSwatch(_ swatch: StaticColorSwatch) {
        setStaticColor(swatch.color)
    }

    public func triggerOrientationTest(duration: TimeInterval = 3.0) {
        orientationTestUntil = environment.clock.now + duration
        invalidateFrameCache()
    }

    /// Encodes finalized wire RGB bytes using the active transport (`SC` or chunked `RB 0x86`)
    /// and transmits all frames sequentially. Caller MUST hold the serialized write gate.
    internal func encodeAndSendLEDFrames(
        wireRGB: [UInt8],
        ledCount: Int,
        to device: USBDeviceDescriptor
    ) async throws -> Int {
        let groups = WireProtocol.toGroups(rgb: wireRGB, ledCount: ledCount)
        return try await sendLEDGroups(groups, to: device)
    }

    /// Transmits pre-compressed 5-byte LED groups using the active transport (`SC` or chunked `RB 0x86`).
    /// Caller MUST hold the serialized write gate.
    internal func sendLEDGroups(
        _ groups: [UInt8],
        to device: USBDeviceDescriptor
    ) async throws -> Int {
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

        var totalBytes = 0
        for (idx, frame) in frames.enumerated() {
            try await sendWireFrame(frame, to: device)
            totalBytes += frame.count
            if interFrameDelayMs > 0 && idx + 1 < frames.count {
                await environment.clock.sleep(milliseconds: interFrameDelayMs)
            }
        }
        return totalBytes
    }

    func sendWireFrame(_ frame: [UInt8], to device: USBDeviceDescriptor) async throws {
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
        await performRenderTick(offloadCompute: false)
    }

    private func performRenderTick(offloadCompute: Bool) async {
        let now = environment.clock.now
        let n = settings.clampedLEDCount
        if isSystemAsleep || isTerminating {
            let black = Array(repeating: LEDColor.black, count: n)
            if previewColors != black {
                previewColors = black
            }
            lastTickTime = now
            return
        }

        let dt: Double
        if let last = lastTickTime {
            dt = min(0.25, max(0, now - last))
        } else {
            dt = 0
        }
        lastTickTime = now
        elapsedTime += dt

        var overrideActive = false
        if let until = orientationTestUntil {
            if now < until {
                overrideActive = true
            } else {
                orientationTestUntil = nil
                invalidateFrameCache()
            }
        }

        let capturedGeneration = sendGeneration
        let request = RenderFrameRequest(
            context: RenderContext(ledCount: n, time: elapsedTime, dt: dt, settings: settings),
            overrideActive: overrideActive,
            isMusicCaptureRunning: isMusicCaptureRunning,
            musicDimming: effectiveMusicDimming,
            collectMusicTelemetry: settings.showLiveMusicTelemetry
        )

        let rendered: RenderedFrameOutput
        if offloadCompute {
            rendered = await renderKernel.computeFrameOffMainThread(request)
            guard !isSystemAsleep,
                  !isTerminating,
                  settings.clampedLEDCount == n,
                  sendGeneration == capturedGeneration else {
                return
            }
        } else {
            rendered = renderKernel.computeFrame(request)
        }

        if settings.showLiveMusicTelemetry,
           let telemetry = rendered.musicTelemetry,
           !offloadCompute || lastMusicTelemetryUpdateTime < 0 || (now - lastMusicTelemetryUpdateTime) >= 0.1 {
            if musicDimmingTelemetry != telemetry {
                musicDimmingTelemetry = telemetry
            }
            lastMusicTelemetryUpdateTime = now
        }

        if previewColors != rendered.finalized.previewColors {
            previewColors = rendered.finalized.previewColors
        }

        updateFPSWindowIfNeeded(now: now)

        guard let device = connectionState.connectedDevice,
              !isStreamingPaused,
              !isWriteInFlight else {
            return
        }

        if settings.mode == .hardware && !overrideActive {
            await tickMusicHardwareFeedIfNeeded(now: now, offloadCompute: offloadCompute)
            return
        }

        if let lastSent = lastSentOutput,
           lastSent == rendered.finalized.wireRGB,
           (now - lastSendTime) < 1.0 {
            return
        }

        let writeOutcome: Result<Int, any Error>? = await tryWithSerializedWireWrite {
            do {
                let bytes = try await sendLEDGroups(rendered.groups, to: device)
                return .success(bytes)
            } catch {
                return .failure(error)
            }
        }

        guard let writeOutcome else { return }
        let totalBytes: Int
        switch writeOutcome {
        case let .success(bytes):
            totalBytes = bytes
        case let .failure(error):
            await handleWriteError(error, for: device)
            return
        }

        guard connectionState.connectedDevice?.id == device.id else { return }
        consecutiveWriteErrors = 0
        let sentAt = environment.clock.now
        if sendGeneration == capturedGeneration {
            lastSentOutput = rendered.finalized.wireRGB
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
