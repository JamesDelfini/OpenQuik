import Foundation
import Testing
@testable import OpenQuikCore

@Suite("Menu Bar Quick Controls & Flat Brightness Seam")
@MainActor
struct MenuBarQuickControlsTests {
    static let sampleSerialDevice = USBDeviceDescriptor(
        id: "serial:/dev/cu.usbmodem1",
        name: "Robobloq Serial",
        transportKind: .serial,
        serialPath: "/dev/cu.usbmodem1"
    )

    static func sineChunk(
        frequencyHz: Double,
        amplitude: Float = 0.5,
        sampleCount: Int = 2048,
        sampleRate: Double = 48_000.0
    ) -> AudioPCMChunk {
        var samples = [Float](repeating: 0, count: sampleCount)
        let twoPiFOverSR = 2.0 * Double.pi * frequencyHz / sampleRate
        for n in 0..<sampleCount {
            samples[n] = amplitude * Float(sin(twoPiFOverSR * Double(n)))
        }
        return AudioPCMChunk(samples: samples, sampleRate: sampleRate)
    }

    static func silenceChunk(
        sampleCount: Int = 2048,
        sampleRate: Double = 48_000.0
    ) -> AudioPCMChunk {
        AudioPCMChunk(samples: [Float](repeating: 0, count: sampleCount), sampleRate: sampleRate)
    }

    // MARK: - Slice 1: App-rendered source classification + synchronized style & dimming presets

    @Test("MusicSource.isAppRendered distinguishes app-rendered sources from controller-rendered sources and quick-control presets sync live output and persistence")
    func appRenderedSourcesAndSynchronizedStyleAndDimmingPresets() async throws {
        // Only Mac system audio (.pc) and Mac microphone (.mic) are app-rendered Audio Sources
        #expect(MusicSource.pc.isAppRendered == true)
        #expect(MusicSource.mic.isAppRendered == true)
        #expect(MusicSource.device.isAppRendered == false)
        #expect(MusicSource.pcdevice.isAppRendered == false)

        // Only Mac system-audio sources (.pc and .pcdevice) use system audio targeting
        #expect(MusicSource.pc.usesSystemAudio == true)
        #expect(MusicSource.pcdevice.usesSystemAudio == true)
        #expect(MusicSource.mic.usesSystemAudio == false)
        #expect(MusicSource.device.usesSystemAudio == false)

        // All 5 Visualization Styles and all 5 selectable Dimming & Dynamics presets match spec labels
        #expect(MusicStyle.allCases.map(\.displayName) == [
            "Spectrum", "Bass pulse", "VU meter", "Beat flash", "Energy flow"
        ])
        #expect(MusicDimmingPreset.selectablePresets.map(\.displayName) == [
            "Classic", "Balanced", "Deep Contrast", "Ambient Glow", "Fixed Ref"
        ])

        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(6)
        session.setTransport(.sc)
        session.setMusicSource(.pc)
        session.setMusicRainbow(false)
        session.setMusicColor(.white)
        session.setMusicSensitivity(100)
        await session.startMusicSync()

        // Main Window enters Custom dimming + Compare Classic; Menu Bar preset click resets both cleanly
        session.updateMusicDimming { $0.noiseGate = 0.20 }
        #expect(session.settings.musicDimming.preset == .custom)
        session.setMusicDimmingCompareClassic(true)
        #expect(session.musicDimmingCompareClassic == true)

        // Switch Visualization Style to Bass pulse & Dimming preset to Ambient Glow (like clicking Menu Bar pills)
        session.setMusicStyle(.pulse)
        session.setMusicDimmingPreset(.ambientGlow)

        #expect(session.settings.music == .pulse)
        #expect(session.settings.musicDimming == .ambientGlow)
        #expect(session.effectiveMusicDimming == .ambientGlow)
        #expect(session.musicDimmingCompareClassic == false)

        // Ambient Glow produces a non-zero subtle floor on Bass pulse during silence
        harness.audio.pushPCM(Self.silenceChunk())
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        let ambientGlowSilenceR = session.previewColors[0].r
        #expect(ambientGlowSilenceR > 0 && ambientGlowSilenceR < 50)

        // Switch Dimming preset to Deep Contrast -> drops silence immediately to true black on both preview and wire
        session.setMusicDimmingPreset(.deepContrast)
        #expect(session.settings.musicDimming == .deepContrast)
        harness.audio.pushPCM(Self.silenceChunk())
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 6))
        let darkFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(darkFrame[7] == 0 && darkFrame[8] == 0 && darkFrame[9] == 0)

        // Cycle remaining styles and presets to confirm synchronized settings updates & persistence
        for style in MusicStyle.allCases {
            session.setMusicStyle(style)
            #expect(session.settings.music == style)
        }
        for preset in MusicDimmingPreset.selectablePresets {
            session.setMusicDimmingPreset(preset)
            #expect(session.settings.musicDimming.preset == preset)
            #expect(session.effectiveMusicDimming.preset == preset)
        }

        // Persist and reload in a fresh session (Menu Bar and Main Window share one persisted state)
        harness.clock.advance(by: 0.35)
        let restored = harness.makeSession()
        #expect(restored.settings.music == .flow)
        #expect(restored.settings.musicDimming == .fixedReference)
    }

    // MARK: - Slice 2: Flat continuous Brightness slider integer snapping & debounce stability

    @Test("Flat continuous Brightness slider values snap to exact integer 0-100%, update wire output immediately, and skip redundant saves on sub-integer jitter")
    func flatBrightnessSliderIntegerSnappingAndDebounceStability() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(2)
        session.setTransport(.sc)
        session.setStaticColor(.white)
        // Flush initial setup saves so we observe brightness saves cleanly
        harness.clock.advance(by: 0.35)
        let baselineSaveCount = harness.store.saveCount

        // Simulate continuous flat slider drag rounding to exact integer 50%
        session.setBrightness(Int(49.6.rounded()))
        #expect(session.settings.clampedBrightness == 50)
        await session.renderTick()
        let halfFrame = try #require(harness.transport.sentSerialFrames.last)
        // Static white (255, 255, 255) at 50% -> round(255 * 0.5) == 128
        #expect(halfFrame[7] == 128 && halfFrame[8] == 128 && halfFrame[9] == 128)

        // Sub-integer drag jitter (50.2 -> 50, 49.8 -> 50) at t+200ms must NOT cancel/push out the pending 300ms save
        harness.clock.advance(by: 0.20)
        session.setBrightness(Int(50.2.rounded()))
        session.setBrightness(Int(49.8.rounded()))
        #expect(session.settings.clampedBrightness == 50)

        // At t+300ms (100ms later), the original save fires once
        harness.clock.advance(by: 0.10)
        #expect(harness.store.saveCount == baselineSaveCount + 1)

        // Repeated identical rounded brightness after save must NOT schedule another save
        session.setBrightness(Int(50.4.rounded()))
        harness.clock.advance(by: 0.35)
        #expect(harness.store.saveCount == baselineSaveCount + 1)

        // Boundary clamping for continuous out-of-range values
        session.setBrightness(Int((-3.4).rounded()))
        #expect(session.settings.clampedBrightness == 0)
        await session.renderTick()
        let zeroFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(zeroFrame[7] == 0 && zeroFrame[8] == 0 && zeroFrame[9] == 0)

        session.setBrightness(Int(104.8.rounded()))
        #expect(session.settings.clampedBrightness == 100)
        await session.renderTick()
        let fullFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(fullFrame[7] == 255 && fullFrame[8] == 255 && fullFrame[9] == 255)

        // Synchronized persisted state restores exact integer brightness
        session.setBrightness(Int(37.4.rounded()))
        harness.clock.advance(by: 0.35)
        let restored = harness.makeSession()
        #expect(restored.settings.clampedBrightness == 37)
    }

    // MARK: - Slice 3: Synchronized status badge updates & mode-switch orthogonality

    @Test("Music Sync status badge stays synchronized across all Audio Sources, preserves Stop Music Sync across non-Music modes, and stays orthogonal to Screen Sync")
    func musicStatusBadgeAndModeOrthogonality() async throws {
        let display = DisplayDescriptor(
            displayID: 1,
            uuid: "main-display-uuid",
            name: "Built-in Retina Display",
            width: 1920,
            height: 1080,
            isMain: true
        )
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        harness.screen.setDisplays([display])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)

        // Stopped initially
        #expect(session.isMusicSyncActive == false)
        #expect(session.musicSyncStatus == .stopped)
        #expect(session.musicSyncStatus.isActive == false)
        #expect(session.musicSyncStatus.badgeText == "Stopped")

        // Start Mac system audio (.pc) -> active status badge updates for both Main Window & Menu Bar
        session.setMusicSource(.pc)
        await session.startMusicSync(userInitiated: true)
        #expect(session.settings.mode == .music)
        #expect(session.settings.musicSrc.isAppRendered == true)
        #expect(session.isMusicSyncActive == true)
        #expect(session.musicSyncStatus.isActive == true)
        #expect(session.musicSyncStatus.badgeText == "Listening · All Mac Audio")

        // Switching to non-Music modes hides Music tuning controls (mode != .music) while keeping Stop Music Sync & status active
        for nonMusicMode in [LightingMode.staticColor, .gradient, .effects, .screen] {
            session.setMode(nonMusicMode)
            #expect(session.settings.mode == nonMusicMode)
            #expect(session.isMusicSyncActive == true)
            #expect(session.musicSyncStatus.badgeText == "Listening · All Mac Audio")
        }

        // Stopping Music Sync while in a non-Music mode clears active status without changing the selected mode
        session.setMode(.staticColor)
        await session.stopMusicSync()
        #expect(session.settings.mode == .staticColor)
        #expect(session.isMusicSyncActive == false)
        #expect(session.musicSyncStatus == .stopped)
        #expect(session.musicSyncStatus.badgeText == "Stopped")

        // Mac microphone (.mic) -> app-rendered source with microphone badge
        session.setMusicSource(.mic)
        await session.startMusicSync(userInitiated: true)
        #expect(session.settings.mode == .music)
        #expect(session.settings.musicSrc.isAppRendered == true)
        #expect(session.musicSyncStatus.isActive == true)
        #expect(session.musicSyncStatus.badgeText == "Listening · Mac mic")
        await session.stopMusicSync()

        // Controller built-in mic (.device) -> controller-rendered source with effect index badge
        await session.selectMusicSource(.device)
        await session.setControllerMusicEffectIndex(4)
        await session.startMusicSync(userInitiated: true)
        #expect(session.settings.musicSrc.isAppRendered == false)
        #expect(session.isMusicSyncActive == true)
        #expect(session.musicSyncStatus.badgeText == "Controller mic · Effect #4")
        await session.stopMusicSync()

        // Mac audio -> controller rhythm (.pcdevice) -> controller-rendered source with 0x98 badge
        await session.selectMusicSource(.pcdevice)
        await session.startMusicSync(userInitiated: true)
        #expect(session.settings.musicSrc.isAppRendered == false)
        #expect(session.isMusicSyncActive == true)
        #expect(session.musicSyncStatus.badgeText == "Streaming · 0x98 (All Mac Audio)")
        await session.stopMusicSync()

        // Permission denied guidance surfaces clearly for Menu Bar & Main Window
        harness.audio.setStartError(
            AudioCaptureError.permissionDenied(
                .systemAudio,
                "System audio recording permission denied."
            )
        )
        await session.selectMusicSource(.pc)
        await session.startMusicSync(userInitiated: true)
        #expect(session.isMusicSyncActive == false)
        #expect(session.musicSyncStatus.badgeText == "Permission needed")
        if case let .permissionDenied(kind, message) = session.musicSyncStatus {
            #expect(kind == .systemAudio)
            #expect(message == "System audio recording permission denied.")
        } else {
            Issue.record("Expected permissionDenied status, got \(session.musicSyncStatus)")
        }

        // Unavailable guidance surfaces cleanly when controller is disconnected for .device
        harness.audio.setStartError(nil)
        await session.disconnect()
        await session.selectMusicSource(.device)
        await session.startMusicSync(userInitiated: true)
        #expect(session.isMusicSyncActive == false)
        #expect(session.musicSyncStatus.badgeText == "Unavailable")

        // Screen Sync running in the background while Music mode is selected remains orthogonal
        await session.refreshDisplays()
        await session.startScreenSync()
        #expect(session.isScreenCaptureRunning == true)
        await session.selectMusicSource(.pc)
        session.setMode(.music)
        #expect(session.settings.mode == .music)
        #expect(session.settings.musicSrc.isAppRendered == true)
        #expect(session.isScreenCaptureRunning == true)
        await session.stopScreenSync()
        #expect(session.isScreenCaptureRunning == false)
    }
}
