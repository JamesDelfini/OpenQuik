import Foundation

public enum AudioCaptureError: Error, LocalizedError, Equatable, Sendable {
    case permissionDenied(AudioInputKind, String)
    case unavailable(AudioInputKind, String)
    case hardwareFailure(AudioInputKind, String)

    public var errorDescription: String? {
        switch self {
        case let .permissionDenied(_, message),
             let .unavailable(_, message),
             let .hardwareFailure(_, message):
            return message
        }
    }
}

public enum MusicSyncStatus: Equatable, Sendable {
    case stopped
    case listening(MusicSource)
    case controllerMicActive(effectIndex: Int)
    case permissionDenied(AudioInputKind, String)
    case unavailable(String)

    public var isControllerMicActive: Bool {
        if case .controllerMicActive = self { return true }
        return false
    }

    public var isActive: Bool {
        switch self {
        case .listening, .controllerMicActive:
            return true
        case .stopped, .permissionDenied, .unavailable:
            return false
        }
    }

    public var badgeText: String {
        switch self {
        case .stopped:
            return "Stopped"
        case let .listening(source):
            switch source {
            case .pc:
                return "Listening · Mac audio"
            case .mic:
                return "Listening · Mac mic"
            case .pcdevice:
                return "Streaming · 0x98 loudness"
            case .device:
                return "Controller mic active"
            }
        case let .controllerMicActive(effectIndex):
            return "Controller mic · Effect #\(effectIndex)"
        case .permissionDenied:
            return "Permission needed"
        case .unavailable:
            return "Unavailable"
        }
    }
}

public struct MusicCompatibilityHint: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case supported
        case warning
        case info
    }

    public let kind: Kind
    public let message: String

    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }
}

@MainActor
internal final class MusicSyncEngine {
    let audioBuffer = AudioSampleRingBuffer(capacity: MusicDSP.fftSize)
    let dsp = MusicDSP()
    let renderer = MusicSyncRenderer()
    var scratchSamples = [Float](repeating: 0, count: MusicDSP.fftSize)
    var computerRhythmFeedPeak: Double = 0.2
    var lastComputerRhythmFeedTime: TimeInterval?

    func resetForCaptureStart(now: TimeInterval) {
        audioBuffer.reset()
        dsp.reset()
        renderer.reset()
        computerRhythmFeedPeak = 0.2
        lastComputerRhythmFeedTime = now
    }

    func resetStopped() {
        audioBuffer.reset()
        dsp.reset()
        renderer.reset()
        computerRhythmFeedPeak = 0.2
        lastComputerRhythmFeedTime = nil
    }

    func updateSpectrumFromLatestSamples() {
        let sampleRate = audioBuffer.snapshot(into: &scratchSamples)
        dsp.process(samples: scratchSamples, sampleRate: sampleRate)
    }
}

extension OpenDXSession {
    public var isMusicSyncActive: Bool {
        isMusicCaptureRunning || musicSyncStatus.isControllerMicActive
    }

    public var pcDeviceCompatibilityHint: MusicCompatibilityHint {
        guard let device = connectionState.connectedDevice else {
            return MusicCompatibilityHint(
                kind: .info,
                message: "Experimental: requires a USB-HID (1A86:FE07) controller with firmware 1.8.2+; older firmware or USB-Serial may ignore 0x98 loudness commands."
            )
        }
        switch device.transportKind {
        case .serial:
            return MusicCompatibilityHint(
                kind: .warning,
                message: "USB-Serial controller detected — computer-rhythm (0x98) commands may be ignored (requires USB-HID fw 1.8.2+)."
            )
        case .hid:
            if let info = deviceInfo {
                if info.firmwareNumber >= 10802 {
                    return MusicCompatibilityHint(
                        kind: .supported,
                        message: "USB-HID controller (fw \(info.firmwareVersion)) supports Mac audio → controller rhythm (0x98)."
                    )
                } else {
                    return MusicCompatibilityHint(
                        kind: .warning,
                        message: "USB-HID firmware \(info.firmwareVersion) is below 1.8.2 — computer-rhythm (0x98) commands may be ignored."
                    )
                }
            }
            return MusicCompatibilityHint(
                kind: .info,
                message: "USB-HID connected (firmware unknown) — requires firmware 1.8.2+; older firmware may ignore 0x98 commands."
            )
        }
    }

    public func setMusicStyle(_ style: MusicStyle) {
        settings.music = style
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setMusicSource(_ source: MusicSource) {
        settings.musicSrc = source
        scheduleSettingsSave()
    }

    public func selectMusicSource(_ source: MusicSource) async {
        guard settings.musicSrc != source else { return }
        if isMusicSyncActive {
            await stopMusicSync()
        }
        settings.musicSrc = source
        scheduleSettingsSave()
    }

    public func setMusicSensitivity(_ sensitivity: Int) {
        settings.sens = max(10, min(200, sensitivity))
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setMusicColor(_ color: LEDColor) {
        settings.musicColor = color
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setMusicRainbow(_ enabled: Bool) {
        settings.musicRainbow = enabled
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setMusicMirror(_ enabled: Bool) {
        settings.musicMirror = enabled
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setControllerMusicEffectIndex(_ index: Int) async {
        let clamped = max(0, min(255, index))
        settings.devMusicIdx = clamped
        scheduleSettingsSave()

        let shouldSendLive = settings.mode == .hardware && (
            (settings.musicSrc == .device && musicSyncStatus.isControllerMicActive)
                || (settings.musicSrc == .pcdevice && isMusicCaptureRunning)
        )
        if shouldSendLive {
            await sendControllerMusicEffect(index: clamped)
            if settings.musicSrc == .device {
                musicSyncStatus = .controllerMicActive(effectIndex: clamped)
            }
        }
    }

    public func stepControllerMusicEffect(by delta: Int) async {
        await setControllerMusicEffectIndex(settings.devMusicIdx + delta)
    }

    public func startMusicSync(userInitiated: Bool = true) async {
        await environment.audioCapture.stopCapture()
        isMusicCaptureRunning = false

        switch settings.musicSrc {
        case .pc:
            await startAudioCaptureMusicSync(
                source: .pc,
                inputKind: .systemAudio,
                userInitiated: userInitiated
            )
        case .device:
            await startControllerBuiltInMicSync()
        case .pcdevice:
            await startAudioCaptureMusicSync(
                source: .pcdevice,
                inputKind: .systemAudio,
                userInitiated: userInitiated
            )
        case .mic:
            await startAudioCaptureMusicSync(
                source: .mic,
                inputKind: .microphone,
                userInitiated: userInitiated
            )
        }
    }

    private func startControllerBuiltInMicSync() async {
        guard connectionState.isConnected else {
            let msg = "Connect a USB controller to use its built-in microphone."
            musicSyncStatus = .unavailable(msg)
            statusMessage = msg
            return
        }

        let idx = max(0, min(255, settings.devMusicIdx))
        settings.devMusicIdx = idx
        settings.mode = .hardware
        settings.hardwareMusicSyncActive = true
        pendingDeviceMusicAutoResume = false
        musicSyncEngine.resetStopped()
        await sendControllerMusicEffect(index: idx)
        musicSyncStatus = .controllerMicActive(effectIndex: idx)
        statusMessage = nil
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    internal func sendControllerMusicEffect(index: Int) async {
        guard connectionState.isConnected else { return }
        let idxByte = UInt8(max(0, min(255, index)) & 0xFF)
        do {
            try await sendRawRBCommand(action: .setLedEffect, payload: [3, idxByte])
        } catch {
            let msg = "Failed to send controller music effect #\(idxByte): \(error.localizedDescription)"
            statusMessage = msg
            appendDebugLog(msg)
        }
    }

    public func stopMusicSync() async {
        await environment.audioCapture.stopCapture()
        isMusicCaptureRunning = false
        musicSyncStatus = .stopped
        musicSyncEngine.resetStopped()
        settings.hardwareMusicSyncActive = false
        pendingDeviceMusicAutoResume = false
        if settings.mode == .hardware {
            settings.mode = .music
        }
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    internal func suspendMusicCaptureForLifecycle() async {
        await environment.audioCapture.stopCapture()
        isMusicCaptureRunning = false
        musicSyncStatus = .stopped
        musicSyncEngine.resetStopped()
    }

    private static let systemAudioPermissionMessage =
        "System audio permission required. Enable \(AppBranding.displayName) in System Settings → Privacy & Security → Screen & System Audio Recording, then click Start."

    private static let microphonePermissionMessage =
        "Microphone permission required. Enable \(AppBranding.displayName) in System Settings → Privacy & Security → Microphone, then click Start."

    private func startAudioCaptureMusicSync(
        source: MusicSource,
        inputKind: AudioInputKind,
        userInitiated: Bool
    ) async {
        switch inputKind {
        case .microphone:
            let auth = environment.audioCapture.authorizationStatus(for: .microphone)
            if !userInitiated {
                guard auth == .authorized else {
                    musicSyncStatus = .permissionDenied(.microphone, Self.microphonePermissionMessage)
                    statusMessage = Self.microphonePermissionMessage
                    return
                }
            } else {
                switch auth {
                case .authorized:
                    break
                case .notDetermined, .unknown:
                    let granted = await environment.audioCapture.requestAuthorization(for: .microphone)
                    guard granted else {
                        musicSyncStatus = .permissionDenied(.microphone, Self.microphonePermissionMessage)
                        statusMessage = Self.microphonePermissionMessage
                        return
                    }
                case .denied, .restricted:
                    musicSyncStatus = .permissionDenied(.microphone, Self.microphonePermissionMessage)
                    statusMessage = Self.microphonePermissionMessage
                    return
                }
            }

        case .systemAudio:
            let auth = environment.audioCapture.authorizationStatus(for: .systemAudio)
            if auth == .denied || auth == .restricted {
                musicSyncStatus = .permissionDenied(.systemAudio, Self.systemAudioPermissionMessage)
                statusMessage = Self.systemAudioPermissionMessage
                return
            }
            if !userInitiated && !settings.hasConfirmedSystemAudioPermission {
                musicSyncStatus = .permissionDenied(.systemAudio, Self.systemAudioPermissionMessage)
                statusMessage = Self.systemAudioPermissionMessage
                return
            }
        }

        musicSyncEngine.resetForCaptureStart(now: environment.clock.now)
        let ringBuffer = musicSyncEngine.audioBuffer

        do {
            try await environment.audioCapture.startCapture(source: inputKind) { chunk in
                ringBuffer.append(chunk)
            }
        } catch let err as AudioCaptureError {
            switch err {
            case let .permissionDenied(kind, message):
                musicSyncStatus = .permissionDenied(kind, message)
                statusMessage = message
            case let .unavailable(_, message), let .hardwareFailure(_, message):
                musicSyncStatus = .unavailable(message)
                statusMessage = message
            }
            appendDebugLog("Music capture failed: \(err.localizedDescription)")
            return
        } catch {
            let message = error.localizedDescription
            musicSyncStatus = .unavailable(message)
            statusMessage = message
            appendDebugLog("Music capture failed: \(message)")
            return
        }

        if inputKind == .systemAudio && !settings.hasConfirmedSystemAudioPermission {
            settings.hasConfirmedSystemAudioPermission = true
        }
        isMusicCaptureRunning = true
        musicSyncStatus = .listening(source)
        statusMessage = nil

        if source == .pcdevice {
            let idx = max(0, min(255, settings.devMusicIdx))
            settings.devMusicIdx = idx
            settings.mode = .hardware
            settings.hardwareMusicSyncActive = true
            await sendControllerMusicEffect(index: idx)
        } else {
            settings.mode = .music
            settings.hardwareMusicSyncActive = false
        }

        invalidateFrameCache()
        scheduleSettingsSave()
    }

    internal func renderMusicColors(context: RenderContext) -> [LEDColor] {
        guard isMusicCaptureRunning else {
            return Array(repeating: .black, count: context.ledCount)
        }
        musicSyncEngine.updateSpectrumFromLatestSamples()
        return musicSyncEngine.renderer.render(context: context, dsp: musicSyncEngine.dsp)
    }

    internal func tickMusicHardwareFeedIfNeeded(now: TimeInterval) async {
        guard isMusicCaptureRunning,
              settings.musicSrc == .pcdevice,
              settings.mode == .hardware,
              connectionState.isConnected,
              !isStreamingPaused,
              !isWriteInFlight else {
            return
        }

        let lastTime = musicSyncEngine.lastComputerRhythmFeedTime ?? (now - 0.05)
        guard (now - lastTime) + 1e-9 >= 0.05 else {
            return
        }

        musicSyncEngine.updateSpectrumFromLatestSamples()
        let v = musicSyncEngine.dsp.bandLevel(lowHz: 40.0, highHz: 8000.0)
        let peak = max(v, max(musicSyncEngine.computerRhythmFeedPeak * 0.995, 0.1))
        musicSyncEngine.computerRhythmFeedPeak = peak

        let sens = max(10, min(200, settings.sens))
        let lvl = min(1.0, max(0.0, (v / peak) * (Double(sens) / 100.0)))
        let levelByte = UInt8(min(100, max(0, Int((lvl * 100.0).rounded()))))
        let idxByte = UInt8(max(0, min(255, settings.devMusicIdx)) & 0xFF)

        musicSyncEngine.lastComputerRhythmFeedTime = now
        isWriteInFlight = true
        defer { isWriteInFlight = false }
        try? await sendRawRBCommand(action: .setComputerRhythm, payload: [idxByte, levelByte])
    }
}
