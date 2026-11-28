import Foundation
import Testing
@testable import OpenQuikCore

@Suite("Hardware Modes & Settings / Diagnostics Seam")
@MainActor
struct HardwareAndSettingsTests {
    static let sampleSerialDevice = USBDeviceDescriptor(
        id: "serial:/dev/cu.usbmodem-hw",
        name: "Robobloq Serial",
        transportKind: .serial,
        serialPath: "/dev/cu.usbmodem-hw"
    )

    static let sampleHIDDevice = USBDeviceDescriptor(
        id: "hid:0x14300000",
        name: "Robobloq HID",
        transportKind: .hid,
        locationID: 0x14300000
    )

    // Slice 1: Raw setLedEffect (0x85), hardware mode entry, prevMode saving, and software streaming pause
    @Test("sendHardwareEffect encodes exact RB 0x85 frame, clamps 0...255, saves previous mode, and pauses software streaming")
    func sendHardwareEffectEncodes0x85AndPausesStreaming() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(3)
        session.setTransport(.sc)
        session.setStaticColor(LEDColor(r: 0x10, g: 0x20, b: 0x30))

        // First software tick uses seq = 2
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 1)
        #expect(session.settings.mode == .staticColor)

        // Send setLedEffect(type: 2, index: 5) -> seq = 3
        // 52 42 08 03 85 02 05 2B
        // Sum = 82+66+8+3+133+2+5 = 299 = 0x12B -> 0x2B
        await session.sendHardwareEffect(type: 2, index: 5)

        #expect(session.settings.mode == .hardware)
        #expect(session.hardwareState.previousMode == .staticColor)
        #expect(session.hardwareState.effectType == 2)
        #expect(session.hardwareState.effectIndex == 5)
        #expect(harness.transport.sentSerialFrames.count == 2)
        #expect(harness.transport.sentSerialFrames[1] == [0x52, 0x42, 0x08, 0x03, 0x85, 0x02, 0x05, 0x2B])

        // Software renderTick while in .hardware must NOT emit any LED frames even after 2 seconds
        harness.clock.advance(by: 2.0)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 2)

        // Out-of-range type/index clamp to 0...255 -> type=255, index=0, seq=4
        // 52 42 08 04 85 FF 00 24
        // Sum = 82+66+8+4+133+255+0 = 548 = 0x224 -> 0x24
        await session.sendHardwareEffect(type: 300, index: -5)
        #expect(session.hardwareState.effectType == 255)
        #expect(session.hardwareState.effectIndex == 0)
        #expect(session.hardwareState.previousMode == .staticColor) // Must NOT overwrite with .hardware
        #expect(harness.transport.sentSerialFrames.count == 3)
        #expect(harness.transport.sentSerialFrames[2] == [0x52, 0x42, 0x08, 0x04, 0x85, 0xFF, 0x00, 0x24])
    }

    // Slice 2: Prev/Next hardware effect index steppers clamped to 0...255
    @Test("Previous and Next hardware effect steppers clamp index to 0...255, re-send 0x85, and preserve previous mode")
    func hardwareEffectPrevNextSteppers() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setMode(.gradient)

        #expect(session.hardwareState.effectType == 2)
        #expect(session.hardwareState.effectIndex == 0)

        // Next: 0 -> 1, seq = 2 -> 52 42 08 02 85 02 01 26
        await session.nextHardwareEffect()
        #expect(session.settings.mode == .hardware)
        #expect(session.hardwareState.previousMode == .gradient)
        #expect(session.hardwareState.effectIndex == 1)

        // Prev: 1 -> 0, seq = 3 -> 52 42 08 03 85 02 00 26
        await session.previousHardwareEffect()
        #expect(session.hardwareState.effectIndex == 0)

        // Prev at lower bound 0 stays clamped at 0, seq = 4 -> 52 42 08 04 85 02 00 27
        await session.previousHardwareEffect()
        #expect(session.hardwareState.effectIndex == 0)

        // Update type/index without sending, then step Next at upper bound 255 -> seq = 5 -> 52 42 08 05 85 03 FF 28
        session.setHardwareEffectType(3)
        session.setHardwareEffectIndex(255)
        #expect(harness.transport.sentSerialFrames.count == 3)

        await session.nextHardwareEffect()
        #expect(session.hardwareState.effectType == 3)
        #expect(session.hardwareState.effectIndex == 255)
        #expect(session.hardwareState.previousMode == .gradient)

        #expect(harness.transport.sentSerialFrames == [
            [0x52, 0x42, 0x08, 0x02, 0x85, 0x02, 0x01, 0x26],
            [0x52, 0x42, 0x08, 0x03, 0x85, 0x02, 0x00, 0x26],
            [0x52, 0x42, 0x08, 0x04, 0x85, 0x02, 0x00, 0x27],
            [0x52, 0x42, 0x08, 0x05, 0x85, 0x03, 0xFF, 0x28]
        ])
    }

    // Slice 3: Hardware Brightness (0x87), Speed (0x8A), Sound Sensitivity (0x8B), Turn Off (0x97)
    @Test("Hardware tuning and turn-off commands encode exact RB 0x87, 0x8A, 0x8B, and 0x97 wire frames over Serial and HID")
    func hardwareTuningAndTurnOffWireFrames() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setMode(.staticColor)

        // Default hardware state values match OpenDX spec
        #expect(session.hardwareState.brightness == 100)
        #expect(session.hardwareState.speed == 50)
        #expect(session.hardwareState.soundSensitivity == 50)

        // 0x87 Brightness = 75 (0x4B), seq = 2 -> 52 42 07 02 87 4B 6F
        await session.setHardwareBrightness(75)
        #expect(session.hardwareState.brightness == 75)

        // 0x8A Speed = 120 -> clamped 100 (0x64), seq = 3 -> 52 42 07 03 8A 64 8C
        await session.setHardwareSpeed(120)
        #expect(session.hardwareState.speed == 100)

        // 0x8B Sound sensitivity = -10 -> clamped 0 (0x00), seq = 4 -> 52 42 07 04 8B 00 2A
        await session.setHardwareSoundSensitivity(-10)
        #expect(session.hardwareState.soundSensitivity == 0)

        // Mode has not been hijacked by tuning sliders before turnOff
        #expect(session.settings.mode == .staticColor)

        // 0x97 Turn Off -> switches to .hardware saving previousMode, seq = 5 -> 52 42 06 05 97 36
        await session.turnOffHardwareLight()
        #expect(session.settings.mode == .hardware)
        #expect(session.hardwareState.previousMode == .staticColor)

        // Software streaming is paused while in .hardware after turnOff
        await session.renderTick()

        #expect(harness.transport.sentSerialFrames == [
            [0x52, 0x42, 0x07, 0x02, 0x87, 0x4B, 0x6F],
            [0x52, 0x42, 0x07, 0x03, 0x8A, 0x64, 0x8C],
            [0x52, 0x42, 0x07, 0x04, 0x8B, 0x00, 0x2A],
            [0x52, 0x42, 0x06, 0x05, 0x97, 0x36]
        ])

        // Verify HID controller zero-pads 0x97 into a 64-byte output report
        let hidHarness = TestHarness(devices: [Self.sampleHIDDevice])
        let hidSession = hidHarness.makeSession()
        try await hidSession.connect(to: Self.sampleHIDDevice, queryDeviceInfo: false)
        await hidSession.turnOffHardwareLight()

        let expectedHIDTurnOff = [UInt8]([0x52, 0x42, 0x06, 0x02, 0x97, 0x33]) + Array(repeating: UInt8(0), count: 58)
        #expect(hidHarness.transport.sentHIDReports == [expectedHIDTurnOff])
    }

    // Slice 4: "Back to app control" restores previous mode (default .effects) and forces immediate frame resend
    @Test("returnToAppControl exits hardware mode, restores previous software mode or defaults to effects, and forces immediate frame resend")
    func returnToAppControlRestoresModeAndForcesResend() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(3)
        session.setTransport(.sc)
        session.setStaticColor(LEDColor(r: 0xFF, g: 0x00, b: 0x00))

        // Emit initial static red frame (seq = 2)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 1)

        // Enter hardware mode via 0x85 (seq = 3) and then 0x97 (seq = 4)
        await session.sendHardwareEffect(type: 2, index: 3)
        await session.turnOffHardwareLight()
        #expect(session.settings.mode == .hardware)
        #expect(session.hardwareState.previousMode == .staticColor)
        #expect(harness.transport.sentSerialFrames.count == 3)

        // Advance only 0.1s (inside 1s dedup window) and return to app control
        harness.clock.advance(by: 0.1)
        session.returnToAppControl()

        #expect(session.settings.mode == .staticColor)
        #expect(session.hardwareState.previousMode == nil)

        // Next tick must immediately resend static red SC frame (seq = 5):
        // 53 43 00 0C 05 80 01 FF 00 00 03 2A
        // Sum = 83+67+0+12+5+128+1+255+0+0+3 = 554 = 0x22A -> 0x2A
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 4)
        #expect(harness.transport.sentSerialFrames[3] == [0x53, 0x43, 0x00, 0x0C, 0x05, 0x80, 0x01, 0xFF, 0x00, 0x00, 0x03, 0x2A])

        // Calling returnToAppControl when already in a software mode keeps current mode intact
        session.setMode(.gradient)
        session.returnToAppControl()
        #expect(session.settings.mode == .gradient)

        // Persisted .hardware launch with no recorded previousMode falls back to .effects
        let hardwareSettings = AppSettings(mode: .hardware)
        let persistedData = try JSONEncoder().encode(hardwareSettings)
        let persistedHarness = TestHarness(devices: [Self.sampleSerialDevice], initialSettingsData: persistedData)
        let persistedSession = persistedHarness.makeSession()
        #expect(persistedSession.settings.mode == .hardware)
        #expect(persistedSession.hardwareState.previousMode == nil)

        persistedSession.returnToAppControl()
        #expect(persistedSession.settings.mode == .effects)
    }

    // Slice 5: Live global settings mutations (Brightness, Speed, FPS + timer cadence, LED count, Color order, Reverse, SC/RB) & persistence
    @Test("Live global settings clamp ranges, immediately update emitted wire frames and render timer cadence, and persist cleanly")
    func liveGlobalSettingsMutationsAndPersistence() async throws {
        struct SpeedAndIndexRenderer: ModeRenderer {
            mutating func render(context: RenderContext) -> [LEDColor] {
                var out: [LEDColor] = []
                out.reserveCapacity(context.ledCount)
                for i in 0..<context.ledCount {
                    // LED 0 encodes speed, remaining LEDs encode index+1 so reverse & speed & color order are all observable
                    if i == 0 {
                        out.append(LEDColor(r: UInt8(context.settings.clampedSpeed), g: 40, b: 80))
                    } else {
                        out.append(LEDColor(r: 10, g: UInt8(min(255, i * 20)), b: 200))
                    }
                }
                return out
            }
            mutating func reset() {}
        }

        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        session.registerRenderer(SpeedAndIndexRenderer(), for: .effects)
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.startRenderLoop()

        // Default FPS 30 -> 33 ms; clamp boundaries 0 -> 1 (1000 ms), 120 -> 60 (17 ms), 20 -> 50 ms
        #expect(harness.clock.repeatingIntervalsMilliseconds == [33])
        session.setFPS(0)
        #expect(session.settings.fps == 1)
        session.setFPS(120)
        #expect(session.settings.fps == 60)
        session.setFPS(20)
        #expect(session.settings.fps == 20)
        #expect(harness.clock.repeatingIntervalsMilliseconds == [33, 1000, 17, 50])

        // LED count clamping 1...253
        session.setLEDCount(0)
        #expect(session.settings.ledCount == 1)
        session.setLEDCount(300)
        #expect(session.settings.ledCount == 253)
        #expect(session.previewColors.count == 253)
        session.setLEDCount(2)
        #expect(session.settings.ledCount == 2)
        #expect(session.previewColors.count == 2)

        // Speed clamping 1...100 and Brightness clamping 0...100
        session.setSpeed(0)
        #expect(session.settings.speed == 1)
        session.setSpeed(200)
        #expect(session.settings.speed == 100)
        session.setSpeed(80)
        #expect(session.settings.speed == 80)

        session.setBrightness(-10)
        #expect(session.settings.brightness == 0)
        session.setBrightness(150)
        #expect(session.settings.brightness == 100)
        session.setBrightness(50)
        #expect(session.settings.brightness == 50)

        // Mode = .effects, 2 LEDs, speed = 80, brightness = 50%, color order = RGB, reverse = false, transport = SC
        // LED 0 raw = (80, 40, 80) -> 50% = (40, 20, 40)
        // LED 1 raw = (10, 20, 200) -> 50% = (5, 10, 100)
        session.setMode(.effects)
        session.setColorOrder(.rgb)
        session.setReverse(false)
        session.setTransport(.sc)
        await session.renderTick()

        var frame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(frame[0..<2]) == [0x53, 0x43])
        #expect(Array(frame[6..<(frame.count - 1)]) == [
            1, 40, 20, 40, 1,
            2, 5, 10, 100, 2
        ])

        // Mutate speed -> 40, color order -> GBR, reverse -> true, transport -> RB
        // Reversed: wire LED 1 comes from raw LED 1 = (5, 10, 100) -> GBR = (10, 100, 5)
        //           wire LED 2 comes from raw LED 0 = (20, 20, 40) -> GBR = (20, 40, 20)
        session.setSpeed(40)
        session.setColorOrder(.gbr)
        session.setReverse(true)
        session.setTransport(.rb)
        await session.renderTick()

        frame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(frame[0..<2]) == [0x52, 0x42])
        #expect(frame[4] == 0x86)
        #expect(Array(frame[5..<(frame.count - 1)]) == [
            1, 10, 100, 5, 1,
            2, 20, 40, 20, 2
        ])

        // Debounced persistence saves all settings after 300 ms and restores on new session
        harness.clock.advance(by: 0.3)
        let restored = harness.makeSession()
        #expect(restored.settings.brightness == 50)
        #expect(restored.settings.speed == 40)
        #expect(restored.settings.fps == 20)
        #expect(restored.settings.ledCount == 2)
        #expect(restored.settings.order == .gbr)
        #expect(restored.settings.reverse == true)
        #expect(restored.settings.transport == .rb)

        session.stopRenderLoop()
    }

    // Slice 6: Debug log rolling 200-line TX/RX/event stream, manual clear, and clear-on-disable
    @Test("Debug log records TX hex, trimmed RX hex, and events capped at 200 lines, supports clearDebugLog, and clears when disabled")
    func debugLogTXRXEventsRollingCapAndClear() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)

        // Disabled by default -> records nothing
        await session.sendHardwareEffect(type: 2, index: 0)
        harness.transport.emit(.receivedSerialBytes([0xAA, 0xBB]))
        await Task.yield()
        #expect(session.debugLog.isEmpty)

        // Enable debug log
        session.setDebugLogEnabled(true)
        #expect(session.settings.log == true)

        // Hardware TX command (seq = 3, type = 2, index = 1 -> 52 42 08 03 85 02 01 27)
        await session.sendHardwareEffect(type: 2, index: 1)
        #expect(session.debugLog.contains(where: { $0.message == "TX 52 42 08 03 85 02 01 27" }))

        // Serial RX bytes & 64-byte padded HID RX report (trimmed via RB length byte 6)
        harness.transport.emit(.receivedSerialBytes([0x52, 0x42, 0x06, 0x02, 0x82, 0x1E]))
        let paddedHID = [UInt8]([0x52, 0x42, 0x06, 0x03, 0x85, 0x22]) + Array(repeating: UInt8(0), count: 58)
        harness.transport.emit(.receivedHIDInputReport(paddedHID))
        // Yield until MainActor RX logging tasks execute
        for _ in 0..<5 {
            await Task.yield()
        }
        #expect(session.debugLog.contains(where: { $0.message == "RX 52 42 06 02 82 1e" }))
        #expect(session.debugLog.contains(where: { $0.message == "RX 52 42 06 03 85 22" }))

        // Push 210 event lines -> rolling window trims oldest and keeps most recent 200
        for i in 1...210 {
            session.appendDebugLog("Event #\(i)")
        }
        #expect(session.debugLog.count == 200)
        #expect(session.debugLog.first?.message == "Event #11")
        #expect(session.debugLog.last?.message == "Event #210")

        // clearDebugLog empties entries while keeping logging enabled
        session.clearDebugLog()
        #expect(session.debugLog.isEmpty)
        #expect(session.settings.log == true)

        session.appendDebugLog("After manual clear")
        #expect(session.debugLog.map(\.message) == ["After manual clear"])

        // Disabling debug log clears immediately, stops recording, and persists log == false
        session.setDebugLogEnabled(false)
        #expect(session.settings.log == false)
        #expect(session.debugLog.isEmpty)
        session.appendDebugLog("Ignored when off")
        #expect(session.debugLog.isEmpty)

        harness.clock.advance(by: 0.3)
        let restored = harness.makeSession()
        #expect(restored.settings.log == false)
    }

    // Slice 7: Manual "Read device info" (0x82) action surfacing decoded info or status
    @Test("Manual requestDeviceInfo surfaces disconnected status, decodes 0x82 reply and updates settings/preview, and surfaces timeout status")
    func manualRequestDeviceInfoDecodedAndStatus() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        session.setDebugLogEnabled(true)

        // 1. Disconnected -> returns nil and surfaces actionable status without sending bytes
        let disconnectedResult = await session.requestDeviceInfo()
        #expect(disconnectedResult == nil)
        #expect(session.deviceInfo == nil)
        #expect(session.deviceInfoStatus?.localizedCaseInsensitiveContains("connect") == true)
        #expect(harness.transport.sentSerialFrames.isEmpty)
        #expect(session.debugLog.contains(where: { $0.message.localizedCaseInsensitiveContains("not connected") }))

        // 2. Connected with valid 24-byte 0x82 reply
        var reply24 = [UInt8](repeating: 0, count: 24)
        reply24[0] = 0x52
        reply24[1] = 0x42
        reply24[2] = 0x18
        reply24[3] = 0x02 // seq = 2
        reply24[4] = 0x82
        reply24[5] = 0x00; reply24[6] = 0x06; reply24[7] = 0x03 // deviceID 000603
        reply24[8] = 32 // 32"
        reply24[11] = 90 // 90 LEDs
        let uuid: [UInt8] = [0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6, 0x07, 0x08]
        for i in 0..<8 { reply24[12 + i] = uuid[i] }
        reply24[21] = 1; reply24[22] = 8; reply24[23] = 2 // fw 1.8.2

        let immutableReply = reply24
        harness.transport.setOnSendSerial { bytes, transport in
            if bytes.count >= 5 && bytes[4] == 0x82 {
                transport.emit(.receivedSerialBytes(immutableReply))
            }
        }

        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(50)
        session.setTransport(.rb)

        let info = try #require(await session.requestDeviceInfo())
        #expect(harness.transport.sentSerialFrames == [[0x52, 0x42, 0x06, 0x02, 0x82, 0x1E]])
        #expect(session.isReadingDeviceInfo == false)
        #expect(session.deviceInfo == info)
        #expect(info.deviceID == "000603")
        #expect(info.displaySizeInches == 32)
        #expect(info.ledCount == 90)
        #expect(info.uuidHex == "a1b2c3d4e5f60708")
        #expect(info.firmwareVersion == "1.8.2")
        #expect(session.settings.ledCount == 90)
        #expect(session.previewColors.count == 90)
        #expect(session.settings.transport == .sc)
        #expect(session.statusMessage == nil)

        let summary = try #require(session.deviceInfoStatus)
        #expect(summary.contains("000603"))
        #expect(summary.contains("90 LEDs"))
        #expect(summary.contains("32\""))
        #expect(summary.contains("1.8.2"))
        #expect(summary.contains("SC"))
        #expect(session.debugLog.contains(where: { $0.message == "TX 52 42 06 02 82 1e" }))
        #expect(session.debugLog.contains(where: { $0.message == "Device info: id=000603 leds=90 fw=1.8.2" }))

        // 3. Connected but controller does not reply within 300 ms -> surfaces timeout status
        harness.transport.setOnSendSerial(nil)
        let timedOut = await session.requestDeviceInfo()
        #expect(timedOut == nil)
        #expect(session.isReadingDeviceInfo == false)
        #expect(session.deviceInfoStatus?.localizedCaseInsensitiveContains("no response") == true)
        #expect(session.debugLog.contains(where: { $0.message.localizedCaseInsensitiveContains("no reply") }))
    }

    // Slice 8: All 6 color orders and HID 0x85 64-byte zero-padded framing with stored hardware state
    @Test("All 6 color orders permute emitted wire bytes and sendHardwareEffect uses stored type/index over 64-byte HID")
    func allSixColorOrdersAndHIDHardwareEffect() async throws {
        let harness = TestHarness(devices: [Self.sampleHIDDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleHIDDevice, queryDeviceInfo: false)
        session.setLEDCount(1)
        session.setTransport(.sc)
        session.setStaticColor(LEDColor(r: 11, g: 22, b: 33))

        let expectedByOrder: [(ColorOrder, [UInt8])] = [
            (.rgb, [1, 11, 22, 33, 1]),
            (.grb, [1, 22, 11, 33, 1]),
            (.brg, [1, 33, 11, 22, 1]),
            (.rbg, [1, 11, 33, 22, 1]),
            (.gbr, [1, 22, 33, 11, 1]),
            (.bgr, [1, 33, 22, 11, 1])
        ]
        #expect(ColorOrder.allCases.count == 6)

        for (order, expectedGroup) in expectedByOrder {
            harness.transport.clearSent()
            session.setColorOrder(order)
            await session.renderTick()
            let report = try #require(harness.transport.sentHIDReports.last)
            #expect(report.count == 64)
            #expect(Array(report[6..<11]) == expectedGroup)
        }

        // Send stored hardware effect (type=4, index=9) using default nil arguments over HID
        // Previous 6 SC frames used seq 2..7 -> next seq = 8
        // 52 42 08 08 85 04 09 checksum
        // Sum = 82+66+8+8+133+4+9 = 310 = 0x136 -> 0x36
        harness.transport.clearSent()
        session.setHardwareEffectType(4)
        session.setHardwareEffectIndex(9)
        await session.sendHardwareEffect()

        let expectedHIDEffect = [UInt8]([0x52, 0x42, 0x08, 0x08, 0x85, 0x04, 0x09, 0x36])
            + Array(repeating: UInt8(0), count: 56)
        #expect(harness.transport.sentHIDReports == [expectedHIDEffect])
    }

    @Test("Debug log entries use Unix wall-clock timestamps independent of monotonic uptime used for keep-alive and FPS")
    func debugLogUsesWallClockTimestampsWhileKeepAliveUsesMonotonicClock() async throws {
        let wallStart: TimeInterval = 1_735_689_600.0 // 2025-01-01T00:00:00Z
        let harness = TestHarness(
            devices: [Self.sampleSerialDevice],
            initialTime: 120.0,
            initialWallClock: wallStart
        )
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(2)
        session.setTransport(.sc)
        session.setStaticColor(.red)
        session.setDebugLogEnabled(true)

        await session.renderTick()
        let firstEntry = try #require(session.debugLog.last)
        #expect(firstEntry.timestamp == wallStart)
        #expect(harness.transport.sentSerialFrames.count == 1)

        // Simulate wall-clock NTP/DST backward jump by 1 hour while monotonic clock stays steady
        let shiftedWall = wallStart - 3600.0
        harness.clock.setWallClock(shiftedWall)
        session.appendDebugLog("After NTP shift")
        #expect(session.debugLog.last?.timestamp == shiftedWall)

        // Advance monotonic clock by 0.5s (< 1.0s keep-alive window) -> duplicate frame still suppressed
        harness.clock.advance(by: 0.5)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 1)

        // Advance another 0.6s (total 1.1s >= 1.0s) -> keep-alive resends and logs wall-clock timestamp
        harness.clock.advance(by: 0.6)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 2)
        let keepAliveEntry = try #require(session.debugLog.last)
        #expect(keepAliveEntry.message.hasPrefix("TX 53 43"))
        #expect(abs(keepAliveEntry.timestamp - (shiftedWall + 1.1)) < 1e-6)
    }

    @Test("Master power toggle while in Hardware mode sends RB 0x97 on power-off and restores RB 0x85 on power-on")
    func masterPowerToggleInHardwareModeSends0x97AndRestores0x85() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)

        // 1. Enter manual Hardware mode with type=2, index=5
        await session.sendHardwareEffect(type: 2, index: 5)
        #expect(session.settings.mode == .hardware)
        #expect(session.settings.power == true)
        harness.transport.clearSent()

        // 2. Toggle Power Off -> must emit RB 0x97 (turnOffLight)
        session.togglePower()
        #expect(session.settings.power == false)
        for _ in 0..<20 {
            if !harness.transport.sentSerialFrames.isEmpty { break }
            await Task.yield()
        }
        try #require(harness.transport.sentSerialFrames.count == 1)
        let offFrame = harness.transport.sentSerialFrames[0]
        #expect(offFrame.count == 6)
        #expect(Array(offFrame[0..<3]) == [0x52, 0x42, 0x06])
        #expect(offFrame[4] == 0x97)

        // 3. Toggle Power On -> must restore RB 0x85 [2, 5]
        harness.transport.clearSent()
        session.togglePower()
        #expect(session.settings.power == true)
        for _ in 0..<20 {
            if !harness.transport.sentSerialFrames.isEmpty { break }
            await Task.yield()
        }
        try #require(harness.transport.sentSerialFrames.count == 1)
        let onFrame = harness.transport.sentSerialFrames[0]
        #expect(onFrame.count == 8)
        #expect(Array(onFrame[0..<3]) == [0x52, 0x42, 0x08])
        #expect(Array(onFrame[4..<7]) == [0x85, 0x02, 0x05])

        // 4. Power Off/On while controller music sync (.device) is active restores RB 0x85 [3, devMusicIdx]
        session.setMusicSource(.device)
        await session.setControllerMusicEffectIndex(9)
        await session.startMusicSync(userInitiated: true)
        #expect(session.settings.mode == .hardware)
        #expect(session.settings.hardwareMusicSyncActive == true)

        harness.transport.clearSent()
        session.setPower(false)
        for _ in 0..<20 {
            if !harness.transport.sentSerialFrames.isEmpty { break }
            await Task.yield()
        }
        #expect(harness.transport.sentSerialFrames.last?[4] == 0x97)

        harness.transport.clearSent()
        session.setPower(true)
        for _ in 0..<20 {
            if !harness.transport.sentSerialFrames.isEmpty { break }
            await Task.yield()
        }
        let restoredMusic = try #require(harness.transport.sentSerialFrames.last)
        #expect(restoredMusic.count == 8)
        #expect(Array(restoredMusic[4..<7]) == [0x85, 0x03, 0x09])
    }
}
