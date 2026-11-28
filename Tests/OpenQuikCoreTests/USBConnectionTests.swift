import Foundation
import Testing
@testable import OpenQuikCore

@Suite("USB Connection & Auto-Connect Seam")
@MainActor
struct USBConnectionTests {
    static let hidDevice = USBDeviceDescriptor(
        id: "hid:0x14200000",
        name: "Robobloq LED",
        transportKind: .hid,
        locationID: 0x14200000
    )

    static let secondHIDDevice = USBDeviceDescriptor(
        id: "hid:0x14300000",
        name: "Robobloq LED",
        transportKind: .hid,
        locationID: 0x14300000
    )

    static let serialDevice = USBDeviceDescriptor(
        id: "serial:/dev/cu.usbmodem14201",
        name: "Robobloq Serial",
        transportKind: .serial,
        serialPath: "/dev/cu.usbmodem14201"
    )

    nonisolated static func makeDeviceInfoReply(
        seq: UInt8,
        deviceID: (UInt8, UInt8, UInt8) = (0x00, 0x06, 0x03),
        displayInches: UInt8 = 27,
        ledCount: UInt8 = 63,
        uuid: [UInt8] = [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08],
        fw: (UInt8, UInt8, UInt8) = (1, 8, 2)
    ) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: 24)
        r[0] = 0x52
        r[1] = 0x42
        r[2] = 0x18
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

    static func installAutoDeviceInfoResponder(
        on transport: FakeControllerTransport,
        ledCount: UInt8 = 63,
        fw: (UInt8, UInt8, UInt8) = (1, 8, 2)
    ) {
        transport.setOnSendHID { report, t in
            if report.count >= 5 && report[0] == 0x52 && report[1] == 0x42 && report[4] == 0x82 {
                let reply = makeDeviceInfoReply(seq: report[3], ledCount: ledCount, fw: fw)
                let padded = reply + Array(repeating: UInt8(0), count: 64 - reply.count)
                t.emit(.receivedHIDInputReport(padded))
            }
        }
        transport.setOnSendSerial { bytes, t in
            if bytes.count >= 5 && bytes[0] == 0x52 && bytes[1] == 0x42 && bytes[4] == 0x82 {
                let reply = makeDeviceInfoReply(seq: bytes[3], ledCount: ledCount, fw: fw)
                t.emit(.receivedSerialBytes(reply))
            }
        }
    }

    static func settle(maxYields: Int = 200, until condition: () -> Bool) async {
        for _ in 0..<maxYields {
            if condition() { return }
            await Task.yield()
        }
    }

    // Slice 1: Startup auto-connect prefers saved transport kind and falls back cleanly
    @Test("Startup discovery auto-connects preferring saved HID vs Serial transport and queries device info")
    func startupAutoConnectPrefersSavedTransportKind() async throws {
        // Case A: default preference is HID -> picks HID even when Serial is listed first
        let harnessHID = TestHarness(devices: [Self.serialDevice, Self.hidDevice])
        Self.installAutoDeviceInfoResponder(on: harnessHID.transport, ledCount: 72, fw: (1, 8, 2))
        let sessionHID = harnessHID.makeSession()
        #expect(sessionHID.settings.connType == .hid)

        sessionHID.startDiscovery()
        await Self.settle {
            sessionHID.connectionState == .connected(Self.hidDevice) && sessionHID.deviceInfo != nil
        }

        #expect(sessionHID.connectionState == .connected(Self.hidDevice))
        #expect(harnessHID.transport.openedDevice == Self.hidDevice)
        #expect(sessionHID.deviceInfo?.ledCount == 72)
        #expect(sessionHID.settings.ledCount == 72)
        #expect(sessionHID.previewColors.count == 72)
        #expect(sessionHID.settings.transport == .sc)

        // Case B: saved preference is Serial -> picks Serial even when HID is listed first
        var serialPrefs = AppSettings.default
        serialPrefs.connType = .serial
        let encoded = try JSONEncoder().encode(serialPrefs)
        let harnessSerial = TestHarness(
            devices: [Self.hidDevice, Self.serialDevice],
            initialSettingsData: encoded
        )
        Self.installAutoDeviceInfoResponder(on: harnessSerial.transport, ledCount: 45, fw: (1, 0, 2))
        let sessionSerial = harnessSerial.makeSession()

        sessionSerial.startDiscovery()
        await Self.settle {
            sessionSerial.connectionState == .connected(Self.serialDevice) && sessionSerial.deviceInfo != nil
        }

        #expect(sessionSerial.connectionState == .connected(Self.serialDevice))
        #expect(harnessSerial.transport.openedDevice == Self.serialDevice)
        #expect(sessionSerial.deviceInfo?.ledCount == 45)
        #expect(sessionSerial.settings.transport == .rb)
    }

    @Test("Startup discovery falls back to alternate transport when preferred variant is absent without clobbering preference")
    func startupAutoConnectFallbackPreservesPreference() async throws {
        // Preferred HID, only Serial attached -> connects to Serial, preserves .hid preference
        let harnessA = TestHarness(devices: [Self.serialDevice])
        Self.installAutoDeviceInfoResponder(on: harnessA.transport, ledCount: 60, fw: (1, 5, 0))
        let sessionA = harnessA.makeSession()
        #expect(sessionA.settings.connType == .hid)

        sessionA.startDiscovery()
        await Self.settle {
            sessionA.connectionState == .connected(Self.serialDevice) && sessionA.deviceInfo != nil
        }

        #expect(sessionA.connectionState == .connected(Self.serialDevice))
        #expect(sessionA.settings.connType == .hid)

        // Preferred Serial, only HID attached -> connects to HID, preserves .serial preference
        var serialPrefs = AppSettings.default
        serialPrefs.connType = .serial
        let encoded = try JSONEncoder().encode(serialPrefs)
        let harnessB = TestHarness(devices: [Self.hidDevice], initialSettingsData: encoded)
        Self.installAutoDeviceInfoResponder(on: harnessB.transport, ledCount: 63, fw: (1, 8, 2))
        let sessionB = harnessB.makeSession()

        sessionB.startDiscovery()
        await Self.settle {
            sessionB.connectionState == .connected(Self.hidDevice) && sessionB.deviceInfo != nil
        }

        #expect(sessionB.connectionState == .connected(Self.hidDevice))
        #expect(sessionB.settings.connType == .serial)
    }

    // Slice 2: USB hot-plug attach, unplug, and automatic reconnect (plus manual disconnect suppression)
    @Test("Hot-plug attaches controller after empty launch, handles unplug cleanup, and auto-reconnects on replug")
    func hotPlugAttachDisconnectAndAutoReconnect() async throws {
        let harness = TestHarness(devices: [])
        Self.installAutoDeviceInfoResponder(on: harness.transport, ledCount: 50, fw: (1, 8, 2))
        let session = harness.makeSession()
        session.startRenderLoop()
        session.startDiscovery()

        #expect(session.connectionState == .disconnected)
        #expect(harness.lifecycle.streamingActivityActive == false)

        // Plug in HID controller
        harness.transport.emit(.devicesChanged([Self.hidDevice]))
        await Self.settle {
            session.connectionState == .connected(Self.hidDevice) && session.deviceInfo != nil
        }

        #expect(session.connectionState == .connected(Self.hidDevice))
        #expect(harness.lifecycle.streamingActivityActive == true)
        #expect(session.deviceInfo?.ledCount == 50)

        // Render a frame to verify streaming works
        session.setStaticColor(.red)
        await session.renderTick()
        #expect(session.stats.bytesPerFrame > 0)

        // Physically unplug controller (device disappears from attached list)
        harness.transport.emit(.devicesChanged([]))
        await Self.settle { session.connectionState == .disconnected }

        #expect(session.connectionState == .disconnected)
        #expect(session.deviceInfo == nil)
        #expect(session.stats == TelemetryStats(sentFPS: 0, bytesPerFrame: 0))
        #expect(harness.transport.openedDevice == nil)
        #expect(harness.lifecycle.streamingActivityActive == false)

        // Plug controller back in (even at a new USB locationID after hub wake)
        harness.transport.clearSent()
        Self.installAutoDeviceInfoResponder(on: harness.transport, ledCount: 50, fw: (1, 8, 2))
        harness.transport.emit(.devicesChanged([Self.secondHIDDevice]))
        await Self.settle {
            session.connectionState == .connected(Self.secondHIDDevice) && session.deviceInfo != nil
        }

        #expect(session.connectionState == .connected(Self.secondHIDDevice))
        #expect(harness.transport.openedDevice == Self.secondHIDDevice)
        #expect(harness.lifecycle.streamingActivityActive == true)

        // Frame cache was invalidated across reconnect so next tick immediately transmits
        harness.transport.clearSent()
        await session.renderTick()
        #expect(!harness.transport.sentHIDReports.isEmpty)
    }

    @Test("Manual disconnect suppresses hot-plug auto-connect until user explicitly reconnects")
    func manualDisconnectSuppressesAutoReconnectUntilExplicitConnect() async throws {
        let harness = TestHarness(devices: [Self.hidDevice])
        Self.installAutoDeviceInfoResponder(on: harness.transport, ledCount: 63, fw: (1, 8, 2))
        let session = harness.makeSession()
        session.startDiscovery()

        await Self.settle {
            session.connectionState == .connected(Self.hidDevice) && session.deviceInfo != nil
        }
        #expect(session.connectionState == .connected(Self.hidDevice))

        // User explicitly clicks Disconnect
        await session.disconnect()
        #expect(session.connectionState == .disconnected)

        // Another controller appears while manually disconnected -> must stay disconnected
        harness.transport.emit(.devicesChanged([Self.hidDevice, Self.serialDevice]))
        for _ in 0..<25 { await Task.yield() }
        #expect(session.connectionState == .disconnected)
        #expect(session.attachedDevices.count == 2)

        // User explicitly clicks Connect -> reconnects and re-enables auto-reconnect
        let reconnected = await session.connectPreferredDevice()
        #expect(reconnected == true)
        #expect(session.connectionState == .connected(Self.hidDevice))

        // Unexpected transport disconnect + replug now auto-reconnects again
        harness.transport.emit(.disconnected(deviceID: Self.hidDevice.id, errorDescription: "USB hub power lost"))
        await Self.settle { session.connectionState == .disconnected }
        #expect(session.statusMessage == "USB hub power lost")

        harness.transport.emit(.devicesChanged([Self.serialDevice]))
        for _ in 0..<10 { await Task.yield() }
        harness.transport.emit(.devicesChanged([Self.serialDevice, Self.hidDevice]))
        await Self.settle {
            session.connectionState == .connected(Self.hidDevice) && session.deviceInfo != nil
        }

        #expect(session.connectionState == .connected(Self.hidDevice))
        #expect(session.statusMessage == nil)
    }

    // Slice 3: Multi-device switching, live attach without disruption & duplicate-name menu disambiguation
    @Test("Multi-device switching closes prior strip, queries new device info, updates preference, and streams over new transport")
    func multiDeviceSwitchingUpdatesDeviceInfoAndStreams() async throws {
        let harness = TestHarness(devices: [Self.hidDevice, Self.serialDevice])
        harness.transport.setOnSendHID { report, t in
            if report.count >= 5 && report[0] == 0x52 && report[1] == 0x42 && report[4] == 0x82 {
                let reply = Self.makeDeviceInfoReply(seq: report[3], deviceID: (0x00, 0x06, 0x03), ledCount: 72, fw: (1, 8, 2))
                t.emit(.receivedHIDInputReport(reply + Array(repeating: 0, count: 40)))
            }
        }
        harness.transport.setOnSendSerial { bytes, t in
            if bytes.count >= 5 && bytes[0] == 0x52 && bytes[1] == 0x42 && bytes[4] == 0x82 {
                let reply = Self.makeDeviceInfoReply(seq: bytes[3], deviceID: (0x00, 0x01, 0x09), ledCount: 30, fw: (1, 0, 2))
                t.emit(.receivedSerialBytes(reply))
            }
        }

        let session = harness.makeSession()
        session.startDiscovery()
        await Self.settle {
            session.connectionState == .connected(Self.hidDevice) && session.deviceInfo?.ledCount == 72
        }

        // Plugging a third device while already connected keeps current HID strip uninterrupted
        harness.transport.emit(.devicesChanged([Self.hidDevice, Self.secondHIDDevice, Self.serialDevice]))
        for _ in 0..<15 { await Task.yield() }
        #expect(session.connectionState == .connected(Self.hidDevice))
        #expect(session.attachedDevices.count == 3)
        #expect(harness.transport.openHistory == [Self.hidDevice])

        // Verify duplicate-name HID controllers are disambiguated in device switcher menu labels
        let devices = session.attachedDevices
        #expect(Self.hidDevice.menuLabel(among: devices) == "Robobloq LED (USB-HID) — 0x14200000")
        #expect(Self.secondHIDDevice.menuLabel(among: devices) == "Robobloq LED (USB-HID) — 0x14300000")
        #expect(Self.serialDevice.menuLabel(among: devices) == "Robobloq Serial (USB-Serial)")

        // Switch active controller to Serial
        session.setStaticColor(.green)
        try await session.connect(to: Self.serialDevice, queryDeviceInfo: true)

        #expect(harness.transport.closeCount == 1)
        #expect(session.connectionState == .connected(Self.serialDevice))
        #expect(session.deviceInfo?.deviceID == "000109")
        #expect(session.deviceInfo?.ledCount == 30)
        #expect(session.settings.ledCount == 30)
        #expect(session.previewColors.count == 30)
        #expect(session.settings.transport == .rb)
        #expect(session.settings.connType == .serial)

        // Render tick now transmits RB 0x86 frame over Serial (not HID)
        harness.transport.clearSent()
        await session.renderTick()
        #expect(harness.transport.sentHIDReports.isEmpty)
        let serialFrame = try #require(harness.transport.sentSerialFrames.last)
        #expect(Array(serialFrame[0..<2]) == [0x52, 0x42])
        #expect(serialFrame[4] == 0x86)
        #expect(Array(serialFrame[5..<10]) == [1, 0, 255, 0, 30])
    }

    // Slice 4: Stale 0x82 reply filtering across HID reports & fragmented Serial RX
    @Test("readDeviceInfo discards pre-queued stale HID replies, trims non-zero trailing garbage, and waits for exact seq match")
    func staleHIDRepliesWithTrailingGarbageAreFiltered() async throws {
        let harness = TestHarness(devices: [Self.hidDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.hidDevice, queryDeviceInfo: false)

        // Pre-existing stale reply sitting in RX buffer before query starts
        let preExistingStale = Self.makeDeviceInfoReply(seq: 2, ledCount: 11, fw: (1, 0, 0))
        harness.transport.emit(.receivedHIDInputReport(preExistingStale + Array(repeating: 0, count: 40)))

        // When 0x82 is sent: immediately emit a stale seq=99 HID report with non-zero trailing garbage
        // after byte 24, then emit the real seq=2 HID report 40 ms later
        let clock = harness.clock
        harness.transport.setOnSendHID { report, transport in
            guard report.count >= 5, report[0] == 0x52, report[1] == 0x42, report[4] == 0x82 else { return }
            let reqSeq = report[3]
            let staleQueued = Self.makeDeviceInfoReply(seq: 99, ledCount: 22, fw: (1, 0, 1))
            let staleReportWithGarbage = staleQueued + Array(repeating: UInt8(0xAA), count: 40)
            transport.emit(.receivedHIDInputReport(staleReportWithGarbage))

            let fresh = Self.makeDeviceInfoReply(seq: reqSeq, deviceID: (0xAB, 0xCD, 0xEF), ledCount: 84, fw: (1, 8, 5))
            let freshReportWithGarbage = fresh + Array(repeating: UInt8(0xFF), count: 40)
            _ = clock.scheduleOnce(delayMilliseconds: 40) {
                transport.emit(.receivedHIDInputReport(freshReportWithGarbage))
            }
        }

        let t0 = harness.clock.now
        let info = await session.readDeviceInfo()
        let elapsed = harness.clock.now - t0

        let resolved = try #require(info)
        #expect(resolved.deviceID == "abcdef")
        #expect(resolved.ledCount == 84)
        #expect(resolved.firmwareVersion == "1.8.5")
        #expect(session.settings.ledCount == 84)
        #expect(session.previewColors.count == 84)
        #expect(session.settings.transport == .sc)
        // Resolved right after the 40ms arrival rather than waiting full 300ms timeout
        #expect(elapsed >= 0.04 && elapsed < 0.15)
    }

    @Test("readDeviceInfo reassembles fragmented serial 0x82 reply preceded by noise and stale frames")
    func fragmentedSerialDeviceInfoReassembly() async throws {
        let harness = TestHarness(devices: [Self.serialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.serialDevice, queryDeviceInfo: false)

        let clock = harness.clock
        harness.transport.setOnSendSerial { bytes, transport in
            guard bytes.count >= 5, bytes[0] == 0x52, bytes[1] == 0x42, bytes[4] == 0x82 else { return }
            let reqSeq = bytes[3]
            let noise: [UInt8] = [0x00, 0x52, 0x42, 0x06, 0x01, 0x85, 0x99]
            let stale = Self.makeDeviceInfoReply(seq: 77, ledCount: 12, fw: (1, 0, 0))
            let fresh = Self.makeDeviceInfoReply(seq: reqSeq, deviceID: (0x01, 0x02, 0x03), ledCount: 55, fw: (1, 2, 0))

            // Deliver noise + stale + first 10 bytes of fresh immediately
            transport.emit(.receivedSerialBytes(noise + stale + Array(fresh[0..<10])))
            // Deliver remaining 14 bytes of fresh 20 ms later
            _ = clock.scheduleOnce(delayMilliseconds: 20) {
                transport.emit(.receivedSerialBytes(Array(fresh[10..<24])))
            }
        }

        let info = try #require(await session.readDeviceInfo())
        #expect(info.deviceID == "010203")
        #expect(info.ledCount == 55)
        #expect(info.firmwareVersion == "1.2.0")
        #expect(session.settings.transport == .sc)
    }

    // Slice 5: Open & write error recovery (fallback, transient retry, fatal/persistent disconnect & replug recovery)
    @Test("Open failure on preferred HID falls back to attached Serial controller without losing preference")
    func openFailureFallsBackToSecondaryController() async throws {
        let harness = TestHarness(devices: [Self.hidDevice, Self.serialDevice])
        Self.installAutoDeviceInfoResponder(on: harness.transport, ledCount: 40, fw: (1, 8, 2))
        let failingID = Self.hidDevice.id
        harness.transport.setOnOpen { device in
            if device.id == failingID {
                throw USBTransportError.openFailed(deviceName: device.name, reason: "Exclusive access denied")
            }
        }

        let session = harness.makeSession()
        session.setDebugLogEnabled(true)
        session.startDiscovery()

        await Self.settle {
            session.connectionState == .connected(Self.serialDevice) && session.deviceInfo != nil
        }

        #expect(session.connectionState == .connected(Self.serialDevice))
        #expect(session.deviceInfo?.ledCount == 40)
        #expect(session.statusMessage == nil)
        #expect(session.settings.connType == .hid)
        #expect(session.debugLog.contains(where: { $0.message.contains("Connect failed") }))
    }

    @Test("Open failure with no fallback surfaces status error and recovers on subsequent retry")
    func openFailureWithNoFallbackRecoversOnRetry() async throws {
        let harness = TestHarness(devices: [Self.hidDevice])
        Self.installAutoDeviceInfoResponder(on: harness.transport, ledCount: 63, fw: (1, 8, 2))
        harness.transport.setOnOpen { device in
            throw USBTransportError.openFailed(deviceName: device.name, reason: "Device busy")
        }

        let session = harness.makeSession()
        session.startRenderLoop()
        let firstAttempt = await session.connectPreferredDevice()
        #expect(firstAttempt == false)
        #expect(session.connectionState == .disconnected)
        #expect(session.statusMessage?.contains("Device busy") == true)
        #expect(harness.lifecycle.streamingActivityActive == false)

        // Clear error and retry -> connects cleanly and clears status message
        harness.transport.setOnOpen(nil)
        let secondAttempt = await session.connectPreferredDevice()
        #expect(secondAttempt == true)
        #expect(session.connectionState == .connected(Self.hidDevice))
        #expect(session.statusMessage == nil)
        #expect(harness.lifecycle.streamingActivityActive == true)
    }

    @Test("Transient write error retries frame on next tick; fatal or persistent write errors disconnect cleanly and recover on replug")
    func transientAndFatalWriteErrorRecovery() async throws {
        let harness = TestHarness(devices: [Self.hidDevice])
        Self.installAutoDeviceInfoResponder(on: harness.transport, ledCount: 3, fw: (1, 8, 2))
        let session = harness.makeSession()
        session.setDebugLogEnabled(true)
        session.startRenderLoop()
        session.startDiscovery()

        await Self.settle {
            session.connectionState == .connected(Self.hidDevice) && session.deviceInfo != nil
        }

        session.setStaticColor(.red)
        harness.transport.clearSent()

        // 1. Single transient write failure -> stays connected, does NOT poison dedup cache
        harness.transport.setOnWriteError {
            throw USBTransportError.writeFailed(reason: "Pipe stalled")
        }
        await session.renderTick()
        #expect(session.connectionState == .connected(Self.hidDevice))
        #expect(harness.transport.sentHIDReports.isEmpty)
        #expect(session.debugLog.contains(where: { $0.message.contains("Pipe stalled") }))

        // Next tick succeeds with the SAME static red color (proving dedup cache wasn't poisoned!)
        harness.transport.setOnWriteError(nil)
        await session.renderTick()
        #expect(harness.transport.sentHIDReports.count == 1)
        #expect(session.stats.bytesPerFrame == 12)

        // 2. Three consecutive transient write errors -> drops broken link cleanly
        harness.transport.setOnWriteError {
            throw USBTransportError.writeFailed(reason: "I/O timeout")
        }
        session.setStaticColor(.blue)
        await session.renderTick()
        #expect(session.connectionState == .connected(Self.hidDevice))
        await session.renderTick()
        #expect(session.connectionState == .connected(Self.hidDevice))
        await session.renderTick()
        #expect(session.connectionState == .disconnected)
        #expect(session.deviceInfo == nil)
        #expect(session.stats == TelemetryStats(sentFPS: 0, bytesPerFrame: 0))
        #expect(harness.transport.openedDevice == nil)
        #expect(harness.lifecycle.streamingActivityActive == false)
        #expect(session.statusMessage?.contains("I/O timeout") == true)

        // 3. Hot-plug replug recovers automatically and resumes streaming
        harness.transport.setOnWriteError(nil)
        harness.transport.emit(.devicesChanged([]))
        await Self.settle { session.attachedDevices.isEmpty }
        harness.transport.emit(.devicesChanged([Self.hidDevice]))
        await Self.settle {
            session.connectionState == .connected(Self.hidDevice) && session.deviceInfo != nil
        }
        #expect(session.connectionState == .connected(Self.hidDevice))
        #expect(session.statusMessage == nil)

        // 4. Immediate fatal disconnect error on write drops on the first error
        harness.transport.setOnWriteError {
            throw USBTransportError.deviceDisconnected("Device unplugged")
        }
        session.setStaticColor(.green)
        await session.renderTick()
        #expect(session.connectionState == .disconnected)
        #expect(harness.transport.openedDevice == nil)
        #expect(session.statusMessage?.contains("Device unplugged") == true)
    }

    // Slice 6: Edge cases — switching when target open fails, mid-readDeviceInfo disconnect, active unplug with idle sibling
    @Test("Switching to a controller that fails to open cleans up prior device and allows reconnecting cleanly")
    func switchingToFailingTargetCleansUpAndRecovers() async throws {
        let harness = TestHarness(devices: [Self.hidDevice, Self.serialDevice])
        Self.installAutoDeviceInfoResponder(on: harness.transport, ledCount: 63, fw: (1, 8, 2))
        let session = harness.makeSession()
        session.startRenderLoop()

        try await session.connect(to: Self.hidDevice, queryDeviceInfo: true)
        #expect(session.connectionState == .connected(Self.hidDevice))
        #expect(harness.lifecycle.streamingActivityActive == true)

        let serialID = Self.serialDevice.id
        harness.transport.setOnOpen { device in
            if device.id == serialID {
                throw USBTransportError.openFailed(deviceName: device.name, reason: "Port busy")
            }
        }

        await #expect(throws: USBTransportError.self) {
            try await session.connect(to: Self.serialDevice, queryDeviceInfo: true)
        }

        #expect(session.connectionState == .disconnected)
        #expect(session.deviceInfo == nil)
        #expect(harness.lifecycle.streamingActivityActive == false)
        #expect(session.statusMessage?.contains("Port busy") == true)

        // User can reconnect to HID right away
        try await session.connect(to: Self.hidDevice, queryDeviceInfo: true)
        #expect(session.connectionState == .connected(Self.hidDevice))
        #expect(session.statusMessage == nil)
        #expect(harness.lifecycle.streamingActivityActive == true)
    }

    @Test("Unplugging active controller while an idle sibling remains does not hijack sibling and reconnects when replugged")
    func unplugActiveWithIdleSiblingWaitsForReplug() async throws {
        let harness = TestHarness(devices: [Self.hidDevice, Self.serialDevice])
        Self.installAutoDeviceInfoResponder(on: harness.transport, ledCount: 63, fw: (1, 8, 2))
        let session = harness.makeSession()
        session.startDiscovery()

        await Self.settle {
            session.connectionState == .connected(Self.hidDevice) && session.deviceInfo != nil
        }

        // Unplug active HID while Serial remains attached
        harness.transport.emit(.devicesChanged([Self.serialDevice]))
        await Self.settle { session.connectionState == .disconnected }
        for _ in 0..<20 { await Task.yield() }

        #expect(session.connectionState == .disconnected)
        #expect(session.attachedDevices == [Self.serialDevice])

        // Replug HID -> auto-reconnects to HID
        harness.transport.emit(.devicesChanged([Self.serialDevice, Self.hidDevice]))
        await Self.settle {
            session.connectionState == .connected(Self.hidDevice) && session.deviceInfo != nil
        }
        #expect(session.connectionState == .connected(Self.hidDevice))
    }

    @Test("Disconnecting during an in-flight readDeviceInfo aborts cleanly without leaving streaming paused")
    func disconnectDuringReadDeviceInfoAbortsCleanly() async throws {
        let harness = TestHarness(devices: [Self.serialDevice])
        let session = harness.makeSession()
        try await session.connect(to: Self.serialDevice, queryDeviceInfo: false)

        // Hold 0x82 write so we can disconnect mid-query
        harness.transport.setHoldWrites(true)
        let queryTask = Task { await session.readDeviceInfo() }
        while harness.transport.inFlightWriteCount == 0 {
            await Task.yield()
        }

        await session.disconnect()
        harness.transport.setHoldWrites(false)
        harness.transport.releaseAllHeldWrites()

        let result = await queryTask.value
        #expect(result == nil)
        #expect(session.connectionState == .disconnected)
        #expect(session.deviceInfo == nil)

        // Reconnecting afterward streams normally (streamingPauseCount was properly balanced)
        try await session.connect(to: Self.serialDevice, queryDeviceInfo: false)
        harness.transport.clearSent()
        session.setLEDCount(2)
        session.setTransport(.sc)
        session.setStaticColor(.red)
        await session.renderTick()
        #expect(harness.transport.sentSerialFrames.count == 1)
    }

    @Test("Transport diagnostic events surface in Debug Log when logging is enabled and stay silent when disabled")
    func transportDiagnosticEventsSurfaceInDebugLog() async {
        let harness = TestHarness(devices: [Self.hidDevice])
        let session = harness.makeSession()

        // Logging disabled -> ignored
        harness.transport.emit(.diagnostic("HID opened exclusively (seized)"))
        for _ in 0..<5 { await Task.yield() }
        #expect(session.debugLog.isEmpty)

        // Logging enabled -> recorded verbatim
        session.setDebugLogEnabled(true)
        harness.transport.emit(.diagnostic("HID exclusive seize failed (IOReturn(0xe00002c5)); opened shared"))
        await Self.settle { !session.debugLog.isEmpty }
        #expect(session.debugLog.map(\.message) == [
            "HID exclusive seize failed (IOReturn(0xe00002c5)); opened shared"
        ])
    }
}
