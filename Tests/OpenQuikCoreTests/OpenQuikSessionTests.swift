import Foundation
import os
import Testing
@testable import OpenQuikCore

@Suite("OpenQuikSession Core Seam")
@MainActor
struct OpenQuikSessionTests {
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

    // Slice 1: Static color over Serial SC
    @Test("Static red color on 3-LED serial strip encodes exact SC wire frame and updates preview")
    func staticRedOverSerialSC() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()

        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(3)
        session.setTransport(.sc)
        session.setStaticColor(LEDColor(r: 0xFF, g: 0x00, b: 0x00))

        await session.renderTick()

        // Expected SC frame (12 bytes total = 0x000C):
        // 53 43  00 0C  02  80  01 FF 00 00 03  checksum
        // Sum = 0x53(83)+0x43(67)+0x00+0x0C(12)+0x02(2)+0x80(128)+0x01(1)+0xFF(255)+0x00+0x00+0x03(3) = 551 = 0x227 -> 0x27
        let expected: [UInt8] = [0x53, 0x43, 0x00, 0x0C, 0x02, 0x80, 0x01, 0xFF, 0x00, 0x00, 0x03, 0x27]
        #expect(harness.transport.sentSerialFrames == [expected])
        #expect(session.settings.mode == .staticColor)
        #expect(session.previewColors == [
            LEDColor(r: 255, g: 0, b: 0),
            LEDColor(r: 255, g: 0, b: 0),
            LEDColor(r: 255, g: 0, b: 0)
        ])
        #expect(session.stats.bytesPerFrame == 12)
    }

    // Slice 2: Sequence rollover & multi-run compression + orientation override
    @Test("Sequence IDs start at 2, cycle 1...254 without 0 or 255, and carry valid additive checksums")
    func sequenceIDRolloverAndChecksums() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(1)
        session.setTransport(.sc)

        for i in 0..<256 {
            session.setStaticColor(LEDColor(r: UInt8(i % 256), g: 10, b: 20))
            await session.renderTick()
        }

        let frames = harness.transport.sentSerialFrames
        #expect(frames.count == 256)
        #expect(frames[0][4] == 2)
        #expect(frames[252][4] == 254)
        #expect(frames[253][4] == 1)
        #expect(frames[254][4] == 2)
        #expect(frames[255][4] == 3)

        for frame in frames {
            #expect(frame[4] >= 1 && frame[4] <= 254)
            let sum = frame.dropLast().reduce(UInt32(0)) { $0 &+ UInt32($1) }
            #expect(frame.last == UInt8(sum & 0xFF))
        }
    }

    @Test("Orientation test compresses multi-run LED ranges into 5-byte groups and expires after 3 seconds")
    func multiRunRangeCompressionAndOrientationTest() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(10)
        session.setTransport(.sc)
        session.setStaticColor(LEDColor(r: 0, g: 0x80, b: 0xFF))

        session.triggerOrientationTest()
        await session.renderTick()

        // Expected SC frame (7 + 15 = 22 = 0x0016 bytes):
        // Header: 53 43 00 16 02 80
        // Groups:
        //   LEDs 1..5 white: 01 FF FF FF 05
        //   LEDs 6..9 black: 06 00 00 00 09
        //   LED  10..10 red: 0A FF 00 00 0A
        // Sum = 0x53(83)+0x43(67)+0x00+0x16(22)+0x02(2)+0x80(128) + (1+255+255+255+5) + (6+0+0+0+9) + (10+255+0+0+10)
        //     = 302 + 771 + 15 + 275 = 1363 = 0x553 -> 0x53
        let expectedOrientation: [UInt8] = [
            0x53, 0x43, 0x00, 0x16, 0x02, 0x80,
            0x01, 0xFF, 0xFF, 0xFF, 0x05,
            0x06, 0x00, 0x00, 0x00, 0x09,
            0x0A, 0xFF, 0x00, 0x00, 0x0A,
            0x53
        ]
        #expect(harness.transport.sentSerialFrames == [expectedOrientation])

        // Still active at +2.5s
        harness.clock.advance(by: 2.5)
        await session.renderTick()
        #expect(session.previewColors[0] == .white)
        #expect(session.previewColors[5] == .black)
        #expect(session.previewColors[9] == .red)

        // Expired at +3.0s total (advance another 0.6s -> 3.1s)
        harness.clock.advance(by: 0.6)
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor(r: 0, g: 0x80, b: 0xFF), count: 10))
        // Last sent frame should have single compressed group [1, 0, 0x80, 0xFF, 10]
        let lastFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(lastFrame[6..<(lastFrame.count - 1)]) == [0x01, 0x00, 0x80, 0xFF, 0x0A])
    }

    // Slice 3: RB 0x86 fallback transport and 55-byte chunking with 20 ms spacing
    @Test("RB transport encodes single solid-color RB 0x86 frame without inter-chunk sleep")
    func rbSingleChunkSolidColor() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(3)
        session.setTransport(.rb)
        session.setStaticColor(LEDColor(r: 0xFF, g: 0x00, b: 0x00))

        await session.renderTick()

        // 52 42 0B 02 86 01 FF 00 00 03 2A
        // Sum = 82+66+11+2+134+1+255+0+0+3 = 554 = 0x22A -> 0x2A
        let expected: [UInt8] = [0x52, 0x42, 0x0B, 0x02, 0x86, 0x01, 0xFF, 0x00, 0x00, 0x03, 0x2A]
        #expect(harness.transport.sentSerialFrames == [expected])
        #expect(harness.clock.recordedSleepsMilliseconds.isEmpty)
        #expect(session.stats.bytesPerFrame == 11)
    }

    @Test("RB transport splits groups larger than 55 bytes into 55-byte RB 0x86 chunks with 20 ms spacing")
    func rbMultiChunk55ByteSpacing() async throws {
        struct StripedTestRenderer: ModeRenderer {
            mutating func render(context: RenderContext) -> [LEDColor] {
                var out: [LEDColor] = []
                for i in 0..<context.ledCount {
                    let r = UInt8(i * 10 + 1)
                    let g = UInt8(i * 5)
                    let b = UInt8(255 - i * 10)
                    out.append(LEDColor(r: r, g: g, b: b))
                }
                return out
            }
            mutating func reset() {}
        }

        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        session.registerRenderer(StripedTestRenderer(), for: .effects)
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(12) // 12 distinct LEDs = 60 bytes of groups -> 55 + 5
        session.setTransport(.rb)
        session.setMode(.effects)

        await session.renderTick()

        let frames = harness.transport.sentSerialFrames
        #expect(frames.count == 2)
        // Chunk 1: RB header, len = 6 + 55 = 61, seq = 2, action = 0x86, 11 groups (LEDs 1..11)
        #expect(frames[0].count == 61)
        #expect(Array(frames[0][0..<5]) == [0x52, 0x42, 61, 2, 0x86])
        #expect(frames[0][5] == 1)  // start LED 1
        #expect(frames[0][59] == 11) // end LED 11
        let sum0 = frames[0].dropLast().reduce(UInt32(0)) { $0 &+ UInt32($1) }
        #expect(frames[0].last == UInt8(sum0 & 0xFF))

        // Chunk 2: RB header, len = 6 + 5 = 11, seq = 3, action = 0x86, 1 group (LED 12)
        #expect(frames[1].count == 11)
        #expect(Array(frames[1][0..<5]) == [0x52, 0x42, 11, 3, 0x86])
        #expect(Array(frames[1][5..<10]) == [12, 111, 55, 145, 12])
        let sum1 = frames[1].dropLast().reduce(UInt32(0)) { $0 &+ UInt32($1) }
        #expect(frames[1].last == UInt8(sum1 & 0xFF))

        // Exactly one 20 ms sleep between chunk 1 and chunk 2
        #expect(harness.clock.recordedSleepsMilliseconds == [20])
        #expect(session.stats.bytesPerFrame == 72)
    }

    // Slice 4: 64-byte HID output splitting, zero-padding & 1 ms continuation delay
    @Test("HID controller zero-pads short SC frame into single 64-byte output report without sleep")
    func hidSingleZeroPaddedReport() async throws {
        let harness = TestHarness(devices: [Self.sampleHIDDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleHIDDevice, queryDeviceInfo: false)
        session.setLEDCount(3)
        session.setTransport(.sc)
        session.setStaticColor(LEDColor(r: 0xFF, g: 0x00, b: 0x00))

        await session.renderTick()

        let expectedPrefix: [UInt8] = [0x53, 0x43, 0x00, 0x0C, 0x02, 0x80, 0x01, 0xFF, 0x00, 0x00, 0x03, 0x27]
        let expectedReport = expectedPrefix + Array(repeating: UInt8(0), count: 52)
        #expect(harness.transport.sentHIDReports == [expectedReport])
        #expect(harness.transport.sentSerialFrames.isEmpty)
        #expect(harness.clock.recordedSleepsMilliseconds.isEmpty)
        #expect(session.stats.bytesPerFrame == 12)
    }

    @Test("HID controller splits SC frames over 64 bytes into raw continuation reports with 1 ms pause")
    func hidMultiReportContinuationSplit() async throws {
        struct UniqueLEDsRenderer: ModeRenderer {
            mutating func render(context: RenderContext) -> [LEDColor] {
                var out: [LEDColor] = []
                for i in 0..<context.ledCount {
                    out.append(LEDColor(r: UInt8(i + 1), g: UInt8(i + 50), b: UInt8(i + 100)))
                }
                return out
            }
            mutating func reset() {}
        }

        let harness = TestHarness(devices: [Self.sampleHIDDevice])
        let session = harness.makeSession()
        session.registerRenderer(UniqueLEDsRenderer(), for: .effects)
        try await session.connect(to: Self.sampleHIDDevice, queryDeviceInfo: false)
        session.setLEDCount(13) // 13 * 5 = 65 group bytes -> 7 + 65 = 72-byte SC frame -> 64 + 8
        session.setTransport(.sc)
        session.setMode(.effects)

        await session.renderTick()

        let reports = harness.transport.sentHIDReports
        try #require(reports.count == 2)
        #expect(reports[0].count == 64)
        #expect(reports[1].count == 64)
        // Reassemble the first 72 bytes across the two reports (no extra header on continuation)
        let reassembled = Array(reports[0] + reports[1][0..<8])
        #expect(Array(reassembled[0..<6]) == [0x53, 0x43, 0x00, 72, 0x02, 0x80])
        // Remaining 56 bytes of report 1 must be zero-padded
        #expect(Array(reports[1][8..<64]) == Array(repeating: UInt8(0), count: 56))
        // Checksum byte at index 71 matches additive sum of bytes 0..<71
        let sum = reassembled.dropLast().reduce(UInt32(0)) { $0 &+ UInt32($1) }
        #expect(reassembled[71] == UInt8(sum & 0xFF))
        // Exactly one 1 ms sleep between report 0 and report 1
        #expect(harness.clock.recordedSleepsMilliseconds == [1])
        #expect(session.stats.bytesPerFrame == 72)
    }

    // Helper to build a 24-byte 0x82 reply vector
    private nonisolated static func makeDeviceInfoReply(
        seq: UInt8,
        deviceID: (UInt8, UInt8, UInt8) = (0x00, 0x06, 0x03),
        displayInches: UInt8 = 27,
        ledCount: UInt8 = 72,
        uuid: [UInt8] = [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08],
        fw: (UInt8, UInt8, UInt8) = (1, 8, 0)
    ) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: 24)
        r[0] = 0x52
        r[1] = 0x42
        r[2] = 0x18 // 24
        r[3] = seq
        r[4] = 0x82
        r[5] = deviceID.0
        r[6] = deviceID.1
        r[7] = deviceID.2
        r[8] = displayInches
        r[11] = ledCount
        for i in 0..<min(8, uuid.count) {
            r[12 + i] = uuid[i]
        }
        r[21] = fw.0
        r[22] = fw.1
        r[23] = fw.2
        return r
    }

    // Slice 5: readDeviceInfo (0x82), HID RX trimming, stale reply filtering & auto-config
    @Test("Connecting with readDeviceInfo sends verified 52 42 06 02 82 1e vector, trims HID reply, updates LED count and selects SC")
    func readDeviceInfoOverHIDUpdatesStateAndSelectsSC() async throws {
        let harness = TestHarness(devices: [Self.sampleHIDDevice])
        let reply24 = Self.makeDeviceInfoReply(seq: 2, deviceID: (0x00, 0x06, 0x03), displayInches: 27, ledCount: 72, fw: (1, 8, 0))
        let paddedHIDReply = reply24 + Array(repeating: UInt8(0), count: 40)

        harness.transport.setOnSendHID { report, transport in
            if report.count >= 5 && report[0] == 0x52 && report[1] == 0x42 && report[4] == 0x82 {
                transport.emit(.receivedHIDInputReport(paddedHIDReply))
            }
        }

        let session = harness.makeSession()
        session.setTransport(.rb) // Start on RB to verify auto-switch to SC

        try await session.connect(to: Self.sampleHIDDevice, queryDeviceInfo: true)

        let expectedReqPrefix: [UInt8] = [0x52, 0x42, 0x06, 0x02, 0x82, 0x1E]
        let expectedHIDReq = expectedReqPrefix + Array(repeating: UInt8(0), count: 58)
        #expect(harness.transport.sentHIDReports == [expectedHIDReq])

        let info = try #require(session.deviceInfo)
        #expect(info.deviceID == "000603")
        #expect(info.displaySizeInches == 27)
        #expect(info.ledCount == 72)
        #expect(info.uuidHex == "0102030405060708")
        #expect(info.firmwareVersion == "1.8.0")
        #expect(info.firmwareNumber == 10800)
        #expect(session.settings.ledCount == 72)
        #expect(session.settings.transport == .sc)
    }

    @Test("Firmware 1.0.2 selects RB fallback and out-of-range LED count is ignored")
    func readDeviceInfoLegacyFirmwareAndOutOfRangeLEDCount() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let legacyReply = Self.makeDeviceInfoReply(seq: 2, ledCount: 254, fw: (1, 0, 2))
        harness.transport.setOnSendSerial { bytes, transport in
            if bytes.count >= 5 && bytes[4] == 0x82 {
                transport.emit(.receivedSerialBytes(legacyReply))
            }
        }

        let session = harness.makeSession()
        session.setLEDCount(50)
        session.setTransport(.sc)

        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: true)

        #expect(session.deviceInfo?.firmwareVersion == "1.0.2")
        #expect(session.deviceInfo?.firmwareNumber == 10002)
        #expect(session.settings.transport == .rb)
        #expect(session.settings.ledCount == 50) // 254 ignored, remains 50
    }

    @Test("readDeviceInfo prefers exact reqSeq match over stale reply, and falls back to latest 0x82 reply on seq mismatch")
    func readDeviceInfoSequenceMatchingAndFallback() async throws {
        // Case A: stale seq=99 arrives first, then matching seq=2 arrives
        let harnessA = TestHarness(devices: [Self.sampleSerialDevice])
        let staleReply = Self.makeDeviceInfoReply(seq: 99, ledCount: 15, fw: (1, 0, 1))
        let freshReply = Self.makeDeviceInfoReply(seq: 2, ledCount: 80, fw: (1, 9, 4))
        harnessA.transport.setOnSendSerial { bytes, transport in
            if bytes.count >= 5 && bytes[4] == 0x82 {
                transport.emit(.receivedSerialBytes(staleReply + freshReply))
            }
        }

        let sessionA = harnessA.makeSession()
        try await sessionA.connect(to: Self.sampleSerialDevice, queryDeviceInfo: true)
        #expect(sessionA.deviceInfo?.ledCount == 80)
        #expect(sessionA.deviceInfo?.firmwareVersion == "1.9.4")
        #expect(sessionA.settings.ledCount == 80)

        // Case B: only mismatched replies arrive before 300ms timeout -> picks the latest 0x82 reply
        let harnessB = TestHarness(devices: [Self.sampleSerialDevice])
        let oldMismatch = Self.makeDeviceInfoReply(seq: 50, ledCount: 20, fw: (1, 0, 1))
        let latestMismatch = Self.makeDeviceInfoReply(seq: 51, ledCount: 44, fw: (1, 5, 0))
        harnessB.transport.setOnSendSerial { bytes, transport in
            if bytes.count >= 5 && bytes[4] == 0x82 {
                transport.emit(.receivedSerialBytes(oldMismatch + latestMismatch))
            }
        }

        let sessionB = harnessB.makeSession()
        let t0 = harnessB.clock.now
        try await sessionB.connect(to: Self.sampleSerialDevice, queryDeviceInfo: true)
        #expect(harnessB.clock.now - t0 >= 0.3)
        #expect(sessionB.deviceInfo?.ledCount == 44)
        #expect(sessionB.deviceInfo?.firmwareVersion == "1.5.0")
    }

    @Test("readDeviceInfo pauses render streaming so LED frames do not interleave")
    func readDeviceInfoPausesRenderStreaming() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setStaticColor(.red)

        // Hold the 0x82 request write so we can fire renderTick while readDeviceInfo is active
        harness.transport.setHoldWrites(true)
        let queryTask = Task { await session.readDeviceInfo() }
        // Yield until the 0x82 write is in flight
        while harness.transport.inFlightWriteCount == 0 {
            await Task.yield()
        }

        await session.renderTick()

        // Only the 0x82 query should have been sent, no SC/RB LED frame interleaved
        #expect(harness.transport.sentSerialFrames.count == 1)
        #expect(harness.transport.sentSerialFrames[0][4] == 0x82)

        harness.transport.setHoldWrites(false)
        harness.transport.releaseAllHeldWrites()
        _ = await queryTask.value

        // Now render streaming resumes cleanly
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 2)
        #expect(harness.transport.sentSerialFrames[1][0] == 0x53)
    }

    // Slice 6: Power, brightness, all 6 color orders, strip reversal & preview RGB
    @Test("Power off sends all-black wire bytes and black preview; toggling power back on restores color")
    func powerToggleAndBrightnessScaling() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(4)
        session.setTransport(.sc)
        session.setStaticColor(LEDColor(r: 100, g: 200, b: 50))
        session.setBrightness(50)

        await session.renderTick()
        var frame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(frame[6..<(frame.count - 1)]) == [1, 50, 100, 25, 4])
        #expect(session.previewColors == Array(repeating: LEDColor(r: 50, g: 100, b: 25), count: 4))

        session.setPower(false)
        await session.renderTick()
        frame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(frame[6..<(frame.count - 1)]) == [1, 0, 0, 0, 4])
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 4))

        session.togglePower()
        #expect(session.settings.power == true)
        await session.renderTick()
        frame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(frame[6..<(frame.count - 1)]) == [1, 50, 100, 25, 4])
    }

    @Test("All 6 color orders permute wire RGB channels while keeping preview un-swapped")
    func allSixColorChannelOrders() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(2)
        session.setTransport(.sc)
        session.setStaticColor(LEDColor(r: 10, g: 20, b: 30))

        let cases: [(ColorOrder, [UInt8])] = [
            (.rgb, [1, 10, 20, 30, 2]),
            (.grb, [1, 20, 10, 30, 2]),
            (.brg, [1, 30, 10, 20, 2]),
            (.rbg, [1, 10, 30, 20, 2]),
            (.gbr, [1, 20, 30, 10, 2]),
            (.bgr, [1, 30, 20, 10, 2])
        ]

        for (order, expectedGroup) in cases {
            harness.transport.clearSent()
            session.setColorOrder(order)
            await session.renderTick()

            let frame = try #require(harness.transport.sentSerialFrames.last)
            #expect(Array(frame[6..<(frame.count - 1)]) == expectedGroup)
            #expect(session.previewColors == [LEDColor(r: 10, g: 20, b: 30), LEDColor(r: 10, g: 20, b: 30)])
        }
    }

    @Test("Strip reversal mirrors wire LED order while keeping live preview un-reversed")
    func stripReversalWireVsPreview() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(10)
        session.setTransport(.sc)
        session.setReverse(true)
        session.triggerOrientationTest()

        await session.renderTick()

        // Wire reversed: LED 1 is red (originally LED 10), LEDs 2..5 black, LEDs 6..10 white (originally LEDs 1..5)
        let frame = try #require(harness.transport.sentSerialFrames.last)
        let expectedGroups: [UInt8] = [
            1, 255, 0, 0, 1,
            2, 0, 0, 0, 5,
            6, 255, 255, 255, 10
        ]
        #expect(Array(frame[6..<(frame.count - 1)]) == expectedGroups)
        // Preview remains un-reversed: LEDs 0..4 white, 5..8 black, 9 red
        #expect(session.previewColors[0] == .white)
        #expect(session.previewColors[4] == .white)
        #expect(session.previewColors[5] == .black)
        #expect(session.previewColors[9] == .red)
    }

    // Slice 7: Deduplication, 1s keep-alive, write-in-flight guard, telemetry FPS & render loop
    @Test("Identical frames are deduplicated within 1 second and resent as 1-second keep-alive")
    func deduplicationAndOneSecondKeepAlive() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(3)
        session.setTransport(.sc)
        session.setStaticColor(.red)

        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 1)

        // Advance 0.5s with identical color -> deduplicated (no send)
        harness.clock.advance(by: 0.5)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 1)

        // Advance 0.49s (total 0.99s) -> still deduplicated
        harness.clock.advance(by: 0.49)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 1)

        // Advance 0.02s (total 1.01s >= 1.0s) -> keep-alive resent!
        harness.clock.advance(by: 0.02)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 2)

        // Switching transport clears dedup cache and sends immediately at +0.05s
        harness.clock.advance(by: 0.05)
        session.setTransport(.rb)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 3)
        #expect(harness.transport.sentSerialFrames[2][0] == 0x52)
    }

    @Test("Write-in-flight guard skips overlapping USB writes while keeping preview live")
    func writeInFlightPreventsOverlappingWrites() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(2)
        session.setTransport(.sc)
        session.setStaticColor(.red)

        harness.transport.setHoldWrites(true)
        let firstTick = Task { await session.renderTick() }
        while harness.transport.inFlightWriteCount == 0 {
            await Task.yield()
        }

        // Change color while first write is in flight and fire overlapping tick
        session.setStaticColor(.blue)
        await session.renderTick()

        // Preview reflects blue immediately, but no second USB write was launched
        #expect(session.previewColors == [.blue, .blue])
        #expect(harness.transport.sentSerialFrames.count == 1)

        // Finish first write
        harness.transport.setHoldWrites(false)
        harness.transport.releaseAllHeldWrites()
        await firstTick.value

        // Next tick sends blue cleanly (stale in-flight write must not poison dedup cache)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 2)
        let secondFrame = harness.transport.sentSerialFrames[1]
        #expect(Array(secondFrame[6..<(secondFrame.count - 1)]) == [1, 0, 0, 255, 2])
    }

    @Test("Telemetry publishes sent FPS every 1-second window and resets on disconnect")
    func telemetrySentFPSAndDisconnect() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(1)
        session.setTransport(.sc)

        // Send 5 distinct frames spaced 0.2s apart (t = 0.0, 0.2, 0.4, 0.6, 0.8)
        for i in 0..<5 {
            session.setStaticColor(LEDColor(r: UInt8(i * 40 + 10), g: 0, b: 0))
            await session.renderTick()
            harness.clock.advance(by: 0.2)
        }
        // Tick at t = 1.0s rolls over the 1-second FPS window (and sends 6th frame or publishes 5 before/after)
        // Wait: keep color identical at t=1.0s? Wait: last send was at t=0.8s so identical frame at t=1.0s is skipped!
        // That cleanly tests 5 frames sent in [0.0, 1.0) window!
        await session.renderTick()
        #expect(session.stats.sentFPS == 5)

        // Disconnect resets stats & connection state
        await session.disconnect()
        #expect(session.connectionState == .disconnected)
        #expect(session.stats == TelemetryStats(sentFPS: 0, bytesPerFrame: 0))
        #expect(harness.transport.openedDevice == nil)
    }

    @Test("Render loop schedules repeating timer at configured FPS and reschedules when FPS changes")
    func renderLoopSchedulesTimerByFPS() {
        let harness = TestHarness()
        let session = harness.makeSession()

        session.startRenderLoop()
        #expect(harness.clock.repeatingIntervalsMilliseconds == [33]) // round(1000 / 30) = 33

        session.setFPS(60)
        #expect(harness.clock.repeatingIntervalsMilliseconds == [33, 17]) // round(1000 / 60) = 17

        session.stopRenderLoop()
    }

    // Slice 8: 11 Static preset swatches, debounced settings persistence & rolling 200-line debug log
    @Test("All 11 OpenDX static preset swatches match exact order and switch mode to static color")
    func staticColor11PresetSwatches() async throws {
        let expectedHexes = [
            "#ff0000", "#ff6a00", "#ffd000", "#00ff40", "#00ffd5",
            "#0080ff", "#0000ff", "#8000ff", "#ff00c8", "#ffffff", "#ffb070"
        ]
        #expect(StaticColorSwatch.presets.map(\.color.hexString) == expectedHexes)

        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(2)
        session.setTransport(.sc)
        session.setMode(.gradient)

        let warmWhite = StaticColorSwatch.presets[10] // #ffb070 -> (255, 176, 112)
        session.selectStaticSwatch(warmWhite)
        await session.renderTick()

        #expect(session.settings.mode == .staticColor)
        #expect(session.settings.color == LEDColor(r: 0xFF, g: 0xB0, b: 0x70))
        let frame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(frame[6..<(frame.count - 1)]) == [1, 0xFF, 0xB0, 0x70, 2])
    }

    @Test("Settings changes debounce persistence at 300 ms and restore cleanly across restarts")
    func debouncedSettingsPersistenceRoundTrip() async {
        let harness = TestHarness()
        let session1 = harness.makeSession()

        // Default values match OpenDX + macOS spec
        #expect(session1.settings.mode == .effects)
        #expect(session1.settings.color.hexString == "#ff2a6d")
        #expect(session1.settings.ledCount == 63)
        #expect(session1.settings.fps == 30)
        #expect(session1.settings.brightness == 100)
        #expect(session1.settings.autoOffOnSleep == true)
        #expect(session1.settings.turnOffOnQuit == true)
        #expect(session1.settings.launchAtLogin == false)
        #expect(session1.settings.hasLaunchedBefore == false)

        // Rapid burst of edits within 100 ms should coalesce into a single save
        session1.setStaticColor(LEDColor(hex: "#00ffd5")!)
        harness.clock.advance(by: 0.1)
        session1.setBrightness(75)
        harness.clock.advance(by: 0.1)
        session1.setLEDCount(90)
        session1.setColorOrder(.grb)
        session1.setReverse(true)
        session1.setTransport(.rb)

        // Not saved yet before 300 ms since last edit
        #expect(harness.store.saveCount == 0)

        // Advance 300 ms -> fires debounced save once
        harness.clock.advance(by: 0.3)
        // Yield once so MainActor persistence task executes if dispatched asynchronously
        await Task.yield()
        #expect(harness.store.saveCount == 1)

        // New session initialized against the same store restores all persisted values
        let session2 = harness.makeSession()
        #expect(session2.settings.mode == .staticColor)
        #expect(session2.settings.color.hexString == "#00ffd5")
        #expect(session2.settings.brightness == 75)
        #expect(session2.settings.ledCount == 90)
        #expect(session2.settings.order == .grb)
        #expect(session2.settings.reverse == true)
        #expect(session2.settings.transport == .rb)
        #expect(session2.previewColors.count == 90)
    }

    @Test("Debug log records TX/RX hex capped at 200 lines and clears immediately when disabled")
    func debugLogCapAndClear() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(1)
        session.setTransport(.sc)

        // Disabled by default -> no log entries
        session.setStaticColor(.red)
        await session.renderTick()
        #expect(session.debugLog.isEmpty)

        // Enable debug log and send 205 distinct frames
        session.setDebugLogEnabled(true)
        for i in 0..<205 {
            session.setStaticColor(LEDColor(r: UInt8(i % 256), g: 1, b: 2))
            await session.renderTick()
        }

        #expect(session.debugLog.count == 200)
        #expect(session.debugLog.last?.message.hasPrefix("TX 53 43") == true)

        // Disabling immediately clears all entries
        session.setDebugLogEnabled(false)
        #expect(session.debugLog.isEmpty)
    }

    @Test("Switching active controller closes prior device and opens target device cleanly")
    func switchingBetweenAttachedControllers() async throws {
        let harness = TestHarness(devices: [Self.sampleHIDDevice, Self.sampleSerialDevice])
        let session = harness.makeSession()

        try await session.connect(to: Self.sampleHIDDevice, queryDeviceInfo: false)
        #expect(session.connectionState == .connected(Self.sampleHIDDevice))
        #expect(harness.transport.openedDevice == Self.sampleHIDDevice)

        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        #expect(session.connectionState == .connected(Self.sampleSerialDevice))
        #expect(harness.transport.openedDevice == Self.sampleSerialDevice)
        #expect(session.settings.connType == .serial)
    }

    @Test("Debug log abbreviates TX frames over 64 bytes with first 24 bytes and total byte length")
    func debugLogAbbreviatesLargeTXFrames() async throws {
        struct Unique13Renderer: ModeRenderer {
            mutating func render(context: RenderContext) -> [LEDColor] {
                var out: [LEDColor] = []
                for i in 0..<context.ledCount {
                    out.append(LEDColor(r: UInt8(i + 1), g: UInt8(i + 20), b: UInt8(i + 40)))
                }
                return out
            }
            mutating func reset() {}
        }

        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        session.registerRenderer(Unique13Renderer(), for: .effects)
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(13) // 72-byte SC frame > 64 bytes
        session.setTransport(.sc)
        session.setMode(.effects)
        session.setDebugLogEnabled(true)

        await session.renderTick()

        let entry = try #require(session.debugLog.last)
        #expect(entry.message.hasPrefix("TX 53 43 00 48"))
        #expect(entry.message.hasSuffix("… (72 bytes)"))
    }

    @Test("sendRawRBCommand and readDeviceInfo wait for in-flight multi-report HID frame to finish without interleaving")
    func rbCommandsAndReadDeviceInfoDoNotInterleaveMultiReportHIDFrame() async throws {
        struct Unique13HIDRenderer: ModeRenderer {
            mutating func render(context: RenderContext) -> [LEDColor] {
                var out: [LEDColor] = []
                for i in 0..<context.ledCount {
                    out.append(LEDColor(r: UInt8(i + 1), g: UInt8(i + 50), b: UInt8(i + 100)))
                }
                return out
            }
            mutating func reset() {}
        }

        let harness = TestHarness(devices: [Self.sampleHIDDevice])
        harness.transport.setOnSendHID { report, transport in
            if report.count >= 5 && report[0] == 0x52 && report[1] == 0x42 && report[4] == 0x82 {
                let reply = Self.makeDeviceInfoReply(seq: report[3], ledCount: 13, fw: (1, 8, 2))
                transport.emit(.receivedHIDInputReport(reply + Array(repeating: 0, count: 40)))
            }
        }
        let session = harness.makeSession()
        session.registerRenderer(Unique13HIDRenderer(), for: .effects)
        try await session.connect(to: Self.sampleHIDDevice, queryDeviceInfo: false)
        session.setLEDCount(13) // 72-byte SC frame -> two 64-byte HID output reports
        session.setTransport(.sc)
        session.setMode(.effects)

        // Hold report 0 of the 2-report HID SC frame mid-flight
        harness.transport.setHoldWrites(true)
        let renderTask = Task { await session.renderTick() }
        while harness.transport.inFlightWriteCount == 0 {
            await Task.yield()
        }
        #expect(harness.transport.sentHIDReports.count == 1)
        #expect(Array(harness.transport.sentHIDReports[0][0..<2]) == [0x53, 0x43])

        // Queue sendRawRBCommand and readDeviceInfo while SC frame is mid-flight
        let rbTask = Task {
            try await session.sendRawRBCommand(action: .setLedEffect, payload: [2, 5])
        }
        for _ in 0..<5 { await Task.yield() }
        let infoTask = Task { await session.readDeviceInfo() }
        for _ in 0..<20 { await Task.yield() }

        // Neither RB command may interleave while SC report 0 is still in flight
        #expect(harness.transport.sentHIDReports.count == 1)

        // Release report 0 -> report 1 (continuation of SC frame) must be sent next, STILL before any RB frame
        harness.transport.releaseNextHeldWrite()
        while harness.transport.sentHIDReports.count < 2 {
            await Task.yield()
        }
        for _ in 0..<15 { await Task.yield() }
        #expect(harness.transport.sentHIDReports.count == 2)
        // Report 1 must be SC continuation (remaining 8 bytes + 56 zero pad), NOT an RB header
        #expect(Array(harness.transport.sentHIDReports[1][0..<2]) != [0x52, 0x42])
        #expect(Array(harness.transport.sentHIDReports[1][8..<64]) == Array(repeating: UInt8(0), count: 56))

        // Release report 1 -> now queued RB 0x85 and RB 0x82 execute sequentially
        harness.transport.releaseNextHeldWrite()
        await renderTask.value

        // While RB 0x85 holds the write gate, an overlapping renderTick must drop without interleaving
        while harness.transport.sentHIDReports.count < 3 {
            await Task.yield()
        }
        #expect(harness.transport.sentHIDReports[2][0] == 0x52)
        #expect(harness.transport.sentHIDReports[2][1] == 0x42)
        #expect(harness.transport.sentHIDReports[2][4] == 0x85)

        await session.renderTick()
        #expect(harness.transport.sentHIDReports.count == 3)

        // Release remaining writes and await completion
        harness.transport.setHoldWrites(false)
        harness.transport.releaseAllHeldWrites()
        try await rbTask.value
        let info = try #require(await infoTask.value)
        #expect(info.ledCount == 13)

        let reports = harness.transport.sentHIDReports
        try #require(reports.count == 4)
        // Reports 0 + 1 reassemble cleanly into a valid 72-byte SC frame
        let reassembledSC = Array(reports[0] + reports[1][0..<8])
        #expect(Array(reassembledSC[0..<6]) == [0x53, 0x43, 0x00, 72, 0x02, 0x80])
        let scSum = reassembledSC.dropLast().reduce(UInt32(0)) { $0 &+ UInt32($1) }
        #expect(reassembledSC[71] == UInt8(scSum & 0xFF))
        // Report 2 is RB 0x85 [2, 5] with seq 3
        #expect(Array(reports[2][0..<7]) == [0x52, 0x42, 0x08, 0x03, 0x85, 0x02, 0x05])
        // Report 3 is RB 0x82 with seq 4
        #expect(Array(reports[3][0..<5]) == [0x52, 0x42, 0x06, 0x04, 0x82])
    }

    @Test("sendRawRBCommand waits for all chunks of an in-flight chunked RB 0x86 frame before transmitting")
    func rbCommandDoesNotInterleaveChunkedRB0x86Frame() async throws {
        struct Striped12Renderer: ModeRenderer {
            mutating func render(context: RenderContext) -> [LEDColor] {
                var out: [LEDColor] = []
                for i in 0..<context.ledCount {
                    let r = UInt8(i * 10 + 1)
                    let g = UInt8(i * 5)
                    let b = UInt8(255 - i * 10)
                    out.append(LEDColor(r: r, g: g, b: b))
                }
                return out
            }
            mutating func reset() {}
        }

        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        session.registerRenderer(Striped12Renderer(), for: .effects)
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(12) // 2 RB 0x86 chunks (55B + 5B)
        session.setTransport(.rb)
        session.setMode(.effects)

        harness.transport.setHoldWrites(true)
        let renderTask = Task { await session.renderTick() }
        while harness.transport.inFlightWriteCount == 0 {
            await Task.yield()
        }

        let cmdTask = Task {
            try await session.sendRawRBCommand(action: .setBrightness, payload: [80])
        }
        for _ in 0..<20 { await Task.yield() }

        // Only chunk 1 has been sent so far
        #expect(harness.transport.sentSerialFrames.count == 1)
        #expect(harness.transport.sentSerialFrames[0][4] == 0x86)

        // Release all writes -> chunk 2 MUST precede RB 0x87
        harness.transport.setHoldWrites(false)
        harness.transport.releaseAllHeldWrites()
        await renderTask.value
        try await cmdTask.value

        let frames = harness.transport.sentSerialFrames
        try #require(frames.count == 3)
        #expect(frames[0][4] == 0x86)
        #expect(frames[1][4] == 0x86)
        #expect(frames[2][4] == 0x87)
        #expect(frames[2][5] == 80)
    }

    @Test("Repeating render timer executes frame computation off the main thread while direct renderTick stays deterministic")
    func repeatingRenderTimerComputesFramesOffMainThread() async throws {
        final class ThreadRecordingRenderer: ModeRenderer, @unchecked Sendable {
            private let lock = OSAllocatedUnfairLock(initialState: [Bool]())

            var recordedMainThreadFlags: [Bool] {
                lock.withLock { $0 }
            }

            func render(context: RenderContext) -> [LEDColor] {
                let onMain = Thread.isMainThread
                lock.withLock { $0.append(onMain) }
                return Array(repeating: LEDColor(r: 10, g: 20, b: 30), count: context.ledCount)
            }

            func reset() {}
        }

        let renderer = ThreadRecordingRenderer()
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        let session = harness.makeSession()
        session.registerRenderer(renderer, for: .effects)
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(2)
        session.setTransport(.sc)
        session.setMode(.effects)
        session.startRenderLoop()

        // Fire the repeating timer callback (live tick path)
        harness.clock.fireRepeatingTick()
        for _ in 0..<200 {
            if !harness.transport.sentSerialFrames.isEmpty { break }
            try await Task.sleep(for: .milliseconds(2))
        }

        #expect(renderer.recordedMainThreadFlags == [false])
        #expect(session.previewColors == [LEDColor(r: 10, g: 20, b: 30), LEDColor(r: 10, g: 20, b: 30)])
        let frame = try #require(harness.transport.sentSerialFrames.first)
        #expect(Array(frame[6..<(frame.count - 1)]) == [1, 10, 20, 30, 2])

        session.stopRenderLoop()
    }
}
