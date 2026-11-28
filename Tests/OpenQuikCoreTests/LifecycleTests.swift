import Foundation
import os
import Testing
@testable import OpenQuikCore

@Suite("macOS Lifecycle Seam")
@MainActor
struct LifecycleTests {
    static let sampleSerialDevice = USBDeviceDescriptor(
        id: "serial:/dev/cu.usbmodem1",
        name: "Robobloq Serial",
        transportKind: .serial,
        serialPath: "/dev/cu.usbmodem1"
    )

    static let sampleHIDDevice = USBDeviceDescriptor(
        id: "hid:0x14200000",
        name: "Robobloq HID",
        transportKind: .hid,
        locationID: 0x14200000
    )

    static let sampleDisplay = DisplayDescriptor(
        displayID: 42,
        uuid: "UUID-MAIN-42",
        name: "Studio Display",
        width: 5120,
        height: 2880,
        isMain: true
    )

    // MARK: - Slice 1: First Launch vs Quiet Repeat Launch

    @Test("First launch opens main window and immediately persists hasLaunchedBefore; subsequent launch starts quietly in menu bar")
    func firstLaunchOpensWindowAndSubsequentLaunchStartsQuietly() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let firstSession = harness.makeSession()

        #expect(firstSession.settings.hasLaunchedBefore == false)
        #expect(harness.lifecycle.isObserving == false)
        #expect(harness.store.saveCount == 0)

        let openedOnFirstLaunch = await firstSession.startLifecycle()

        #expect(openedOnFirstLaunch == true)
        #expect(firstSession.shouldOpenMainWindowOnLaunch == true)
        #expect(firstSession.settings.hasLaunchedBefore == true)
        // Persisted immediately without waiting for 300ms debounce
        #expect(harness.store.saveCount == 1)
        #expect(harness.lifecycle.isObserving == true)
        #expect(harness.transport.discoveryStarted == true)
        #expect(firstSession.isRenderLoopRunning == true)

        // Second launch using the same persisted settings store starts quietly
        let secondHarness = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: harness.store.storedData
        )
        let secondSession = secondHarness.makeSession()
        #expect(secondSession.settings.hasLaunchedBefore == true)

        let openedOnSecondLaunch = await secondSession.startLifecycle()

        #expect(openedOnSecondLaunch == false)
        #expect(secondSession.shouldOpenMainWindowOnLaunch == false)
        #expect(secondSession.settings.hasLaunchedBefore == true)
        #expect(secondHarness.lifecycle.isObserving == true)
        #expect(secondHarness.transport.discoveryStarted == true)
        #expect(secondSession.isRenderLoopRunning == true)
    }

    // MARK: - Slice 2: Launch at Login Toggle, Status & Approval Guidance

    @Test("Launch at Login toggle updates adapter, reflects live status, handles requiresApproval, and catches errors cleanly")
    func launchAtLoginToggleStatusApprovalAndErrors() async throws {
        struct MockLoginError: Error, LocalizedError {
            var errorDescription: String? { "Operation not permitted outside app bundle" }
        }

        // Case A: Standard enable -> disable cycle
        let harness = TestHarness()
        let session = harness.makeSession()
        #expect(session.launchAtLoginStatus == .disabled)
        #expect(session.settings.launchAtLogin == false)

        session.setLaunchAtLogin(true)
        #expect(harness.lifecycle.setLaunchAtLoginCalls == [true])
        #expect(session.launchAtLoginStatus == .enabled)
        #expect(session.settings.launchAtLogin == true)
        #expect(session.launchAtLoginMessage == nil)

        session.setLaunchAtLogin(false)
        #expect(harness.lifecycle.setLaunchAtLoginCalls == [true, false])
        #expect(session.launchAtLoginStatus == .disabled)
        #expect(session.settings.launchAtLogin == false)
        #expect(session.launchAtLoginMessage == nil)

        // Case B: macOS returns .requiresApproval -> surfaces approval guidance until approved & refreshed
        harness.lifecycle.setNextStatusAfterEnable(.requiresApproval)
        session.setLaunchAtLogin(true)
        #expect(session.launchAtLoginStatus == .requiresApproval)
        #expect(session.settings.launchAtLogin == true)
        let approvalHint = try #require(session.launchAtLoginMessage)
        #expect(approvalHint.localizedCaseInsensitiveContains("Login Items"))

        // User approves in System Settings and app refreshes live status
        harness.lifecycle.setSimulatedLaunchAtLoginStatus(.enabled)
        session.refreshLaunchAtLoginStatus()
        #expect(session.launchAtLoginStatus == .enabled)
        #expect(session.settings.launchAtLogin == true)
        #expect(session.launchAtLoginMessage == nil)

        // Case C: Adapter throws error when unbundled / denied -> caught cleanly and reverts toggle to real status
        harness.lifecycle.setSimulatedLaunchAtLoginStatus(.unavailable)
        harness.lifecycle.setLaunchAtLoginError(MockLoginError())
        session.setLaunchAtLogin(true)
        #expect(session.launchAtLoginStatus == .unavailable)
        #expect(session.settings.launchAtLogin == false)
        let errMessage = try #require(session.launchAtLoginMessage)
        #expect(errMessage.contains("Operation not permitted"))
    }

    // MARK: - Slice 3: Auto-Resume Last Mode on Launch

    @Test("Launch immediately resumes saved Static, Gradient, and Effects modes without starting captures")
    func autoResumeStaticGradientAndEffectsImmediately() async throws {
        // Static color
        let staticSettings = AppSettings(
            mode: .staticColor,
            color: LEDColor(r: 0x00, g: 0xFF, b: 0xD5),
            ledCount: 4,
            transport: .sc,
            connType: .serial,
            hasLaunchedBefore: true
        )
        let staticHarness = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(staticSettings)
        )
        let staticSession = staticHarness.makeSession()
        _ = await staticSession.startLifecycle()
        staticHarness.transport.clearSent()
        await staticSession.renderTick()

        #expect(staticSession.settings.mode == .staticColor)
        #expect(staticSession.isMusicCaptureRunning == false)
        #expect(staticSession.isScreenCaptureRunning == false)
        #expect(staticHarness.audio.startedSources.isEmpty)
        #expect(staticHarness.screen.startCaptureCalls.isEmpty)
        let staticFrame = try #require(staticHarness.transport.sentSerialFrames.last)
        #expect(Array(staticFrame[6..<(staticFrame.count - 1)]) == [1, 0x00, 0xFF, 0xD5, 4])

        // Gradient
        let gradSettings = AppSettings(
            mode: .gradient,
            ledCount: 6,
            transport: .sc,
            connType: .serial,
            hasLaunchedBefore: true
        )
        let gradHarness = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(gradSettings)
        )
        let gradSession = gradHarness.makeSession()
        _ = await gradSession.startLifecycle()
        gradHarness.transport.clearSent()
        await gradSession.renderTick()

        #expect(gradSession.settings.mode == .gradient)
        #expect(gradSession.previewColors.contains { $0 != .black })
        #expect(gradHarness.transport.sentSerialFrames.count == 1)

        // Effects
        let effSettings = AppSettings(
            mode: .effects,
            effect: .rainbowWave,
            ledCount: 6,
            transport: .sc,
            connType: .serial,
            hasLaunchedBefore: true
        )
        let effHarness = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(effSettings)
        )
        let effSession = effHarness.makeSession()
        _ = await effSession.startLifecycle()
        effHarness.transport.clearSent()
        await effSession.renderTick()

        #expect(effSession.settings.mode == .effects)
        #expect(effSession.previewColors.contains { $0 != .black })
        #expect(effHarness.transport.sentSerialFrames.count == 1)
    }

    @Test("Launch auto-resumes Music Sync for pc, mic, device, and pcdevice without unsolicited OS permission prompts")
    func autoResumeMusicSyncAllSourcesPermissionGated() async throws {
        // 1. pc with confirmed permission -> auto-starts system audio
        let pcGranted = AppSettings(
            mode: .music,
            musicSrc: .pc,
            hasLaunchedBefore: true,
            hasConfirmedSystemAudioPermission: true
        )
        let h1 = TestHarness(devices: [Self.sampleSerialDevice], initialSettingsData: try JSONEncoder().encode(pcGranted))
        let s1 = h1.makeSession()
        _ = await s1.startLifecycle()
        #expect(s1.isMusicCaptureRunning == true)
        #expect(s1.musicSyncStatus == .listening(.pc))
        #expect(h1.audio.startedSources == [.systemAudio])
        #expect(h1.audio.authorizationRequests.isEmpty)

        // 2. pc without confirmed permission -> skips capture, no prompt, actionable status message
        let pcUnconfirmed = AppSettings(
            mode: .music,
            musicSrc: .pc,
            hasLaunchedBefore: true,
            hasConfirmedSystemAudioPermission: false
        )
        let h2 = TestHarness(devices: [Self.sampleSerialDevice], initialSettingsData: try JSONEncoder().encode(pcUnconfirmed))
        let s2 = h2.makeSession()
        _ = await s2.startLifecycle()
        #expect(s2.isMusicCaptureRunning == false)
        #expect(h2.audio.startedSources.isEmpty)
        #expect(h2.audio.authorizationRequests.isEmpty)
        if case .permissionDenied(.systemAudio, let msg) = s2.musicSyncStatus {
            #expect(msg.contains("System Settings"))
        } else {
            Issue.record("Expected systemAudio permissionDenied status, got \(s2.musicSyncStatus)")
        }
        #expect(s2.statusMessage?.contains("System Settings") == true)

        // 3. mic when authorized -> auto-starts microphone without prompting
        let micSettings = AppSettings(
            mode: .music,
            musicSrc: .mic,
            hasLaunchedBefore: true
        )
        let h3 = TestHarness(devices: [Self.sampleSerialDevice], initialSettingsData: try JSONEncoder().encode(micSettings))
        h3.audio.setAuthorizationStatus(.authorized, for: .microphone)
        let s3 = h3.makeSession()
        _ = await s3.startLifecycle()
        #expect(s3.isMusicCaptureRunning == true)
        #expect(s3.musicSyncStatus == .listening(.mic))
        #expect(h3.audio.startedSources == [.microphone])
        #expect(h3.audio.authorizationRequests.isEmpty)

        // 4. mic when notDetermined -> MUST NOT call requestAuthorization; surfaces actionable message
        let h4 = TestHarness(devices: [Self.sampleSerialDevice], initialSettingsData: try JSONEncoder().encode(micSettings))
        h4.audio.setAuthorizationStatus(.notDetermined, for: .microphone)
        let s4 = h4.makeSession()
        _ = await s4.startLifecycle()
        #expect(s4.isMusicCaptureRunning == false)
        #expect(h4.audio.startedSources.isEmpty)
        #expect(h4.audio.authorizationRequests.isEmpty)
        if case .permissionDenied(.microphone, let msg) = s4.musicSyncStatus {
            #expect(msg.contains("Microphone"))
        } else {
            Issue.record("Expected microphone permissionDenied status, got \(s4.musicSyncStatus)")
        }

        // 5. device (controller built-in mic) with delayed USB attachment -> sends RB 0x85 [3, idx] once connected
        let devSettings = AppSettings(
            mode: .music,
            musicSrc: .device,
            devMusicIdx: 7,
            connType: .serial,
            hasLaunchedBefore: true
        )
        let h5 = TestHarness(devices: [], initialSettingsData: try JSONEncoder().encode(devSettings))
        let s5 = h5.makeSession()
        _ = await s5.startLifecycle()
        #expect(s5.connectionState == .disconnected)

        // Now controller attaches after startup coalescing
        h5.transport.emit(.devicesChanged([Self.sampleSerialDevice]))
        for _ in 0..<200 {
            if s5.musicSyncStatus == .controllerMicActive(effectIndex: 7) { break }
            await Task.yield()
        }
        #expect(s5.connectionState == .connected(Self.sampleSerialDevice))
        #expect(s5.musicSyncStatus == .controllerMicActive(effectIndex: 7))
        let hasDeviceMusicCommand = h5.transport.sentSerialFrames.contains { frame in
            frame.count == 8 && frame[0] == 0x52 && frame[1] == 0x42 && frame[4] == 0x85 && frame[5] == 3 && frame[6] == 7
        }
        #expect(hasDeviceMusicCommand == true)

        // 6. pcdevice round-trip: started in session A (sets mode = .hardware), persisted, and relaunched in session B
        let h6A = TestHarness(devices: [Self.sampleSerialDevice])
        let s6A = h6A.makeSession()
        try await s6A.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        s6A.setMusicSource(.pcdevice)
        await s6A.setControllerMusicEffectIndex(4)
        await s6A.startMusicSync(userInitiated: true)
        s6A.settings.hasLaunchedBefore = true
        s6A.flushPendingSettingsSave()

        let h6B = TestHarness(devices: [Self.sampleSerialDevice], initialSettingsData: h6A.store.storedData)
        let s6B = h6B.makeSession()
        _ = await s6B.startLifecycle()
        #expect(s6B.isMusicCaptureRunning == true)
        #expect(s6B.musicSyncStatus == .listening(.pcdevice))
        #expect(s6B.settings.mode == .hardware)
        let hasPCDeviceCommand = h6B.transport.sentSerialFrames.contains { frame in
            frame.count == 8 && frame[0] == 0x52 && frame[1] == 0x42 && frame[4] == 0x85 && frame[5] == 3 && frame[6] == 4
        }
        #expect(hasPCDeviceCommand == true)
    }

    @Test("Launch auto-resumes Screen Sync when Screen Recording permission exists and skips without prompting when missing")
    func autoResumeScreenSyncPermissionGated() async throws {
        let screenSettings = AppSettings(
            mode: .screen,
            selectedDisplayUUID: Self.sampleDisplay.uuid,
            selectedDisplayName: Self.sampleDisplay.name,
            hasLaunchedBefore: true
        )
        let encoded = try JSONEncoder().encode(screenSettings)

        // Permission granted -> resumes capture on saved display
        let hGranted = TestHarness(devices: [Self.sampleSerialDevice], initialSettingsData: encoded)
        hGranted.screen.setPermissionGranted(true)
        hGranted.screen.setDisplays([Self.sampleDisplay])
        let sGranted = hGranted.makeSession()

        _ = await sGranted.startLifecycle()
        #expect(sGranted.isScreenCaptureRunning == true)
        #expect(sGranted.selectedDisplayID == Self.sampleDisplay.displayID)
        let firstStart = try #require(hGranted.screen.startCaptureCalls.first)
        #expect(hGranted.screen.startCaptureCalls.count == 1)
        #expect(firstStart.displayID == Self.sampleDisplay.displayID)

        // Permission missing -> never invokes listDisplays/startCapture (no OS prompt), surfaces clear message
        let hDenied = TestHarness(devices: [Self.sampleSerialDevice], initialSettingsData: encoded)
        hDenied.screen.setPermissionGranted(false)
        hDenied.screen.setDisplays([Self.sampleDisplay])
        let sDenied = hDenied.makeSession()

        _ = await sDenied.startLifecycle()
        #expect(sDenied.isScreenCaptureRunning == false)
        #expect(hDenied.screen.listDisplaysCallCount == 0)
        #expect(hDenied.screen.startCaptureCalls.isEmpty)
        #expect(sDenied.screenSyncStatus == "Permission required")
        #expect(sDenied.statusMessage?.contains("Screen Recording") == true)
    }

    // MARK: - Slice 4: Sleep → Auto-Off → Wake → Restore

    private static func settle(maxYields: Int = 200, until condition: () -> Bool) async {
        for _ in 0..<maxYields {
            if condition() { return }
            await Task.yield()
        }
    }

    @Test("Sleep sends all-black frame, suppresses streaming, guards duplicate sleep events, and restores lighting on wake")
    func sleepAutoOffAndWakeRestoreWithDuplicateSleepGuard() async throws {
        let initial = AppSettings(
            mode: .staticColor,
            color: .red,
            ledCount: 4,
            transport: .sc,
            connType: .serial,
            power: true,
            autoOffOnSleep: true,
            hasLaunchedBefore: true
        )
        let harness = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(initial)
        )
        let session = harness.makeSession()
        _ = await session.startLifecycle()
        harness.transport.clearSent()

        await session.renderTick()
        let litFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(litFrame[6..<(litFrame.count - 1)]) == [1, 255, 0, 0, 4])
        #expect(harness.lifecycle.streamingActivityActive == true)

        harness.transport.clearSent()

        // First sleep event: display sleep
        harness.lifecycle.emit(.screensDidSleep)
        await Self.settle { session.isSystemAsleep && !harness.transport.sentSerialFrames.isEmpty }

        #expect(session.isSystemAsleep == true)
        #expect(harness.lifecycle.streamingActivityActive == false)
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 4))
        #expect(harness.transport.sentSerialFrames.count == 1)
        let offFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(offFrame[6..<(offFrame.count - 1)]) == [1, 0, 0, 0, 4])

        // Second sleep event (system sleep after display sleep) must be ignored without extra frames
        harness.lifecycle.emit(.systemWillSleep)
        for _ in 0..<20 { await Task.yield() }
        #expect(harness.transport.sentSerialFrames.count == 1)

        // Render ticks while asleep MUST NOT send lit frames
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 1)

        // Wake event restores power, mode, App Nap assertion, and streaming
        harness.transport.clearSent()
        harness.lifecycle.emit(.systemDidWake)
        await Self.settle { !session.isSystemAsleep && harness.lifecycle.streamingActivityActive }

        // Duplicate wake event (screensDidWake) is safely ignored
        harness.lifecycle.emit(.screensDidWake)
        for _ in 0..<20 { await Task.yield() }

        #expect(session.isSystemAsleep == false)
        #expect(session.settings.power == true)
        #expect(session.settings.mode == .staticColor)
        #expect(harness.lifecycle.streamingActivityActive == true)

        await session.renderTick()
        let restoredFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(restoredFrame[6..<(restoredFrame.count - 1)]) == [1, 255, 0, 0, 4])
    }

    @Test("Sleep stops active Music and Screen Sync captures, survives duplicate sleep and USB drop, and restores on wake")
    func sleepStopsAndRestoresActiveMusicAndScreenSync() async throws {
        // Case A: Active Music Sync (.pc) + duplicate sleep + USB drop during sleep -> reconnect & restore on wake
        let musicInit = AppSettings(
            mode: .music,
            musicSrc: .pc,
            ledCount: 4,
            transport: .sc,
            connType: .serial,
            autoOffOnSleep: true,
            hasLaunchedBefore: true,
            hasConfirmedSystemAudioPermission: true
        )
        let hMusic = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(musicInit)
        )
        let sMusic = hMusic.makeSession()
        _ = await sMusic.startLifecycle()
        #expect(sMusic.isMusicCaptureRunning == true)
        #expect(sMusic.connectionState == .connected(Self.sampleSerialDevice))

        hMusic.transport.clearSent()
        hMusic.lifecycle.emit(.screensDidSleep)
        await Self.settle { sMusic.isSystemAsleep && !sMusic.isMusicCaptureRunning && !hMusic.transport.sentSerialFrames.isEmpty }
        #expect(hMusic.audio.activeSource == nil)
        let musicOffFrame = try #require(hMusic.transport.sentSerialFrames.last)
        #expect(Array(musicOffFrame[6..<(musicOffFrame.count - 1)]) == [1, 0, 0, 0, 4])

        // Second sleep event arrives while capture is already stopped -> MUST NOT overwrite snapshot!
        hMusic.lifecycle.emit(.systemWillSleep)
        for _ in 0..<20 { await Task.yield() }

        // Simulate USB hub power cut disconnecting controller during sleep
        hMusic.transport.emit(.disconnected(deviceID: Self.sampleSerialDevice.id, errorDescription: "USB suspended"))
        await Self.settle { sMusic.connectionState == .disconnected }
        #expect(sMusic.connectionState == .disconnected)

        // Wake: reconnects controller AND restarts Music Sync capture from pre-sleep snapshot
        hMusic.lifecycle.emit(.systemDidWake)
        await Self.settle {
            !sMusic.isSystemAsleep
                && sMusic.connectionState == .connected(Self.sampleSerialDevice)
                && sMusic.isMusicCaptureRunning
        }
        #expect(sMusic.connectionState == .connected(Self.sampleSerialDevice))
        #expect(sMusic.isMusicCaptureRunning == true)
        #expect(sMusic.musicSyncStatus == .listening(.pc))
        #expect(sMusic.settings.mode == .music)

        // Case B: Active Screen Sync + duplicate sleep -> stops capture on sleep and restores on wake
        let screenInit = AppSettings(
            mode: .screen,
            ledCount: 4,
            transport: .sc,
            connType: .serial,
            autoOffOnSleep: true,
            selectedDisplayUUID: Self.sampleDisplay.uuid,
            selectedDisplayName: Self.sampleDisplay.name,
            hasLaunchedBefore: true
        )
        let hScreen = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(screenInit)
        )
        hScreen.screen.setPermissionGranted(true)
        hScreen.screen.setDisplays([Self.sampleDisplay])
        let sScreen = hScreen.makeSession()
        _ = await sScreen.startLifecycle()
        #expect(sScreen.isScreenCaptureRunning == true)
        #expect(hScreen.screen.activeDisplayID == Self.sampleDisplay.displayID)

        hScreen.transport.clearSent()
        hScreen.lifecycle.emit(.screensDidSleep)
        await Self.settle { sScreen.isSystemAsleep && !sScreen.isScreenCaptureRunning && !hScreen.transport.sentSerialFrames.isEmpty }
        #expect(hScreen.screen.activeDisplayID == nil)

        // Second sleep event must not clobber pre-sleep Screen Sync snapshot
        hScreen.lifecycle.emit(.systemWillSleep)
        for _ in 0..<20 { await Task.yield() }

        hScreen.lifecycle.emit(.screensDidWake)
        await Self.settle { !sScreen.isSystemAsleep && sScreen.isScreenCaptureRunning }
        #expect(sScreen.isScreenCaptureRunning == true)
        #expect(hScreen.screen.activeDisplayID == Self.sampleDisplay.displayID)
        #expect(sScreen.settings.mode == .screen)
    }

    @Test("Auto-off on sleep toggle-off leaves lights and captures untouched, and powered-off state stays off on wake")
    func sleepToggleOffNoOpAndPowerOffPreservedOnWake() async throws {
        // Case A: autoOffOnSleep == false leaves lights, capture, and streaming untouched
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        session.setLEDCount(4)
        session.setTransport(.sc)
        session.setStaticColor(.red)
        session.setAutoOffOnSleep(false)
        #expect(session.settings.autoOffOnSleep == false)

        _ = await session.startLifecycle()
        harness.transport.clearSent()
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 1)

        harness.transport.clearSent()
        harness.lifecycle.emit(.screensDidSleep)
        harness.lifecycle.emit(.systemWillSleep)
        for _ in 0..<30 { await Task.yield() }

        #expect(session.isSystemAsleep == false)
        #expect(harness.transport.sentSerialFrames.isEmpty) // No black/off frame sent
        #expect(harness.lifecycle.streamingActivityActive == true)

        // Case B: autoOffOnSleep == true when power was ALREADY false -> wake keeps power false
        session.setAutoOffOnSleep(true)
        session.setPower(false)
        harness.lifecycle.emit(.screensDidSleep)
        await Self.settle { session.isSystemAsleep }
        harness.lifecycle.emit(.screensDidWake)
        await Self.settle { !session.isSystemAsleep }
        #expect(session.settings.power == false)
    }

    // MARK: - Slice 5: Quit Auto-Off Flush

    @Test("prepareForTermination with turnOffOnQuit enabled stops captures/streaming, flushes all-black frame, and preserves persisted power")
    func quitAutoOffFlushesAllBlackFramePreservesPowerAndClosesCleanly() async throws {
        let initial = AppSettings(
            mode: .music,
            musicSrc: .pc,
            ledCount: 5,
            transport: .sc,
            connType: .hid,
            power: true,
            turnOffOnQuit: true,
            hasLaunchedBefore: true,
            hasConfirmedSystemAudioPermission: true
        )
        let harness = TestHarness(
            devices: [Self.sampleHIDDevice],
            initialSettingsData: try JSONEncoder().encode(initial)
        )
        let session = harness.makeSession()
        _ = await session.startLifecycle()
        #expect(session.connectionState == .connected(Self.sampleHIDDevice))
        #expect(session.isMusicCaptureRunning == true)
        #expect(harness.lifecycle.streamingActivityActive == true)

        harness.transport.clearSent()
        await session.prepareForTermination()

        // Exactly one 64-byte HID output report carrying all-black SC frame [1, 0, 0, 0, 5]
        #expect(harness.transport.sentHIDReports.count == 1)
        let report = try #require(harness.transport.sentHIDReports.first)
        #expect(report.count == 64)
        #expect(Array(report[0..<4]) == [0x53, 0x43, 0x00, 0x0C])
        #expect(report[5] == 0x80)
        #expect(Array(report[6..<11]) == [1, 0, 0, 0, 5])
        let sum = report[0..<11].reduce(UInt32(0)) { $0 &+ UInt32($1) }
        #expect(report[11] == UInt8(sum & 0xFF))
        #expect(Array(report[12..<64]) == Array(repeating: UInt8(0), count: 52))

        // Streaming, captures, observation, discovery, App Nap, and transport cleanly stopped
        #expect(session.isRenderLoopRunning == false)
        #expect(session.isMusicCaptureRunning == false)
        #expect(harness.audio.activeSource == nil)
        #expect(harness.lifecycle.streamingActivityActive == false)
        #expect(harness.lifecycle.isObserving == false)
        #expect(harness.transport.discoveryStarted == false)
        #expect(harness.transport.openedDevice == nil)
        #expect(session.connectionState == .disconnected)

        // Persisted settings still have power == true and mode == .music so next launch resumes lit
        let persistedData = try #require(harness.store.storedData)
        let reloaded = try JSONDecoder().decode(AppSettings.self, from: persistedData)
        #expect(reloaded.power == true)
        #expect(reloaded.mode == .music)

        // Idempotent second call sends no duplicate frames
        await session.prepareForTermination()
        #expect(harness.transport.sentHIDReports.count == 1)
    }

    @Test("prepareForTermination with turnOffOnQuit disabled skips sending off frame while still stopping captures and streaming")
    func quitWithTurnOffDisabledSkipsOffFrame() async throws {
        let initial = AppSettings(
            mode: .screen,
            ledCount: 4,
            transport: .sc,
            connType: .serial,
            power: true,
            turnOffOnQuit: true,
            selectedDisplayUUID: Self.sampleDisplay.uuid,
            selectedDisplayName: Self.sampleDisplay.name,
            hasLaunchedBefore: true
        )
        let harness = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(initial)
        )
        harness.screen.setPermissionGranted(true)
        harness.screen.setDisplays([Self.sampleDisplay])
        let session = harness.makeSession()

        _ = await session.startLifecycle()
        session.setTurnOffOnQuit(false)
        #expect(session.settings.turnOffOnQuit == false)
        #expect(session.isScreenCaptureRunning == true)

        harness.transport.clearSent()
        await session.prepareForTermination()

        #expect(harness.transport.sentSerialFrames.isEmpty)
        #expect(session.isScreenCaptureRunning == false)
        #expect(harness.screen.activeDisplayID == nil)
        #expect(session.isRenderLoopRunning == false)
        #expect(harness.lifecycle.streamingActivityActive == false)
        #expect(harness.lifecycle.isObserving == false)
        #expect(harness.transport.openedDevice == nil)

        let persistedData = try #require(harness.store.storedData)
        let reloaded = try JSONDecoder().decode(AppSettings.self, from: persistedData)
        #expect(reloaded.turnOffOnQuit == false)
    }

    // MARK: - Slice 6: App Nap Activity Assertion & In-Flight Write / RB Flush

    @Test("App Nap streaming activity assertion tracks streaming vs paused, sleeping, disconnected, stopped, and quit states cleanly")
    func appNapActivityAssertionLifecycle() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()

        // Disconnected & stopped -> no activity
        #expect(harness.lifecycle.streamingActivityActive == false)
        #expect(harness.lifecycle.beginActivityReasons.isEmpty)

        // Render loop running while disconnected -> still no activity
        session.startRenderLoop()
        #expect(harness.lifecycle.streamingActivityActive == false)

        // Connected + render loop running -> activity active
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        #expect(harness.lifecycle.streamingActivityActive == true)
        #expect(harness.lifecycle.beginActivityReasons.count == 1)

        // Paused during readDeviceInfo -> activity temporarily ended, then re-acquired
        harness.transport.setHoldWrites(true)
        let infoTask = Task { await session.readDeviceInfo() }
        await Self.settle { harness.transport.inFlightWriteCount > 0 }
        #expect(harness.lifecycle.streamingActivityActive == false)

        harness.transport.setHoldWrites(false)
        harness.transport.releaseAllHeldWrites()
        _ = await infoTask.value
        #expect(harness.lifecycle.streamingActivityActive == true)

        // Sleep ends activity; wake re-acquires activity
        harness.lifecycle.emit(.screensDidSleep)
        await Self.settle { session.isSystemAsleep }
        #expect(harness.lifecycle.streamingActivityActive == false)

        harness.lifecycle.emit(.screensDidWake)
        await Self.settle { !session.isSystemAsleep && harness.lifecycle.streamingActivityActive }
        #expect(harness.lifecycle.streamingActivityActive == true)

        // Stopping render loop ends activity; restarting re-acquires it
        session.stopRenderLoop()
        #expect(harness.lifecycle.streamingActivityActive == false)
        session.startRenderLoop()
        #expect(harness.lifecycle.streamingActivityActive == true)

        // Disconnecting ends activity; reconnecting re-acquires it
        await session.disconnect()
        #expect(harness.lifecycle.streamingActivityActive == false)
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        #expect(harness.lifecycle.streamingActivityActive == true)

        // Termination ends activity with balanced begin/end count
        await session.prepareForTermination()
        #expect(harness.lifecycle.streamingActivityActive == false)
        #expect(harness.lifecycle.beginActivityReasons.count == harness.lifecycle.endActivityCount)
    }

    @Test("Quit off-frame waits for in-flight USB write and encodes exact RB 0x86 all-black frame on RB transport")
    func quitWaitsForInFlightWriteAndSendsRBBlackFrame() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(3)
        session.setTransport(.rb)
        session.setStaticColor(.red)
        session.setTurnOffOnQuit(true)
        session.startRenderLoop()

        // Hold an in-flight red frame write
        harness.transport.setHoldWrites(true)
        let renderTask = Task { await session.renderTick() }
        await Self.settle { harness.transport.inFlightWriteCount > 0 }

        // Trigger quit while red frame is still in flight
        let quitTask = Task { await session.prepareForTermination() }
        for _ in 0..<5 { await Task.yield() }

        // Release in-flight red frame -> quit flushes black RB 0x86 frame AFTER it
        harness.transport.setHoldWrites(false)
        harness.transport.releaseAllHeldWrites()
        await renderTask.value
        await quitTask.value

        #expect(harness.transport.sentSerialFrames.count == 2)
        let lastFrame = try #require(harness.transport.sentSerialFrames.last)
        // RB 0x86 all-black for 3 LEDs: 52 42 0B <seq> 86 01 00 00 00 03 <cksum>
        #expect(lastFrame.count == 11)
        #expect(Array(lastFrame[0..<3]) == [0x52, 0x42, 0x0B])
        #expect(lastFrame[4] == 0x86)
        #expect(Array(lastFrame[5..<10]) == [1, 0, 0, 0, 3])
        let sum = lastFrame.dropLast().reduce(UInt32(0)) { $0 &+ UInt32($1) }
        #expect(lastFrame.last == UInt8(sum & 0xFF))
    }

    @Test("Sleep while in non-music Hardware mode sends black frame and wake re-sends RB 0x85 [type, index] without reviving turned-off hardware light")
    func sleepAndWakeRestoresNonMusicHardwareEffect() async throws {
        let initial = AppSettings(
            mode: .staticColor,
            ledCount: 4,
            transport: .sc,
            connType: .serial,
            power: true,
            autoOffOnSleep: true,
            hasLaunchedBefore: true
        )
        let harness = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(initial)
        )
        let session = harness.makeSession()
        _ = await session.startLifecycle()
        #expect(session.connectionState == .connected(Self.sampleSerialDevice))

        // Enter non-music hardware mode with type=2, index=7
        await session.sendHardwareEffect(type: 2, index: 7)
        #expect(session.settings.mode == .hardware)
        #expect(session.hardwareState.effectType == 2)
        #expect(session.hardwareState.effectIndex == 7)
        #expect(session.hardwareState.previousMode == .staticColor)

        // Sleep -> sends all-black frame; duplicate sleep is ignored
        harness.transport.clearSent()
        harness.lifecycle.emit(.screensDidSleep)
        await Self.settle { session.isSystemAsleep && !harness.transport.sentSerialFrames.isEmpty }
        harness.lifecycle.emit(.systemWillSleep)
        for _ in 0..<15 { await Task.yield() }

        #expect(session.isSystemAsleep == true)
        #expect(harness.transport.sentSerialFrames.count == 1)
        let blackFrame = try #require(harness.transport.sentSerialFrames.first)
        #expect(Array(blackFrame[6..<(blackFrame.count - 1)]) == [1, 0, 0, 0, 4])

        // Wake -> re-sends RB 0x85 [2, 7] to resume onboard hardware effect
        harness.transport.clearSent()
        harness.lifecycle.emit(.systemDidWake)
        await Self.settle {
            !session.isSystemAsleep && harness.transport.sentSerialFrames.contains { frame in
                frame.count == 8 && frame[0] == 0x52 && frame[1] == 0x42 && frame[4] == 0x85
            }
        }

        #expect(session.isSystemAsleep == false)
        #expect(session.settings.mode == .hardware)
        #expect(session.hardwareState.effectType == 2)
        #expect(session.hardwareState.effectIndex == 7)
        #expect(session.hardwareState.previousMode == .staticColor)
        let restoredFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(restoredFrame.count == 8)
        #expect(Array(restoredFrame[0..<3]) == [0x52, 0x42, 0x08])
        #expect(Array(restoredFrame[4..<7]) == [0x85, 0x02, 0x07])
        let restoredSum = restoredFrame.dropLast().reduce(UInt32(0)) { $0 &+ UInt32($1) }
        #expect(restoredFrame.last == UInt8(restoredSum & 0xFF))

        // USB hub drops during a second sleep -> wake reconnects and still re-sends RB 0x85 [2, 7]
        harness.transport.clearSent()
        harness.lifecycle.emit(.screensDidSleep)
        await Self.settle { session.isSystemAsleep && !harness.transport.sentSerialFrames.isEmpty }
        harness.transport.emit(.disconnected(deviceID: Self.sampleSerialDevice.id, errorDescription: "USB suspended"))
        await Self.settle { session.connectionState == .disconnected }

        harness.transport.clearSent()
        harness.lifecycle.emit(.systemDidWake)
        await Self.settle {
            !session.isSystemAsleep
                && session.connectionState == .connected(Self.sampleSerialDevice)
                && harness.transport.sentSerialFrames.contains { frame in
                    frame.count == 8 && frame[0] == 0x52 && frame[1] == 0x42 && frame[4] == 0x85 && frame[5] == 2 && frame[6] == 7
                }
        }
        #expect(harness.transport.sentSerialFrames.contains { frame in
            frame.count == 8 && frame[0] == 0x52 && frame[1] == 0x42 && frame[4] == 0x85 && frame[5] == 2 && frame[6] == 7
        })

        // If user explicitly sent Hardware Turn Off (0x97) before sleep, wake must NOT send RB 0x85
        await session.turnOffHardwareLight()
        harness.transport.clearSent()
        harness.lifecycle.emit(.screensDidSleep)
        await Self.settle { session.isSystemAsleep && !harness.transport.sentSerialFrames.isEmpty }

        harness.transport.clearSent()
        harness.lifecycle.emit(.systemDidWake)
        await Self.settle { !session.isSystemAsleep }
        for _ in 0..<20 { await Task.yield() }

        let sentAny0x85AfterTurnOff = harness.transport.sentSerialFrames.contains { frame in
            frame.count >= 5 && frame[0] == 0x52 && frame[1] == 0x42 && frame[4] == 0x85
        }
        #expect(sentAny0x85AfterTurnOff == false)
    }

    // MARK: - Slice 7: Per-App Audio Target Sleep/Wake, Termination & Launch Auto-Resume

    @Test("Sleep disarms Waiting for <App>… cleanly, wake preserves targeted app without unsolicited prompts, and termination disarms cleanly")
    func sleepWakeAndTerminationPreservePerAppAudioTargetAndDisarmWaitingCleanly() async throws {
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        let spotifyPlaying = AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: true)

        // Case A: Waiting for Spotify… with confirmed permission -> sleep disarms & ignores target changes -> wake re-arms or attaches
        let spotifyReady = OSAllocatedUnfairLock(initialState: false)
        let initGranted = AppSettings(
            mode: .music,
            musicSrc: .pc,
            musicAudioTarget: spotify,
            ledCount: 4,
            transport: .sc,
            connType: .serial,
            autoOffOnSleep: true,
            hasLaunchedBefore: true,
            hasConfirmedSystemAudioPermission: true
        )
        let hA = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(initGranted)
        )
        hA.audio.setStartResultHandler { _, target in
            target == spotify && spotifyReady.withLock { $0 } ? .attached : .waitingForTarget
        }
        let sA = hA.makeSession()
        _ = await sA.startLifecycle()
        #expect(sA.musicSyncStatus == .waitingForTarget(.pc, spotify))
        #expect(sA.isMusicSyncActive == true)
        #expect(sA.isMusicCaptureRunning == false)

        // Sleep disarms wait state, survives duplicate sleep, and ignores target arrival while asleep
        hA.transport.clearSent()
        hA.lifecycle.emit(.screensDidSleep)
        await Self.settle { sA.isSystemAsleep && sA.musicSyncStatus == .stopped && !hA.transport.sentSerialFrames.isEmpty }
        hA.lifecycle.emit(.systemWillSleep)
        for _ in 0..<20 { await Task.yield() }

        #expect(sA.musicSyncStatus == .stopped)
        #expect(sA.isMusicSyncActive == false)
        let startsWhileAsleep = hA.audio.startedCaptures.count
        hA.audio.emitTargetListChanged([spotifyPlaying])
        for _ in 0..<20 { await Task.yield() }
        #expect(hA.audio.startedCaptures.count == startsWhileAsleep)
        #expect(sA.musicSyncStatus == .stopped)

        // Wake while Spotify is still offline -> preserves Spotify target & re-arms Waiting for Spotify…
        hA.lifecycle.emit(.systemDidWake)
        await Self.settle { !sA.isSystemAsleep && sA.musicSyncStatus == .waitingForTarget(.pc, spotify) }
        #expect(sA.settings.musicAudioTarget == spotify)
        #expect(sA.musicSyncStatus == .waitingForTarget(.pc, spotify))
        #expect(sA.isMusicCaptureRunning == false)

        // Second sleep, Spotify becomes ready while asleep -> wake attaches directly to Spotify!
        hA.lifecycle.emit(.screensDidSleep)
        await Self.settle { sA.isSystemAsleep && sA.musicSyncStatus == .stopped }
        spotifyReady.withLock { $0 = true }
        hA.lifecycle.emit(.systemDidWake)
        await Self.settle { !sA.isSystemAsleep && sA.musicSyncStatus == .listening(.pc, spotify) }
        #expect(sA.isMusicCaptureRunning == true)
        #expect(hA.audio.activeTarget == spotify)

        // Case B: Listening on Spotify -> sleep -> Spotify quits during sleep -> wake preserves Spotify & enters Waiting
        hA.lifecycle.emit(.screensDidSleep)
        await Self.settle { sA.isSystemAsleep && !sA.isMusicCaptureRunning }
        spotifyReady.withLock { $0 = false }
        hA.lifecycle.emit(.systemDidWake)
        await Self.settle { !sA.isSystemAsleep && sA.musicSyncStatus == .waitingForTarget(.pc, spotify) }
        #expect(sA.settings.musicAudioTarget == spotify)
        #expect(sA.isMusicCaptureRunning == false)

        // Case C: Waiting for Spotify… with UNCONFIRMED permission -> sleep disarms -> wake MUST NOT call startCapture (no TCC prompt!)
        let hC = TestHarness(devices: [Self.sampleSerialDevice])
        hC.audio.setStartResult(.waitingForTarget)
        let sC = hC.makeSession()
        _ = await sC.startLifecycle()
        sC.setMusicSource(.pc)
        await sC.selectAudioTarget(spotify)
        await sC.startMusicSync(userInitiated: true)
        #expect(sC.musicSyncStatus == .waitingForTarget(.pc, spotify))
        #expect(sC.settings.hasConfirmedSystemAudioPermission == false)

        hC.lifecycle.emit(.screensDidSleep)
        await Self.settle { sC.isSystemAsleep && sC.musicSyncStatus == .stopped }
        let startsBeforeUnconfirmedWake = hC.audio.startedCaptures.count

        hC.lifecycle.emit(.systemDidWake)
        await Self.settle { !sC.isSystemAsleep && sC.musicSyncStatus != .stopped }
        #expect(hC.audio.startedCaptures.count == startsBeforeUnconfirmedWake)
        #expect(sC.settings.musicAudioTarget == spotify)
        #expect(sC.isMusicCaptureRunning == false)
        if case let .permissionDenied(kind, _) = sC.musicSyncStatus {
            #expect(kind == .systemAudio)
        } else {
            Issue.record("Expected systemAudio permissionDenied on unconfirmed wake auto-resume, got \(sC.musicSyncStatus)")
        }

        // Case D: Waiting for Spotify… in pcdevice -> sleep disarms -> wake restores pcdevice wait or attaches
        let devReady = OSAllocatedUnfairLock(initialState: false)
        let initPCDev = AppSettings(
            mode: .music,
            musicSrc: .pcdevice,
            musicAudioTarget: spotify,
            devMusicIdx: 5,
            ledCount: 4,
            transport: .sc,
            connType: .serial,
            autoOffOnSleep: true,
            hasLaunchedBefore: true,
            hasConfirmedSystemAudioPermission: true
        )
        let hD = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(initPCDev)
        )
        hD.audio.setStartResultHandler { _, target in
            target == spotify && devReady.withLock { $0 } ? .attached : .waitingForTarget
        }
        let sD = hD.makeSession()
        _ = await sD.startLifecycle()
        #expect(sD.musicSyncStatus == .waitingForTarget(.pcdevice, spotify))

        hD.lifecycle.emit(.screensDidSleep)
        await Self.settle { sD.isSystemAsleep && sD.musicSyncStatus == .stopped }
        devReady.withLock { $0 = true }
        hD.transport.clearSent()
        hD.lifecycle.emit(.systemDidWake)
        await Self.settle { !sD.isSystemAsleep && sD.musicSyncStatus == .listening(.pcdevice, spotify) }
        #expect(sD.settings.mode == .hardware)
        #expect(sD.settings.hardwareMusicSyncActive == true)
        #expect(hD.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 5 })

        // Case E: prepareForTermination while Waiting for Spotify… disarms cleanly and preserves persisted target
        let hE = TestHarness(devices: [Self.sampleSerialDevice])
        hE.audio.setStartResult(.waitingForTarget)
        let sE = hE.makeSession()
        _ = await sE.startLifecycle()
        sE.setMusicSource(.pc)
        await sE.selectAudioTarget(spotify)
        await sE.startMusicSync(userInitiated: true)
        #expect(sE.musicSyncStatus == .waitingForTarget(.pc, spotify))

        let stopsBeforeTerm = hE.audio.stopCount
        await sE.prepareForTermination()
        #expect(sE.musicSyncStatus == .stopped)
        #expect(sE.isMusicSyncActive == false)
        #expect(hE.audio.stopCount > stopsBeforeTerm)

        let persistedData = try #require(hE.store.storedData)
        let reloaded = try JSONDecoder().decode(AppSettings.self, from: persistedData)
        #expect(reloaded.musicAudioTarget == spotify)
        #expect(reloaded.mode == .music)
    }

    @Test("Launch auto-resume preserves persisted per-app Audio Target across pc and pcdevice and never triggers unsolicited OS permission prompts")
    func launchAutoResumePreservesPerAppAudioTargetAndNeverPromptsWithoutConfirmedPermission() async throws {
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        let spotifyPlaying = AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: true)

        // 1. Confirmed permission + offline Spotify (.pc) -> enters Waiting for Spotify… with dark LEDs, then auto-attaches on launch
        let ready1 = OSAllocatedUnfairLock(initialState: false)
        let settings1 = AppSettings(
            mode: .music,
            musicSrc: .pc,
            musicAudioTarget: spotify,
            ledCount: 4,
            transport: .sc,
            connType: .serial,
            hasLaunchedBefore: true,
            hasConfirmedSystemAudioPermission: true
        )
        let h1 = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(settings1)
        )
        h1.audio.setStartResultHandler { _, target in
            target == spotify && ready1.withLock { $0 } ? .attached : .waitingForTarget
        }
        let s1 = h1.makeSession()
        _ = await s1.startLifecycle()

        #expect(s1.settings.musicAudioTarget == spotify)
        #expect(s1.musicSyncStatus == .waitingForTarget(.pc, spotify))
        #expect(s1.isMusicCaptureRunning == false)
        #expect(h1.audio.startedCaptures == [FakeAudioCapture.StartCall(source: .systemAudio, target: spotify)])
        #expect(h1.audio.authorizationRequests.isEmpty)

        await s1.renderTick()
        #expect(s1.previewColors == Array(repeating: LEDColor.black, count: 4))

        ready1.withLock { $0 = true }
        h1.audio.emitTargetListChanged([spotifyPlaying])
        await Self.settle { s1.musicSyncStatus == .listening(.pc, spotify) }
        #expect(s1.isMusicCaptureRunning == true)

        // 2. Unconfirmed permission + persisted Spotify (.pc) -> NEVER calls startCapture (zero unsolicited TCC prompt)
        let settings2 = AppSettings(
            mode: .music,
            musicSrc: .pc,
            musicAudioTarget: spotify,
            hasLaunchedBefore: true,
            hasConfirmedSystemAudioPermission: false
        )
        let h2 = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(settings2)
        )
        let s2 = h2.makeSession()
        _ = await s2.startLifecycle()

        #expect(s2.settings.musicAudioTarget == spotify)
        #expect(h2.audio.startedCaptures.isEmpty)
        #expect(h2.audio.authorizationRequests.isEmpty)
        #expect(s2.isMusicSyncActive == false)
        if case let .permissionDenied(kind, _) = s2.musicSyncStatus {
            #expect(kind == .systemAudio)
        } else {
            Issue.record("Expected systemAudio permissionDenied on unconfirmed launch auto-resume, got \(s2.musicSyncStatus)")
        }

        // 3. Confirmed permission + offline Spotify (.pcdevice persisted from active hardware session) -> waits dark, auto-attaches with 0x85
        let ready3 = OSAllocatedUnfairLock(initialState: false)
        let settings3 = AppSettings(
            mode: .hardware,
            musicSrc: .pcdevice,
            musicAudioTarget: spotify,
            devMusicIdx: 8,
            ledCount: 4,
            transport: .sc,
            connType: .serial,
            hasLaunchedBefore: true,
            hasConfirmedSystemAudioPermission: true,
            hardwareMusicSyncActive: true
        )
        let h3 = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(settings3)
        )
        h3.audio.setStartResultHandler { _, target in
            target == spotify && ready3.withLock { $0 } ? .attached : .waitingForTarget
        }
        let s3 = h3.makeSession()
        _ = await s3.startLifecycle()

        #expect(s3.musicSyncStatus == .waitingForTarget(.pcdevice, spotify))
        #expect(s3.isMusicCaptureRunning == false)
        #expect(s3.settings.mode == .music)
        #expect(!h3.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })
        #expect(!h3.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x98 })

        ready3.withLock { $0 = true }
        h3.audio.emitTargetListChanged([spotifyPlaying])
        await Self.settle { s3.musicSyncStatus == .listening(.pcdevice, spotify) }
        #expect(s3.isMusicCaptureRunning == true)
        #expect(s3.settings.mode == .hardware)
        #expect(h3.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 8 })
    }

    @Test("pcdevice wake auto-resume and delayed USB reconnect preserve master power-off without emitting RB 0x85 until powered on")
    func pcDeviceWakeAutoResumeAndReconnectRespectMasterPowerOff() async throws {
        // Case A: Active pcdevice -> master power OFF -> sleep + USB drop -> wake & reconnect -> NO 0x85 until power ON
        let initSettings = AppSettings(
            mode: .hardware,
            musicSrc: .pcdevice,
            devMusicIdx: 6,
            ledCount: 4,
            transport: .sc,
            connType: .serial,
            power: true,
            autoOffOnSleep: true,
            hasLaunchedBefore: true,
            hasConfirmedSystemAudioPermission: true,
            hardwareMusicSyncActive: true
        )
        let hA = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialSettingsData: try JSONEncoder().encode(initSettings)
        )
        let sA = hA.makeSession()
        _ = await sA.startLifecycle()
        #expect(sA.isMusicCaptureRunning == true)
        #expect(sA.settings.mode == .hardware)

        // Turn master power OFF (sends 0x97)
        hA.transport.clearSent()
        sA.setPower(false)
        await Self.settle { hA.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x97 } }

        // Sleep + USB drop during sleep
        hA.lifecycle.emit(.screensDidSleep)
        await Self.settle { sA.isSystemAsleep && !sA.isMusicCaptureRunning }
        hA.transport.emit(.disconnected(deviceID: Self.sampleSerialDevice.id, errorDescription: "USB suspended"))
        await Self.settle { sA.connectionState == .disconnected }

        // Wake & reconnect -> must NOT emit RB 0x85 while power == false
        hA.transport.clearSent()
        hA.lifecycle.emit(.systemDidWake)
        await Self.settle {
            !sA.isSystemAsleep
                && sA.connectionState == .connected(Self.sampleSerialDevice)
                && sA.isMusicCaptureRunning
        }
        for _ in 0..<25 { await Task.yield() }

        #expect(sA.settings.power == false)
        #expect(sA.settings.mode == .hardware)
        #expect(sA.settings.hardwareMusicSyncActive == true)
        #expect(!hA.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })

        // Turning power ON restores RB 0x85 [3, 6]
        sA.setPower(true)
        await Self.settle {
            hA.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 6 }
        }
        #expect(hA.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 6 })

        // Case B: Launch with pcdevice & power == false while disconnected -> controller later attaches -> NO 0x85 until power ON
        let offlinePowerOffSettings = AppSettings(
            mode: .hardware,
            musicSrc: .pcdevice,
            devMusicIdx: 7,
            connType: .serial,
            power: false,
            hasLaunchedBefore: true,
            hasConfirmedSystemAudioPermission: true,
            hardwareMusicSyncActive: true
        )
        let hB = TestHarness(
            devices: [],
            initialSettingsData: try JSONEncoder().encode(offlinePowerOffSettings)
        )
        let sB = hB.makeSession()
        _ = await sB.startLifecycle()
        #expect(sB.isMusicCaptureRunning == true)
        #expect(sB.connectionState == .disconnected)

        hB.transport.emit(.devicesChanged([Self.sampleSerialDevice]))
        await Self.settle(maxYields: 400) {
            sB.connectionState == .connected(Self.sampleSerialDevice)
                && sB.autoConnectTask == nil
                && !sB.isStreamingPaused
        }
        for _ in 0..<25 { await Task.yield() }

        #expect(sB.connectionState == .connected(Self.sampleSerialDevice))
        #expect(sB.settings.power == false)
        #expect(!hB.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })

        sB.setPower(true)
        await Self.settle {
            hB.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 7 }
        }
        #expect(hB.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 7 })
    }
}
