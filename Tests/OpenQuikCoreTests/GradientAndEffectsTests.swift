import Foundation
import Testing
@testable import OpenQuikCore

@Suite("Gradient & 17 Software Effects Seam")
@MainActor
struct GradientAndEffectsTests {
    static let sampleSerialDevice = USBDeviceDescriptor(
        id: "serial:/dev/cu.usbmodem1",
        name: "Robobloq Serial",
        transportKind: .serial,
        serialPath: "/dev/cu.usbmodem1"
    )

    // MARK: - Slice 1: Gradient 2-color & 3-color static mirrored blending + auto-mode switch

    @Test("2-color static gradient blends smoothly with seamless mirrored wrap and encodes exact wire frame")
    func gradientTwoColorStaticMirrored() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(4)
        session.setTransport(.sc)
        session.setMode(.staticColor)

        session.setGradientColor1(LEDColor(r: 255, g: 0, b: 0))
        #expect(session.settings.mode == .gradient)

        session.setMode(.staticColor)
        session.setGradientColor2(LEDColor(r: 0, g: 0, b: 255))
        #expect(session.settings.mode == .gradient)

        session.setMode(.staticColor)
        session.setGradientThirdColorEnabled(false)
        #expect(session.settings.mode == .gradient)

        session.setMode(.staticColor)
        session.setGradientFlowEnabled(false)
        #expect(session.settings.mode == .gradient)

        await session.renderTick()

        // Worked example for N = 4, static (sh = 0), 2 colors [Red, Blue]:
        // i=0: rawX=0.00 -> mirror x=0.0 -> Red (255, 0, 0)
        // i=1: rawX=0.25 -> mirror x=0.5 -> Mid (128, 0, 128)
        // i=2: rawX=0.50 -> mirror x=1.0 -> Blue (0, 0, 255)
        // i=3: rawX=0.75 -> mirror x=0.5 -> Mid (128, 0, 128)
        let expectedColors = [
            LEDColor(r: 255, g: 0, b: 0),
            LEDColor(r: 128, g: 0, b: 128),
            LEDColor(r: 0, g: 0, b: 255),
            LEDColor(r: 128, g: 0, b: 128)
        ]
        #expect(session.previewColors == expectedColors)

        // Verify SC wire groups encode the 4 distinct LED runs cleanly
        let frame = try #require(harness.transport.sentSerialFrames.last)
        let expectedGroups: [UInt8] = [
            1, 255, 0, 0, 1,
            2, 128, 0, 128, 2,
            3, 0, 0, 255, 3,
            4, 128, 0, 128, 4
        ]
        #expect(Array(frame[6..<(frame.count - 1)]) == expectedGroups)
        let sum = frame.dropLast().reduce(UInt32(0)) { $0 &+ UInt32($1) }
        #expect(frame.last == UInt8(sum & 0xFF))
    }

    @Test("3-color static gradient blends across all 3 stops with mirrored symmetry and auto-switches mode")
    func gradientThreeColorStaticMirrored() async {
        let harness = TestHarness()
        let session = harness.makeSession()
        session.setLEDCount(8)
        session.setGradientColor1(.red)
        session.setGradientColor2(.green)
        session.setMode(.staticColor)
        session.setGradientColor3(.blue)
        #expect(session.settings.mode == .gradient)

        session.setGradientThirdColorEnabled(true)
        session.setGradientFlowEnabled(false)

        await session.renderTick()

        // Worked example for N = 8, 3 colors [Red, Green, Blue]:
        // i=0: raw=0.000 -> x=0.00 -> p=0.0 -> (255, 0, 0)
        // i=1: raw=0.125 -> x=0.25 -> p=0.5 -> (128, 128, 0)
        // i=2: raw=0.250 -> x=0.50 -> p=1.0 -> (0, 255, 0)
        // i=3: raw=0.375 -> x=0.75 -> p=1.5 -> (0, 128, 128)
        // i=4: raw=0.500 -> x=1.00 -> p=2.0 -> (0, 0, 255)
        // i=5: raw=0.625 -> x=0.75 -> p=1.5 -> (0, 128, 128)
        // i=6: raw=0.750 -> x=0.50 -> p=1.0 -> (0, 255, 0)
        // i=7: raw=0.875 -> x=0.25 -> p=0.5 -> (128, 128, 0)
        let expectedColors = [
            LEDColor(r: 255, g: 0, b: 0),
            LEDColor(r: 128, g: 128, b: 0),
            LEDColor(r: 0, g: 255, b: 0),
            LEDColor(r: 0, g: 128, b: 128),
            LEDColor(r: 0, g: 0, b: 255),
            LEDColor(r: 0, g: 128, b: 128),
            LEDColor(r: 0, g: 255, b: 0),
            LEDColor(r: 128, g: 128, b: 0)
        ]
        #expect(session.previewColors == expectedColors)
    }

    // MARK: - Slice 2: Gradient Flow animation, (speed/50)^1.4 curve, and FPS stability

    private func advanceAndRender(
        session: OpenQuikSession,
        clock: FakeClock,
        seconds: Double,
        maxStep: Double = 0.125
    ) async {
        var remaining = seconds
        while remaining > 1e-9 {
            let step = min(maxStep, remaining)
            clock.advance(by: step)
            await session.renderTick()
            remaining -= step
        }
    }

    @Test("Gradient Flow animates seamlessly when enabled and stays stationary when disabled")
    func gradientFlowAnimationAndStaticHold() async {
        let harness = TestHarness()
        let session = harness.makeSession()
        session.setLEDCount(4)
        session.setSpeed(50)
        session.setGradientColor1(.red)
        session.setGradientColor2(.blue)
        session.setGradientThirdColorEnabled(false)
        session.setGradientFlowEnabled(false)

        await session.renderTick()
        let initial = session.previewColors
        await advanceAndRender(session: session, clock: harness.clock, seconds: 3.125)
        #expect(session.previewColors == initial)

        // Enable Flow from fresh session at t = 0
        let flowHarness = TestHarness()
        let flowSession = flowHarness.makeSession()
        flowSession.setLEDCount(4)
        flowSession.setSpeed(50)
        flowSession.setGradientColor1(.red)
        flowSession.setGradientColor2(.blue)
        flowSession.setGradientThirdColorEnabled(false)
        flowSession.setGradientFlowEnabled(true)

        await flowSession.renderTick() // t = 0.0
        #expect(flowSession.previewColors == [
            LEDColor(r: 255, g: 0, b: 0),
            LEDColor(r: 128, g: 0, b: 128),
            LEDColor(r: 0, g: 0, b: 255),
            LEDColor(r: 128, g: 0, b: 128)
        ])

        // At t = 3.125s, speed=50 (sp=1.0): shift = 3.125 * 0.08 = 0.25 -> rotates by 1 LED
        await advanceAndRender(session: flowSession, clock: flowHarness.clock, seconds: 3.125)
        #expect(flowSession.previewColors == [
            LEDColor(r: 128, g: 0, b: 128),
            LEDColor(r: 0, g: 0, b: 255),
            LEDColor(r: 128, g: 0, b: 128),
            LEDColor(r: 255, g: 0, b: 0)
        ])

        // At t = 6.25s: shift = 0.50 -> red and blue swap positions seamlessly
        await advanceAndRender(session: flowSession, clock: flowHarness.clock, seconds: 3.125)
        #expect(flowSession.previewColors == [
            LEDColor(r: 0, g: 0, b: 255),
            LEDColor(r: 128, g: 0, b: 128),
            LEDColor(r: 255, g: 0, b: 0),
            LEDColor(r: 128, g: 0, b: 128)
        ])
    }

    @Test("Gradient Flow scales with exact (speed / 50)^1.4 curve and stays timing-stable across FPS changes")
    func gradientFlowSpeedCurveAndFPSStability() async {
        // Independent worked literal: speed = 100 -> sp = 2^1.4 ≈ 2.6390158
        // At t = 1.0s, N = 1, [black, white]:
        // sh = 0.08 * 2.6390158 = 0.2111212657 -> mirrored = 0.42224253 -> * 255 = 107.67 -> 108
        let fastHarness = TestHarness()
        let fastSession = fastHarness.makeSession()
        fastSession.setLEDCount(1)
        fastSession.setSpeed(100)
        fastSession.setGradientColor1(.black)
        fastSession.setGradientColor2(.white)
        fastSession.setGradientThirdColorEnabled(false)
        fastSession.setGradientFlowEnabled(true)

        await fastSession.renderTick()
        await advanceAndRender(session: fastSession, clock: fastHarness.clock, seconds: 1.0)
        #expect(fastSession.previewColors == [LEDColor(r: 108, g: 108, b: 108)])

        // Compare 15 FPS vs 60 FPS after 1.0s of elapsed time on a 20-LED strip
        let fps15Harness = TestHarness()
        let fps15Session = fps15Harness.makeSession()
        fps15Session.setLEDCount(20)
        fps15Session.setSpeed(75)
        fps15Session.setGradientColor1(LEDColor(hex: "#ff0080")!)
        fps15Session.setGradientColor2(LEDColor(hex: "#00c8ff")!)
        fps15Session.setGradientFlowEnabled(true)
        await fps15Session.renderTick()
        for _ in 0..<15 {
            fps15Harness.clock.advance(by: 1.0 / 15.0)
            await fps15Session.renderTick()
        }

        let fps60Harness = TestHarness()
        let fps60Session = fps60Harness.makeSession()
        fps60Session.setLEDCount(20)
        fps60Session.setSpeed(75)
        fps60Session.setGradientColor1(LEDColor(hex: "#ff0080")!)
        fps60Session.setGradientColor2(LEDColor(hex: "#00c8ff")!)
        fps60Session.setGradientFlowEnabled(true)
        await fps60Session.renderTick()
        for _ in 0..<60 {
            fps60Harness.clock.advance(by: 1.0 / 60.0)
            await fps60Session.renderTick()
        }

        #expect(fps15Session.previewColors == fps60Session.previewColors)
    }

    // MARK: - Slice 3: Effects mutators + Rainbow wave, Rainbow cycle, Breathing, Color fade, Color wipe

    @Test("Selecting an effect or editing Effect Color 1 / Color 2 switches to Effects mode and updates live")
    func effectsAutoModeSwitchAndLiveColorUpdate() async {
        let harness = TestHarness()
        let session = harness.makeSession()
        session.setLEDCount(3)
        session.setSpeed(50)

        session.setMode(.staticColor)
        session.selectEffect(.breathing)
        #expect(session.settings.mode == .effects)
        #expect(session.settings.effect == .breathing)

        session.setMode(.gradient)
        session.setEffectColor1(LEDColor(r: 200, g: 100, b: 0))
        #expect(session.settings.mode == .effects)
        #expect(session.settings.eff1 == LEDColor(r: 200, g: 100, b: 0))

        session.setMode(.staticColor)
        session.setEffectColor2(LEDColor(r: 50, g: 150, b: 250))
        #expect(session.settings.mode == .effects)
        #expect(session.settings.eff2 == LEDColor(r: 50, g: 150, b: 250))

        // Render breathing at t = 0 (k = 0 -> 0.03 * eff1 = (6, 3, 0)), then advance to peak (t = pi / 1.6)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor(r: 6, g: 3, b: 0), count: 3))

        await advanceAndRender(session: session, clock: harness.clock, seconds: Double.pi / 1.6, maxStep: 0.2)
        #expect(session.previewColors == Array(repeating: LEDColor(r: 200, g: 100, b: 0), count: 3))

        // Live edit of eff1 updates immediately on next tick
        session.setEffectColor1(LEDColor(r: 0, g: 200, b: 100))
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor(r: 0, g: 200, b: 100), count: 3))
    }

    @Test("Rainbow wave and Rainbow cycle match exact HSV wheel colors and time progression")
    func rainbowWaveAndRainbowCycle() async {
        // Rainbow wave: N = 6, t = 0 -> R, Y, G, C, B, M; at t = 5/6s (shift -1/6) -> M, R, Y, G, C, B
        let waveHarness = TestHarness()
        let waveSession = waveHarness.makeSession()
        waveSession.setLEDCount(6)
        waveSession.setSpeed(50)
        waveSession.selectEffect(.rainbowWave)

        await waveSession.renderTick()
        #expect(waveSession.previewColors == [
            LEDColor(r: 255, g: 0, b: 0),
            LEDColor(r: 255, g: 255, b: 0),
            LEDColor(r: 0, g: 255, b: 0),
            LEDColor(r: 0, g: 255, b: 255),
            LEDColor(r: 0, g: 0, b: 255),
            LEDColor(r: 255, g: 0, b: 255)
        ])

        await advanceAndRender(session: waveSession, clock: waveHarness.clock, seconds: 5.0 / 6.0, maxStep: 1.0 / 6.0)
        #expect(waveSession.previewColors == [
            LEDColor(r: 255, g: 0, b: 255),
            LEDColor(r: 255, g: 0, b: 0),
            LEDColor(r: 255, g: 255, b: 0),
            LEDColor(r: 0, g: 255, b: 0),
            LEDColor(r: 0, g: 255, b: 255),
            LEDColor(r: 0, g: 0, b: 255)
        ])

        // Rainbow cycle: uniform HSV wheel across strip
        let cycleHarness = TestHarness()
        let cycleSession = cycleHarness.makeSession()
        cycleSession.setLEDCount(4)
        cycleSession.setSpeed(50)
        cycleSession.selectEffect(.rainbowCycle)

        await cycleSession.renderTick()
        #expect(cycleSession.previewColors == Array(repeating: LEDColor(r: 255, g: 0, b: 0), count: 4))

        // At t = 12.5 / 3 s, h = 1/3 -> green
        await advanceAndRender(session: cycleSession, clock: cycleHarness.clock, seconds: 12.5 / 3.0, maxStep: 1.0 / 6.0)
        #expect(cycleSession.previewColors == Array(repeating: LEDColor(r: 0, g: 255, b: 0), count: 4))
    }

    @Test("Color fade cycles smoothly through [c1, c2, R, G, B] and Color wipe sweeps c1 then c2")
    func colorFadeAndColorWipe() async {
        let fadeHarness = TestHarness()
        let fadeSession = fadeHarness.makeSession()
        fadeSession.setLEDCount(2)
        fadeSession.setSpeed(50)
        fadeSession.setEffectColor1(LEDColor(r: 10, g: 20, b: 30))
        fadeSession.setEffectColor2(LEDColor(r: 100, g: 150, b: 200))
        fadeSession.selectEffect(.colorFade)

        await fadeSession.renderTick() // t = 0 -> c1
        #expect(fadeSession.previewColors == [LEDColor(r: 10, g: 20, b: 30), LEDColor(r: 10, g: 20, b: 30)])

        await advanceAndRender(session: fadeSession, clock: fadeHarness.clock, seconds: 2.0) // x = 0.5 -> midpoint
        #expect(fadeSession.previewColors == [LEDColor(r: 55, g: 85, b: 115), LEDColor(r: 55, g: 85, b: 115)])

        await advanceAndRender(session: fadeSession, clock: fadeHarness.clock, seconds: 2.0) // t = 4s -> c2
        #expect(fadeSession.previewColors == [LEDColor(r: 100, g: 150, b: 200), LEDColor(r: 100, g: 150, b: 200)])

        await advanceAndRender(session: fadeSession, clock: fadeHarness.clock, seconds: 4.0) // t = 8s -> red
        #expect(fadeSession.previewColors == [.red, .red])

        await advanceAndRender(session: fadeSession, clock: fadeHarness.clock, seconds: 4.0) // t = 12s -> green
        #expect(fadeSession.previewColors == [.green, .green])

        await advanceAndRender(session: fadeSession, clock: fadeHarness.clock, seconds: 4.0) // t = 16s -> blue
        #expect(fadeSession.previewColors == [.blue, .blue])

        // Color wipe: N = 4, speed = 50 -> 25 LEDs/s
        let wipeHarness = TestHarness()
        let wipeSession = wipeHarness.makeSession()
        wipeSession.setLEDCount(4)
        wipeSession.setSpeed(50)
        wipeSession.setEffectColor1(.red)
        wipeSession.setEffectColor2(.blue)
        wipeSession.selectEffect(.wipe)

        await wipeSession.renderTick() // p = 0 -> all blue
        #expect(wipeSession.previewColors == [.blue, .blue, .blue, .blue])

        await advanceAndRender(session: wipeSession, clock: wipeHarness.clock, seconds: 0.08, maxStep: 0.08) // p = 2
        #expect(wipeSession.previewColors == [.red, .red, .blue, .blue])

        await advanceAndRender(session: wipeSession, clock: wipeHarness.clock, seconds: 0.16, maxStep: 0.08) // p = 6
        #expect(wipeSession.previewColors == [.blue, .blue, .red, .red])
    }

    // MARK: - Slice 4: Comet, Dual comet, Theater chase, Scanner, Police, Aurora, Ocean

    @Test("Comet and Dual comet render decaying quadratic tails and advance smoothly")
    func cometAndDualComet() async {
        // Comet: N = 10, tail = 4, eff1 = (0, 200, 255), eff2 = (100, 0, 0)
        let cometHarness = TestHarness()
        let cometSession = cometHarness.makeSession()
        cometSession.setLEDCount(10)
        cometSession.setSpeed(50)
        cometSession.setEffectColor1(LEDColor(r: 0, g: 200, b: 255))
        cometSession.setEffectColor2(LEDColor(r: 100, g: 0, b: 0))
        cometSession.selectEffect(.comet)

        await cometSession.renderTick() // head = 0
        #expect(cometSession.previewColors[0] == LEDColor(r: 0, g: 200, b: 255))
        #expect(cometSession.previewColors[9] == LEDColor(r: 2, g: 113, b: 143))
        #expect(cometSession.previewColors[8] == LEDColor(r: 3, g: 50, b: 64))
        #expect(cometSession.previewColors[5] == LEDColor(r: 4, g: 0, b: 0))

        // Advance to head = 5.0 (t = 5 / 22 s)
        await advanceAndRender(session: cometSession, clock: cometHarness.clock, seconds: 5.0 / 22.0, maxStep: 0.25)
        #expect(cometSession.previewColors[5] == LEDColor(r: 0, g: 200, b: 255))

        // Dual comet: N = 12, eff1 = red, eff2 = blue
        let dualHarness = TestHarness()
        let dualSession = dualHarness.makeSession()
        dualSession.setLEDCount(12)
        dualSession.setSpeed(50)
        dualSession.setEffectColor1(.red)
        dualSession.setEffectColor2(.blue)
        dualSession.selectEffect(.dualComet)

        await dualSession.renderTick() // h1 = 0, h2 = 0 -> combined magenta at index 0
        #expect(dualSession.previewColors[0] == LEDColor(r: 255, g: 0, b: 255))
        #expect(dualSession.previewColors[11] == LEDColor(r: 143, g: 0, b: 0))
        #expect(dualSession.previewColors[1] == LEDColor(r: 0, g: 0, b: 143))

        // Advance t = 1/6s -> h1 = 3.0 (red), h2 = 9.0 (blue)
        await advanceAndRender(session: dualSession, clock: dualHarness.clock, seconds: 1.0 / 6.0, maxStep: 0.2)
        #expect(dualSession.previewColors[3] == .red)
        #expect(dualSession.previewColors[9] == .blue)
    }

    @Test("Theater chase, Scanner, and Police strobe produce exact deterministic patterns")
    func chaseScannerAndPolice() async {
        // Theater chase
        let chaseHarness = TestHarness()
        let chaseSession = chaseHarness.makeSession()
        chaseSession.setLEDCount(6)
        chaseSession.setSpeed(50)
        let yellow = LEDColor(r: 255, g: 255, b: 0)
        let dimBlue = LEDColor(r: 0, g: 0, b: 8)
        chaseSession.setEffectColor1(yellow)
        chaseSession.setEffectColor2(LEDColor(r: 0, g: 0, b: 100))
        chaseSession.selectEffect(.chase)

        await chaseSession.renderTick() // o = 0
        #expect(chaseSession.previewColors == [yellow, dimBlue, dimBlue, yellow, dimBlue, dimBlue])

        await advanceAndRender(session: chaseSession, clock: chaseHarness.clock, seconds: 0.125) // o = 1
        #expect(chaseSession.previewColors == [dimBlue, dimBlue, yellow, dimBlue, dimBlue, yellow])

        // Scanner: N = 11, t = 0 -> centered at LED 5
        let scanHarness = TestHarness()
        let scanSession = scanHarness.makeSession()
        scanSession.setLEDCount(11)
        scanSession.setSpeed(50)
        scanSession.setEffectColor1(.red)
        scanSession.selectEffect(.scanner)

        await scanSession.renderTick()
        #expect(scanSession.previewColors[5] == .red)
        #expect(scanSession.previewColors[4] == scanSession.previewColors[6])
        #expect(scanSession.previewColors[0] == .black)
        #expect(scanSession.previewColors[10] == .black)

        // Advance t = pi / 3 -> sin(pi / 2) = 1 -> right edge LED 10
        await advanceAndRender(session: scanSession, clock: scanHarness.clock, seconds: Double.pi / 3.0, maxStep: 0.2)
        #expect(scanSession.previewColors[10] == .red)
        #expect(scanSession.previewColors[0] == .black)

        // Police: N = 6
        let policeHarness = TestHarness()
        let policeSession = policeHarness.makeSession()
        policeSession.setLEDCount(6)
        policeSession.setSpeed(50)
        policeSession.selectEffect(.police)

        let policeBlue = LEDColor(r: 0, g: 40, b: 255)
        await policeSession.renderTick() // ph = 0 -> left half red strobe on
        #expect(policeSession.previewColors == [.red, .red, .red, .black, .black, .black])

        await advanceAndRender(session: policeSession, clock: policeHarness.clock, seconds: 0.1, maxStep: 0.1) // strobe off
        #expect(policeSession.previewColors == Array(repeating: LEDColor.black, count: 6))

        await advanceAndRender(session: policeSession, clock: policeHarness.clock, seconds: 0.35, maxStep: 0.175) // t = 0.45, ph = 0.54 -> right half blue
        #expect(policeSession.previewColors == [.black, .black, .black, policeBlue, policeBlue, policeBlue])
    }

    @Test("Aurora and Ocean produce exact initial values, spatial variation, and smooth time progression")
    func auroraAndOcean() async {
        // Aurora: N = 10, eff1 = (0, 255, 100), eff2 = (100, 0, 255)
        let auroraHarness = TestHarness()
        let auroraSession = auroraHarness.makeSession()
        auroraSession.setLEDCount(10)
        auroraSession.setSpeed(50)
        auroraSession.setEffectColor1(LEDColor(r: 0, g: 255, b: 100))
        auroraSession.setEffectColor2(LEDColor(r: 100, g: 0, b: 255))
        auroraSession.selectEffect(.aurora)

        await auroraSession.renderTick()
        let auroraT0 = auroraSession.previewColors
        #expect(auroraT0[0] == LEDColor(r: 31, g: 80, b: 111))
        #expect(Set(auroraT0).count > 1)

        await advanceAndRender(session: auroraSession, clock: auroraHarness.clock, seconds: 1.0)
        #expect(auroraSession.previewColors != auroraT0)

        // Ocean: N = 10 -> r always 0, g in 20...200, b in 90...220
        let oceanHarness = TestHarness()
        let oceanSession = oceanHarness.makeSession()
        oceanSession.setLEDCount(10)
        oceanSession.setSpeed(50)
        oceanSession.selectEffect(.ocean)

        await oceanSession.renderTick()
        let oceanT0 = oceanSession.previewColors
        #expect(oceanT0[0] == LEDColor(r: 0, g: 65, b: 123))
        #expect(Set(oceanT0).count > 1)
        for c in oceanT0 {
            #expect(c.r == 0)
            #expect(c.g >= 20 && c.g <= 200)
            #expect(c.b >= 90 && c.b <= 220)
        }

        await advanceAndRender(session: oceanSession, clock: oceanHarness.clock, seconds: 1.0)
        #expect(oceanSession.previewColors != oceanT0)
        for c in oceanSession.previewColors {
            #expect(c.r == 0)
            #expect(c.g >= 20 && c.g <= 200)
            #expect(c.b >= 90 && c.b <= 220)
        }
    }

    // MARK: - Slice 5: Stateful effects (Stars, Sparkle, Fire, Candle, Ripples), resets, all-17 sweep & mode switching

    @Test("Fire simulates symmetric flame heat and resets cleanly on effect switch or LED count change")
    func fireSymmetryAndStatefulReset() async {
        let harness = TestHarness()
        let session = harness.makeSession()
        session.setLEDCount(20)
        session.setSpeed(60)
        session.selectEffect(.fire)

        // Initial tick (dt = 0) has zero accumulated fire heat -> all black
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 20))

        // Run for 2.0s in 0.05s steps -> heat builds, every frame stays symmetric and in fire palette
        var sawLitFlame = false
        for _ in 0..<40 {
            harness.clock.advance(by: 0.05)
            await session.renderTick()
            let frame = session.previewColors
            #expect(frame.count == 20)
            for i in 0..<20 {
                #expect(frame[i] == frame[19 - i])
                #expect(frame[i].r >= frame[i].g)
                #expect(frame[i].g >= frame[i].b)
                if frame[i] != .black {
                    sawLitFlame = true
                }
            }
        }
        #expect(sawLitFlame)

        // Switching effect away and back (even without an intervening render tick) resets fire state
        session.selectEffect(.rainbowWave)
        session.selectEffect(.fire)
        await session.renderTick() // dt = 0
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 20))

        // Rebuild active heat right before changing LED count -> proves setLEDCount resets live heat cleanly
        for _ in 0..<80 where !session.previewColors.contains(where: { $0 != .black }) {
            harness.clock.advance(by: 0.05)
            await session.renderTick()
        }
        #expect(session.previewColors.contains { $0 != .black })

        session.setLEDCount(25)
        await session.renderTick() // dt = 0
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 25))

        // Rebuild active heat, then change LED count away and back without intervening tick -> still resets cleanly
        for _ in 0..<80 where !session.previewColors.contains(where: { $0 != .black }) {
            harness.clock.advance(by: 0.05)
            await session.renderTick()
        }
        #expect(session.previewColors.contains { $0 != .black })

        session.setLEDCount(12)
        session.setLEDCount(25)
        await session.renderTick() // dt = 0
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 25))
    }

    @Test("Stars, Sparkle, Candle, and Ripples animate smoothly and reset cleanly on effect or LED count change")
    func twinkleSparkleCandleAndRippleWithResets() async {
        // 1. Stars (twinkle)
        let twinkleHarness = TestHarness()
        let twinkleSession = twinkleHarness.makeSession()
        twinkleSession.setLEDCount(30)
        twinkleSession.setSpeed(70)
        twinkleSession.setEffectColor1(LEDColor(r: 100, g: 100, b: 200))
        twinkleSession.selectEffect(.twinkle)

        let twinkleBase = LEDColor(r: 3, g: 3, b: 6)
        await twinkleSession.renderTick()
        #expect(twinkleSession.previewColors == Array(repeating: twinkleBase, count: 30))

        var sawStar = false
        for _ in 0..<40 {
            twinkleHarness.clock.advance(by: 0.05)
            await twinkleSession.renderTick()
            if twinkleSession.previewColors.contains(where: { $0.r > 50 || $0.g > 50 || $0.b > 50 }) {
                sawStar = true
            }
        }
        #expect(sawStar)

        twinkleSession.selectEffect(.ocean)
        twinkleSession.selectEffect(.twinkle)
        await twinkleSession.renderTick() // dt = 0
        #expect(twinkleSession.previewColors == Array(repeating: twinkleBase, count: 30))

        // 2. Sparkle
        let sparkleHarness = TestHarness()
        let sparkleSession = sparkleHarness.makeSession()
        sparkleSession.setLEDCount(30)
        sparkleSession.setSpeed(70)
        sparkleSession.setEffectColor1(LEDColor(r: 0, g: 100, b: 200))
        sparkleSession.selectEffect(.sparkle)

        let sparkleBase = LEDColor(r: 0, g: 35, b: 70)
        await sparkleSession.renderTick()
        #expect(sparkleSession.previewColors == Array(repeating: sparkleBase, count: 30))

        var sawSparkle = false
        for _ in 0..<40 {
            sparkleHarness.clock.advance(by: 0.05)
            await sparkleSession.renderTick()
            if sparkleSession.previewColors.contains(where: { $0.r > 80 }) {
                sawSparkle = true
            }
        }
        #expect(sawSparkle)

        sparkleSession.setLEDCount(18)
        await sparkleSession.renderTick() // dt = 0
        #expect(sparkleSession.previewColors == Array(repeating: sparkleBase, count: 18))

        // 3. Candle
        let candleHarness = TestHarness()
        let candleSession = candleHarness.makeSession()
        candleSession.setLEDCount(8)
        candleSession.setSpeed(50)
        candleSession.selectEffect(.candle)

        // Initial candle state v = 0.8 -> scale([255, 120, 20], 0.8) = (204, 96, 16)
        let candleInitial = LEDColor(r: 204, g: 96, b: 16)
        await candleSession.renderTick()
        #expect(candleSession.previewColors == Array(repeating: candleInitial, count: 8))

        var distinctCandleColors: Set<LEDColor> = [candleInitial]
        for _ in 0..<40 {
            candleHarness.clock.advance(by: 0.1)
            await candleSession.renderTick()
            let frame = candleSession.previewColors
            // Uniform across strip and bounded within warm amber [0.55...1.0]
            #expect(Set(frame).count == 1)
            let c = frame[0]
            #expect(c.r >= 140 && c.r <= 255)
            #expect(c.g >= 66 && c.g <= 120)
            #expect(c.b >= 11 && c.b <= 20)
            distinctCandleColors.insert(c)
        }
        #expect(distinctCandleColors.count > 1)

        candleSession.selectEffect(.aurora)
        candleSession.selectEffect(.candle)
        await candleSession.renderTick() // dt = 0
        #expect(candleSession.previewColors == Array(repeating: candleInitial, count: 8))

        // 4. Ripples
        let rippleHarness = TestHarness()
        let rippleSession = rippleHarness.makeSession()
        rippleSession.setLEDCount(24)
        rippleSession.setSpeed(100)
        rippleSession.setEffectColor2(LEDColor(r: 100, g: 100, b: 100))
        rippleSession.selectEffect(.ripple)

        let rippleBase = LEDColor(r: 3, g: 3, b: 3)
        await rippleSession.renderTick()
        #expect(rippleSession.previewColors == Array(repeating: rippleBase, count: 24))

        var sawRipple = false
        for _ in 0..<80 {
            rippleHarness.clock.advance(by: 0.1)
            await rippleSession.renderTick()
            if rippleSession.previewColors.contains(where: { $0 != rippleBase }) {
                sawRipple = true
            }
        }
        #expect(sawRipple)

        rippleSession.setLEDCount(16)
        await rippleSession.renderTick() // dt = 0
        #expect(rippleSession.previewColors == Array(repeating: rippleBase, count: 16))
    }

    @Test("All 17 OpenDX effects produce valid bounded RGB frames, progress over time, survive N=1, and stream valid SC frames")
    func allSeventeenEffectsProgressionAndWireStreaming() async throws {
        #expect(EffectID.allCases.count == 17)

        for effect in EffectID.allCases {
            let harness = TestHarness(devices: [Self.sampleSerialDevice])
            let session = harness.makeSession()
            try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
            session.setLEDCount(16)
            session.setSpeed(100)
            session.setTransport(.sc)
            session.selectEffect(effect)

            await session.renderTick()
            var seenFrames: Set<[LEDColor]> = [session.previewColors]
            #expect(session.previewColors.count == 16)

            for _ in 0..<80 {
                harness.clock.advance(by: 0.1)
                await session.renderTick()
                #expect(session.previewColors.count == 16)
                seenFrames.insert(session.previewColors)
            }

            #expect(seenFrames.count >= 2, "Expected effect \(effect.rawValue) to progress across ticks")
            #expect(!harness.transport.sentSerialFrames.isEmpty, "Expected SC frames for \(effect.rawValue)")

            if let lastFrame = harness.transport.sentSerialFrames.last {
                #expect(lastFrame.count >= 12)
                #expect(lastFrame[0] == 0x53 && lastFrame[1] == 0x43)
                let sum = lastFrame.dropLast().reduce(UInt32(0)) { $0 &+ UInt32($1) }
                #expect(lastFrame.last == UInt8(sum & 0xFF))
            }

            // Single-LED strip edge case must render cleanly without out-of-bounds errors
            session.setLEDCount(1)
            harness.clock.advance(by: 0.05)
            await session.renderTick()
            #expect(session.previewColors.count == 1)
        }
    }

    @Test("Effects obey OpenDX (speed / 50)^1.4 curve and menu bar mode switching activates Gradient and Effects cleanly")
    func effectSpeedCurveAndMenuBarModeSwitching() async throws {
        // Verify (speed / 50)^1.4 on rainbowCycle: speed=100 at t=1.0s matches speed=50 at t=2^1.4 s
        let fastHarness = TestHarness()
        let fastSession = fastHarness.makeSession()
        fastSession.setLEDCount(4)
        fastSession.setSpeed(100)
        fastSession.selectEffect(.rainbowCycle)
        await fastSession.renderTick()
        await advanceAndRender(session: fastSession, clock: fastHarness.clock, seconds: 1.0, maxStep: 0.1)

        let normalHarness = TestHarness()
        let normalSession = normalHarness.makeSession()
        normalSession.setLEDCount(4)
        normalSession.setSpeed(50)
        normalSession.selectEffect(.rainbowCycle)
        await normalSession.renderTick()
        await advanceAndRender(
            session: normalSession,
            clock: normalHarness.clock,
            seconds: pow(2.0, 1.4),
            maxStep: 0.1
        )
        #expect(fastSession.previewColors == normalSession.previewColors)

        // Menu bar quick-switch: Static -> Gradient -> Effects activates live rendering and invalidates dedup cache
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(4)
        session.setTransport(.sc)
        session.setStaticColor(.white)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.white, count: 4))
        let countAfterStatic = harness.transport.sentSerialFrames.count

        session.setMode(.gradient)
        await session.renderTick()
        #expect(session.settings.mode == .gradient)
        #expect(Set(session.previewColors).count > 1)
        #expect(harness.transport.sentSerialFrames.count == countAfterStatic + 1)

        session.setMode(.effects)
        await session.renderTick()
        #expect(session.settings.mode == .effects)
        #expect(Set(session.previewColors).count > 1)
        #expect(harness.transport.sentSerialFrames.count == countAfterStatic + 2)
    }

    @Test("Gradient and Effects settings persist across restarts via debounced settings store")
    func gradientAndEffectsSettingsPersistenceRoundTrip() async {
        let harness = TestHarness()
        let session1 = harness.makeSession()

        session1.setGradientColor1(LEDColor(hex: "#112233")!)
        session1.setGradientColor2(LEDColor(hex: "#445566")!)
        session1.setGradientColor3(LEDColor(hex: "#778899")!)
        session1.setGradientThirdColorEnabled(true)
        session1.setGradientFlowEnabled(false)
        session1.setEffectColor1(LEDColor(hex: "#aabbcc")!)
        session1.setEffectColor2(LEDColor(hex: "#ddeeff")!)
        session1.selectEffect(.aurora)
        session1.setSpeed(82)

        harness.clock.advance(by: 0.3)
        await Task.yield()

        let session2 = harness.makeSession()
        #expect(session2.settings.mode == .effects)
        #expect(session2.settings.grad1.hexString == "#112233")
        #expect(session2.settings.grad2.hexString == "#445566")
        #expect(session2.settings.grad3.hexString == "#778899")
        #expect(session2.settings.grad3on == true)
        #expect(session2.settings.gradAnim == false)
        #expect(session2.settings.eff1.hexString == "#aabbcc")
        #expect(session2.settings.eff2.hexString == "#ddeeff")
        #expect(session2.settings.effect == .aurora)
        #expect(session2.settings.speed == 82)
    }
}
