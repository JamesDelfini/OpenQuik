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
    case listening(MusicSource, AudioTarget = .allSystemAudio)
    case waitingForTarget(MusicSource, AudioTarget)
    case controllerMicActive(effectIndex: Int)
    case permissionDenied(AudioInputKind, String)
    case unavailable(String)

    public var isControllerMicActive: Bool {
        if case .controllerMicActive = self { return true }
        return false
    }

    public var isWaitingForTarget: Bool {
        if case .waitingForTarget = self { return true }
        return false
    }

    public var isActive: Bool {
        switch self {
        case .listening, .waitingForTarget, .controllerMicActive:
            return true
        case .stopped, .permissionDenied, .unavailable:
            return false
        }
    }

    public var badgeText: String {
        switch self {
        case .stopped:
            return "Stopped"
        case let .listening(source, target):
            switch source {
            case .pc:
                return "Listening · \(target.displayName)"
            case .mic:
                return "Listening · Mac mic"
            case .pcdevice:
                return "Streaming · 0x98 (\(target.displayName))"
            case .device:
                return "Controller mic active"
            }
        case let .waitingForTarget(_, target):
            return "Waiting for \(target.displayName)…"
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

extension OpenDXSession {
    internal func configureAudioTargets() {
        environment.audioCapture.setTargetListChangeHandler { [weak self] targets in
            Task { @MainActor [weak self] in
                await self?.handleAudioTargetListChanged(targets)
            }
        }
        environment.audioCapture.setTargetProcessChangeHandler { [weak self] bundleIdentifier in
            Task { @MainActor [weak self] in
                await self?.handleActiveTargetProcessesChanged(bundleIdentifier: bundleIdentifier)
            }
        }
        refreshAudioTargets()
    }

    public func refreshAudioTargets() {
        let targets = environment.audioCapture.listAudioTargets()
        applyAudioTargetListUpdate(targets)
        if case let .waitingForTarget(_, target) = musicSyncStatus,
           let bundleID = target.bundleIdentifier,
           availableAudioTargets.contains(where: { $0.bundleIdentifier == bundleID }) {
            Task { @MainActor [weak self] in
                await self?.reconcileWaitingAudioTargetIfNeeded()
            }
        }
    }

    internal func handleAudioTargetListChanged(_ rawTargets: [AudioTargetApplication]) async {
        applyAudioTargetListUpdate(rawTargets)

        switch musicSyncStatus {
        case .waitingForTarget:
            await reconcileWaitingAudioTargetIfNeeded()
        case let .listening(source, target):
            guard source == .pc || source == .pcdevice,
                  let bundleID = target.bundleIdentifier,
                  !availableAudioTargets.contains(where: { $0.bundleIdentifier == bundleID }) else {
                return
            }
            await reattachOrWaitForActiveTarget(bundleIdentifier: bundleID)
        case .stopped, .controllerMicActive, .permissionDenied, .unavailable:
            break
        }
    }

    internal func handleActiveTargetProcessesChanged(bundleIdentifier: String) async {
        guard !isSystemAsleep, !isTerminating else { return }
        switch musicSyncStatus {
        case let .listening(source, target):
            guard source == .pc || source == .pcdevice,
                  target.bundleIdentifier == bundleIdentifier else {
                return
            }
            await reattachOrWaitForActiveTarget(bundleIdentifier: bundleIdentifier)
        case let .waitingForTarget(source, target):
            guard source == .pc || source == .pcdevice,
                  target.bundleIdentifier == bundleIdentifier else {
                return
            }
            await reconcileWaitingAudioTargetIfNeeded()
        case .stopped, .controllerMicActive, .permissionDenied, .unavailable:
            break
        }
    }

    internal func reattachOrWaitForActiveTarget(bundleIdentifier: String) async {
        guard !isSystemAsleep, !isTerminating else { return }
        guard case let .listening(activeSource, activeTarget) = musicSyncStatus,
              activeSource == .pc || activeSource == .pcdevice,
              settings.musicSrc == activeSource,
              activeTarget.bundleIdentifier == bundleIdentifier,
              settings.musicAudioTarget.bundleIdentifier == bundleIdentifier else {
            return
        }

        musicCaptureGeneration &+= 1
        let generation = musicCaptureGeneration
        desiredMusicCaptureGeneration = generation
        activeAudioTargetReconcileGeneration = nil
        pendingAudioTargetReconcile = false

        await environment.audioCapture.stopCapture()
        guard musicCaptureGeneration == generation else { return }
        isMusicCaptureRunning = false

        await startAudioCaptureMusicSync(
            source: activeSource,
            inputKind: .systemAudio,
            userInitiated: false,
            generation: generation,
            isHotSwap: true
        )
    }

    private func applyAudioTargetListUpdate(_ rawTargets: [AudioTargetApplication]) {
        let normalized = Self.normalizeAudioTargetList(rawTargets)
        if availableAudioTargets != normalized {
            availableAudioTargets = normalized
        }

        if case let .application(bundleID, oldName) = settings.musicAudioTarget,
           let running = normalized.first(where: { $0.bundleIdentifier == bundleID }),
           running.displayName != oldName {
            let updatedTarget = running.asAudioTarget
            settings.musicAudioTarget = updatedTarget
            if case let .listening(source, activeTarget) = musicSyncStatus,
               activeTarget.bundleIdentifier == bundleID {
                musicSyncStatus = .listening(source, updatedTarget)
            } else if case let .waitingForTarget(source, activeTarget) = musicSyncStatus,
                      activeTarget.bundleIdentifier == bundleID {
                musicSyncStatus = .waitingForTarget(source, updatedTarget)
            }
            scheduleSettingsSave()
        }

        refreshFavoriteAudioTargetDisplayNames(from: normalized)
    }

    internal func reconcileWaitingAudioTargetIfNeeded() async {
        guard !isSystemAsleep, !isTerminating else { return }
        guard case let .waitingForTarget(source, target) = musicSyncStatus,
              source == .pc || source == .pcdevice,
              settings.musicSrc == source,
              let bundleID = target.bundleIdentifier,
              settings.musicAudioTarget.bundleIdentifier == bundleID,
              availableAudioTargets.contains(where: { $0.bundleIdentifier == bundleID }) else {
            return
        }

        if let inFlightGeneration = activeAudioTargetReconcileGeneration,
           inFlightGeneration == musicCaptureGeneration {
            pendingAudioTargetReconcile = true
            return
        }

        while true {
            pendingAudioTargetReconcile = false
            guard !isSystemAsleep, !isTerminating,
                  case let .waitingForTarget(activeSource, activeTarget) = musicSyncStatus,
                  activeSource == .pc || activeSource == .pcdevice,
                  settings.musicSrc == activeSource,
                  let activeBundleID = activeTarget.bundleIdentifier,
                  settings.musicAudioTarget.bundleIdentifier == activeBundleID,
                  availableAudioTargets.contains(where: { $0.bundleIdentifier == activeBundleID }) else {
                return
            }

            musicCaptureGeneration &+= 1
            let generation = musicCaptureGeneration
            desiredMusicCaptureGeneration = generation
            activeAudioTargetReconcileGeneration = generation
            let useUserInitiated = armedMusicWaitUserInitiated

            await startAudioCaptureMusicSync(
                source: activeSource,
                inputKind: .systemAudio,
                userInitiated: useUserInitiated,
                generation: generation,
                isHotSwap: true
            )

            if activeAudioTargetReconcileGeneration == generation {
                activeAudioTargetReconcileGeneration = nil
            }

            guard musicCaptureGeneration == generation,
                  pendingAudioTargetReconcile,
                  musicSyncStatus.isWaitingForTarget else {
                return
            }
        }
    }

    public var playingAudioTargets: [AudioTargetApplication] {
        availableAudioTargets.filter(\.isPlayingAudio)
    }

    public var otherRunningAudioTargets: [AudioTargetApplication] {
        availableAudioTargets.filter { !$0.isPlayingAudio }
    }

    public var isSelectedAudioTargetRunning: Bool {
        switch settings.musicAudioTarget {
        case .allSystemAudio:
            return true
        case let .application(bundleID, _):
            return availableAudioTargets.contains { $0.bundleIdentifier == bundleID }
        }
    }

    public var isSelectedAudioTargetPlaying: Bool {
        switch settings.musicAudioTarget {
        case .allSystemAudio:
            return false
        case let .application(bundleID, _):
            return availableAudioTargets.contains { $0.bundleIdentifier == bundleID && $0.isPlayingAudio }
        }
    }

    public var selectedAudioTargetLabel: String {
        switch settings.musicAudioTarget {
        case .allSystemAudio:
            return AudioTarget.allSystemAudio.displayName
        case let .application(bundleID, displayName):
            if let running = availableAudioTargets.first(where: { $0.bundleIdentifier == bundleID }) {
                return running.displayName
            }
            return "\(displayName) (Not running)"
        }
    }

    private static func normalizeAudioTargetList(_ rawTargets: [AudioTargetApplication]) -> [AudioTargetApplication] {
        let selfBundleID = AppBranding.bundleIdentifier.lowercased()
        var byBundleID: [String: AudioTargetApplication] = [:]

        for app in rawTargets {
            let bundleID = app.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty, bundleID.lowercased() != selfBundleID else { continue }
            let trimmedName = app.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = trimmedName.isEmpty ? bundleID : trimmedName

            if let existing = byBundleID[bundleID] {
                let mergedName = existing.displayName == existing.bundleIdentifier && displayName != bundleID
                    ? displayName
                    : existing.displayName
                byBundleID[bundleID] = AudioTargetApplication(
                    bundleIdentifier: bundleID,
                    displayName: mergedName,
                    isPlayingAudio: existing.isPlayingAudio || app.isPlayingAudio
                )
            } else {
                byBundleID[bundleID] = AudioTargetApplication(
                    bundleIdentifier: bundleID,
                    displayName: displayName,
                    isPlayingAudio: app.isPlayingAudio
                )
            }
        }

        return byBundleID.values.sorted { lhs, rhs in
            if lhs.isPlayingAudio != rhs.isPlayingAudio {
                return lhs.isPlayingAudio && !rhs.isPlayingAudio
            }
            let nameOrder = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return lhs.bundleIdentifier.localizedCaseInsensitiveCompare(rhs.bundleIdentifier) == .orderedAscending
        }
    }

    public var isMusicSyncActive: Bool {
        isMusicCaptureRunning || musicSyncStatus.isWaitingForTarget || musicSyncStatus.isControllerMicActive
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
        if case let .waitingForTarget(waitingSource, _) = musicSyncStatus,
           waitingSource != source {
            disarmWaitingMusicSyncIfNeeded()
        }
        settings.musicSrc = source
        scheduleSettingsSave()
    }

    internal func disarmWaitingMusicSyncIfNeeded() {
        guard musicSyncStatus.isWaitingForTarget else { return }
        musicCaptureGeneration &+= 1
        desiredMusicCaptureGeneration = nil
        armedMusicWaitUserInitiated = false
        activeAudioTargetReconcileGeneration = nil
        pendingAudioTargetReconcile = false
        isMusicCaptureRunning = false
        musicSyncStatus = .stopped
        renderKernel.resetMusicStopped()
    }

    public func selectMusicSource(_ source: MusicSource) async {
        guard settings.musicSrc != source else { return }
        if isMusicSyncActive {
            await stopMusicSync()
        }
        settings.musicSrc = source
        scheduleSettingsSave()
    }

    public func selectAudioTarget(_ target: AudioTarget) async {
        let normalized = normalizeAudioTarget(target)
        let previousTarget = settings.musicAudioTarget
        settings.musicAudioTarget = normalized
        scheduleSettingsSave()

        let isSystemAudioActiveOrWaiting: Bool
        switch musicSyncStatus {
        case let .listening(source, _), let .waitingForTarget(source, _):
            isSystemAudioActiveOrWaiting = source == .pc || source == .pcdevice
        case .stopped, .controllerMicActive, .permissionDenied, .unavailable:
            isSystemAudioActiveOrWaiting = false
        }

        guard isSystemAudioActiveOrWaiting,
              settings.musicSrc == .pc || settings.musicSrc == .pcdevice else {
            return
        }

        if previousTarget.bundleIdentifier == normalized.bundleIdentifier {
            if previousTarget != normalized {
                switch musicSyncStatus {
                case let .listening(source, _):
                    musicSyncStatus = .listening(source, normalized)
                case let .waitingForTarget(source, _):
                    musicSyncStatus = .waitingForTarget(source, normalized)
                default:
                    break
                }
            }
            return
        }

        musicCaptureGeneration &+= 1
        let generation = musicCaptureGeneration
        desiredMusicCaptureGeneration = generation
        activeAudioTargetReconcileGeneration = nil
        pendingAudioTargetReconcile = false
        let activeSource = settings.musicSrc

        await environment.audioCapture.stopCapture()
        guard musicCaptureGeneration == generation else { return }
        isMusicCaptureRunning = false

        await startAudioCaptureMusicSync(
            source: activeSource,
            inputKind: .systemAudio,
            userInitiated: true,
            generation: generation,
            isHotSwap: true
        )
    }

    private func normalizeAudioTarget(_ target: AudioTarget) -> AudioTarget {
        switch target {
        case .allSystemAudio:
            return .allSystemAudio
        case let .application(bundleIdentifier, displayName):
            let trimmedBundleID = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedBundleID.isEmpty else { return .allSystemAudio }
            let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedName.isEmpty {
                return .application(bundleIdentifier: trimmedBundleID, displayName: trimmedName)
            }
            if let running = availableAudioTargets.first(where: { $0.bundleIdentifier == trimmedBundleID }) {
                return running.asAudioTarget
            }
            return .application(bundleIdentifier: trimmedBundleID, displayName: trimmedBundleID)
        }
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

    public var effectiveMusicDimming: MusicDimmingSettings {
        musicDimmingCompareClassic ? .classic : settings.musicDimming
    }

    public func setMusicDimmingPreset(_ preset: MusicDimmingPreset) {
        settings.musicDimming = .forPreset(preset)
        musicDimmingCompareClassic = false
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setMusicDimmingPercent(_ percent: Int) {
        settings.musicDimming = .fromDimmingPercent(percent)
        musicDimmingCompareClassic = false
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func updateMusicDimming(_ mutate: (inout MusicDimmingSettings) -> Void) {
        var next = settings.musicDimming
        next.preset = .custom
        next.useClassicPerStyleCurves = false
        next.useClassicPerStyleFloors = false
        mutate(&next)
        settings.musicDimming = next.clamped()
        musicDimmingCompareClassic = false
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    public func setMusicDimmingCompareClassic(_ enabled: Bool) {
        musicDimmingCompareClassic = enabled
        invalidateFrameCache()
    }

    public func resetMusicDimmingPeak() {
        renderKernel.resetMusicPeak(floor: effectiveMusicDimming.autoGainFloor)
        invalidateFrameCache()
    }

    public func setShowLiveMusicTelemetry(_ enabled: Bool) {
        settings.showLiveMusicTelemetry = enabled
        lastMusicTelemetryUpdateTime = -1
        if !enabled, musicDimmingTelemetry != .empty {
            musicDimmingTelemetry = .empty
        }
        scheduleSettingsSave()
    }

    public func setControllerMusicEffectIndex(_ index: Int) async {
        let clamped = max(0, min(255, index))
        settings.devMusicIdx = clamped
        scheduleSettingsSave()

        let shouldSendLive = settings.mode == .hardware && settings.hardwareMusicSyncActive && settings.power && (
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
        musicCaptureGeneration &+= 1
        let generation = musicCaptureGeneration
        desiredMusicCaptureGeneration = settings.musicSrc == .device ? nil : generation
        activeAudioTargetReconcileGeneration = nil
        pendingAudioTargetReconcile = false

        await environment.audioCapture.stopCapture()
        guard musicCaptureGeneration == generation else { return }
        isMusicCaptureRunning = false

        switch settings.musicSrc {
        case .pc:
            await startAudioCaptureMusicSync(
                source: .pc,
                inputKind: .systemAudio,
                userInitiated: userInitiated,
                generation: generation,
                isHotSwap: false
            )
        case .device:
            await startControllerBuiltInMicSync()
        case .pcdevice:
            await startAudioCaptureMusicSync(
                source: .pcdevice,
                inputKind: .systemAudio,
                userInitiated: userInitiated,
                generation: generation,
                isHotSwap: false
            )
        case .mic:
            await startAudioCaptureMusicSync(
                source: .mic,
                inputKind: .microphone,
                userInitiated: userInitiated,
                generation: generation,
                isHotSwap: false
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
        isHardwareLightTurnedOff = false
        hardwarePowerGeneration &+= 1
        pendingDeviceMusicAutoResume = false
        renderKernel.resetMusicStopped()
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
        musicCaptureGeneration &+= 1
        desiredMusicCaptureGeneration = nil
        armedMusicWaitUserInitiated = false
        activeAudioTargetReconcileGeneration = nil
        pendingAudioTargetReconcile = false
        await environment.audioCapture.stopCapture()
        isMusicCaptureRunning = false
        musicSyncStatus = .stopped
        renderKernel.resetMusicStopped()
        settings.hardwareMusicSyncActive = false
        pendingDeviceMusicAutoResume = false
        if settings.mode == .hardware {
            settings.mode = .music
        }
        invalidateFrameCache()
        scheduleSettingsSave()
    }

    internal func suspendMusicCaptureForLifecycle() async {
        musicCaptureGeneration &+= 1
        desiredMusicCaptureGeneration = nil
        armedMusicWaitUserInitiated = false
        activeAudioTargetReconcileGeneration = nil
        pendingAudioTargetReconcile = false
        await environment.audioCapture.stopCapture()
        isMusicCaptureRunning = false
        musicSyncStatus = .stopped
        renderKernel.resetMusicStopped()
    }

    private static let systemAudioPermissionMessage =
        "System audio permission required. Enable \(AppBranding.displayName) in System Settings → Privacy & Security → Screen & System Audio Recording, then click Start."

    private static let microphonePermissionMessage =
        "Microphone permission required. Enable \(AppBranding.displayName) in System Settings → Privacy & Security → Microphone, then click Start."

    private func startAudioCaptureMusicSync(
        source: MusicSource,
        inputKind: AudioInputKind,
        userInitiated: Bool,
        generation: UInt64,
        isHotSwap: Bool
    ) async {
        switch inputKind {
        case .microphone:
            let auth = environment.audioCapture.authorizationStatus(for: .microphone)
            if !userInitiated {
                guard auth == .authorized else {
                    desiredMusicCaptureGeneration = nil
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
                    guard musicCaptureGeneration == generation else { return }
                    guard granted else {
                        desiredMusicCaptureGeneration = nil
                        musicSyncStatus = .permissionDenied(.microphone, Self.microphonePermissionMessage)
                        statusMessage = Self.microphonePermissionMessage
                        return
                    }
                case .denied, .restricted:
                    desiredMusicCaptureGeneration = nil
                    musicSyncStatus = .permissionDenied(.microphone, Self.microphonePermissionMessage)
                    statusMessage = Self.microphonePermissionMessage
                    return
                }
            }

        case .systemAudio:
            let auth = environment.audioCapture.authorizationStatus(for: .systemAudio)
            if auth == .denied || auth == .restricted {
                desiredMusicCaptureGeneration = nil
                musicSyncStatus = .permissionDenied(.systemAudio, Self.systemAudioPermissionMessage)
                statusMessage = Self.systemAudioPermissionMessage
                return
            }
            if !userInitiated && !settings.hasConfirmedSystemAudioPermission {
                desiredMusicCaptureGeneration = nil
                musicSyncStatus = .permissionDenied(.systemAudio, Self.systemAudioPermissionMessage)
                statusMessage = Self.systemAudioPermissionMessage
                return
            }
        }

        let captureTarget: AudioTarget = inputKind == .systemAudio
            ? settings.musicAudioTarget
            : .allSystemAudio

        renderKernel.resetMusicForCaptureStart(now: environment.clock.now)
        let ringBuffer = renderKernel.audioBuffer

        let startResult: AudioCaptureStartResult
        do {
            startResult = try await environment.audioCapture.startCapture(
                source: inputKind,
                target: captureTarget
            ) { chunk in
                ringBuffer.append(chunk)
            }
        } catch let err as AudioCaptureError {
            guard musicCaptureGeneration == generation else { return }
            desiredMusicCaptureGeneration = nil
            armedMusicWaitUserInitiated = false
            pendingAudioTargetReconcile = false
            isMusicCaptureRunning = false
            if source == .pcdevice {
                settings.hardwareMusicSyncActive = false
            }
            renderKernel.resetMusicStopped()
            switch err {
            case let .permissionDenied(kind, message):
                musicSyncStatus = .permissionDenied(kind, message)
                statusMessage = message
            case let .unavailable(_, message), let .hardwareFailure(_, message):
                musicSyncStatus = .unavailable(message)
                statusMessage = message
            }
            appendDebugLog("Music capture failed: \(err.localizedDescription)")
            invalidateFrameCache()
            return
        } catch {
            guard musicCaptureGeneration == generation else { return }
            desiredMusicCaptureGeneration = nil
            armedMusicWaitUserInitiated = false
            pendingAudioTargetReconcile = false
            isMusicCaptureRunning = false
            if source == .pcdevice {
                settings.hardwareMusicSyncActive = false
            }
            renderKernel.resetMusicStopped()
            let message = error.localizedDescription
            musicSyncStatus = .unavailable(message)
            statusMessage = message
            appendDebugLog("Music capture failed: \(message)")
            invalidateFrameCache()
            return
        }

        guard musicCaptureGeneration == generation else {
            if startResult == .attached && !isMusicCaptureRunning {
                await environment.audioCapture.stopCapture()
            }
            return
        }

        switch startResult {
        case .waitingForTarget:
            let nextStatus = MusicSyncStatus.waitingForTarget(source, captureTarget)
            let shouldSwitchToMusicMode = !isHotSwap || (source == .pcdevice && settings.mode == .hardware)
            let targetMode = shouldSwitchToMusicMode ? LightingMode.music : settings.mode
            let wasAlreadyWaitingForSameTarget = (musicSyncStatus == nextStatus)
                && !isMusicCaptureRunning
                && settings.mode == targetMode
                && !settings.hardwareMusicSyncActive
            armedMusicWaitUserInitiated = userInitiated
            isMusicCaptureRunning = false
            musicSyncStatus = nextStatus
            statusMessage = nil
            renderKernel.resetMusicStopped()
            if settings.mode != targetMode || settings.hardwareMusicSyncActive {
                settings.mode = targetMode
                settings.hardwareMusicSyncActive = false
                scheduleSettingsSave()
            }
            if !wasAlreadyWaitingForSameTarget {
                appendDebugLog("Music capture armed, waiting for audio target: \(captureTarget.displayName)")
                invalidateFrameCache()
            }
            return

        case .attached:
            break
        }

        armedMusicWaitUserInitiated = false
        if inputKind == .systemAudio && !settings.hasConfirmedSystemAudioPermission {
            settings.hasConfirmedSystemAudioPermission = true
        }
        statusMessage = nil

        if source == .pcdevice {
            let idx = max(0, min(255, settings.devMusicIdx))
            settings.devMusicIdx = idx
            let shouldSendHardwareInit = !isHotSwap || settings.mode != .hardware || !settings.hardwareMusicSyncActive
            settings.mode = .hardware
            settings.hardwareMusicSyncActive = true
            isHardwareLightTurnedOff = false
            if shouldSendHardwareInit {
                hardwarePowerGeneration &+= 1
                await sendControllerMusicEffect(index: idx)
                guard musicCaptureGeneration == generation else {
                    if !isMusicCaptureRunning {
                        await environment.audioCapture.stopCapture()
                    }
                    return
                }
            }
        } else if !isHotSwap {
            settings.mode = .music
            settings.hardwareMusicSyncActive = false
        }

        isMusicCaptureRunning = true
        musicSyncStatus = .listening(source, captureTarget)

        invalidateFrameCache()
        scheduleSettingsSave()
    }

    internal func tickMusicHardwareFeedIfNeeded(now: TimeInterval, offloadCompute: Bool = false) async {
        guard isMusicCaptureRunning,
              settings.power,
              settings.hardwareMusicSyncActive,
              settings.musicSrc == .pcdevice,
              settings.mode == .hardware,
              let device = connectionState.connectedDevice,
              !isStreamingPaused,
              !isWriteInFlight else {
            return
        }

        let payload: [UInt8]?
        if offloadCompute {
            payload = await renderKernel.computeComputerRhythmPayloadOffMainThread(
                now: now,
                sensitivity: settings.sens,
                effectIndex: settings.devMusicIdx
            )
            guard isMusicCaptureRunning,
                  settings.power,
                  settings.hardwareMusicSyncActive,
                  settings.musicSrc == .pcdevice,
                  settings.mode == .hardware,
                  connectionState.connectedDevice?.id == device.id,
                  !isStreamingPaused,
                  !isWriteInFlight else {
                return
            }
        } else {
            payload = renderKernel.computeComputerRhythmPayloadIfDue(
                now: now,
                sensitivity: settings.sens,
                effectIndex: settings.devMusicIdx
            )
        }

        guard let payload else { return }
        _ = await tryWithSerializedWireWrite {
            let frame = WireProtocol.rbFrame(
                action: .setComputerRhythm,
                payload: payload,
                seq: sequence.next()
            )
            try? await sendWireFrame(frame, to: device)
        }
    }
}
