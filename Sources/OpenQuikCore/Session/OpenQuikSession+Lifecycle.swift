import Foundation

internal struct HardwareEffectSnapshot: Equatable {
    let type: Int
    let index: Int
}

internal struct PreSleepSnapshot: Equatable {
    let power: Bool
    let mode: LightingMode
    let hardwareMusicSyncActive: Bool
    let musicWasCaptureRunning: Bool
    let musicWasWaitingForTarget: Bool
    let musicWasControllerMicActive: Bool
    let musicSource: MusicSource
    let musicAudioTarget: AudioTarget
    let screenWasCaptureRunning: Bool
    let hardwareEffect: HardwareEffectSnapshot?
}

extension OpenQuikSession {
    public nonisolated static let launchAtLoginApprovalMessage =
        "Approval required in System Settings → General → Login Items to allow \(AppBranding.displayName) to launch at login."

    public nonisolated static let launchAtLoginUnavailableMessage =
        "Launch at Login requires running \(AppBranding.displayName) from an installed .app bundle."

    internal nonisolated static let streamingActivityReason =
        "Streaming real-time LED frames to USB controller"

    internal func configureLifecycle() {
        environment.systemLifecycle.setEventHandler { [weak self] event in
            Task { @MainActor [weak self] in
                await self?.handleSystemLifecycleEvent(event)
            }
        }
    }

    internal var shouldHoldStreamingActivity: Bool {
        isRenderLoopRunning
            && connectionState.isConnected
            && !isStreamingPaused
            && !isSystemAsleep
            && !isTerminating
    }

    internal func updateStreamingActivityAssertion() {
        let shouldHold = shouldHoldStreamingActivity
        if shouldHold && !isStreamingActivityAsserted {
            isStreamingActivityAsserted = true
            environment.systemLifecycle.beginStreamingActivity(reason: Self.streamingActivityReason)
        } else if !shouldHold && isStreamingActivityAsserted {
            isStreamingActivityAsserted = false
            environment.systemLifecycle.endStreamingActivity()
        }
    }

    /// Synchronously evaluates first-launch onboarding, immediately persists `hasLaunchedBefore`,
    /// starts system lifecycle observation, USB discovery, and the render loop.
    @discardableResult
    public func prepareLaunch() -> Bool {
        let isFirstLaunch = !settings.hasLaunchedBefore
        shouldOpenMainWindowOnLaunch = isFirstLaunch
        if isFirstLaunch {
            settings.hasLaunchedBefore = true
            flushPendingSettingsSave()
        }

        refreshLaunchAtLoginStatus()
        refreshAudioTargets()

        if !isLifecycleObserving {
            isLifecycleObserving = true
            environment.systemLifecycle.startObserving()
        }

        startDiscovery()
        startRenderLoop()
        return isFirstLaunch
    }

    /// Starts full macOS lifecycle orchestration (first-launch decision, services, and mode auto-resume).
    /// Returns `true` when the main window should open automatically (first launch only).
    @discardableResult
    public func startLifecycle() async -> Bool {
        let shouldOpenWindow = prepareLaunch()
        await resumeSavedModeOnLaunch()
        return shouldOpenWindow
    }

    /// Resumes the user's persisted lighting mode without triggering unsolicited OS permission popups.
    public func resumeSavedModeOnLaunch() async {
        if let connectTask = autoConnectTask {
            await connectTask.value
        }

        switch settings.mode {
        case .staticColor, .gradient, .effects:
            invalidateFrameCache()
        case .music:
            await autoResumeMusicSync()
        case .screen:
            await startScreenSync(requireExistingPermission: true)
        case .hardware:
            if settings.hardwareMusicSyncActive && (settings.musicSrc == .device || settings.musicSrc == .pcdevice) {
                await autoResumeMusicSync()
            }
        }
    }

    /// Queries the live `SMAppService` status and synchronizes toggle/guidance state.
    public func refreshLaunchAtLoginStatus() {
        let status = environment.systemLifecycle.launchAtLoginStatus
        applyLaunchAtLoginStatus(status, customErrorMessage: nil)
    }

    /// Registers or unregisters the app as a macOS Login Item via `SMAppService`.
    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try environment.systemLifecycle.setLaunchAtLogin(enabled)
            let status = environment.systemLifecycle.launchAtLoginStatus
            applyLaunchAtLoginStatus(status, customErrorMessage: nil)
        } catch {
            let status = environment.systemLifecycle.launchAtLoginStatus
            if status == .requiresApproval {
                applyLaunchAtLoginStatus(status, customErrorMessage: nil)
            } else {
                let message = "Could not update Launch at Login: \(error.localizedDescription)"
                applyLaunchAtLoginStatus(status, customErrorMessage: message)
                statusMessage = message
                appendDebugLog(message)
            }
        }
        scheduleSettingsSave()
    }

    public func setAutoOffOnSleep(_ enabled: Bool) {
        settings.autoOffOnSleep = enabled
        scheduleSettingsSave()
    }

    public func setTurnOffOnQuit(_ enabled: Bool) {
        settings.turnOffOnQuit = enabled
        scheduleSettingsSave()
    }

    public func stopLifecycleObserving() {
        guard isLifecycleObserving else { return }
        isLifecycleObserving = false
        environment.systemLifecycle.stopObserving()
    }

    /// Cleanly shuts down streaming, captures, and lifecycle observation before app termination,
    /// flushing an all-black frame to the connected controller when `settings.turnOffOnQuit` is enabled.
    public func prepareForTermination() async {
        guard !isTerminating else { return }
        isTerminating = true
        autoConnectTask?.cancel()
        autoConnectTask = nil

        stopRenderLoop()
        stopLifecycleObserving()
        updateStreamingActivityAssertion()

        if isMusicSyncActive {
            await suspendMusicCaptureForLifecycle()
        }
        if isScreenCaptureRunning {
            await stopScreenSync()
        }

        // Persist user settings as-is (without overwriting `settings.power` to false).
        flushPendingSettingsSave()

        if settings.turnOffOnQuit, let device = connectionState.connectedDevice {
            await sendAllBlackFrame(to: device)
        }

        if connectionState != .disconnected {
            connectionGeneration &+= 1
            await environment.controllerTransport.close()
            clearConnectionState(statusMessage: nil)
        }
        stopDiscovery()
    }

    public func handleSystemLifecycleEvent(_ event: SystemLifecycleEvent) async {
        guard !isTerminating else { return }

        switch event {
        case .systemWillSleep, .screensDidSleep:
            await handleSleepEvent()
        case .systemDidWake, .screensDidWake:
            await handleWakeEvent()
        }
    }

    private func handleSleepEvent() async {
        guard settings.autoOffOnSleep else { return }
        // Guard against duplicate sleep notifications (e.g. screensDidSleep followed by systemWillSleep)
        // so the initial pre-sleep snapshot is never overwritten after captures have already stopped.
        guard !isSystemAsleep else { return }

        let hardwareEffect: HardwareEffectSnapshot?
        if settings.mode == .hardware
            && !isMusicSyncActive
            && !settings.hardwareMusicSyncActive
            && !isHardwareLightTurnedOff {
            hardwareEffect = HardwareEffectSnapshot(
                type: hardwareState.effectType,
                index: hardwareState.effectIndex
            )
        } else {
            hardwareEffect = nil
        }

        preSleepSnapshot = PreSleepSnapshot(
            power: settings.power,
            mode: settings.mode,
            hardwareMusicSyncActive: settings.hardwareMusicSyncActive,
            musicWasCaptureRunning: isMusicCaptureRunning,
            musicWasWaitingForTarget: musicSyncStatus.isWaitingForTarget,
            musicWasControllerMicActive: musicSyncStatus.isControllerMicActive,
            musicSource: settings.musicSrc,
            musicAudioTarget: settings.musicAudioTarget,
            screenWasCaptureRunning: isScreenCaptureRunning,
            hardwareEffect: hardwareEffect
        )
        isSystemAsleep = true
        previewColors = Array(repeating: .black, count: settings.clampedLEDCount)
        autoConnectTask?.cancel()
        autoConnectTask = nil

        if !sleepSuspendedStreaming {
            sleepSuspendedStreaming = true
            streamingPauseCount += 1
        }
        updateStreamingActivityAssertion()
        appendDebugLog("System/display sleep: turning off strip and pausing captures")

        if isMusicSyncActive {
            await suspendMusicCaptureForLifecycle()
        }
        if isScreenCaptureRunning {
            await stopScreenSync()
        }

        guard isSystemAsleep else { return }
        if let device = connectionState.connectedDevice {
            await sendAllBlackFrame(to: device)
        } else {
            previewColors = Array(repeating: .black, count: settings.clampedLEDCount)
            invalidateFrameCache()
        }
    }

    private func handleWakeEvent() async {
        guard isSystemAsleep else {
            // Even when auto-off on sleep was disabled, recover USB if hub dropped power during sleep.
            attachedDevices = environment.controllerTransport.attachedDevices
            scheduleAutoConnectIfNeeded()
            return
        }

        let snapshot = preSleepSnapshot
        preSleepSnapshot = nil
        isSystemAsleep = false

        if sleepSuspendedStreaming {
            sleepSuspendedStreaming = false
            streamingPauseCount = max(0, streamingPauseCount - 1)
        }
        appendDebugLog("System/display wake: restoring lighting state")

        attachedDevices = environment.controllerTransport.attachedDevices
        if !connectionState.isConnected && !userDisconnectedManually && !attachedDevices.isEmpty {
            _ = await connectPreferredDevice(queryDeviceInfo: true)
        }

        guard !isSystemAsleep, !isTerminating else { return }

        if let snapshot {
            settings.power = snapshot.power
            settings.mode = snapshot.mode
            settings.hardwareMusicSyncActive = snapshot.hardwareMusicSyncActive
            invalidateFrameCache()

            if snapshot.musicWasCaptureRunning || snapshot.musicWasWaitingForTarget || snapshot.musicWasControllerMicActive {
                settings.musicSrc = snapshot.musicSource
                settings.musicAudioTarget = snapshot.musicAudioTarget
                let preserveNonMusicMode = snapshot.mode != .music
                    && !(snapshot.mode == .hardware && snapshot.hardwareMusicSyncActive)
                await autoResumeMusicSync(preserveCurrentMode: preserveNonMusicMode)
            } else if snapshot.screenWasCaptureRunning {
                await startScreenSync(requireExistingPermission: true)
            } else if let hwEffect = snapshot.hardwareEffect, snapshot.power {
                hardwareState.effectType = hwEffect.type
                hardwareState.effectIndex = hwEffect.index
                isHardwareLightTurnedOff = false
                if connectionState.isConnected {
                    pendingHardwareEffectRestore = nil
                    await sendRestoredHardwareEffect(hwEffect)
                } else {
                    pendingHardwareEffectRestore = hwEffect
                }
            }
        } else {
            invalidateFrameCache()
        }

        updateStreamingActivityAssertion()
    }

    internal func sendAllBlackFrame(to device: USBDeviceDescriptor) async {
        let capturedGeneration = connectionGeneration
        await withSerializedWireWrite {
            guard connectionGeneration == capturedGeneration,
                  connectionState.connectedDevice?.id == device.id else {
                return
            }
            let n = settings.clampedLEDCount
            let blackRGB = [UInt8](repeating: 0, count: n * 3)
            previewColors = Array(repeating: .black, count: n)
            invalidateFrameCache()
            do {
                _ = try await encodeAndSendLEDFrames(wireRGB: blackRGB, ledCount: n, to: device)
            } catch {
                appendDebugLog("Lifecycle off-frame write failed: \(error.localizedDescription)")
            }
        }
    }

    private func autoResumeMusicSync(preserveCurrentMode: Bool = false) async {
        let attachMode: MusicCaptureAttachMode = preserveCurrentMode ? .liveHotSwap : .explicitStart
        switch settings.musicSrc {
        case .pc, .mic:
            await startMusicSync(userInitiated: false, attachMode: attachMode)
        case .device:
            if connectionState.isConnected {
                pendingDeviceMusicAutoResume = false
                await startMusicSync(userInitiated: false, attachMode: attachMode)
            } else {
                pendingDeviceMusicAutoResume = true
                await startMusicSync(userInitiated: false, attachMode: attachMode)
            }
        case .pcdevice:
            await startMusicSync(userInitiated: false, attachMode: attachMode)
            if isMusicCaptureRunning && !connectionState.isConnected {
                pendingDeviceMusicAutoResume = true
            }
        }
    }

    internal func handleControllerConnectedForLifecycle() async {
        guard !isSystemAsleep, !isTerminating, connectionState.isConnected else { return }

        if pendingDeviceMusicAutoResume {
            pendingDeviceMusicAutoResume = false
            switch settings.musicSrc {
            case .device:
                await startMusicSync(userInitiated: false)
            case .pcdevice:
                if isMusicCaptureRunning
                    && settings.mode == .hardware
                    && settings.hardwareMusicSyncActive
                    && settings.power {
                    await sendControllerMusicEffect(index: settings.devMusicIdx)
                }
            case .pc, .mic:
                break
            }
            return
        }

        if isMusicCaptureRunning
            && settings.musicSrc == .pcdevice
            && settings.mode == .hardware
            && settings.hardwareMusicSyncActive
            && settings.power {
            await sendControllerMusicEffect(index: settings.devMusicIdx)
            return
        }

        if let pendingEffect = pendingHardwareEffectRestore, settings.mode == .hardware {
            pendingHardwareEffectRestore = nil
            if settings.power {
                await sendRestoredHardwareEffect(pendingEffect)
            }
        }
    }

    private func sendRestoredHardwareEffect(_ effect: HardwareEffectSnapshot) async {
        let clampedType = UInt8(max(0, min(255, effect.type)))
        let clampedIndex = UInt8(max(0, min(255, effect.index)))
        do {
            try await sendRawRBCommand(
                action: .setLedEffect,
                payload: [clampedType, clampedIndex]
            )
        } catch {
            appendDebugLog("Failed to restore hardware effect on wake: \(error.localizedDescription)")
        }
    }

    private func applyLaunchAtLoginStatus(
        _ status: LaunchAtLoginStatus,
        customErrorMessage: String?
    ) {
        launchAtLoginStatus = status
        switch status {
        case .enabled:
            settings.launchAtLogin = true
            launchAtLoginMessage = customErrorMessage
        case .requiresApproval:
            settings.launchAtLogin = true
            launchAtLoginMessage = customErrorMessage ?? Self.launchAtLoginApprovalMessage
        case .disabled:
            settings.launchAtLogin = false
            launchAtLoginMessage = customErrorMessage
        case .unavailable:
            settings.launchAtLogin = false
            launchAtLoginMessage = customErrorMessage ?? Self.launchAtLoginUnavailableMessage
        }
    }
}
