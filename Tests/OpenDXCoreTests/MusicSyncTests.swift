import Foundation
import Observation
import os
import Testing
@testable import OpenDXCore

@Suite("OpenDXSession Music Sync Seam")
@MainActor
struct MusicSyncTests {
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

    /// Synthesizes a mono sine wave PCM chunk at the requested frequency and amplitude.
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

    static func brightnessSum(_ color: LEDColor) -> Int {
        Int(color.r) + Int(color.g) + Int(color.b)
    }

    // MARK: - Slice 1: Mac audio (pc) + FFT DSP + Spectrum + Mirror + Color + Rainbow + Sensitivity

    @Test("Starting Mac audio (pc) music sync starts system audio capture, confirms permission, and stops cleanly to black")
    func pcMusicSyncStartAndStopLifecycle() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(12)
        session.setMusicSource(.pc)
        session.setMusicStyle(.spectrum)

        #expect(session.settings.hasConfirmedSystemAudioPermission == false)
        #expect(session.isMusicCaptureRunning == false)

        await session.startMusicSync()

        #expect(harness.audio.startedSources == [.systemAudio])
        #expect(session.settings.mode == .music)
        #expect(session.isMusicCaptureRunning == true)
        #expect(session.isMusicSyncActive == true)
        #expect(session.musicSyncStatus == .listening(.pc))
        #expect(session.settings.hasConfirmedSystemAudioPermission == true)

        // Feed loud bass sine wave and render -> LEDs illuminate and wire frame is sent
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 100.0, amplitude: 0.8))
        harness.clock.advance(by: 0.033)
        await session.renderTick()

        let totalLit = session.previewColors.reduce(0) { $0 + Self.brightnessSum($1) }
        #expect(totalLit > 0)
        #expect(!harness.transport.sentSerialFrames.isEmpty)

        // Stopping capture turns music preview black and calls adapter stopCapture
        await session.stopMusicSync()
        #expect(session.isMusicCaptureRunning == false)
        #expect(session.isMusicSyncActive == false)
        #expect(session.musicSyncStatus == .stopped)
        #expect(harness.audio.activeSource == nil)

        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 12))
    }

    @Test("Spectrum style separates bass and treble across logarithmic 40 Hz–14 kHz bands and mirrors symmetrically when enabled")
    func spectrumFrequencySeparationAndMirror() async throws {
        let harness = TestHarness()
        let session = harness.makeSession()
        session.setLEDCount(16)
        session.setMusicSource(.pc)
        session.setMusicStyle(.spectrum)
        session.setMusicRainbow(false)
        session.setMusicColor(LEDColor(r: 0, g: 200, b: 255))
        session.setMusicSensitivity(100)
        session.setMusicMirror(false)

        await session.startMusicSync()

        // Pure 100 Hz bass tone -> lower LEDs (0..4) should light strongly, upper LEDs (11..15) dark
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 100.0, amplitude: 0.8))
        harness.clock.advance(by: 0.033)
        await session.renderTick()

        let lowHalfBass = session.previewColors[0..<5].reduce(0) { $0 + Self.brightnessSum($1) }
        let highHalfBass = session.previewColors[11..<16].reduce(0) { $0 + Self.brightnessSum($1) }
        #expect(lowHalfBass > 400)
        #expect(highHalfBass == 0)
        // Non-rainbow uses musicColor proportions (r == 0, b >= g)
        let firstLit = try #require(session.previewColors.first(where: { Self.brightnessSum($0) > 0 }))
        #expect(firstLit.r == 0)
        #expect(firstLit.b >= firstLit.g)

        // Restart cleanly to flush band envelopes and feed pure 6000 Hz treble tone
        await session.stopMusicSync()
        await session.startMusicSync()
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 6000.0, amplitude: 0.8))
        harness.clock.advance(by: 0.033)
        await session.renderTick()

        let lowHalfTreble = session.previewColors[0..<5].reduce(0) { $0 + Self.brightnessSum($1) }
        let highHalfTreble = session.previewColors[11..<16].reduce(0) { $0 + Self.brightnessSum($1) }
        #expect(highHalfTreble > 400)
        #expect(lowHalfTreble == 0)

        // Enable mirror -> bass lights BOTH ends symmetrically (previewColors[i] == previewColors[N - 1 - i])
        await session.stopMusicSync()
        session.setMusicMirror(true)
        await session.startMusicSync()
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 100.0, amplitude: 0.8))
        harness.clock.advance(by: 0.033)
        await session.renderTick()

        for i in 0..<8 {
            #expect(session.previewColors[i] == session.previewColors[15 - i])
        }
        // Bass ends lit, center (treble) dark
        let endsEnergy = Self.brightnessSum(session.previewColors[0])
            + Self.brightnessSum(session.previewColors[1])
            + Self.brightnessSum(session.previewColors[14])
            + Self.brightnessSum(session.previewColors[15])
        let centerEnergy = Self.brightnessSum(session.previewColors[7])
            + Self.brightnessSum(session.previewColors[8])
        #expect(endsEnergy > 300)
        #expect(centerEnergy == 0)
    }

    @Test("Music sensitivity (10–200) scales intensity monotonically and Rainbow colors replaces solid musicColor")
    func sensitivityScalingAndRainbowToggle() async throws {
        // Test sensitivity on a moderate-level tone below clipping
        func makeLitEnergy(_ sens: Int) async -> Int {
            let harness = TestHarness()
            let session = harness.makeSession()
            session.setLEDCount(10)
            session.setMusicSource(.pc)
            session.setMusicStyle(.spectrum)
            session.setMusicDimmingPreset(.classic)
            session.setMusicMirror(false)
            session.setMusicRainbow(false)
            session.setMusicColor(.white)
            session.setMusicSensitivity(sens)
            await session.startMusicSync()

            // Amplitude 0.005 (~-58 dB after Hann window) sits in the middle of [-100, -30] dB
            // and yields a moderate band level so sens 20 < sens 100 < sens 200 without clipping.
            harness.audio.pushPCM(Self.sineChunk(frequencyHz: 250.0, amplitude: 0.005))
            harness.clock.advance(by: 0.033)
            await session.renderTick()

            return session.previewColors.reduce(0) { $0 + Self.brightnessSum($1) }
        }

        let lowSensEnergy = await makeLitEnergy(20)
        let midSensEnergy = await makeLitEnergy(100)
        let highSensEnergy = await makeLitEnergy(200)

        #expect(lowSensEnergy > 0)
        #expect(midSensEnergy > lowSensEnergy)
        #expect(highSensEnergy > midSensEnergy)

        // Verify clamping bounds 10...200
        let clampHarness = TestHarness()
        let clampSession = clampHarness.makeSession()
        clampSession.setMusicSensitivity(1)
        #expect(clampSession.settings.sens == 10)
        clampSession.setMusicSensitivity(500)
        #expect(clampSession.settings.sens == 200)

        // Verify rainbow mode renders multi-hue colors distinct from a pure-blue musicColor
        let rainbowHarness = TestHarness()
        let rainbowSession = rainbowHarness.makeSession()
        rainbowSession.setLEDCount(12)
        rainbowSession.setMusicSource(.pc)
        rainbowSession.setMusicStyle(.spectrum)
        rainbowSession.setMusicMirror(false)
        rainbowSession.setMusicColor(LEDColor(r: 0, g: 0, b: 255))
        rainbowSession.setMusicRainbow(true)
        await rainbowSession.startMusicSync()

        // Feed bass tone (low band index -> hue near 0 = red!)
        rainbowHarness.audio.pushPCM(Self.sineChunk(frequencyHz: 60.0, amplitude: 0.8))
        rainbowHarness.clock.advance(by: 0.033)
        await rainbowSession.renderTick()

        // With musicColor = pure blue, rainbow = true should produce strong red channel at low band
        let maxRed = rainbowSession.previewColors.map(\.r).max() ?? 0
        #expect(maxRed > 150)
    }

    // MARK: - Slice 2: Bass pulse, VU meter, Beat flash, and Energy flow styles

    @Test("Bass pulse style reacts uniformly to bass, ignores treble-only at 4% v1 floor, and supports color vs rainbow")
    func bassPulseStyleBehavior() async throws {
        let harness = TestHarness()
        let session = harness.makeSession()
        session.setLEDCount(10)
        session.setMusicSource(.pc)
        session.setMusicStyle(.pulse)
        session.setMusicDimmingPreset(.classic)
        session.setMusicRainbow(false)
        session.setMusicColor(.white)
        session.setMusicSensitivity(100)
        await session.startMusicSync()

        // Silence -> uniform 4% v1 parity floor: round(255 * 0.04) == 10
        harness.audio.pushPCM(Self.silenceChunk())
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor(r: 10, g: 10, b: 10), count: 10))

        // Treble-only (8000 Hz, well above 30..160 Hz bass band) -> stays at 4% floor
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 8000.0, amplitude: 0.8))
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor(r: 10, g: 10, b: 10), count: 10))

        // 80 Hz bass tone -> uniform bright pulse across all 10 LEDs
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 80.0, amplitude: 0.8))
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        let pulseColor = session.previewColors[0]
        #expect(session.previewColors == Array(repeating: pulseColor, count: 10))
        #expect(pulseColor.r > 200 && pulseColor.g > 200 && pulseColor.b > 200)

        // Rainbow mode changes hue away from pure white (not all channels equal)
        session.setMusicRainbow(true)
        harness.clock.advance(by: 0.5)
        await session.renderTick()
        let rainbowPulse = session.previewColors[0]
        #expect(session.previewColors == Array(repeating: rainbowPulse, count: 10))
        #expect(!(rainbowPulse.r == rainbowPulse.g && rainbowPulse.g == rainbowPulse.b))
    }

    @Test("VU meter fills proportionally, mirrors symmetrically, uses green-to-red rainbow gradient, and decays smoothly")
    func vuMeterStyleBehavior() async throws {
        let harness = TestHarness()
        let session = harness.makeSession()
        session.setLEDCount(12)
        session.setMusicSource(.pc)
        session.setMusicStyle(.vu)
        session.setMusicMirror(false)
        session.setMusicRainbow(true)
        session.setMusicSensitivity(100)
        await session.startMusicSync()

        // Silence -> all black
        harness.audio.pushPCM(Self.silenceChunk())
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 12))

        // Loud 500 Hz tone -> fills strip, starting greenish at LED 0 ([0, 255, 60]) and redder toward LED 11 ([255, 0, 0])
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 500.0, amplitude: 0.9))
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        let litOnLoud = session.previewColors.filter { Self.brightnessSum($0) > 0 }.count
        #expect(litOnLoud >= 6)
        #expect(session.previewColors[0].g > session.previewColors[0].r)
        if litOnLoud >= 10 {
            let highIdx = litOnLoud - 1
            #expect(session.previewColors[highIdx].r > session.previewColors[0].r)
        }

        // Drop to silence -> VU decays smoothly over time rather than zeroing on first silent frame
        harness.audio.pushPCM(Self.silenceChunk())
        harness.clock.advance(by: 0.05)
        await session.renderTick()
        let litAfter50ms = session.previewColors.filter { Self.brightnessSum($0) > 0 }.count
        #expect(litAfter50ms > 0)

        // After extended silence (~1.5s across several ticks), VU has decayed significantly
        for _ in 0..<15 {
            harness.audio.pushPCM(Self.silenceChunk())
            harness.clock.advance(by: 0.1)
            await session.renderTick()
        }
        let litAfterDecay = session.previewColors.filter { Self.brightnessSum($0) > 0 }.count
        #expect(litAfterDecay < litOnLoud)

        // Mirrored VU with solid musicColor fills symmetrically from both ends
        await session.stopMusicSync()
        session.setMusicMirror(true)
        session.setMusicRainbow(false)
        session.setMusicColor(LEDColor(r: 0, g: 180, b: 255))
        await session.startMusicSync()

        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 500.0, amplitude: 0.9))
        harness.clock.advance(by: 0.033)
        await session.renderTick()

        for i in 0..<6 {
            #expect(session.previewColors[i] == session.previewColors[11 - i])
        }
        #expect(session.previewColors[0] == LEDColor(r: 0, g: 180, b: 255))
    }

    @Test("Beat flash triggers uniform flash on sudden bass transient, decays smoothly, and respects 150 ms debounce")
    func beatFlashStyleBehavior() async throws {
        let harness = TestHarness()
        let session = harness.makeSession()
        session.setLEDCount(8)
        session.setMusicSource(.pc)
        session.setMusicStyle(.beat)
        session.setMusicDimmingPreset(.classic)
        session.setMusicRainbow(false)
        session.setMusicColor(.white)
        session.setMusicSensitivity(100)
        await session.startMusicSync()

        // Quiet baseline -> stays at v1 5% floor: round(255 * 0.05) == 13
        harness.audio.pushPCM(Self.silenceChunk())
        harness.clock.advance(by: 0.05)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor(r: 13, g: 13, b: 13), count: 8))

        // Sudden 80 Hz bass kick -> triggers flash near full brightness uniformly
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 80.0, amplitude: 0.9))
        harness.clock.advance(by: 0.03)
        await session.renderTick()
        let kickBrightness = Int(session.previewColors[0].r)
        #expect(session.previewColors == Array(repeating: session.previewColors[0], count: 8))
        #expect(kickBrightness > 210)

        // Within 150 ms debounce window (another +0.05s = 0.08s since beat), even sustained bass decays flash instead of re-flashing to 1.0
        harness.clock.advance(by: 0.05)
        await session.renderTick()
        let after50ms = Int(session.previewColors[0].r)
        #expect(after50ms < kickBrightness)

        // Drop to silence for several frames so flash and bassAvg decay
        for _ in 0..<15 {
            harness.audio.pushPCM(Self.silenceChunk())
            harness.clock.advance(by: 0.05)
            await session.renderTick()
        }
        let cooledBrightness = Int(session.previewColors[0].r)
        #expect(cooledBrightness < 60)

        // New bass kick after debounce window (> 0.15s) flashes brightly again and rotates hue in rainbow mode
        session.setMusicRainbow(true)
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 80.0, amplitude: 0.9))
        harness.clock.advance(by: 0.03)
        await session.renderTick()
        let secondKick = session.previewColors[0]
        #expect(session.previewColors == Array(repeating: secondKick, count: 8))
        #expect(max(secondKick.r, max(secondKick.g, secondKick.b)) > 200)
    }

    @Test("Energy flow propagates from center outward when mirrored, left-to-right when unmirrored, and maps lo/mid/hi to R/G/B in rainbow mode")
    func energyFlowStyleBehavior() async throws {
        // Case A: Mirrored + Rainbow -> injects lo/mid/hi as R/G/B at center and flows outward symmetrically
        let harnessA = TestHarness()
        let sessionA = harnessA.makeSession()
        sessionA.setLEDCount(10)
        sessionA.setMusicSource(.pc)
        sessionA.setMusicStyle(.flow)
        sessionA.setMusicMirror(true)
        sessionA.setMusicRainbow(true)
        sessionA.setMusicSensitivity(100)
        await sessionA.startMusicSync()

        // Inject pure bass (100 Hz) at tick 1 -> center indices 4 & 5 get strong Red, ends 0 & 9 still black
        harnessA.audio.pushPCM(Self.sineChunk(frequencyHz: 100.0, amplitude: 0.8))
        harnessA.clock.advance(by: 0.025) // steps = round(0.025 * 40) = 1
        await sessionA.renderTick()

        for i in 0..<5 {
            #expect(sessionA.previewColors[i] == sessionA.previewColors[9 - i])
        }
        #expect(sessionA.previewColors[4].r > 180)
        #expect(sessionA.previewColors[4].b < 20)
        #expect(sessionA.previewColors[0] == .black)

        // Advance 4 silent ticks of 0.025s (1 step each) -> red pulse reaches ends 0 & 9 symmetrically!
        for _ in 0..<4 {
            harnessA.audio.pushPCM(Self.silenceChunk())
            harnessA.clock.advance(by: 0.025)
            await sessionA.renderTick()
        }
        for i in 0..<5 {
            #expect(sessionA.previewColors[i] == sessionA.previewColors[9 - i])
        }
        #expect(sessionA.previewColors[0].r > 180)

        // Case B: Unmirrored + Solid musicColor -> injects at LED 0 and shifts right across ticks
        let harnessB = TestHarness()
        let sessionB = harnessB.makeSession()
        sessionB.setLEDCount(6)
        sessionB.setMusicSource(.pc)
        sessionB.setMusicStyle(.flow)
        sessionB.setMusicDimmingPreset(.classic)
        sessionB.setMusicMirror(false)
        sessionB.setMusicRainbow(false)
        sessionB.setMusicColor(LEDColor(r: 0, g: 255, b: 128))
        sessionB.setMusicSensitivity(100)
        await sessionB.startMusicSync()

        harnessB.audio.pushPCM(Self.sineChunk(frequencyHz: 600.0, amplitude: 0.9))
        harnessB.clock.advance(by: 0.025) // 1 step
        await sessionB.renderTick()

        let injected = sessionB.previewColors[0]
        #expect(injected.g > 150)
        #expect(injected.r == 0)
        #expect(sessionB.previewColors[1] == .black)

        // Next tick with silence shifts the injected color from index 0 to index 1
        harnessB.audio.pushPCM(Self.silenceChunk())
        harnessB.clock.advance(by: 0.025) // 1 step
        await sessionB.renderTick()
        #expect(sessionB.previewColors[1] == injected)
    }

    // MARK: - Slice 3: Chunked PCM ring buffer, attack/release envelope, and auto-gain 0.12 floor

    @Test("Chunked PCM input exhibits fast attack, smooth release on silence, and auto-gain recovery toward 0.12 floor")
    func chunkedPCMAndEnvelopeAndAutoGainFloor() async throws {
        let harness = TestHarness()
        let session = harness.makeSession()
        session.setLEDCount(8)
        session.setMusicSource(.pc)
        session.setMusicStyle(.spectrum)
        session.setMusicDimmingPreset(.classic)
        session.setMusicMirror(false)
        session.setMusicRainbow(false)
        session.setMusicColor(.white)
        session.setMusicSensitivity(100)
        await session.startMusicSync()

        // Stream a 200 Hz sine wave split into 4 realistic 512-sample Core Audio chunks
        let fullTone = Self.sineChunk(frequencyHz: 200.0, amplitude: 0.8, sampleCount: 2048)
        for chunkIdx in 0..<4 {
            let start = chunkIdx * 512
            let sub = Array(fullTone.samples[start..<(start + 512)])
            harness.audio.pushPCM(AudioPCMChunk(samples: sub, sampleRate: 48_000.0))
        }
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        let peakBrightness = session.previewColors.map { Int($0.r) }.max() ?? 0
        #expect(peakBrightness > 200)

        // Push silence: 0.55 FFT smoothing + exp(-dt * 6) band release decay smoothly over several frames rather than snapping to 0
        harness.audio.pushPCM(Self.silenceChunk())
        harness.clock.advance(by: 0.05)
        await session.renderTick()
        let after1Silent = session.previewColors.map { Int($0.r) }.max() ?? 0
        #expect(after1Silent > 0)

        for _ in 0..<4 {
            harness.audio.pushPCM(Self.silenceChunk())
            harness.clock.advance(by: 0.08)
            await session.renderTick()
        }
        let after5Silent = session.previewColors.map { Int($0.r) }.max() ?? 0
        #expect(after5Silent > 0)
        #expect(after5Silent < peakBrightness)

        for _ in 0..<15 {
            harness.audio.pushPCM(Self.silenceChunk())
            harness.clock.advance(by: 0.1)
            await session.renderTick()
        }
        let after20Silent = session.previewColors.map { Int($0.r) }.max() ?? 0
        #expect(after20Silent < after5Silent)

        // Immediately after the loud burst, peak tracker is high (~1.0), so a quiet tone (-75 dB, amp 0.0005)
        // produces lower normalized output than after 10 seconds of quiet decay back down to the 0.12 floor.
        let quietTone = Self.sineChunk(frequencyHz: 200.0, amplitude: 0.0008, sampleCount: 2048)
        // First measure quiet tone right after a fresh loud peak
        harness.audio.pushPCM(fullTone)
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        // Flush spectrum smoothing with a brief pause (0.4s -> peak decays only slightly from ~1.0 to ~0.9)
        for _ in 0..<8 {
            harness.audio.pushPCM(Self.silenceChunk())
            harness.clock.advance(by: 0.05)
            await session.renderTick()
        }
        harness.audio.pushPCM(quietTone)
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        let quietWithHighPeak = session.previewColors.map { Int($0.r) }.max() ?? 0

        // Now let auto-gain peak decay over ~12 seconds of silence (48 ticks * 0.25s = 12s -> exp(-3) ~ 0.05 -> hits 0.12 floor!)
        for _ in 0..<48 {
            harness.audio.pushPCM(Self.silenceChunk())
            harness.clock.advance(by: 0.25)
            await session.renderTick()
        }
        harness.audio.pushPCM(quietTone)
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        let quietAtFloorPeak = session.previewColors.map { Int($0.r) }.max() ?? 0

        #expect(quietAtFloorPeak > quietWithHighPeak)
    }

    // MARK: - Slice 4: Controller built-in microphone (device) & effect # 0..255 steppers

    @Test("Controller built-in mic (device) stops Mac capture, enters hardware mode, sends exact RB 0x85 [3, idx], and steps 0..255")
    func controllerBuiltInMicAndEffectSteppers() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(6)

        // Start Mac audio first to prove switching to device stops active Mac audio capture
        session.setMusicSource(.pc)
        await session.startMusicSync()
        #expect(session.isMusicCaptureRunning == true)

        await session.selectMusicSource(.device)
        await session.setControllerMusicEffectIndex(5)
        harness.transport.clearSent()

        await session.startMusicSync()

        #expect(session.isMusicCaptureRunning == false)
        #expect(harness.audio.activeSource == nil)
        #expect(session.settings.mode == .hardware)
        #expect(session.isMusicSyncActive == true)
        #expect(session.musicSyncStatus == .controllerMicActive(effectIndex: 5))

        // Exact verified RB 0x85 [3, 5] frame (seq = 2):
        // 52 42 08 02 85 03 05 2B
        #expect(harness.transport.sentSerialFrames == [
            [0x52, 0x42, 0x08, 0x02, 0x85, 0x03, 0x05, 0x2B]
        ])

        // Software renderTick must NOT send SC/RB LED frames while in controller mic hardware mode
        harness.clock.advance(by: 0.05)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 1)

        // Next (+1) -> idx 6, seq 3 -> 52 42 08 03 85 03 06 2D
        await session.stepControllerMusicEffect(by: 1)
        #expect(session.settings.devMusicIdx == 6)
        #expect(session.musicSyncStatus == .controllerMicActive(effectIndex: 6))
        #expect(harness.transport.sentSerialFrames.last == [0x52, 0x42, 0x08, 0x03, 0x85, 0x03, 0x06, 0x2D])

        // Prev (-1) -> idx 5, seq 4 -> 52 42 08 04 85 03 05 2D
        await session.stepControllerMusicEffect(by: -1)
        #expect(session.settings.devMusicIdx == 5)
        #expect(harness.transport.sentSerialFrames.last == [0x52, 0x42, 0x08, 0x04, 0x85, 0x03, 0x05, 0x2D])

        // Clamping at bounds 0 and 255
        await session.setControllerMusicEffectIndex(-10)
        #expect(session.settings.devMusicIdx == 0)
        await session.setControllerMusicEffectIndex(300)
        #expect(session.settings.devMusicIdx == 255)
        #expect(harness.transport.sentSerialFrames.last?[6] == 255)

        // Stopping music sync restores software control (.music mode)
        await session.stopMusicSync()
        #expect(session.settings.mode == .music)
        #expect(session.isMusicSyncActive == false)
        #expect(session.musicSyncStatus == .stopped)
    }

    @Test("Starting controller built-in mic while disconnected reports clear unavailable status")
    func controllerBuiltInMicWhenDisconnected() async {
        let harness = TestHarness()
        let session = harness.makeSession()
        session.setMusicSource(.device)

        await session.startMusicSync()

        #expect(session.isMusicSyncActive == false)
        #expect(session.settings.mode != .hardware)
        if case .unavailable = session.musicSyncStatus {
            // expected
        } else {
            Issue.record("Expected unavailable status when disconnected, got \(session.musicSyncStatus)")
        }
        #expect(session.statusMessage != nil)
    }

    // MARK: - Slice 5: Mac audio -> controller (pcdevice) 50 ms 0x98 loudness feed & firmware hint

    private static func makeDeviceInfoReply(seq: UInt8, fw: (UInt8, UInt8, UInt8)) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: 24)
        r[0] = 0x52
        r[1] = 0x42
        r[2] = 0x18
        r[3] = seq
        r[4] = 0x82
        r[11] = 63
        r[21] = fw.0
        r[22] = fw.1
        r[23] = fw.2
        return r
    }

    @Test("Experimental pcdevice source starts system audio, sends 0x85 [3, idx], and emits 0x98 loudness frames every 50 ms")
    func pcDevice50msComputerRhythmFeed() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setMusicSource(.pcdevice)
        await session.setControllerMusicEffectIndex(7)
        session.setMusicSensitivity(100)

        await session.startMusicSync()

        #expect(harness.audio.startedSources == [.systemAudio])
        #expect(session.settings.mode == .hardware)
        #expect(session.isMusicCaptureRunning == true)
        #expect(session.isMusicSyncActive == true)
        #expect(session.musicSyncStatus == .listening(.pcdevice))
        #expect(session.settings.hasConfirmedSystemAudioPermission == true)

        // Initial RB 0x85 [3, 7] sent on start
        try #require(harness.transport.sentSerialFrames.count == 1)
        let initFrame = harness.transport.sentSerialFrames[0]
        #expect(Array(initFrame[0..<7]) == [0x52, 0x42, 0x08, 0x02, 0x85, 0x03, 0x07])

        // Advance only 30 ms (< 50 ms) with loud audio -> must NOT emit 0x98 yet
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        harness.clock.advance(by: 0.03)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 1)

        // Advance another 20 ms (total 50 ms >= 50 ms) -> emits RB 0x98 [7, level]
        harness.clock.advance(by: 0.02)
        await session.renderTick()
        try #require(harness.transport.sentSerialFrames.count == 2)
        let loudFrame = harness.transport.sentSerialFrames[1]
        #expect(loudFrame.count == 8)
        #expect(Array(loudFrame[0..<6]) == [0x52, 0x42, 0x08, 0x03, 0x98, 0x07])
        #expect(loudFrame[6] == 100) // loud tone saturates v / feedPeak * 1.0 -> 100
        let loudSum = loudFrame.dropLast().reduce(UInt32(0)) { $0 &+ UInt32($1) }
        #expect(loudFrame[7] == UInt8(loudSum & 0xFF))

        // Lower sensitivity to 50% on loud tone -> next 50 ms tick emits level == 50
        session.setMusicSensitivity(50)
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        harness.clock.advance(by: 0.05)
        await session.renderTick()
        try #require(harness.transport.sentSerialFrames.count == 3)
        let halfSensFrame = harness.transport.sentSerialFrames[2]
        #expect(halfSensFrame[4] == 0x98)
        #expect(halfSensFrame[5] == 7)
        #expect(halfSensFrame[6] == 50)

        // Stepping effect index sends new 0x85 [3, 8] and subsequent 0x98 uses index 8
        await session.stepControllerMusicEffect(by: 1)
        #expect(harness.transport.sentSerialFrames.last?[4] == 0x85)
        #expect(harness.transport.sentSerialFrames.last?[6] == 8)

        // Silence for several frames -> 0x98 level drops to 0
        for _ in 0..<25 {
            harness.audio.pushPCM(Self.silenceChunk())
            harness.clock.advance(by: 0.05)
            await session.renderTick()
        }
        let silentFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(silentFrame[4] == 0x98)
        #expect(silentFrame[5] == 8)
        #expect(silentFrame[6] == 0)

        // Stopping pcdevice stops capture and returns mode to .music
        await session.stopMusicSync()
        #expect(session.isMusicCaptureRunning == false)
        #expect(session.settings.mode == .music)
    }

    @Test("pcdevice firmware compatibility hint reflects HID >= 1.8.2 support vs older firmware and USB-Serial warnings")
    func pcDeviceFirmwareCompatibilityHints() async throws {
        // 1. Disconnected -> info hint
        let h0 = TestHarness()
        let s0 = h0.makeSession()
        #expect(s0.pcDeviceCompatibilityHint.kind == .info)

        // 2. USB-HID with firmware 1.8.2 -> supported
        let h1 = TestHarness(devices: [Self.sampleHIDDevice])
        let reply182 = Self.makeDeviceInfoReply(seq: 2, fw: (1, 8, 2)) + Array(repeating: UInt8(0), count: 40)
        h1.transport.setOnSendHID { report, transport in
            if report.count >= 5 && report[4] == 0x82 {
                transport.emit(.receivedHIDInputReport(reply182))
            }
        }
        let s1 = h1.makeSession()
        try await s1.connect(to: Self.sampleHIDDevice, queryDeviceInfo: true)
        #expect(s1.pcDeviceCompatibilityHint.kind == .supported)
        #expect(s1.pcDeviceCompatibilityHint.message.contains("1.8.2"))

        // 3. USB-HID with firmware 1.8.0 (< 1.8.2) -> warning ("may be ignored")
        let h2 = TestHarness(devices: [Self.sampleHIDDevice])
        let reply180 = Self.makeDeviceInfoReply(seq: 2, fw: (1, 8, 0)) + Array(repeating: UInt8(0), count: 40)
        h2.transport.setOnSendHID { report, transport in
            if report.count >= 5 && report[4] == 0x82 {
                transport.emit(.receivedHIDInputReport(reply180))
            }
        }
        let s2 = h2.makeSession()
        try await s2.connect(to: Self.sampleHIDDevice, queryDeviceInfo: true)
        #expect(s2.pcDeviceCompatibilityHint.kind == .warning)
        #expect(s2.pcDeviceCompatibilityHint.message.lowercased().contains("may be ignored"))

        // 4. USB-Serial even with newer firmware -> warning ("may be ignored")
        let h3 = TestHarness(devices: [Self.sampleSerialDevice])
        let reply190 = Self.makeDeviceInfoReply(seq: 2, fw: (1, 9, 0))
        h3.transport.setOnSendSerial { bytes, transport in
            if bytes.count >= 5 && bytes[4] == 0x82 {
                transport.emit(.receivedSerialBytes(reply190))
            }
        }
        let s3 = h3.makeSession()
        try await s3.connect(to: Self.sampleSerialDevice, queryDeviceInfo: true)
        #expect(s3.pcDeviceCompatibilityHint.kind == .warning)
        #expect(s3.pcDeviceCompatibilityHint.message.lowercased().contains("may be ignored"))
    }

    // MARK: - Slice 6: Mac microphone (mic), permission-denied handling, and non-user-initiated gating

    @Test("Mac microphone (mic) requests permission when undetermined, captures audio when granted, and surfaces denied status cleanly")
    func macMicrophonePermissionAndCapture() async {
        // Case A: Undetermined -> user grants -> starts microphone capture and renders audio
        let harnessA = TestHarness()
        harnessA.audio.setAuthorizationStatus(.notDetermined, for: .microphone)
        harnessA.audio.setRequestAuthorizationResult(true, for: .microphone)
        let sessionA = harnessA.makeSession()
        sessionA.setLEDCount(8)
        sessionA.setMusicSource(.mic)
        sessionA.setMusicStyle(.spectrum)

        await sessionA.startMusicSync()

        #expect(harnessA.audio.authorizationRequests == [.microphone])
        #expect(harnessA.audio.startedSources == [.microphone])
        #expect(sessionA.settings.mode == .music)
        #expect(sessionA.isMusicCaptureRunning == true)
        #expect(sessionA.musicSyncStatus == .listening(.mic))
        #expect(sessionA.statusMessage == nil)

        harnessA.audio.pushPCM(Self.sineChunk(frequencyHz: 300.0, amplitude: 0.8))
        harnessA.clock.advance(by: 0.033)
        await sessionA.renderTick()
        #expect(sessionA.previewColors.reduce(0) { $0 + Self.brightnessSum($1) } > 0)

        // Case B: Already denied -> does not prompt or start, surfaces actionable Microphone permission status
        let harnessB = TestHarness()
        harnessB.audio.setAuthorizationStatus(.denied, for: .microphone)
        let sessionB = harnessB.makeSession()
        sessionB.setMusicSource(.mic)

        await sessionB.startMusicSync()

        #expect(harnessB.audio.authorizationRequests.isEmpty)
        #expect(harnessB.audio.startedSources.isEmpty)
        #expect(sessionB.isMusicCaptureRunning == false)
        if case let .permissionDenied(kind, message) = sessionB.musicSyncStatus {
            #expect(kind == .microphone)
            #expect(message.contains("Microphone"))
            #expect(sessionB.statusMessage == message)
        } else {
            Issue.record("Expected microphone permissionDenied status, got \(sessionB.musicSyncStatus)")
        }

        // Case C: Undetermined -> user declines -> stays stopped with permissionDenied status
        let harnessC = TestHarness()
        harnessC.audio.setAuthorizationStatus(.notDetermined, for: .microphone)
        harnessC.audio.setRequestAuthorizationResult(false, for: .microphone)
        let sessionC = harnessC.makeSession()
        sessionC.setMusicSource(.mic)

        await sessionC.startMusicSync()

        #expect(harnessC.audio.authorizationRequests == [.microphone])
        #expect(harnessC.audio.startedSources.isEmpty)
        #expect(sessionC.isMusicCaptureRunning == false)
        if case let .permissionDenied(kind, _) = sessionC.musicSyncStatus {
            #expect(kind == .microphone)
        } else {
            Issue.record("Expected microphone permissionDenied status, got \(sessionC.musicSyncStatus)")
        }
    }

    @Test("System audio permission denial keeps hasConfirmedSystemAudioPermission false and surfaces actionable guidance")
    func systemAudioPermissionDeniedHandling() async {
        let harness = TestHarness()
        harness.audio.setStartError(
            AudioCaptureError.permissionDenied(
                .systemAudio,
                "System audio recording permission denied. Enable OpenDX Remastered in System Settings → Privacy & Security → Screen & System Audio Recording."
            )
        )
        let session = harness.makeSession()
        session.setMusicSource(.pc)

        await session.startMusicSync()

        #expect(session.isMusicCaptureRunning == false)
        #expect(session.isMusicSyncActive == false)
        #expect(session.settings.hasConfirmedSystemAudioPermission == false)
        if case let .permissionDenied(kind, message) = session.musicSyncStatus {
            #expect(kind == .systemAudio)
            #expect(message.contains("Screen & System Audio Recording"))
            #expect(session.statusMessage == message)
        } else {
            Issue.record("Expected systemAudio permissionDenied status, got \(session.musicSyncStatus)")
        }
    }

    @Test("Non-user-initiated music sync auto-resume avoids unsolicited OS permission prompts until previously authorized")
    func nonUserInitiatedAutoResumePermissionGating() async {
        // System audio without prior confirmed grant -> does NOT call startCapture
        let harnessPC = TestHarness()
        let sessionPC = harnessPC.makeSession()
        sessionPC.setMusicSource(.pc)
        #expect(sessionPC.settings.hasConfirmedSystemAudioPermission == false)

        await sessionPC.startMusicSync(userInitiated: false)
        #expect(harnessPC.audio.startedSources.isEmpty)
        #expect(sessionPC.isMusicCaptureRunning == false)
        if case let .permissionDenied(kind, _) = sessionPC.musicSyncStatus {
            #expect(kind == .systemAudio)
        } else {
            Issue.record("Expected systemAudio permissionDenied on unconfirmed auto-resume, got \(sessionPC.musicSyncStatus)")
        }

        // Once confirmed (e.g. restored from persisted settings), auto-resume starts cleanly
        sessionPC.updateSettings { $0.hasConfirmedSystemAudioPermission = true }
        await sessionPC.startMusicSync(userInitiated: false)
        #expect(harnessPC.audio.startedSources == [.systemAudio])
        #expect(sessionPC.isMusicCaptureRunning == true)

        // Microphone when .notDetermined -> auto-resume does NOT trigger requestAuthorization prompt
        let harnessMic = TestHarness()
        harnessMic.audio.setAuthorizationStatus(.notDetermined, for: .microphone)
        let sessionMic = harnessMic.makeSession()
        sessionMic.setMusicSource(.mic)

        await sessionMic.startMusicSync(userInitiated: false)
        #expect(harnessMic.audio.authorizationRequests.isEmpty)
        #expect(harnessMic.audio.startedSources.isEmpty)
        #expect(sessionMic.isMusicCaptureRunning == false)

        // When already .authorized -> auto-resume starts cleanly without prompting
        harnessMic.audio.setAuthorizationStatus(.authorized, for: .microphone)
        await sessionMic.startMusicSync(userInitiated: false)
        #expect(harnessMic.audio.authorizationRequests.isEmpty)
        #expect(harnessMic.audio.startedSources == [.microphone])
        #expect(sessionMic.isMusicCaptureRunning == true)
    }

    @Test("Switching to manual Hardware effect or powering off suppresses pcdevice 0x98 computer-rhythm packets")
    func manualHardwareEffectAndPowerOffSuppress0x98Feed() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setMusicSource(.pcdevice)
        await session.setControllerMusicEffectIndex(7)
        await session.startMusicSync(userInitiated: true)

        // Confirm 0x98 emits while pcdevice is active and powered on
        harness.transport.clearSent()
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        harness.clock.advance(by: 0.05)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.contains(where: { $0.count >= 5 && $0[4] == 0x98 }))

        // Powering off suppresses 0x98 packets
        harness.transport.clearSent()
        session.setPower(false)
        for _ in 0..<20 {
            if !harness.transport.sentSerialFrames.isEmpty { break }
            await Task.yield()
        }
        harness.transport.clearSent()
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        harness.clock.advance(by: 0.1)
        await session.renderTick()
        #expect(!harness.transport.sentSerialFrames.contains(where: { $0.count >= 5 && $0[4] == 0x98 }))

        // Power back on -> wait for RB 0x85 restore and write gate release, then 0x98 resumes
        session.setPower(true)
        for _ in 0..<50 {
            if !harness.transport.sentSerialFrames.isEmpty && !session.isWriteInFlight { break }
            await Task.yield()
        }
        harness.transport.clearSent()
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        harness.clock.advance(by: 0.1)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.contains(where: { $0.count >= 5 && $0[4] == 0x98 }))

        // Sending a manual Hardware effect (type=2, index=1) clears hardwareMusicSyncActive and stops 0x98 bleed
        await session.sendHardwareEffect(type: 2, index: 1)
        #expect(session.settings.hardwareMusicSyncActive == false)
        harness.transport.clearSent()
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        harness.clock.advance(by: 0.1)
        await session.renderTick()
        #expect(!harness.transport.sentSerialFrames.contains(where: { $0.count >= 5 && $0[4] == 0x98 }))
    }

    // MARK: - Slice 7: Music Sync Dimming, Presets, LED Gamma, Persistence & Live Telemetry

    @Test("Balanced and Deep Contrast dim silence to true black, Ambient Glow keeps a subtle floor, and Fixed Ref disables auto-gain boost")
    func musicDimmingPresetsAndSilenceBehavior() async throws {
        let harness = TestHarness()
        let session = harness.makeSession()
        #expect(session.settings.musicDimming == .balanced)

        session.setLEDCount(6)
        session.setMusicSource(.pc)
        session.setMusicRainbow(false)
        session.setMusicColor(.white)
        session.setMusicSensitivity(100)
        session.setShowLiveMusicTelemetry(true)
        await session.startMusicSync()

        // Balanced (default) in Bass pulse & Beat flash -> true black in silence
        session.setMusicStyle(.pulse)
        harness.audio.pushPCM(Self.silenceChunk())
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 6))

        session.setMusicStyle(.beat)
        harness.audio.pushPCM(Self.silenceChunk())
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 6))

        // Ambient Glow keeps a non-zero gentle floor on Bass pulse in silence
        session.setMusicDimmingPreset(.ambientGlow)
        session.setMusicStyle(.pulse)
        harness.audio.pushPCM(Self.silenceChunk())
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors[0].r > 0 && session.previewColors[0].r < 50)

        // Fixed Ref keeps auto-gain peak pinned at 1.0 even after 12 seconds of silence,
        // keeping quiet passages significantly dimmer than Classic's 0.12 floor boost.
        session.setMusicStyle(.spectrum)
        session.setMusicMirror(false)
        session.setMusicDimmingPreset(.fixedReference)
        for _ in 0..<48 {
            harness.audio.pushPCM(Self.silenceChunk())
            harness.clock.advance(by: 0.25)
            await session.renderTick()
        }
        #expect(session.musicDimmingTelemetry.autoGainPeak >= 0.999)

        let quietTone = Self.sineChunk(frequencyHz: 200.0, amplitude: 0.002)
        harness.audio.pushPCM(quietTone)
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        let fixedRefBrightness = session.previewColors.map { Int($0.r) }.max() ?? 0

        // Now compare Classic after 12 seconds of decay -> boosts quiet tone much brighter
        session.setMusicDimmingPreset(.classic)
        session.resetMusicDimmingPeak()
        for _ in 0..<48 {
            harness.audio.pushPCM(Self.silenceChunk())
            harness.clock.advance(by: 0.25)
            await session.renderTick()
        }
        harness.audio.pushPCM(quietTone)
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        let classicBrightness = session.previewColors.map { Int($0.r) }.max() ?? 0

        #expect(classicBrightness > fixedRefBrightness)
    }

    @Test("LED Gamma deepens mid-level wire RGB bytes without crushing full peaks and updates live dimming telemetry")
    func musicDimmingWireGammaAndTelemetry() async throws {
        let midBass = Self.sineChunk(frequencyHz: 80.0, amplitude: 0.006)

        func runSingleMidBassFrame(ledGamma: Double) async throws -> (previewR: UInt8, wireR: UInt8, telemetry: MusicDimmingTelemetry) {
            let harness = TestHarness(devices: [Self.sampleSerialDevice])
            let session = harness.makeSession()
            try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
            session.setLEDCount(4)
            session.setTransport(.sc)
            session.setMusicSource(.pc)
            session.setMusicStyle(.pulse)
            session.setMusicRainbow(false)
            session.setMusicColor(.white)
            session.setMusicSensitivity(100)
            session.setShowLiveMusicTelemetry(true)
            session.updateMusicDimming {
                $0.autoGainFloor = 1.0
                $0.noiseGate = 0.0
                $0.curveExponent = 1.0
                $0.idleFloor = 0.0
                $0.ledGamma = ledGamma
            }
            await session.startMusicSync()
            session.resetMusicDimmingPeak()

            harness.audio.pushPCM(midBass)
            harness.clock.advance(by: 0.033)
            await session.renderTick()

            let frame = try #require(harness.transport.sentSerialFrames.last)
            return (session.previewColors[0].r, frame[7], session.musicDimmingTelemetry)
        }

        let linear = try await runSingleMidBassFrame(ledGamma: 1.0)
        let gamma = try await runSingleMidBassFrame(ledGamma: 2.2)

        #expect(linear.previewR > 40 && linear.previewR < 230)
        #expect(linear.wireR == linear.previewR)
        #expect(linear.telemetry.wireMaxChannel == linear.wireR)
        #expect(linear.telemetry.totalLEDCount == 4)
        #expect(linear.telemetry.darkLEDCount == 0)

        // With LED gamma = 2.2 on the identical signal, sRGB preview stays identical while linear-PWM wire output deepens
        #expect(gamma.previewR == linear.previewR)
        #expect(gamma.wireR < linear.wireR)
        #expect(gamma.telemetry.wireMaxChannel == gamma.wireR)

        // Loud sustained peak still reaches full 255 even with LED gamma = 2.2
        let peakHarness = TestHarness(devices: [Self.sampleSerialDevice])
        let peakSession = peakHarness.makeSession()
        try await peakSession.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        peakSession.setLEDCount(4)
        peakSession.setTransport(.sc)
        peakSession.setMusicSource(.pc)
        peakSession.setMusicStyle(.pulse)
        peakSession.setMusicRainbow(false)
        peakSession.setMusicColor(.white)
        peakSession.setMusicSensitivity(150)
        peakSession.setShowLiveMusicTelemetry(true)
        peakSession.updateMusicDimming {
            $0.autoGainFloor = 1.0
            $0.noiseGate = 0.0
            $0.curveExponent = 1.0
            $0.idleFloor = 0.0
            $0.ledGamma = 2.2
        }
        await peakSession.startMusicSync()

        for _ in 0..<8 {
            peakHarness.audio.pushPCM(Self.sineChunk(frequencyHz: 80.0, amplitude: 0.9))
            peakHarness.clock.advance(by: 0.033)
            await peakSession.renderTick()
        }
        #expect(peakSession.musicDimmingTelemetry.wireMaxChannel == 255)
    }

    @Test("Dimming macro slider, custom clamping, Compare Classic toggle, and persistence round-trip cleanly")
    func musicDimmingMacroCompareClassicAndPersistence() async throws {
        let harness = TestHarness()
        let session1 = harness.makeSession()
        session1.setLEDCount(4)
        session1.setMusicSource(.pc)
        session1.setMusicStyle(.pulse)
        session1.setMusicRainbow(false)
        session1.setMusicColor(.white)
        await session1.startMusicSync()

        // Macro slider endpoints map cleanly to Classic (0%), Balanced (50%), Deep Contrast (100%)
        session1.setMusicDimmingPercent(0)
        #expect(session1.settings.musicDimming == .classic)
        session1.setMusicDimmingPercent(50)
        #expect(session1.settings.musicDimming == .balanced)
        session1.setMusicDimmingPercent(100)
        #expect(session1.settings.musicDimming == .deepContrast)

        // Intermediate macro value interpolates smoothly and sets custom preset
        session1.setMusicDimmingPercent(75)
        #expect(session1.settings.musicDimming.preset == .custom)
        #expect(session1.settings.musicDimming.dimmingPercent == 75)
        #expect(session1.settings.musicDimming.ledGamma > MusicDimmingSettings.balanced.ledGamma)
        #expect(session1.settings.musicDimming.ledGamma < MusicDimmingSettings.deepContrast.ledGamma)

        // Custom lever edits clamp out-of-range inputs cleanly
        session1.updateMusicDimming {
            $0.autoGainFloor = 5.0
            $0.noiseGate = 0.99
            $0.ledGamma = 9.0
            $0.idleFloor = -1.0
        }
        #expect(session1.settings.musicDimming.autoGainFloor == 1.0)
        #expect(session1.settings.musicDimming.noiseGate == 0.55)
        #expect(session1.settings.musicDimming.ledGamma == 3.0)
        #expect(session1.settings.musicDimming.idleFloor == 0.0)

        // Compare Classic overrides live output (4% pulse floor = 10) WITHOUT mutating saved settings.musicDimming
        let savedBeforeCompare = session1.settings.musicDimming
        session1.setMusicDimmingCompareClassic(true)
        #expect(session1.effectiveMusicDimming == .classic)
        #expect(session1.settings.musicDimming == savedBeforeCompare)

        harness.audio.pushPCM(Self.silenceChunk())
        harness.clock.advance(by: 0.033)
        await session1.renderTick()
        #expect(session1.previewColors == Array(repeating: LEDColor(r: 10, g: 10, b: 10), count: 4))

        // Persist settings and restore in a fresh session (Compare Classic must NOT persist)
        harness.clock.advance(by: 0.35)
        await Task.yield()
        let session2 = harness.makeSession()
        #expect(session2.settings.musicDimming == savedBeforeCompare)
        #expect(session2.musicDimmingCompareClassic == false)

        // Legacy persisted JSON without musicDimming key decodes safely to .balanced default
        let legacyJSON = #"{"mode":"music","sens":120}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        #expect(decoded.mode == .music)
        #expect(decoded.sens == 120)
        #expect(decoded.musicDimming == .balanced)
    }

    // MARK: - Slice 8: Opt-In Live Music Telemetry Toggle

    @Test("Live Music Telemetry defaults to false and decodes safely from v1.0.0 JSON missing the key")
    func liveMusicTelemetryDefaultAndBackwardCompatibleDecoding() throws {
        let freshHarness = TestHarness()
        let freshSession = freshHarness.makeSession()
        #expect(freshSession.settings.showLiveMusicTelemetry == false)
        #expect(freshSession.musicDimmingTelemetry == .empty)

        // Realistic v1.0.0 persisted JSON without showLiveMusicTelemetry
        let v100JSON = #"{"mode":"music","music":"spectrum","musicSrc":"pc","sens":115,"hasLaunchedBefore":true}"#.data(using: .utf8)!
        let upgradedHarness = TestHarness(initialSettingsData: v100JSON)
        let upgradedSession = upgradedHarness.makeSession()
        #expect(upgradedSession.settings.mode == .music)
        #expect(upgradedSession.settings.sens == 115)
        #expect(upgradedSession.settings.showLiveMusicTelemetry == false)

        let decoded = try JSONDecoder().decode(AppSettings.self, from: v100JSON)
        #expect(decoded.showLiveMusicTelemetry == false)
    }

    @Test("Live Music Telemetry skips computation and observable updates while off, and populates immediately when turned on during active Music Sync")
    func liveMusicTelemetrySkippedWhileOffAndPopulatedWhileOn() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(6)
        session.setMusicSource(.pc)
        session.setMusicStyle(.spectrum)
        session.setMusicMirror(false)
        session.setMusicRainbow(false)
        session.setMusicColor(.white)

        #expect(session.settings.showLiveMusicTelemetry == false)

        // Track observable mutations on musicDimmingTelemetry while off
        let offChangeCount = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = session.musicDimmingTelemetry
        } onChange: {
            offChangeCount.withLock { $0 += 1 }
        }

        // Stopped tick while telemetry is off must leave telemetry empty and emit 0 observable updates
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.musicDimmingTelemetry == .empty)
        #expect(offChangeCount.withLock { $0 } == 0)

        // Active Music Sync with loud audio while telemetry is off: LEDs & wire output work normally, telemetry stays empty
        await session.startMusicSync()
        for _ in 0..<3 {
            harness.audio.pushPCM(Self.sineChunk(frequencyHz: 100.0, amplitude: 0.8))
            harness.clock.advance(by: 0.033)
            await session.renderTick()
        }
        #expect(session.previewColors.reduce(0) { $0 + Self.brightnessSum($1) } > 0)
        #expect(!harness.transport.sentSerialFrames.isEmpty)
        #expect(session.musicDimmingTelemetry == .empty)
        #expect(offChangeCount.withLock { $0 } == 0)

        // Turning Live Music Telemetry on while Music Sync is active populates live metrics on the very next tick
        let onChangeCount = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = session.musicDimmingTelemetry
        } onChange: {
            onChangeCount.withLock { $0 += 1 }
        }

        session.setShowLiveMusicTelemetry(true)
        #expect(session.settings.showLiveMusicTelemetry == true)

        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 100.0, amplitude: 0.8))
        harness.clock.advance(by: 0.033)
        await session.renderTick()

        let telemetry = session.musicDimmingTelemetry
        #expect(onChangeCount.withLock { $0 } == 1)
        #expect(telemetry.rawFrameMax > 0)
        #expect(telemetry.gatedLevel > 0)
        #expect(telemetry.autoGainPeak > 0)
        #expect(telemetry.effectiveBoost > 0)
        #expect(telemetry.wireMaxChannel > 0)
        #expect(telemetry.wireMeanChannel > 0)
        #expect(telemetry.totalLEDCount == 6)
        #expect(telemetry.darkLEDCount < 6)
    }

    @Test("Turning Live Music Telemetry off immediately resets stale metrics to empty, skips offloaded live updates, and resumes immediately when turned back on")
    func liveMusicTelemetryResetOnToggleOffAndResumeOnToggleOn() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(6)
        session.setMusicSource(.pc)
        session.setMusicStyle(.spectrum)
        session.setMusicMirror(false)
        session.setMusicRainbow(false)
        session.setMusicColor(.white)
        session.setShowLiveMusicTelemetry(true)
        await session.startMusicSync()
        session.startRenderLoop()
        defer { session.stopRenderLoop() }

        // Live offloaded tick populates telemetry while enabled
        harness.transport.clearSent()
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 100.0, amplitude: 0.8))
        harness.clock.advance(by: 0.033)
        harness.clock.fireRepeatingTick()
        for _ in 0..<200 {
            if !harness.transport.sentSerialFrames.isEmpty && !session.isWriteInFlight { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(!harness.transport.sentSerialFrames.isEmpty)
        #expect(session.musicDimmingTelemetry.rawFrameMax > 0)
        #expect(session.musicDimmingTelemetry.wireMaxChannel > 0)
        #expect(session.musicDimmingTelemetry.totalLEDCount == 6)

        // Turning off immediately resets stale metrics to .empty before any subsequent tick
        session.setShowLiveMusicTelemetry(false)
        #expect(session.settings.showLiveMusicTelemetry == false)
        #expect(session.musicDimmingTelemetry == .empty)

        // Subsequent live offloaded and synchronous ticks must skip telemetry & emit zero observable mutations
        let offChangeCount = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = session.musicDimmingTelemetry
        } onChange: {
            offChangeCount.withLock { $0 += 1 }
        }

        harness.transport.clearSent()
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 600.0, amplitude: 0.8))
        harness.clock.advance(by: 0.2)
        harness.clock.fireRepeatingTick()
        for _ in 0..<200 {
            if !harness.transport.sentSerialFrames.isEmpty && !session.isWriteInFlight { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(!harness.transport.sentSerialFrames.isEmpty)

        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 100.0, amplitude: 0.8))
        harness.clock.advance(by: 0.2)
        await session.renderTick()

        #expect(session.musicDimmingTelemetry == .empty)
        #expect(offChangeCount.withLock { $0 } == 0)

        // Turning telemetry back on resumes live updates immediately on the next offloaded tick (even within < 0.1s)
        session.setShowLiveMusicTelemetry(true)
        harness.transport.clearSent()
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 1200.0, amplitude: 0.8))
        harness.clock.advance(by: 0.02)
        harness.clock.fireRepeatingTick()
        for _ in 0..<200 {
            if !harness.transport.sentSerialFrames.isEmpty && !session.isWriteInFlight { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(!harness.transport.sentSerialFrames.isEmpty)
        #expect(session.musicDimmingTelemetry.rawFrameMax > 0)
        #expect(session.musicDimmingTelemetry.wireMaxChannel > 0)
        #expect(session.musicDimmingTelemetry.totalLEDCount == 6)
    }

    @Test("Live Music Telemetry toggle preference persists cleanly across restarts via the debounced settings store")
    func liveMusicTelemetryPersistenceRoundTrip() async {
        let harness = TestHarness()
        let session1 = harness.makeSession()
        #expect(session1.settings.showLiveMusicTelemetry == false)
        #expect(harness.store.saveCount == 0)

        // Enabling schedules a debounced save (300 ms)
        session1.setShowLiveMusicTelemetry(true)
        harness.clock.advance(by: 0.1)
        #expect(harness.store.saveCount == 0)

        harness.clock.advance(by: 0.25)
        await Task.yield()
        #expect(harness.store.saveCount == 1)

        // Fresh session restores enabled preference
        let session2 = harness.makeSession()
        #expect(session2.settings.showLiveMusicTelemetry == true)

        // Disabling persists cleanly back to false across restart
        session2.setShowLiveMusicTelemetry(false)
        harness.clock.advance(by: 0.35)
        await Task.yield()
        #expect(harness.store.saveCount == 2)

        let session3 = harness.makeSession()
        #expect(session3.settings.showLiveMusicTelemetry == false)
    }

    // MARK: - Slice 9: Per-App Audio Target Discovery, Persistence, Scope & Live Hot-Swap

    @Test("musicAudioTarget defaults to All Mac Audio, decodes v1.0.0 settings safely, and round-trips selected application targets")
    func audioTargetDefaultsBackwardCompatibilityAndPersistence() async throws {
        // 1. Default setting is All Mac Audio
        let harness = TestHarness()
        let session = harness.makeSession()
        #expect(session.settings.musicAudioTarget == .allSystemAudio)
        #expect(session.settings.musicAudioTarget.displayName == "All Mac Audio")
        #expect(session.settings.musicAudioTarget.bundleIdentifier == nil)
        #expect(session.settings.musicAudioTarget.isAllSystemAudio == true)

        // 2. Legacy v1.0.0 settings JSON without musicAudioTarget decodes cleanly to .allSystemAudio
        let v100JSON = #"{"mode":"music","musicSrc":"pc","sens":115,"hasConfirmedSystemAudioPermission":true}"#.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(AppSettings.self, from: v100JSON)
        #expect(decodedLegacy.mode == .music)
        #expect(decodedLegacy.musicSrc == .pc)
        #expect(decodedLegacy.sens == 115)
        #expect(decodedLegacy.musicAudioTarget == .allSystemAudio)

        // 3. Selecting a specific app persists across restarts
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        await session.selectAudioTarget(spotify)
        #expect(session.settings.musicAudioTarget == spotify)
        #expect(session.settings.musicAudioTarget.displayName == "Spotify")
        #expect(session.settings.musicAudioTarget.bundleIdentifier == "com.spotify.client")
        #expect(session.settings.musicAudioTarget.isAllSystemAudio == false)

        harness.clock.advance(by: 0.35)
        await Task.yield()

        let reloadedSession = harness.makeSession()
        #expect(reloadedSession.settings.musicAudioTarget == spotify)

        // 4. Selecting back to All Mac Audio persists cleanly
        await reloadedSession.selectAudioTarget(.allSystemAudio)
        reloadedSession.flushPendingSettingsSave()

        let reloadedAll = harness.makeSession()
        #expect(reloadedAll.settings.musicAudioTarget == .allSystemAudio)
    }

    @Test("Audio Target discovery excludes OpenDX Remastered, sorts Playing Now ahead of Other Running Apps, tracks live changes, and formats offline targets")
    func audioTargetDiscoverySortingLiveUpdatesAndOfflineLabel() async throws {
        let initial = AppSettings(
            mode: .music,
            musicSrc: .pc,
            musicAudioTarget: .application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        )
        let harness = TestHarness(initialSettingsData: try JSONEncoder().encode(initial))
        harness.audio.setAvailableTargets([
            AudioTargetApplication(bundleIdentifier: "com.apple.Safari", displayName: "Safari", isPlayingAudio: false),
            AudioTargetApplication(bundleIdentifier: AppBranding.bundleIdentifier, displayName: AppBranding.displayName, isPlayingAudio: true),
            AudioTargetApplication(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome", isPlayingAudio: false),
            AudioTargetApplication(bundleIdentifier: "com.apple.Music", displayName: "Apple Music", isPlayingAudio: true),
            AudioTargetApplication(bundleIdentifier: "com.apple.Finder", displayName: "Finder", isPlayingAudio: false),
            // Duplicate bundleID where second entry reports playing -> should deduplicate and keep playing = true
            AudioTargetApplication(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome", isPlayingAudio: true)
        ])

        let session = harness.makeSession()
        session.refreshAudioTargets()

        // OpenDX Remastered excluded, deduplicated, Playing Now first (alphabetical), Other Running Apps second (alphabetical)
        #expect(session.availableAudioTargets.map(\.bundleIdentifier) == [
            "com.apple.Music",
            "com.google.Chrome",
            "com.apple.Finder",
            "com.apple.Safari"
        ])
        #expect(session.playingAudioTargets.map(\.displayName) == ["Apple Music", "Google Chrome"])
        #expect(session.otherRunningAudioTargets.map(\.displayName) == ["Finder", "Safari"])

        // Persisted Spotify target is not running yet -> labeled cleanly as "Spotify (Not running)"
        #expect(session.isSelectedAudioTargetRunning == false)
        #expect(session.isSelectedAudioTargetPlaying == false)
        #expect(session.selectedAudioTargetLabel == "Spotify (Not running)")

        // Adapter emits live change when Spotify launches & starts playing -> list and label update automatically
        harness.audio.emitTargetListChanged([
            AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: true),
            AudioTargetApplication(bundleIdentifier: "com.apple.Finder", displayName: "Finder", isPlayingAudio: false)
        ])
        for _ in 0..<50 {
            if session.isSelectedAudioTargetRunning { break }
            await Task.yield()
        }

        #expect(session.isSelectedAudioTargetRunning == true)
        #expect(session.isSelectedAudioTargetPlaying == true)
        #expect(session.selectedAudioTargetLabel == "Spotify")
        #expect(session.playingAudioTargets.map(\.bundleIdentifier) == ["com.spotify.client"])
        #expect(session.otherRunningAudioTargets.map(\.bundleIdentifier) == ["com.apple.Finder"])

        // Selecting All Mac Audio reports running and "All Mac Audio" label
        await session.selectAudioTarget(.allSystemAudio)
        #expect(session.isSelectedAudioTargetRunning == true)
        #expect(session.isSelectedAudioTargetPlaying == false)
        #expect(session.selectedAudioTargetLabel == "All Mac Audio")
    }

    @Test("Audio Target applies across pc and pcdevice with distinct status badges and never interferes with mic or device sources")
    func audioTargetSharedScopeStatusBadgesAndMicDeviceNonInterference() async throws {
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        let chrome = AudioTarget.application(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")

        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(6)

        // 1. pc + All Mac Audio -> badge "Listening · All Mac Audio"
        session.setMusicSource(.pc)
        await session.startMusicSync()
        #expect(harness.audio.startedCaptures.last == FakeAudioCapture.StartCall(source: .systemAudio, target: .allSystemAudio))
        #expect(session.musicSyncStatus == .listening(.pc, .allSystemAudio))
        #expect(session.musicSyncStatus.badgeText == "Listening · All Mac Audio")

        // 2. pc + Spotify -> starts capture with Spotify target and badge "Listening · Spotify"
        await session.stopMusicSync()
        await session.selectAudioTarget(spotify)
        await session.startMusicSync()
        #expect(harness.audio.startedCaptures.last == FakeAudioCapture.StartCall(source: .systemAudio, target: spotify))
        #expect(session.musicSyncStatus == .listening(.pc, spotify))
        #expect(session.musicSyncStatus.badgeText == "Listening · Spotify")

        // 3. pcdevice shares the persisted Spotify Audio Target and renders badge "Streaming · 0x98 (Spotify)"
        await session.selectMusicSource(.pcdevice)
        #expect(session.settings.musicAudioTarget == spotify)
        await session.setControllerMusicEffectIndex(3)
        harness.transport.clearSent()
        await session.startMusicSync()
        #expect(harness.audio.startedCaptures.last == FakeAudioCapture.StartCall(source: .systemAudio, target: spotify))
        #expect(session.musicSyncStatus == .listening(.pcdevice, spotify))
        #expect(session.musicSyncStatus.badgeText == "Streaming · 0x98 (Spotify)")

        // Confirm 0x98 loudness packet emits from targeted app PCM
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        harness.clock.advance(by: 0.05)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x98 && $0[5] == 3 })

        // pcdevice + All Mac Audio -> badge "Streaming · 0x98 (All Mac Audio)"
        await session.stopMusicSync()
        await session.selectAudioTarget(.allSystemAudio)
        await session.startMusicSync()
        #expect(harness.audio.startedCaptures.last == FakeAudioCapture.StartCall(source: .systemAudio, target: .allSystemAudio))
        #expect(session.musicSyncStatus == .listening(.pcdevice, .allSystemAudio))
        #expect(session.musicSyncStatus.badgeText == "Streaming · 0x98 (All Mac Audio)")

        // 4. Mac mic ignores musicAudioTarget and is never interrupted by selectAudioTarget
        await session.selectMusicSource(.mic)
        await session.selectAudioTarget(spotify)
        await session.startMusicSync()
        #expect(harness.audio.startedCaptures.last == FakeAudioCapture.StartCall(source: .microphone, target: .allSystemAudio))
        #expect(session.musicSyncStatus == .listening(.mic, .allSystemAudio))
        #expect(session.musicSyncStatus.badgeText == "Listening · Mac mic")

        let capturesBeforeMicTargetEdit = harness.audio.startedCaptures.count
        let stopsBeforeMicTargetEdit = harness.audio.stopCount
        await session.selectAudioTarget(chrome)
        #expect(session.settings.musicAudioTarget == chrome)
        #expect(harness.audio.startedCaptures.count == capturesBeforeMicTargetEdit)
        #expect(harness.audio.stopCount == stopsBeforeMicTargetEdit)
        #expect(session.musicSyncStatus.badgeText == "Listening · Mac mic")

        // 5. Controller built-in mic (device) is never interrupted by selectAudioTarget
        await session.selectMusicSource(.device)
        await session.setControllerMusicEffectIndex(4)
        await session.startMusicSync()
        #expect(session.musicSyncStatus == .controllerMicActive(effectIndex: 4))

        let framesBeforeDeviceTargetEdit = harness.transport.sentSerialFrames.count
        let capturesBeforeDeviceTargetEdit = harness.audio.startedCaptures.count
        await session.selectAudioTarget(spotify)
        #expect(session.settings.musicAudioTarget == spotify)
        #expect(harness.transport.sentSerialFrames.count == framesBeforeDeviceTargetEdit)
        #expect(harness.audio.startedCaptures.count == capturesBeforeDeviceTargetEdit)
        #expect(session.musicSyncStatus == .controllerMicActive(effectIndex: 4))

        // 6. If adapter reports waitingForTarget (app has no Core Audio process yet), enter armed wait without confirming permission
        let waitHarness = TestHarness()
        waitHarness.audio.setStartResult(.waitingForTarget)
        let waitSession = waitHarness.makeSession()
        waitSession.setMusicSource(.pc)
        await waitSession.selectAudioTarget(spotify)
        await waitSession.startMusicSync()
        #expect(waitSession.isMusicCaptureRunning == false)
        #expect(waitSession.isMusicSyncActive == true)
        #expect(waitSession.settings.hasConfirmedSystemAudioPermission == false)
        #expect(waitSession.musicSyncStatus == .waitingForTarget(.pc, spotify))
        #expect(waitSession.musicSyncStatus.badgeText == "Waiting for Spotify…")
    }

    @Test("Changing Audio Target while pc or pcdevice Music Sync is running hot-swaps the active tap live without Stop/Start")
    func liveAudioTargetHotSwapForPCAndPCDevice() async throws {
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        let chrome = AudioTarget.application(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")
        let offlineApp = AudioTarget.application(bundleIdentifier: "com.apple.Music", displayName: "Apple Music")

        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(6)
        session.setMusicSource(.pc)
        session.setMusicStyle(.spectrum)

        // Start listening on All Mac Audio
        await session.startMusicSync()
        #expect(harness.audio.activeTarget == .allSystemAudio)
        #expect(session.musicSyncStatus == .listening(.pc, .allSystemAudio))

        // Hot-swap to Spotify while running -> stops old tap and starts Spotify tap immediately
        let stopsBeforeFirstSwap = harness.audio.stopCount
        await session.selectAudioTarget(spotify)
        #expect(harness.audio.stopCount == stopsBeforeFirstSwap + 1)
        #expect(harness.audio.activeTarget == spotify)
        #expect(harness.audio.startedCaptures.last == FakeAudioCapture.StartCall(source: .systemAudio, target: spotify))
        #expect(session.isMusicCaptureRunning == true)
        #expect(session.musicSyncStatus == .listening(.pc, spotify))
        #expect(session.musicSyncStatus.badgeText == "Listening · Spotify")

        // New tap's PCM animates LEDs cleanly
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 120.0, amplitude: 0.85))
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors.reduce(0) { $0 + Self.brightnessSum($1) } > 0)

        // Hot-swap Spotify -> Chrome
        await session.selectAudioTarget(chrome)
        #expect(harness.audio.activeTarget == chrome)
        #expect(session.musicSyncStatus == .listening(.pc, chrome))
        #expect(session.musicSyncStatus.badgeText == "Listening · Google Chrome")

        // Re-selecting Chrome (already active) is a no-op -> no extra stop/start glitch
        let startsBeforeNoOp = harness.audio.startedCaptures.count
        let stopsBeforeNoOp = harness.audio.stopCount
        await session.selectAudioTarget(chrome)
        #expect(harness.audio.startedCaptures.count == startsBeforeNoOp)
        #expect(harness.audio.stopCount == stopsBeforeNoOp)

        // Hot-swap Chrome -> All Mac Audio
        await session.selectAudioTarget(.allSystemAudio)
        #expect(harness.audio.activeTarget == .allSystemAudio)
        #expect(session.musicSyncStatus == .listening(.pc, .allSystemAudio))
        #expect(session.musicSyncStatus.badgeText == "Listening · All Mac Audio")

        // Hot-swap while in pcdevice mode preserves hardware mode without spamming duplicate RB 0x85 commands
        await session.selectMusicSource(.pcdevice)
        await session.selectAudioTarget(spotify)
        await session.setControllerMusicEffectIndex(6)
        harness.transport.clearSent()
        await session.startMusicSync()
        #expect(session.settings.mode == .hardware)
        #expect(session.settings.hardwareMusicSyncActive == true)
        #expect(session.musicSyncStatus == .listening(.pcdevice, spotify))
        let initial0x85Count = harness.transport.sentSerialFrames.filter { $0.count >= 5 && $0[4] == 0x85 }.count
        #expect(initial0x85Count == 1)

        await session.selectAudioTarget(chrome)
        #expect(harness.audio.activeTarget == chrome)
        #expect(session.isMusicCaptureRunning == true)
        #expect(session.settings.mode == .hardware)
        #expect(session.settings.hardwareMusicSyncActive == true)
        #expect(session.musicSyncStatus == .listening(.pcdevice, chrome))
        #expect(session.musicSyncStatus.badgeText == "Streaming · 0x98 (Google Chrome)")
        // No redundant 0x85 command on target hot-swap
        let postSwap0x85Count = harness.transport.sentSerialFrames.filter { $0.count >= 5 && $0[4] == 0x85 }.count
        #expect(postSwap0x85Count == 1)

        // 0x98 loudness frames continue streaming from Chrome tap
        harness.transport.clearSent()
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        harness.clock.advance(by: 0.05)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x98 && $0[5] == 6 })

        // Hot-swapping to an app with no active audio process tears down previous tap cleanly and renders black
        await session.selectMusicSource(.pc)
        await session.selectAudioTarget(spotify)
        await session.startMusicSync()
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 120.0, amplitude: 0.85))
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors.reduce(0) { $0 + Self.brightnessSum($1) } > 0)

        harness.audio.setStartResultHandler { _, target in
            target == offlineApp ? .waitingForTarget : .attached
        }
        await session.selectAudioTarget(offlineApp)
        #expect(session.isMusicCaptureRunning == false)
        #expect(session.isMusicSyncActive == true)
        #expect(harness.audio.activeTarget == nil)
        #expect(session.musicSyncStatus == .waitingForTarget(.pc, offlineApp))
        #expect(session.musicSyncStatus.badgeText == "Waiting for Apple Music…")
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 6))
    }

    // MARK: - Slice 10: Armed Waiting State, Auto-Attach, Quit/Respawn Recovery & Race Cancellation

    @Test("Starting pc or pcdevice Music Sync on an offline Audio Target arms Waiting for <App>… with dark LEDs, suppressed 0x98, deferred permission confirmation, and hot-swap out of wait")
    func armedWaitingStateDarkLEDsSuppressed0x98AndDeferredPermission() async throws {
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        let chrome = AudioTarget.application(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")

        // 1. .pc source targeting offline Spotify -> armed wait, isActive == true, capture running == false, dark LEDs, permission unconfirmed
        let pcHarness = TestHarness(devices: [Self.sampleSerialDevice])
        pcHarness.audio.setStartResultHandler { _, target in
            target == spotify ? .waitingForTarget : .attached
        }
        let pcSession = pcHarness.makeSession()
        try await pcSession.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        pcSession.setLEDCount(4)
        pcSession.setTransport(.sc)
        pcSession.setStaticColor(.red)
        await pcSession.renderTick()
        pcHarness.transport.clearSent()

        pcSession.setMusicSource(.pc)
        await pcSession.selectAudioTarget(spotify)
        await pcSession.startMusicSync(userInitiated: true)

        #expect(pcSession.musicSyncStatus == .waitingForTarget(.pc, spotify))
        #expect(pcSession.musicSyncStatus.isActive == true)
        #expect(pcSession.musicSyncStatus.isWaitingForTarget == true)
        #expect(pcSession.musicSyncStatus.badgeText == "Waiting for Spotify…")
        #expect(pcSession.isMusicSyncActive == true)
        #expect(pcSession.isMusicCaptureRunning == false)
        #expect(pcSession.statusMessage == nil)
        #expect(pcSession.settings.mode == .music)
        #expect(pcSession.settings.hasConfirmedSystemAudioPermission == false)
        #expect(pcHarness.audio.activeTarget == nil)

        // Render tick while waiting emits all-black LEDs on preview and wire (zero bleed)
        pcHarness.clock.advance(by: 0.033)
        await pcSession.renderTick()
        #expect(pcSession.previewColors == Array(repeating: LEDColor.black, count: 4))
        let darkPCFrame = try #require(pcHarness.transport.sentSerialFrames.last)
        #expect(Array(darkPCFrame[6..<(darkPCFrame.count - 1)]) == [1, 0, 0, 0, 4])

        // Hot-swapping from armed wait to a running target (Chrome) attaches immediately and confirms permission
        await pcSession.selectAudioTarget(chrome)
        #expect(pcSession.isMusicCaptureRunning == true)
        #expect(pcSession.isMusicSyncActive == true)
        #expect(pcSession.musicSyncStatus == .listening(.pc, chrome))
        #expect(pcSession.musicSyncStatus.badgeText == "Listening · Google Chrome")
        #expect(pcSession.settings.hasConfirmedSystemAudioPermission == true)

        // 2. .pcdevice source targeting offline Spotify -> armed wait, NO 0x85, NO 0x98, dark LEDs, permission unconfirmed
        let devHarness = TestHarness(devices: [Self.sampleSerialDevice])
        devHarness.audio.setStartResultHandler { _, target in
            target == spotify ? .waitingForTarget : .attached
        }
        let devSession = devHarness.makeSession()
        try await devSession.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        devSession.setLEDCount(4)
        devSession.setTransport(.sc)
        devSession.setMusicSource(.pcdevice)
        await devSession.setControllerMusicEffectIndex(5)
        await devSession.selectAudioTarget(spotify)
        devHarness.transport.clearSent()

        await devSession.startMusicSync(userInitiated: true)

        #expect(devSession.musicSyncStatus == .waitingForTarget(.pcdevice, spotify))
        #expect(devSession.musicSyncStatus.isActive == true)
        #expect(devSession.musicSyncStatus.badgeText == "Waiting for Spotify…")
        #expect(devSession.isMusicSyncActive == true)
        #expect(devSession.isMusicCaptureRunning == false)
        #expect(devSession.statusMessage == nil)
        #expect(devSession.settings.hasConfirmedSystemAudioPermission == false)
        #expect(devSession.settings.hardwareMusicSyncActive == false)
        #expect(devSession.settings.mode == .music)
        // Must NOT send controller onboard music mode (0x85) while still waiting for target
        #expect(!devHarness.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })

        // Render ticks while waiting in pcdevice send dark LEDs and suppress 0x98 packets completely
        devHarness.clock.advance(by: 0.1)
        await devSession.renderTick()
        #expect(devSession.previewColors == Array(repeating: LEDColor.black, count: 4))
        #expect(!devHarness.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x98 })
        let darkDevFrame = try #require(devHarness.transport.sentSerialFrames.last)
        #expect(Array(darkDevFrame[6..<(darkDevFrame.count - 1)]) == [1, 0, 0, 0, 4])

        // Hot-swapping from pcdevice waiting -> All Mac Audio attaches immediately, sends 0x85 [3, 5], confirms permission, streams 0x98
        devHarness.transport.clearSent()
        await devSession.selectAudioTarget(.allSystemAudio)
        #expect(devSession.isMusicCaptureRunning == true)
        #expect(devSession.musicSyncStatus == .listening(.pcdevice, .allSystemAudio))
        #expect(devSession.settings.hasConfirmedSystemAudioPermission == true)
        #expect(devSession.settings.mode == .hardware)
        #expect(devSession.settings.hardwareMusicSyncActive == true)
        #expect(devHarness.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 5 })

        devHarness.transport.clearSent()
        devHarness.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        devHarness.clock.advance(by: 0.05)
        await devSession.renderTick()
        #expect(devHarness.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x98 && $0[5] == 5 })
    }

    private static func settle(maxYields: Int = 200, until condition: () -> Bool) async {
        for _ in 0..<maxYields {
            if condition() { return }
            await Task.yield()
        }
    }

    @Test("Armed Waiting for <App>… auto-attaches on app launch or audio output start for pc and pcdevice, defers permission confirmation until attached, and handles first-attach denial")
    func armedWaitAutoAttachesOnTargetAppearanceAndHandlesFirstAttachPermission() async throws {
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        let spotifyIdle = AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: false)
        let spotifyPlaying = AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: true)
        let safariPlaying = AudioTargetApplication(bundleIdentifier: "com.apple.Safari", displayName: "Safari", isPlayingAudio: true)

        // 1. .pc source: starts offline with unconfirmed permission -> ignores unrelated apps -> stays waiting when app is idle -> auto-attaches when audio process appears
        let spotifyAudioReady = OSAllocatedUnfairLock(initialState: false)
        let pcHarness = TestHarness(devices: [Self.sampleSerialDevice])
        pcHarness.audio.setStartResultHandler { _, target in
            if target == spotify {
                return spotifyAudioReady.withLock { $0 } ? .attached : .waitingForTarget
            }
            return .attached
        }
        let pcSession = pcHarness.makeSession()
        try await pcSession.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        pcSession.setLEDCount(6)
        pcSession.setMusicSource(.pc)
        pcSession.setMusicStyle(.spectrum)
        await pcSession.selectAudioTarget(spotify)
        await pcSession.startMusicSync(userInitiated: true)

        #expect(pcSession.musicSyncStatus == .waitingForTarget(.pc, spotify))
        #expect(pcSession.settings.hasConfirmedSystemAudioPermission == false)
        let startCallsAfterArm = pcHarness.audio.startedCaptures.count

        // Unrelated app launching/playing does NOT trigger spurious startCapture or confirm permission
        pcHarness.audio.emitTargetListChanged([safariPlaying])
        for _ in 0..<30 { await Task.yield() }
        #expect(pcSession.musicSyncStatus == .waitingForTarget(.pc, spotify))
        #expect(pcHarness.audio.startedCaptures.count == startCallsAfterArm)
        #expect(pcSession.settings.hasConfirmedSystemAudioPermission == false)

        // Spotify opens idle (no Core Audio process yet) -> checks once, stays cleanly in Waiting for Spotify…, permission STILL false
        pcHarness.audio.emitTargetListChanged([safariPlaying, spotifyIdle])
        await Self.settle { pcHarness.audio.startedCaptures.count > startCallsAfterArm }
        for _ in 0..<20 { await Task.yield() }
        #expect(pcSession.musicSyncStatus == .waitingForTarget(.pc, spotify))
        #expect(pcSession.isMusicCaptureRunning == false)
        #expect(pcSession.settings.hasConfirmedSystemAudioPermission == false)

        // Spotify begins audio output -> Core Audio process appears -> auto-attaches cleanly and confirms permission!
        spotifyAudioReady.withLock { $0 = true }
        pcHarness.audio.emitTargetListChanged([safariPlaying, spotifyPlaying])
        await Self.settle { pcSession.isMusicCaptureRunning }

        #expect(pcSession.isMusicCaptureRunning == true)
        #expect(pcSession.musicSyncStatus == .listening(.pc, spotify))
        #expect(pcSession.musicSyncStatus.badgeText == "Listening · Spotify")
        #expect(pcSession.settings.hasConfirmedSystemAudioPermission == true)
        #expect(pcHarness.audio.activeTarget == spotify)

        // Attached tap animates LEDs cleanly
        pcHarness.audio.pushPCM(Self.sineChunk(frequencyHz: 140.0, amplitude: 0.85))
        pcHarness.clock.advance(by: 0.033)
        await pcSession.renderTick()
        #expect(pcSession.previewColors.reduce(0) { $0 + Self.brightnessSum($1) } > 0)

        // 2. .pcdevice source: arms offline -> auto-attaches on target appearance -> sends 0x85 [3, idx] and streams 0x98
        let devSpotifyReady = OSAllocatedUnfairLock(initialState: false)
        let devHarness = TestHarness(devices: [Self.sampleSerialDevice])
        devHarness.audio.setStartResultHandler { _, target in
            if target == spotify {
                return devSpotifyReady.withLock { $0 } ? .attached : .waitingForTarget
            }
            return .attached
        }
        let devSession = devHarness.makeSession()
        try await devSession.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        devSession.setLEDCount(4)
        devSession.setMusicSource(.pcdevice)
        await devSession.setControllerMusicEffectIndex(9)
        await devSession.selectAudioTarget(spotify)
        devHarness.transport.clearSent()

        await devSession.startMusicSync(userInitiated: true)
        #expect(devSession.musicSyncStatus == .waitingForTarget(.pcdevice, spotify))
        #expect(devSession.isMusicCaptureRunning == false)
        #expect(!devHarness.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })

        devSpotifyReady.withLock { $0 = true }
        devHarness.audio.emitTargetListChanged([spotifyPlaying])
        await Self.settle { devSession.isMusicCaptureRunning }

        #expect(devSession.musicSyncStatus == .listening(.pcdevice, spotify))
        #expect(devSession.musicSyncStatus.badgeText == "Streaming · 0x98 (Spotify)")
        #expect(devSession.settings.hasConfirmedSystemAudioPermission == true)
        #expect(devSession.settings.mode == .hardware)
        #expect(devSession.settings.hardwareMusicSyncActive == true)
        #expect(devHarness.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 9 })

        devHarness.transport.clearSent()
        devHarness.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        devHarness.clock.advance(by: 0.05)
        await devSession.renderTick()
        #expect(devHarness.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x98 && $0[5] == 9 })

        // 3. First-time user-initiated wait where macOS denies permission once target appears -> disarms cleanly
        let deniedHarness = TestHarness()
        deniedHarness.audio.setStartResult(.waitingForTarget)
        let deniedSession = deniedHarness.makeSession()
        deniedSession.setMusicSource(.pc)
        await deniedSession.selectAudioTarget(spotify)
        await deniedSession.startMusicSync(userInitiated: true)
        #expect(deniedSession.musicSyncStatus == .waitingForTarget(.pc, spotify))

        deniedHarness.audio.setStartError(
            AudioCaptureError.permissionDenied(.systemAudio, "System audio capture denied by macOS.")
        )
        deniedHarness.audio.emitTargetListChanged([spotifyPlaying])
        await Self.settle { !deniedSession.isMusicSyncActive }

        #expect(deniedSession.isMusicSyncActive == false)
        #expect(deniedSession.isMusicCaptureRunning == false)
        #expect(deniedSession.settings.hasConfirmedSystemAudioPermission == false)
        if case let .permissionDenied(kind, message) = deniedSession.musicSyncStatus {
            #expect(kind == .systemAudio)
            #expect(message.contains("denied"))
        } else {
            Issue.record("Expected permissionDenied after first-attach denial, got \(deniedSession.musicSyncStatus)")
        }
    }

    @Test("App quit, restart, and helper-process respawn cleanly tear down stale taps, return to Waiting with dark LEDs, and auto-reattach without affecting All Mac Audio")
    func targetQuitRestartAndHelperRespawnRecovery() async throws {
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        let chrome = AudioTarget.application(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")
        let spotifyPlaying = AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: true)
        let chromePlaying = AudioTargetApplication(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome", isPlayingAudio: true)
        let chromeIdle = AudioTargetApplication(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome", isPlayingAudio: false)

        // 1. .pc source: Spotify quits -> returns to Waiting for Spotify… with dark LEDs -> relaunches -> auto-reattaches
        let spotifyReady = OSAllocatedUnfairLock(initialState: true)
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        harness.audio.setAvailableTargets([spotifyPlaying, chromePlaying])
        harness.audio.setStartResultHandler { _, target in
            if target == spotify {
                return spotifyReady.withLock { $0 } ? .attached : .waitingForTarget
            }
            return .attached
        }
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(4)
        session.setTransport(.sc)
        session.setMusicSource(.pc)
        session.setMusicStyle(.spectrum)
        await session.selectAudioTarget(spotify)
        await session.startMusicSync(userInitiated: true)
        #expect(session.musicSyncStatus == .listening(.pc, spotify))

        // Confirm LEDs animate while listening
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 140.0, amplitude: 0.85))
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors.reduce(0) { $0 + Self.brightnessSum($1) } > 0)

        // Spotify quits -> target list no longer contains Spotify
        let stopsBeforeQuit = harness.audio.stopCount
        spotifyReady.withLock { $0 = false }
        harness.transport.clearSent()
        harness.audio.emitTargetListChanged([chromePlaying])
        await Self.settle { session.musicSyncStatus == .waitingForTarget(.pc, spotify) }

        #expect(harness.audio.stopCount > stopsBeforeQuit)
        #expect(harness.audio.activeTarget == nil)
        #expect(session.isMusicCaptureRunning == false)
        #expect(session.isMusicSyncActive == true)
        #expect(session.musicSyncStatus == .waitingForTarget(.pc, spotify))
        #expect(session.musicSyncStatus.badgeText == "Waiting for Spotify…")

        // LEDs immediately go dark (zero bleed)
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 4))
        let darkQuitFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(darkQuitFrame[6..<(darkQuitFrame.count - 1)]) == [1, 0, 0, 0, 4])

        // Spotify restarts -> automatically re-attaches and animates LEDs
        spotifyReady.withLock { $0 = true }
        harness.audio.emitTargetListChanged([spotifyPlaying, chromePlaying])
        await Self.settle { session.musicSyncStatus == .listening(.pc, spotify) }

        #expect(session.isMusicCaptureRunning == true)
        #expect(harness.audio.activeTarget == spotify)
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 140.0, amplitude: 0.85))
        harness.clock.advance(by: 0.033)
        await session.renderTick()
        #expect(session.previewColors.reduce(0) { $0 + Self.brightnessSum($1) } > 0)

        // 2. .pcdevice source: Spotify quits -> dark LEDs & suppressed 0x98 -> restarts -> re-sends 0x85 & resumes 0x98
        await session.selectMusicSource(.pcdevice)
        await session.setControllerMusicEffectIndex(6)
        await session.selectAudioTarget(spotify)
        await session.startMusicSync(userInitiated: true)
        #expect(session.musicSyncStatus == .listening(.pcdevice, spotify))
        #expect(session.settings.mode == .hardware)

        spotifyReady.withLock { $0 = false }
        harness.transport.clearSent()
        harness.audio.emitTargetListChanged([chromePlaying])
        await Self.settle { session.musicSyncStatus == .waitingForTarget(.pcdevice, spotify) }

        #expect(session.isMusicCaptureRunning == false)
        #expect(session.settings.mode == .music)
        #expect(session.settings.hardwareMusicSyncActive == false)
        harness.clock.advance(by: 0.1)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 4))
        #expect(!harness.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x98 })

        harness.transport.clearSent()
        spotifyReady.withLock { $0 = true }
        harness.audio.emitTargetListChanged([spotifyPlaying, chromePlaying])
        await Self.settle { session.musicSyncStatus == .listening(.pcdevice, spotify) }

        #expect(session.isMusicCaptureRunning == true)
        #expect(session.settings.mode == .hardware)
        #expect(session.settings.hardwareMusicSyncActive == true)
        #expect(harness.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 6 })
        harness.transport.clearSent()
        harness.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        harness.clock.advance(by: 0.05)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x98 && $0[5] == 6 })

        // 3. Helper-process exit and respawn while Chrome stays open (never leaves availableAudioTargets)
        let chromeHelperReady = OSAllocatedUnfairLock(initialState: true)
        harness.audio.setStartResultHandler { _, target in
            if target == chrome {
                return chromeHelperReady.withLock { $0 } ? .attached : .waitingForTarget
            }
            return .attached
        }
        await session.selectMusicSource(.pc)
        await session.selectAudioTarget(chrome)
        await session.startMusicSync(userInitiated: true)
        #expect(session.musicSyncStatus == .listening(.pc, chrome))

        // 3a. Chrome audio helper exits while Chrome stays running -> tears down stale tap & returns to Waiting
        chromeHelperReady.withLock { $0 = false }
        let stopsBeforeHelperExit = harness.audio.stopCount
        harness.audio.emitTargetProcessChanged("com.google.Chrome")
        await Self.settle { session.musicSyncStatus == .waitingForTarget(.pc, chrome) }
        #expect(harness.audio.stopCount > stopsBeforeHelperExit)
        #expect(session.isMusicCaptureRunning == false)
        #expect(harness.audio.activeTarget == nil)

        // Chrome helper respawns later -> auto-reattaches
        chromeHelperReady.withLock { $0 = true }
        harness.audio.emitTargetListChanged([spotifyPlaying, chromeIdle])
        await Self.settle { session.musicSyncStatus == .listening(.pc, chrome) }
        #expect(session.isMusicCaptureRunning == true)
        #expect(harness.audio.activeTarget == chrome)

        // 3b. Chrome helper respawns immediately in place -> tears down stale tap and re-attaches fresh tap seamlessly
        let stopsBeforeRespawn = harness.audio.stopCount
        let startsBeforeRespawn = harness.audio.startedCaptures.count
        harness.audio.emitTargetProcessChanged("com.google.Chrome")
        await Self.settle { harness.audio.startedCaptures.count > startsBeforeRespawn && session.isMusicCaptureRunning }
        #expect(harness.audio.stopCount > stopsBeforeRespawn)
        #expect(harness.audio.startedCaptures.last == FakeAudioCapture.StartCall(source: .systemAudio, target: chrome))
        #expect(session.musicSyncStatus == .listening(.pc, chrome))

        // 3c. Unrelated app process change is ignored
        let startsBeforeUnrelated = harness.audio.startedCaptures.count
        let stopsBeforeUnrelated = harness.audio.stopCount
        harness.audio.emitTargetProcessChanged("com.apple.Safari")
        for _ in 0..<25 { await Task.yield() }
        #expect(harness.audio.startedCaptures.count == startsBeforeUnrelated)
        #expect(harness.audio.stopCount == stopsBeforeUnrelated)

        // 3d. All Mac Audio tap is never torn down when individual apps quit or respawn
        await session.selectAudioTarget(.allSystemAudio)
        #expect(session.musicSyncStatus == .listening(.pc, .allSystemAudio))
        let allStartsBefore = harness.audio.startedCaptures.count
        let allStopsBefore = harness.audio.stopCount
        harness.audio.emitTargetListChanged([])
        harness.audio.emitTargetProcessChanged("com.spotify.client")
        for _ in 0..<25 { await Task.yield() }
        #expect(session.musicSyncStatus == .listening(.pc, .allSystemAudio))
        #expect(session.isMusicCaptureRunning == true)
        #expect(harness.audio.startedCaptures.count == allStartsBefore)
        #expect(harness.audio.stopCount == allStopsBefore)
    }

    @Test("Stopping Music Sync, switching Audio Source, or switching Lighting Mode away from Music cleanly disarms Waiting for <App>…")
    func disarmWaitingOnStopSourceSwitchAndModeSwitch() async throws {
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        let spotifyPlaying = AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: true)
        let display = DisplayDescriptor(
            displayID: 1,
            uuid: "main-display-uuid",
            name: "Studio Display",
            width: 2560,
            height: 1440,
            isMain: true
        )

        let spotifyReady = OSAllocatedUnfairLock(initialState: false)
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        harness.screen.setDisplays([display])
        harness.audio.setStartResultHandler { _, target in
            if target == spotify {
                return spotifyReady.withLock { $0 } ? .attached : .waitingForTarget
            }
            return .attached
        }
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)

        // Helper to arm Waiting for Spotify…
        func armSpotifyWait() async {
            spotifyReady.withLock { $0 = false }
            session.setMusicSource(.pc)
            await session.selectAudioTarget(spotify)
            await session.startMusicSync(userInitiated: true)
            #expect(session.musicSyncStatus == .waitingForTarget(.pc, spotify))
        }

        // 1. Stop disarms wait -> subsequent target arrival does NOT auto-attach
        await armSpotifyWait()
        await session.stopMusicSync()
        #expect(session.musicSyncStatus == .stopped)
        #expect(session.isMusicSyncActive == false)

        let startsAfterStop = harness.audio.startedCaptures.count
        spotifyReady.withLock { $0 = true }
        harness.audio.emitTargetListChanged([spotifyPlaying])
        for _ in 0..<25 { await Task.yield() }
        #expect(session.musicSyncStatus == .stopped)
        #expect(harness.audio.startedCaptures.count == startsAfterStop)

        // 2. selectMusicSource(.mic) disarms wait cleanly
        await armSpotifyWait()
        await session.selectMusicSource(.mic)
        #expect(session.settings.musicSrc == .mic)
        #expect(session.musicSyncStatus == .stopped)
        #expect(session.isMusicSyncActive == false)

        let startsAfterMicSwitch = harness.audio.startedCaptures.count
        spotifyReady.withLock { $0 = true }
        harness.audio.emitTargetListChanged([spotifyPlaying])
        for _ in 0..<25 { await Task.yield() }
        #expect(session.musicSyncStatus == .stopped)
        #expect(harness.audio.startedCaptures.count == startsAfterMicSwitch)

        // 3. setMusicSource(.device) disarms wait cleanly
        await armSpotifyWait()
        session.setMusicSource(.device)
        #expect(session.musicSyncStatus == .stopped)
        #expect(session.isMusicSyncActive == false)

        // 4. setMode(.music) keeps wait armed; setMode(.effects) disarms wait so Spotify arrival cannot hijack mode
        await armSpotifyWait()
        session.setMode(.music)
        #expect(session.musicSyncStatus == .waitingForTarget(.pc, spotify))

        session.setMode(.effects)
        #expect(session.settings.mode == .effects)
        #expect(session.musicSyncStatus == .stopped)
        #expect(session.isMusicSyncActive == false)

        let startsAfterModeSwitch = harness.audio.startedCaptures.count
        spotifyReady.withLock { $0 = true }
        harness.audio.emitTargetListChanged([spotifyPlaying])
        for _ in 0..<25 { await Task.yield() }
        #expect(session.settings.mode == .effects)
        #expect(session.musicSyncStatus == .stopped)
        #expect(harness.audio.startedCaptures.count == startsAfterModeSwitch)

        // 5. setStaticColor disarms wait cleanly
        await armSpotifyWait()
        session.setStaticColor(.blue)
        #expect(session.settings.mode == .staticColor)
        #expect(session.musicSyncStatus == .stopped)
        #expect(session.isMusicSyncActive == false)

        // 6. sendHardwareEffect disarms wait cleanly
        await armSpotifyWait()
        await session.sendHardwareEffect(type: 2, index: 3)
        #expect(session.settings.mode == .hardware)
        #expect(session.musicSyncStatus == .stopped)
        #expect(session.isMusicSyncActive == false)

        // 7. startScreenSync disarms wait cleanly
        await armSpotifyWait()
        await session.startScreenSync()
        #expect(session.settings.mode == .screen)
        #expect(session.isScreenCaptureRunning == true)
        #expect(session.musicSyncStatus == .stopped)
        #expect(session.isMusicSyncActive == false)
        await session.stopScreenSync()
    }

    @Test("Generation guards cancel stale in-flight auto-attach completions on Stop, target hot-swap, and mode switch without leaking taps or confirming permission")
    func staleAsyncAutoAttachRaceCancellation() async throws {
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        let appleMusic = AudioTarget.application(bundleIdentifier: "com.apple.Music", displayName: "Apple Music")
        let spotifyPlaying = AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: true)

        // Race A: User clicks Stop while auto-attach startCapture is still awaiting
        let harnessA = TestHarness()
        let readyA = OSAllocatedUnfairLock(initialState: false)
        harnessA.audio.setStartResultHandler { _, target in
            target == spotify && readyA.withLock { $0 } ? .attached : .waitingForTarget
        }
        let sessionA = harnessA.makeSession()
        sessionA.setMusicSource(.pc)
        await sessionA.selectAudioTarget(spotify)
        await sessionA.startMusicSync(userInitiated: true)
        #expect(sessionA.musicSyncStatus == .waitingForTarget(.pc, spotify))

        readyA.withLock { $0 = true }
        harnessA.audio.setHoldStartCapture { _, target in target == spotify }
        harnessA.audio.emitTargetListChanged([spotifyPlaying])
        await Self.settle { harnessA.audio.inFlightStartCaptureCount == 1 }

        // User stops while Spotify startCapture is suspended
        await sessionA.stopMusicSync()
        #expect(sessionA.musicSyncStatus == .stopped)

        // Release stale Spotify startCapture (returns .attached)
        let stopsBeforeReleaseA = harnessA.audio.stopCount
        harnessA.audio.setHoldStartCapture(nil)
        harnessA.audio.releaseAllHeldStartCaptures()
        await Self.settle { harnessA.audio.inFlightStartCaptureCount == 0 && harnessA.audio.stopCount > stopsBeforeReleaseA }
        for _ in 0..<20 { await Task.yield() }

        #expect(sessionA.musicSyncStatus == .stopped)
        #expect(sessionA.isMusicCaptureRunning == false)
        #expect(sessionA.isMusicSyncActive == false)
        #expect(sessionA.settings.hasConfirmedSystemAudioPermission == false)
        #expect(harnessA.audio.activeTarget == nil)

        // Race B: User hot-swaps to offline Apple Music while Spotify auto-attach is awaiting
        let harnessB = TestHarness()
        let readyB = OSAllocatedUnfairLock(initialState: false)
        harnessB.audio.setStartResultHandler { _, target in
            if target == spotify {
                return readyB.withLock { $0 } ? .attached : .waitingForTarget
            }
            return .waitingForTarget
        }
        let sessionB = harnessB.makeSession()
        sessionB.setMusicSource(.pc)
        await sessionB.selectAudioTarget(spotify)
        await sessionB.startMusicSync(userInitiated: true)
        #expect(sessionB.musicSyncStatus == .waitingForTarget(.pc, spotify))

        readyB.withLock { $0 = true }
        harnessB.audio.setHoldStartCapture { _, target in target == spotify }
        harnessB.audio.emitTargetListChanged([spotifyPlaying])
        await Self.settle { harnessB.audio.inFlightStartCaptureCount == 1 }

        // User switches target to offline Apple Music (resolves immediately to waitingForTarget)
        await sessionB.selectAudioTarget(appleMusic)
        #expect(sessionB.musicSyncStatus == .waitingForTarget(.pc, appleMusic))

        // Release stale Spotify attach -> must NOT clobber Apple Music wait or confirm permission, and must clean up leaked Spotify tap
        let stopsBeforeReleaseB = harnessB.audio.stopCount
        harnessB.audio.setHoldStartCapture(nil)
        harnessB.audio.releaseAllHeldStartCaptures()
        await Self.settle { harnessB.audio.inFlightStartCaptureCount == 0 && harnessB.audio.stopCount > stopsBeforeReleaseB }
        for _ in 0..<20 { await Task.yield() }

        #expect(sessionB.musicSyncStatus == .waitingForTarget(.pc, appleMusic))
        #expect(sessionB.isMusicCaptureRunning == false)
        #expect(sessionB.settings.hasConfirmedSystemAudioPermission == false)
        #expect(harnessB.audio.activeTarget == nil)

        // Race C: User switches mode to Static Color while Spotify auto-attach is awaiting
        let harnessC = TestHarness()
        let readyC = OSAllocatedUnfairLock(initialState: false)
        harnessC.audio.setStartResultHandler { _, target in
            target == spotify && readyC.withLock { $0 } ? .attached : .waitingForTarget
        }
        let sessionC = harnessC.makeSession()
        sessionC.setMusicSource(.pc)
        await sessionC.selectAudioTarget(spotify)
        await sessionC.startMusicSync(userInitiated: true)
        #expect(sessionC.musicSyncStatus == .waitingForTarget(.pc, spotify))

        readyC.withLock { $0 = true }
        harnessC.audio.setHoldStartCapture { _, target in target == spotify }
        harnessC.audio.emitTargetListChanged([spotifyPlaying])
        await Self.settle { harnessC.audio.inFlightStartCaptureCount == 1 }

        sessionC.setMode(.staticColor)
        #expect(sessionC.musicSyncStatus == .stopped)

        let stopsBeforeReleaseC = harnessC.audio.stopCount
        harnessC.audio.setHoldStartCapture(nil)
        harnessC.audio.releaseAllHeldStartCaptures()
        await Self.settle { harnessC.audio.inFlightStartCaptureCount == 0 && harnessC.audio.stopCount > stopsBeforeReleaseC }
        for _ in 0..<20 { await Task.yield() }

        #expect(sessionC.settings.mode == .staticColor)
        #expect(sessionC.musicSyncStatus == .stopped)
        #expect(sessionC.isMusicCaptureRunning == false)
        #expect(sessionC.settings.hasConfirmedSystemAudioPermission == false)
        #expect(harnessC.audio.activeTarget == nil)
    }

    @Test("Stale async attach completion never queues stopCapture behind a newer in-flight or active live tap")
    func staleAsyncAttachDoesNotTearDownNewerLiveTap() async throws {
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        let chrome = AudioTarget.application(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")
        let spotifyPlaying = AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: true)

        // Scenario A: Gen N (Spotify) finishes startCapture while Gen N+1 (Chrome hot-swap) is still in-flight in startCapture
        let harnessA = TestHarness()
        let readyA = OSAllocatedUnfairLock(initialState: false)
        harnessA.audio.setStartResultHandler { _, target in
            if target == spotify {
                return readyA.withLock { $0 } ? .attached : .waitingForTarget
            }
            return .attached
        }
        let sessionA = harnessA.makeSession()
        sessionA.setMusicSource(.pc)
        await sessionA.selectAudioTarget(spotify)
        await sessionA.startMusicSync(userInitiated: true)
        #expect(sessionA.musicSyncStatus == .waitingForTarget(.pc, spotify))

        // Hold both Spotify (gen N) and Chrome (gen N+1) inside startCapture
        readyA.withLock { $0 = true }
        harnessA.audio.setHoldStartCapture { _, target in target == spotify || target == chrome }
        harnessA.audio.emitTargetListChanged([spotifyPlaying])
        await Self.settle { harnessA.audio.heldStartCaptureCount == 1 }

        let swapTaskA = Task { await sessionA.selectAudioTarget(chrome) }
        await Self.settle { harnessA.audio.heldStartCaptureCount == 2 }
        let stopsWhileGen2InFlight = harnessA.audio.stopCount

        // Release gen N (Spotify) FIRST while gen N+1 (Chrome) is still awaiting startCapture (isMusicCaptureRunning == false)
        harnessA.audio.releaseNextHeldStartCapture()
        await Self.settle { harnessA.audio.inFlightStartCaptureCount == 1 }
        for _ in 0..<20 { await Task.yield() }

        // Stale gen N MUST NOT queue stopCapture() while gen N+1 desires capture
        #expect(harnessA.audio.stopCount == stopsWhileGen2InFlight)

        // Now release gen N+1 (Chrome) -> completes cleanly with Chrome tap intact
        harnessA.audio.setHoldStartCapture(nil)
        harnessA.audio.releaseNextHeldStartCapture()
        await swapTaskA.value

        #expect(harnessA.audio.stopCount == stopsWhileGen2InFlight)
        #expect(sessionA.isMusicCaptureRunning == true)
        #expect(sessionA.musicSyncStatus == .listening(.pc, chrome))
        #expect(harnessA.audio.activeTarget == chrome)

        // Scenario B: Gen N (Spotify) resumes post-attach while Gen N+1 (.pcdevice Chrome) already attached
        // and is awaiting RB 0x85 write (so isMusicCaptureRunning is still false while Chrome tap is live!)
        let harnessB = TestHarness(devices: [Self.sampleSerialDevice])
        let readyB = OSAllocatedUnfairLock(initialState: false)
        harnessB.audio.setStartResultHandler { _, target in
            if target == spotify {
                return readyB.withLock { $0 } ? .attached : .waitingForTarget
            }
            return .attached
        }
        let sessionB = harnessB.makeSession()
        try await sessionB.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        sessionB.setMusicSource(.pcdevice)
        await sessionB.selectAudioTarget(spotify)
        await sessionB.startMusicSync(userInitiated: true)
        #expect(sessionB.musicSyncStatus == .waitingForTarget(.pcdevice, spotify))

        // Gen N attaches Spotify and pauses before returning .attached to @MainActor
        readyB.withLock { $0 = true }
        harnessB.audio.setHoldStartCaptureAfterAttach { _, target in target == spotify }
        harnessB.audio.emitTargetListChanged([spotifyPlaying])
        await Self.settle { harnessB.audio.heldPostAttachStartCaptureCount == 1 }

        // Gen N+1 hot-swaps to Chrome (attaches Chrome immediately), then holds on 0x85 USB write
        harnessB.transport.setHoldWrites(true)
        let swapTaskB = Task { await sessionB.selectAudioTarget(chrome) }
        await Self.settle { harnessB.transport.inFlightWriteCount == 1 }
        #expect(harnessB.audio.activeTarget == chrome)
        #expect(sessionB.isMusicCaptureRunning == false)
        let stopsBeforeStaleB = harnessB.audio.stopCount

        // Stale gen N delivers .attached now -> MUST NOT call stopCapture() or tear down Chrome's live tap
        harnessB.audio.setHoldStartCaptureAfterAttach(nil)
        harnessB.audio.releaseAllHeldPostAttachStartCaptures()
        await Self.settle { harnessB.audio.inFlightStartCaptureCount == 0 }
        for _ in 0..<20 { await Task.yield() }

        #expect(harnessB.audio.stopCount == stopsBeforeStaleB)
        #expect(harnessB.audio.activeTarget == chrome)

        harnessB.transport.setHoldWrites(false)
        harnessB.transport.releaseAllHeldWrites()
        await swapTaskB.value

        #expect(sessionB.isMusicCaptureRunning == true)
        #expect(sessionB.musicSyncStatus == .listening(.pcdevice, chrome))
        #expect(harnessB.audio.activeTarget == chrome)

        // Scenario C: Gen N (.pcdevice Spotify) is suspended inside RB 0x85 write while Gen N+1 starts Chrome
        let harnessC = TestHarness(devices: [Self.sampleSerialDevice])
        let sessionC = harnessC.makeSession()
        try await sessionC.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        sessionC.setMusicSource(.pcdevice)
        await sessionC.selectAudioTarget(spotify)

        harnessC.transport.setHoldWrites(true)
        let startTaskC = Task { await sessionC.startMusicSync(userInitiated: true) }
        await Self.settle { harnessC.transport.inFlightWriteCount == 1 }

        // Gen N+1 starts Chrome while Gen N is still suspended in sendControllerMusicEffect
        harnessC.audio.setHoldStartCapture { _, target in target == chrome }
        await sessionC.selectAudioTarget(chrome)
        let restartTaskC = Task { await sessionC.startMusicSync(userInitiated: true) }
        await Self.settle { harnessC.audio.heldStartCaptureCount == 1 }
        let stopsWhileGen2InFlightC = harnessC.audio.stopCount

        // Release Gen N's held 0x85 write -> hits post-0x85 stale guard -> MUST NOT call stopCapture()
        harnessC.transport.setHoldWrites(false)
        harnessC.transport.releaseAllHeldWrites()
        await startTaskC.value
        for _ in 0..<20 { await Task.yield() }

        #expect(harnessC.audio.stopCount == stopsWhileGen2InFlightC)

        harnessC.audio.setHoldStartCapture(nil)
        harnessC.audio.releaseAllHeldStartCaptures()
        await restartTaskC.value

        #expect(sessionC.isMusicCaptureRunning == true)
        #expect(sessionC.musicSyncStatus == .listening(.pcdevice, chrome))
        #expect(harnessC.audio.activeTarget == chrome)
    }

    @Test("pcdevice preserves master power-off across initial start, auto-attach from wait, and live hot-swap without emitting RB 0x85 until powered on")
    func pcDevicePowerOffPreservedAcrossInitialStartAutoAttachAndHotSwap() async throws {
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        let chrome = AudioTarget.application(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")
        let spotifyPlaying = AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: true)

        // Case A: Armed wait -> user turns master power OFF -> target launches & auto-attaches -> NO 0x85 and NO 0x98 until power ON
        let spotifyReady = OSAllocatedUnfairLock(initialState: false)
        let harnessA = TestHarness(devices: [Self.sampleSerialDevice])
        harnessA.audio.setStartResultHandler { _, target in
            if target == spotify {
                return spotifyReady.withLock { $0 } ? .attached : .waitingForTarget
            }
            return .attached
        }
        let sessionA = harnessA.makeSession()
        try await sessionA.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        sessionA.setMusicSource(.pcdevice)
        await sessionA.setControllerMusicEffectIndex(6)
        await sessionA.selectAudioTarget(spotify)
        await sessionA.startMusicSync(userInitiated: true)
        #expect(sessionA.musicSyncStatus == .waitingForTarget(.pcdevice, spotify))

        sessionA.setPower(false)
        harnessA.transport.clearSent()

        spotifyReady.withLock { $0 = true }
        harnessA.audio.emitTargetListChanged([spotifyPlaying])
        await Self.settle { sessionA.isMusicCaptureRunning }
        for _ in 0..<20 { await Task.yield() }

        #expect(sessionA.settings.power == false)
        #expect(sessionA.settings.mode == .hardware)
        #expect(sessionA.settings.hardwareMusicSyncActive == true)
        #expect(sessionA.musicSyncStatus == .listening(.pcdevice, spotify))
        #expect(!harnessA.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })

        harnessA.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        harnessA.clock.advance(by: 0.1)
        await sessionA.renderTick()
        #expect(!harnessA.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x98 })

        // Powering back on restores RB 0x85 [3, 6] and resumes 0x98 packets
        harnessA.transport.clearSent()
        sessionA.setPower(true)
        await Self.settle {
            harnessA.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 6 }
                && !sessionA.isWriteInFlight
        }
        #expect(harnessA.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 6 })

        harnessA.transport.clearSent()
        harnessA.audio.pushPCM(Self.sineChunk(frequencyHz: 440.0, amplitude: 0.9))
        harnessA.clock.advance(by: 0.1)
        await sessionA.renderTick()
        #expect(harnessA.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x98 && $0[5] == 6 })

        // Case B: Initial pcdevice start while power == false emits NO 0x85 until power ON
        let harnessB = TestHarness(devices: [Self.sampleSerialDevice])
        let sessionB = harnessB.makeSession()
        try await sessionB.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        sessionB.setPower(false)
        sessionB.setMusicSource(.pcdevice)
        await sessionB.setControllerMusicEffectIndex(4)
        harnessB.transport.clearSent()

        await sessionB.startMusicSync(userInitiated: true)
        #expect(sessionB.isMusicCaptureRunning == true)
        #expect(sessionB.settings.power == false)
        #expect(sessionB.settings.mode == .hardware)
        #expect(sessionB.settings.hardwareMusicSyncActive == true)
        #expect(!harnessB.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })

        // Hot-swapping target while power == false still emits NO 0x85
        await sessionB.selectAudioTarget(chrome)
        #expect(sessionB.musicSyncStatus == .listening(.pcdevice, chrome))
        #expect(!harnessB.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })

        // Helper process respawn while power == false still emits NO 0x85
        let startsBeforeRespawn = harnessB.audio.startedCaptures.count
        harnessB.audio.emitTargetProcessChanged("com.google.Chrome")
        await Self.settle { harnessB.audio.startedCaptures.count > startsBeforeRespawn && sessionB.isMusicCaptureRunning }
        #expect(!harnessB.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })

        // Turning power ON now sends RB 0x85 [3, 4]
        sessionB.setPower(true)
        await Self.settle {
            harnessB.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 4 }
        }
        #expect(harnessB.transport.sentSerialFrames.contains { $0.count == 8 && $0[4] == 0x85 && $0[5] == 3 && $0[6] == 4 })
    }

    @Test("pcdevice hot-swap and background helper respawn while in Static, Gradient, Effects, Screen, or manual Hardware never hijack mode or emit RB 0x85")
    func pcDeviceHotSwapAndRespawnRespectNonHardwareModes() async throws {
        let spotify = AudioTarget.application(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        let chrome = AudioTarget.application(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")
        let chromePlaying = AudioTargetApplication(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome", isPlayingAudio: true)

        let chromeReady = OSAllocatedUnfairLock(initialState: true)
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        harness.audio.setAvailableTargets([chromePlaying])
        harness.audio.setStartResultHandler { _, target in
            if target == chrome {
                return chromeReady.withLock { $0 } ? .attached : .waitingForTarget
            }
            return .attached
        }
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setMusicSource(.pcdevice)
        await session.setControllerMusicEffectIndex(5)
        await session.selectAudioTarget(spotify)
        await session.startMusicSync(userInitiated: true)
        #expect(session.settings.mode == .hardware)
        #expect(session.settings.hardwareMusicSyncActive == true)

        // 1. Switch to Static Color -> hot-swap target must NOT hijack mode or emit 0x85
        session.setMode(.staticColor)
        harness.transport.clearSent()
        await session.selectAudioTarget(chrome)
        #expect(session.settings.mode == .staticColor)
        #expect(session.settings.hardwareMusicSyncActive == false)
        #expect(session.isMusicCaptureRunning == true)
        #expect(session.musicSyncStatus == .listening(.pcdevice, chrome))
        #expect(!harness.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })

        // 2. Switch to Effects -> background helper respawn must NOT hijack mode or emit 0x85
        session.setMode(.effects)
        harness.transport.clearSent()
        let startsBeforeRespawn = harness.audio.startedCaptures.count
        harness.audio.emitTargetProcessChanged("com.google.Chrome")
        await Self.settle { harness.audio.startedCaptures.count > startsBeforeRespawn && session.isMusicCaptureRunning }
        #expect(session.settings.mode == .effects)
        #expect(session.settings.hardwareMusicSyncActive == false)
        #expect(session.musicSyncStatus == .listening(.pcdevice, chrome))
        #expect(!harness.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })

        // 3. While in Effects, targeted app quits then relaunches -> stays in Effects without emitting 0x85
        chromeReady.withLock { $0 = false }
        harness.audio.emitTargetProcessChanged("com.google.Chrome")
        await Self.settle { session.musicSyncStatus == .waitingForTarget(.pcdevice, chrome) }
        #expect(session.settings.mode == .effects)
        #expect(session.settings.hardwareMusicSyncActive == false)

        chromeReady.withLock { $0 = true }
        harness.audio.emitTargetListChanged([chromePlaying])
        await Self.settle { session.musicSyncStatus == .listening(.pcdevice, chrome) }
        #expect(session.settings.mode == .effects)
        #expect(session.settings.hardwareMusicSyncActive == false)
        #expect(!harness.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })

        // 4. Switch to Gradient -> hot-swap to All Mac Audio stays in Gradient with NO 0x85
        session.setMode(.gradient)
        harness.transport.clearSent()
        await session.selectAudioTarget(.allSystemAudio)
        #expect(session.settings.mode == .gradient)
        #expect(session.settings.hardwareMusicSyncActive == false)
        #expect(session.musicSyncStatus == .listening(.pcdevice, .allSystemAudio))
        #expect(!harness.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })

        // 5. Switch to manual Hardware effect (type=2, index=3) -> hot-swap to Spotify must NOT emit 0x85 [3, idx]
        await session.sendHardwareEffect(type: 2, index: 3)
        #expect(session.settings.mode == .hardware)
        #expect(session.settings.hardwareMusicSyncActive == false)
        harness.transport.clearSent()
        await session.selectAudioTarget(spotify)
        #expect(session.settings.mode == .hardware)
        #expect(session.settings.hardwareMusicSyncActive == false)
        #expect(session.musicSyncStatus == .listening(.pcdevice, spotify))
        #expect(!harness.transport.sentSerialFrames.contains { $0.count >= 5 && $0[4] == 0x85 })
    }
}
