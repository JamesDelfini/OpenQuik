import Foundation
import Testing
@testable import OpenQuikCore

@Suite("Screen Sync Seam")
@MainActor
struct ScreenSyncTests {
    static let sampleSerialDevice = USBDeviceDescriptor(
        id: "serial:/dev/cu.usbmodem1",
        name: "Robobloq Serial",
        transportKind: .serial,
        serialPath: "/dev/cu.usbmodem1"
    )

    static let builtInDisplay = DisplayDescriptor(
        displayID: 1,
        uuid: "UUID-BUILTIN-001",
        name: "Built-in Retina Display",
        width: 3024,
        height: 1964,
        isMain: true
    )

    static let externalDisplay = DisplayDescriptor(
        displayID: 2,
        uuid: "UUID-STUDIO-002",
        name: "Studio Display",
        width: 5120,
        height: 2880,
        isMain: false
    )

    static func makeSolidFrame(
        width: Int = 128,
        height: Int = 72,
        r: UInt8,
        g: UInt8,
        b: UInt8
    ) -> ScreenFrame {
        var bytes = [UInt8]()
        bytes.reserveCapacity(width * height * 3)
        for _ in 0..<(width * height) {
            bytes.append(r)
            bytes.append(g)
            bytes.append(b)
        }
        return ScreenFrame(width: width, height: height, rgbBytes: bytes)
    }

    // Slice 1: Start/stop capture and whole-screen average style
    @Test("Starting Screen Sync in Whole Screen Average style samples synthetic 128x72 frame to preview and SC wire bytes")
    func wholeScreenAverageStartSampleAndStop() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        harness.screen.setDisplays([Self.builtInDisplay])
        let session = harness.makeSession()

        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(6)
        session.setTransport(.sc)
        session.setScreenSyncStyle(.average)
        session.setScreenSmoothing(0)
        session.setScreenSaturationBoost(0)
        session.setScreenBlackCutoff(0)

        await session.startScreenSync()

        #expect(session.settings.mode == .screen)
        #expect(session.isScreenCaptureRunning == true)
        #expect(harness.screen.startCaptureCalls.count == 1)
        #expect(harness.screen.startCaptureCalls[0].displayID == Self.builtInDisplay.displayID)
        #expect(harness.screen.startCaptureCalls[0].fps == 30)

        // Feed a 128x72 frame: left half (x < 64) pure red (200, 0, 0), right half (x >= 64) pure blue (0, 0, 100)
        // Average across entire screen = (100, 0, 50)
        var bytes = [UInt8]()
        bytes.reserveCapacity(128 * 72 * 3)
        for _ in 0..<72 {
            for x in 0..<128 {
                if x < 64 {
                    bytes.append(contentsOf: [200, 0, 0])
                } else {
                    bytes.append(contentsOf: [0, 0, 100])
                }
            }
        }
        let frame = ScreenFrame(width: 128, height: 72, rgbBytes: bytes)
        harness.screen.emitFrame(frame)

        await session.renderTick()

        let expectedColor = LEDColor(r: 100, g: 0, b: 50)
        #expect(session.latestScreenFrame == frame)
        #expect(session.previewColors == Array(repeating: expectedColor, count: 6))

        let wireFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(wireFrame[6..<(wireFrame.count - 1)]) == [1, 100, 0, 50, 6])

        // Stop Screen Sync stops capture and clears latest frame
        await session.stopScreenSync()
        #expect(session.isScreenCaptureRunning == false)
        #expect(session.latestScreenFrame == nil)
        #expect(harness.screen.stopCaptureCallCount == 1)
    }

    // Slice 2: Edges style, all 4 corners, CW/CCW directions, per-side walking order & edge depth %
    @Test("Edges style maps all 4 start corners and CW/CCW directions to exact perimeter sides and coordinates")
    func edgesAllFourCornersAndBothDirections() async throws {
        // Construct a 128x72 frame with non-overlapping colored edge strips (depth 5% => 7px L/R, 4px T/B):
        // Left interior (x < 7, 4 <= y < 68) = Red (255, 0, 0)
        // Top interior (7 <= x < 121, y < 4) = Green (0, 255, 0)
        // Right interior (x >= 121, 4 <= y < 68) = Blue (0, 0, 255)
        // Bottom interior (7 <= x < 121, y >= 68) = Yellow (255, 255, 0)
        var bytes = [UInt8](repeating: 0, count: 128 * 72 * 3)
        for y in 0..<72 {
            for x in 0..<128 {
                let offset = (y * 128 + x) * 3
                if x < 7 && y >= 4 && y < 68 {
                    bytes[offset] = 255
                } else if y < 4 && x >= 7 && x < 121 {
                    bytes[offset + 1] = 255
                } else if x >= 121 && y >= 4 && y < 68 {
                    bytes[offset + 2] = 255
                } else if y >= 68 && x >= 7 && x < 121 {
                    bytes[offset] = 255
                    bytes[offset + 1] = 255
                }
            }
        }
        let edgeFrame = ScreenFrame(width: 128, height: 72, rgbBytes: bytes)

        enum Dominant { case red, green, blue, yellow }
        func classify(_ c: LEDColor) -> Dominant {
            if c.r > 150 && c.g > 150 && c.b == 0 { return .yellow }
            if c.r > 150 && c.g == 0 && c.b == 0 { return .red }
            if c.g > 150 && c.r == 0 && c.b == 0 { return .green }
            return .blue
        }

        let cases: [(StartCorner, WalkDirection, [Dominant], [ScreenSide])] = [
            (.bottomLeft, .clockwise, [.red, .green, .blue, .yellow], [.left, .top, .right, .bottom]),
            (.topLeft, .clockwise, [.green, .blue, .yellow, .red], [.top, .right, .bottom, .left]),
            (.topRight, .clockwise, [.blue, .yellow, .red, .green], [.right, .bottom, .left, .top]),
            (.bottomRight, .clockwise, [.yellow, .red, .green, .blue], [.bottom, .left, .top, .right]),
            (.bottomLeft, .counterClockwise, [.yellow, .blue, .green, .red], [.bottom, .right, .top, .left]),
            (.bottomRight, .counterClockwise, [.blue, .green, .red, .yellow], [.right, .top, .left, .bottom]),
            (.topRight, .counterClockwise, [.green, .red, .yellow, .blue], [.top, .left, .bottom, .right]),
            (.topLeft, .counterClockwise, [.red, .yellow, .blue, .green], [.left, .bottom, .right, .top])
        ]

        let harness = TestHarness()
        harness.screen.setDisplays([Self.builtInDisplay])
        let session = harness.makeSession()
        session.setLEDCount(4)
        session.setScreenSyncStyle(.edges)
        session.setScreenSmoothing(0)
        session.setScreenSaturationBoost(0)
        session.setScreenBlackCutoff(0)
        session.setScreenEdgeDepth(5)
        await session.startScreenSync()
        harness.screen.emitFrame(edgeFrame)

        for (corner, dir, expectedColors, expectedSides) in cases {
            session.setScreenLayout(ScreenLayout(left: 1, top: 1, right: 1, bottom: 1, start: corner, direction: dir))
            await session.renderTick()

            #expect(session.screenLEDPlacements.map(\.side) == expectedSides)
            #expect(session.previewColors.map(classify) == expectedColors)
        }
    }

    @Test("Walking direction reverses LED sampling order along each edge and respects edge depth percentage")
    func walkingOrderWithinSideAndEdgeDepth() async throws {
        // Left edge: top half (y < 36) green, bottom half (y >= 36) red, for x < 4; interior (x >= 4) blue
        var bytes = [UInt8]()
        bytes.reserveCapacity(128 * 72 * 3)
        for y in 0..<72 {
            for x in 0..<128 {
                if x < 4 {
                    if y < 36 {
                        bytes.append(contentsOf: [0, 255, 0])
                    } else {
                        bytes.append(contentsOf: [255, 0, 0])
                    }
                } else {
                    bytes.append(contentsOf: [0, 0, 255])
                }
            }
        }
        let frame = ScreenFrame(width: 128, height: 72, rgbBytes: bytes)

        let harness = TestHarness()
        harness.screen.setDisplays([Self.builtInDisplay])
        let session = harness.makeSession()
        session.setLEDCount(2)
        session.setScreenSyncStyle(.edges)
        session.setScreenSmoothing(0)
        session.setScreenSaturationBoost(0)
        session.setScreenBlackCutoff(0)
        session.setScreenEdgeDepth(3) // ceil(0.03 * 128) = 4 px => strictly x in 0..<4

        await session.startScreenSync()
        harness.screen.emitFrame(frame)

        // Clockwise on left side walks bottom -> top: LED 0 = bottom (red), LED 1 = top (green)
        session.setScreenLayout(ScreenLayout(left: 2, top: 0, right: 0, bottom: 0, start: .bottomLeft, direction: .clockwise))
        await session.renderTick()
        #expect(session.previewColors == [LEDColor(r: 255, g: 0, b: 0), LEDColor(r: 0, g: 255, b: 0)])
        #expect(abs(session.screenLEDPlacements[0].x - 0.0) < 1e-9)
        #expect(abs(session.screenLEDPlacements[0].y - 0.75) < 1e-9)
        #expect(abs(session.screenLEDPlacements[1].y - 0.25) < 1e-9)

        // Counter-clockwise on left side walks top -> bottom: LED 0 = top (green), LED 1 = bottom (red)
        session.setScreenLayoutDirection(.counterClockwise)
        await session.renderTick()
        #expect(session.previewColors == [LEDColor(r: 0, g: 255, b: 0), LEDColor(r: 255, g: 0, b: 0)])
        #expect(abs(session.screenLEDPlacements[0].y - 0.25) < 1e-9)
        #expect(abs(session.screenLEDPlacements[1].y - 0.75) < 1e-9)

        // Increase depth to 40% (ceil(0.40 * 128) = 52 px: 4 cols edge + 48 cols blue)
        // LED 0 (top half): green = 255 * 4 / 52 = 19.62 -> 20, blue = 255 * 48 / 52 = 235.38 -> 235
        // LED 1 (bottom half): red = 20, blue = 235
        session.setScreenEdgeDepth(40)
        await session.renderTick()
        #expect(session.previewColors == [LEDColor(r: 0, g: 20, b: 235), LEDColor(r: 20, g: 0, b: 235)])
    }

    // Slice 3: Saturation boost, black cutoff, exponential smoothing & slider range clamping
    @Test("Saturation boost, black cutoff, and exponential smoothing match OpenDX math and reset cleanly on stop")
    func saturationBoostBlackCutoffAndSmoothing() async throws {
        let harness = TestHarness()
        harness.screen.setDisplays([Self.builtInDisplay])
        let session = harness.makeSession()
        session.setLEDCount(2)
        session.setScreenSyncStyle(.average)
        session.setScreenSmoothing(0)
        session.setScreenBlackCutoff(0)

        // Verify range clamping on all sliders
        session.setScreenSmoothing(120)
        #expect(session.settings.smooth == 95)
        session.setScreenSmoothing(-5)
        #expect(session.settings.smooth == 0)
        session.setScreenSaturationBoost(150)
        #expect(session.settings.satBoost == 100)
        session.setScreenEdgeDepth(1)
        #expect(session.settings.depth == 3)
        session.setScreenEdgeDepth(80)
        #expect(session.settings.depth == 40)
        session.setScreenBlackCutoff(99)
        #expect(session.settings.blackCut == 60)

        // Saturation boost tests
        session.setScreenBlackCutoff(0)
        session.setScreenSaturationBoost(50) // boost = 2.0
        await session.startScreenSync()

        // (120, 90, 90) -> gray = 100 -> boosted (140, 80, 80)
        harness.screen.emitFrame(Self.makeSolidFrame(r: 120, g: 90, b: 90))
        await session.renderTick()
        #expect(session.previewColors == [LEDColor(r: 140, g: 80, b: 80), LEDColor(r: 140, g: 80, b: 80)])

        // Clamping at satBoost = 100 (boost = 3.0): (200, 50, 50) -> gray=100 -> (400, -50, -50) -> (255, 0, 0)
        session.setScreenSaturationBoost(100)
        harness.screen.emitFrame(Self.makeSolidFrame(r: 200, g: 50, b: 50))
        await session.renderTick()
        #expect(session.previewColors == [.red, .red])

        // Black cutoff applied after saturation boost
        session.setScreenSaturationBoost(0)
        session.setScreenBlackCutoff(16)
        harness.screen.emitFrame(Self.makeSolidFrame(r: 15, g: 10, b: 5))
        await session.renderTick()
        #expect(session.previewColors == [.black, .black])

        session.setScreenBlackCutoff(15) // max == 15 is NOT < 15 -> passes through
        await session.renderTick()
        #expect(session.previewColors == [LEDColor(r: 15, g: 10, b: 5), LEDColor(r: 15, g: 10, b: 5)])

        // Boosted value above black cutoff survives even though unboosted max was below cutoff:
        // (18, 12, 12) gray=14, boost=2.0 -> (22, 10, 10); cutoff=20 -> survives as (22, 10, 10)
        session.setScreenSaturationBoost(50)
        session.setScreenBlackCutoff(20)
        harness.screen.emitFrame(Self.makeSolidFrame(r: 18, g: 12, b: 12))
        await session.renderTick()
        #expect(session.previewColors == [LEDColor(r: 22, g: 10, b: 10), LEDColor(r: 22, g: 10, b: 10)])

        // Exponential smoothing test (restart fresh with smooth = 50 => alpha = 0.5)
        await session.stopScreenSync()
        session.setScreenSaturationBoost(0)
        session.setScreenBlackCutoff(0)
        session.setScreenSmoothing(50)
        await session.startScreenSync()

        // First frame snaps directly without fading from black
        harness.screen.emitFrame(Self.makeSolidFrame(r: 200, g: 0, b: 0))
        await session.renderTick()
        #expect(session.previewColors == [LEDColor(r: 200, g: 0, b: 0), LEDColor(r: 200, g: 0, b: 0)])

        // Second frame blends 50% toward (0, 0, 200) -> (100, 0, 100)
        harness.screen.emitFrame(Self.makeSolidFrame(r: 0, g: 0, b: 200))
        await session.renderTick()
        #expect(session.previewColors == [LEDColor(r: 100, g: 0, b: 100), LEDColor(r: 100, g: 0, b: 100)])

        // Third tick blends another 50% -> (50, 0, 150)
        await session.renderTick()
        #expect(session.previewColors == [LEDColor(r: 50, g: 0, b: 150), LEDColor(r: 50, g: 0, b: 150)])

        // Stopping and restarting resets smoothing history so new frame snaps immediately
        await session.stopScreenSync()
        await session.startScreenSync()
        harness.screen.emitFrame(Self.makeSolidFrame(r: 0, g: 200, b: 0))
        await session.renderTick()
        #expect(session.previewColors == [LEDColor(r: 0, g: 200, b: 0), LEDColor(r: 0, g: 200, b: 0)])
    }

    // Slice 4: 16:9 auto-layout (3 sides & 4 sides), mismatch warnings, and shortfall blackout
    @Test("Auto-layout computes 16:9 3-side and 4-side counts, resets corner/direction, and reports mismatch warnings")
    func autoLayoutAndMismatchWarning() async throws {
        let harness = TestHarness()
        harness.screen.setDisplays([Self.builtInDisplay])
        let session = harness.makeSession()

        // Default ledCount = 63, default layout = 16 + 31 + 16 + 0 = 63 -> no warning
        #expect(session.screenLayoutMismatchWarning == nil)

        // Change corner/direction first to verify auto-layout resets them to BL / CW
        session.setScreenLayoutStartCorner(.topRight)
        session.setScreenLayoutDirection(.counterClockwise)

        // 3 sides (L/T/R) for 63 LEDs: top = round(63 * (16/9) / (16/9 + 2)) = 30, left = 16, right = 17, bottom = 0
        session.applyAutoScreenLayout(sides: 3)
        #expect(session.settings.screenLayout == ScreenLayout(
            left: 16, top: 30, right: 17, bottom: 0, start: .bottomLeft, direction: .clockwise
        ))
        #expect(session.screenLayoutMismatchWarning == nil)

        // 4 sides for 63 LEDs: top = round(63 * 0.32) = 20, bottom = 20, left = 11, right = 12
        session.applyAutoScreenLayout(sides: 4)
        #expect(session.settings.screenLayout == ScreenLayout(
            left: 11, top: 20, right: 12, bottom: 20, start: .bottomLeft, direction: .clockwise
        ))
        #expect(session.screenLayoutMismatchWarning == nil)

        // 4 sides for 100 LEDs: 18 / 32 / 18 / 32
        session.setLEDCount(100)
        session.applyAutoScreenLayout(sides: 4)
        #expect(session.settings.screenLayout == ScreenLayout(
            left: 18, top: 32, right: 18, bottom: 32, start: .bottomLeft, direction: .clockwise
        ))
        #expect(session.screenLayoutMismatchWarning == nil)

        // Edge case: 1 LED always produces non-negative sides summing to 1
        session.setLEDCount(1)
        session.applyAutoScreenLayout(sides: 3)
        #expect(session.settings.screenLayout.totalLEDs == 1)
        session.applyAutoScreenLayout(sides: 4)
        #expect(session.settings.screenLayout.totalLEDs == 1)

        // Mismatch warning when layout total < strip count, and extra LEDs render black in edges mode
        session.setLEDCount(10)
        session.setScreenLayoutSides(left: 2, top: 2, right: 2, bottom: 0)
        #expect(session.screenLayoutMismatchWarning == "Layout has 6 LEDs but the strip has 10.")

        session.setScreenSyncStyle(.edges)
        session.setScreenSmoothing(0)
        session.setScreenSaturationBoost(0)
        session.setScreenBlackCutoff(0)
        await session.startScreenSync()
        harness.screen.emitFrame(Self.makeSolidFrame(r: 255, g: 255, b: 255))
        await session.renderTick()

        #expect(Array(session.previewColors[0..<6]) == Array(repeating: LEDColor.white, count: 6))
        #expect(Array(session.previewColors[6..<10]) == Array(repeating: LEDColor.black, count: 4))

        // Mismatch warning when layout total > strip count
        session.setScreenLayoutSides(left: 3, top: 4, right: 3, bottom: 2)
        #expect(session.screenLayoutMismatchWarning == "Layout has 12 LEDs but the strip has 10.")
    }

    // Slice 5: 3-second LED 1-5 white + last LED red orientation test during Screen Sync
    @Test("LED 1-5 orientation test overrides active Screen Sync stream for 3 seconds then restores Screen Sync")
    func orientationTestOverridesAndRestoresScreenSync() async throws {
        let harness = TestHarness(devices: [Self.sampleSerialDevice])
        harness.screen.setDisplays([Self.builtInDisplay])
        let session = harness.makeSession()
        try await session.connect(to: Self.sampleSerialDevice, queryDeviceInfo: false)
        session.setLEDCount(10)
        session.setTransport(.sc)
        session.setScreenSyncStyle(.average)
        session.setScreenSmoothing(0)
        session.setScreenSaturationBoost(0)
        session.setScreenBlackCutoff(0)

        await session.startScreenSync()
        harness.screen.emitFrame(Self.makeSolidFrame(r: 0, g: 200, b: 220))
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor(r: 0, g: 200, b: 220), count: 10))

        // Trigger 3-second "Light LEDs 1–5 white" test
        session.triggerOrientationTest()
        #expect(session.isOrientationTestActive == true)
        await session.renderTick()

        var expectedTest = Array(repeating: LEDColor.black, count: 10)
        for i in 0..<5 { expectedTest[i] = .white }
        expectedTest[9] = .red
        #expect(session.previewColors == expectedTest)

        let testFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(testFrame[6..<(testFrame.count - 1)]) == [
            1, 255, 255, 255, 5,
            6, 0, 0, 0, 9,
            10, 255, 0, 0, 10
        ])

        // Still overridden at +2.9s even if new screen frame arrives
        harness.clock.advance(by: 2.9)
        harness.screen.emitFrame(Self.makeSolidFrame(r: 50, g: 180, b: 90))
        await session.renderTick()
        #expect(session.isOrientationTestActive == true)
        #expect(session.previewColors == expectedTest)

        // At +3.05s, override expires and restores live Screen Sync frame immediately
        harness.clock.advance(by: 0.15)
        await session.renderTick()
        #expect(session.isOrientationTestActive == false)
        #expect(session.previewColors == Array(repeating: LEDColor(r: 50, g: 180, b: 90), count: 10))
        let restoredFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(restoredFrame[6..<(restoredFrame.count - 1)]) == [1, 50, 180, 90, 10])
    }

    // Slice 6: Display persistence, switching, permission handling & unplug/replug recovery
    @Test("Selected display persists across launches by UUID and falls back to name, and switching while capturing restarts capture")
    func displayPersistenceAndLiveSwitching() async throws {
        let harness = TestHarness()
        harness.screen.setDisplays([Self.builtInDisplay, Self.externalDisplay])
        let session1 = harness.makeSession()

        await session1.refreshDisplays()
        #expect(session1.availableDisplays.count == 2)
        // Defaults to main display when no display has been saved yet
        #expect(session1.selectedDisplayID == Self.builtInDisplay.displayID)

        // Start capturing built-in, then switch to external while live -> restarts on external
        await session1.startScreenSync()
        #expect(harness.screen.activeDisplayID == Self.builtInDisplay.displayID)

        await session1.selectDisplay(id: Self.externalDisplay.displayID)
        #expect(session1.selectedDisplay == Self.externalDisplay)
        #expect(session1.settings.selectedDisplayUUID == Self.externalDisplay.uuid)
        #expect(session1.settings.selectedDisplayName == Self.externalDisplay.name)
        #expect(harness.screen.activeDisplayID == Self.externalDisplay.displayID)
        #expect(session1.isScreenCaptureRunning == true)

        session1.flushPendingSettingsSave()

        // Relaunch with Studio Display assigned a new CGDirectDisplayID (9) -> matched by UUID
        let renumberedStudio = DisplayDescriptor(
            displayID: 9,
            uuid: "UUID-STUDIO-002",
            name: "Studio Display",
            width: 5120,
            height: 2880,
            isMain: false
        )
        harness.screen.setDisplays([Self.builtInDisplay, renumberedStudio])
        let session2 = harness.makeSession()
        await session2.refreshDisplays()
        #expect(session2.selectedDisplayID == 9)
        await session2.startScreenSync()
        #expect(harness.screen.activeDisplayID == 9)

        // Relaunch where UUID changed/unavailable but localized display name matches -> matched by name
        let nameOnlyStudio = DisplayDescriptor(
            displayID: 11,
            uuid: nil,
            name: "Studio Display",
            width: 5120,
            height: 2880,
            isMain: false
        )
        harness.screen.setDisplays([Self.builtInDisplay, nameOnlyStudio])
        let session3 = harness.makeSession()
        await session3.refreshDisplays()
        #expect(session3.selectedDisplayID == 11)
    }

    @Test("Missing Screen Recording permission blocks silent auto-resume without prompting and surfaces clear status on start")
    func missingScreenRecordingPermissionHandling() async throws {
        struct PermissionDeniedError: LocalizedError {
            var errorDescription: String? { "User declined Screen Recording permission." }
        }

        let harness = TestHarness()
        harness.screen.setPermissionGranted(false)
        harness.screen.setDisplays([Self.builtInDisplay])
        harness.screen.setStartCaptureError(PermissionDeniedError())

        let session = harness.makeSession()
        #expect(session.hasScreenRecordingPermission == false)

        // Silent auto-resume check must NOT call listDisplays or startCapture
        await session.startScreenSync(requireExistingPermission: true)
        #expect(session.isScreenCaptureRunning == false)
        #expect(harness.screen.listDisplaysCallCount == 0)
        #expect(harness.screen.startCaptureCalls.isEmpty)
        let autoMsg = try #require(session.screenSyncError)
        #expect(autoMsg.localizedCaseInsensitiveContains("Screen Recording"))
        #expect(session.statusMessage == autoMsg)

        // Explicit user Start when denied catches error and shows actionable Screen Recording message
        await session.startScreenSync()
        #expect(session.isScreenCaptureRunning == false)
        let explicitMsg = try #require(session.screenSyncError)
        #expect(explicitMsg.localizedCaseInsensitiveContains("Screen Recording"))
    }

    @Test("Unplugging active monitor stops capture cleanly with status and auto-recovers when monitor reconnects")
    func displayUnplugAndReplugRecovery() async throws {
        let harness = TestHarness()
        harness.screen.setDisplays([Self.builtInDisplay, Self.externalDisplay])
        let session = harness.makeSession()
        session.setLEDCount(4)
        session.setScreenSyncStyle(.average)
        session.setScreenSmoothing(0)
        session.setScreenSaturationBoost(0)
        session.setScreenBlackCutoff(0)

        await session.refreshDisplays()
        await session.selectDisplay(id: Self.externalDisplay.displayID)
        await session.startScreenSync()
        harness.screen.emitFrame(Self.makeSolidFrame(r: 255, g: 0, b: 0))
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.red, count: 4))

        // Unplug external monitor while capturing
        harness.screen.emitDisplaysChanged([Self.builtInDisplay])
        // Allow MainActor display-change Task to run
        for _ in 0..<10 {
            if !session.isScreenCaptureRunning { break }
            await Task.yield()
        }

        #expect(session.isScreenCaptureRunning == false)
        #expect(session.latestScreenFrame == nil)
        #expect(session.settings.selectedDisplayUUID == Self.externalDisplay.uuid)
        let detachMsg = try #require(session.screenSyncError)
        #expect(detachMsg.contains(Self.externalDisplay.name))
        #expect(session.statusMessage == detachMsg)

        // Rendering while disconnected safely outputs black
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.black, count: 4))

        // Replug external monitor with a new displayID (5) and same UUID -> auto-recovers capture!
        let repluggedExternal = DisplayDescriptor(
            displayID: 5,
            uuid: Self.externalDisplay.uuid,
            name: Self.externalDisplay.name,
            width: 5120,
            height: 2880,
            isMain: false
        )
        harness.screen.emitDisplaysChanged([Self.builtInDisplay, repluggedExternal])
        for _ in 0..<20 {
            if session.isScreenCaptureRunning && harness.screen.activeDisplayID == 5 { break }
            await Task.yield()
        }

        #expect(session.isScreenCaptureRunning == true)
        #expect(session.selectedDisplayID == 5)
        #expect(harness.screen.activeDisplayID == 5)
        #expect(session.screenSyncError == nil)

        // New frames from recovered display render immediately
        harness.screen.emitFrame(Self.makeSolidFrame(r: 0, g: 255, b: 0))
        await session.renderTick()
        #expect(session.previewColors == Array(repeating: LEDColor.green, count: 4))

        // Stream runtime error stops capture cleanly without crashing
        harness.screen.emitStreamError("Display stream terminated")
        for _ in 0..<10 {
            if !session.isScreenCaptureRunning { break }
            await Task.yield()
        }
        #expect(session.isScreenCaptureRunning == false)
        #expect(session.screenSyncError?.contains("Display stream terminated") == true)
    }

    // Slice 7: bytesPerRow-safe BGRA -> RGB conversion (IOSurface row padding & B/R channel swap)
    @Test("BGRA to RGB converter swaps B and R channels and skips IOSurface bytesPerRow padding cleanly")
    func bgraToRGBRespectsBytesPerRowAndSwapsChannels() throws {
        // 3x2 image: raw row = 12 bytes, padded bytesPerRow = 16 bytes (4 garbage padding bytes per row!)
        let width = 3
        let height = 2
        let bytesPerRow = 16
        var bgra = [UInt8](repeating: 0xEE, count: height * bytesPerRow)

        // Row 0:
        // (0,0) = RGB(10, 20, 30)  -> BGRA(30, 20, 10, 255)
        // (1,0) = RGB(40, 50, 60)  -> BGRA(60, 50, 40, 255)
        // (2,0) = RGB(70, 80, 90)  -> BGRA(90, 80, 70, 255)
        // padding bytes 12..15 = 0xEE (must be ignored!)
        let row0: [UInt8] = [30, 20, 10, 255, 60, 50, 40, 255, 90, 80, 70, 255]
        for (i, b) in row0.enumerated() { bgra[i] = b }

        // Row 1 (starts at byte offset 16):
        // (0,1) = RGB(100, 110, 120) -> BGRA(120, 110, 100, 255)
        // (1,1) = RGB(130, 140, 150) -> BGRA(150, 140, 130, 255)
        // (2,1) = RGB(255, 0, 128)   -> BGRA(128, 0, 255, 255)
        let row1: [UInt8] = [120, 110, 100, 255, 150, 140, 130, 255, 128, 0, 255, 255]
        for (i, b) in row1.enumerated() { bgra[bytesPerRow + i] = b }

        let frame = try #require(
            ScreenSyncRenderer.makeFrameFromBGRA(
                bytes: bgra,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow
            )
        )

        #expect(frame.width == 3)
        #expect(frame.height == 2)
        #expect(frame.rgbBytes == [
            10, 20, 30, 40, 50, 60, 70, 80, 90,
            100, 110, 120, 130, 140, 150, 255, 0, 128
        ])

        // Rejects invalid dimensions or insufficient buffer
        #expect(ScreenSyncRenderer.makeFrameFromBGRA(bytes: bgra, width: 3, height: 2, bytesPerRow: 8) == nil)
        #expect(ScreenSyncRenderer.makeFrameFromBGRA(bytes: [0, 0, 0, 0], width: 3, height: 2, bytesPerRow: 16) == nil)
    }

    @Test("Stream error arriving before display reconfiguration still recovers cleanly when unplugged monitor returns, and capture FPS caps at 30")
    func streamErrorBeforeDisplayRemovalStillRecoversAndCapsFPS() async throws {
        let harness = TestHarness()
        harness.screen.setDisplays([Self.builtInDisplay, Self.externalDisplay])
        let session = harness.makeSession()

        // High strip FPS (60) caps screen capture FPS to 30
        session.setFPS(60)
        await session.refreshDisplays()
        await session.selectDisplay(id: Self.externalDisplay.displayID)
        await session.startScreenSync()
        #expect(harness.screen.startCaptureCalls.last?.fps == 30)

        // Real macOS ordering: SCStreamDelegate didStopWithError fires first, then CGDisplay reconfiguration removes display
        harness.screen.emitStreamError("Stream stopped due to display disconnect")
        for _ in 0..<10 {
            if !session.isScreenCaptureRunning { break }
            await Task.yield()
        }
        #expect(session.isScreenCaptureRunning == false)

        harness.screen.emitDisplaysChanged([Self.builtInDisplay])
        for _ in 0..<10 {
            if session.screenSyncStatus == "Display disconnected" { break }
            await Task.yield()
        }
        #expect(session.screenSyncStatus == "Display disconnected")
        #expect(session.screenSyncError?.contains(Self.externalDisplay.name) == true)

        // Monitor replugged -> auto-recovers capture!
        let replugged = DisplayDescriptor(
            displayID: 7,
            uuid: Self.externalDisplay.uuid,
            name: Self.externalDisplay.name,
            width: 5120,
            height: 2880,
            isMain: false
        )
        harness.screen.emitDisplaysChanged([Self.builtInDisplay, replugged])
        for _ in 0..<20 {
            if session.isScreenCaptureRunning && harness.screen.activeDisplayID == 7 { break }
            await Task.yield()
        }
        #expect(session.isScreenCaptureRunning == true)
        #expect(harness.screen.activeDisplayID == 7)

        // Lower FPS (15) passes through uncapped
        await session.stopScreenSync()
        session.setFPS(15)
        await session.startScreenSync()
        #expect(harness.screen.startCaptureCalls.last?.fps == 15)
    }
}
