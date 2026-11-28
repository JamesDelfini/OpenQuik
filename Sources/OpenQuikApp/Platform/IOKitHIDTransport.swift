import Foundation
import IOKit
import IOKit.hid
import OpenQuikCore
import os

final class IOKitHIDTransport: @unchecked Sendable {
    private static let vendorUsagePage = 0xFF00
    private static let vendorUsage = 1

    private final class HIDInputBuffer: @unchecked Sendable {
        let pointer: UnsafeMutablePointer<UInt8>
        let capacity: Int
        private var isDeallocated = false

        init(capacity: Int) {
            self.capacity = capacity
            self.pointer = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
            self.pointer.initialize(repeating: 0, count: capacity)
        }

        func deallocateIfNeeded() {
            guard !isDeallocated else { return }
            isDeallocated = true
            pointer.deinitialize(count: capacity)
            pointer.deallocate()
        }

        deinit {
            deallocateIfNeeded()
        }
    }

    private struct MatchedEntry {
        let descriptor: USBDeviceDescriptor
        let device: IOHIDDevice
    }

    private final class ActiveConnection: @unchecked Sendable {
        let descriptor: USBDeviceDescriptor
        let device: IOHIDDevice
        let rxBuffer: HIDInputBuffer
        let closeGroup: DispatchGroup
        var isClosing: Bool = false

        init(
            descriptor: USBDeviceDescriptor,
            device: IOHIDDevice,
            rxBuffer: HIDInputBuffer,
            closeGroup: DispatchGroup
        ) {
            self.descriptor = descriptor
            self.device = device
            self.rxBuffer = rxBuffer
            self.closeGroup = closeGroup
        }
    }

    private let lock = OSAllocatedUnfairLock()
    private let logger = Logger(subsystem: AppBranding.bundleIdentifier, category: "HID")
    private var manager: IOHIDManager?
    private var matchedByID: [String: MatchedEntry] = [:]
    private var activeConnection: ActiveConnection?
    private var onDevicesChanged: (@Sendable ([USBDeviceDescriptor]) -> Void)?
    private var onInputReport: (@Sendable ([UInt8]) -> Void)?
    private var onDisconnected: (@Sendable (String, String?) -> Void)?
    private var onDiagnostic: (@Sendable (String) -> Void)?

    private let eventQueue = DispatchQueue(
        label: "\(AppBranding.bundleIdentifier).hid.events",
        qos: .userInitiated
    )
    private let writeQueue = DispatchQueue(
        label: "\(AppBranding.bundleIdentifier).hid.write",
        qos: .userInteractive
    )

    var attachedDevices: [USBDeviceDescriptor] {
        lock.withLockUnchecked {
            matchedByID.values.map(\.descriptor).sorted { $0.id < $1.id }
        }
    }

    func setCallbacks(
        onDevicesChanged: @escaping @Sendable ([USBDeviceDescriptor]) -> Void,
        onInputReport: @escaping @Sendable ([UInt8]) -> Void,
        onDisconnected: @escaping @Sendable (String, String?) -> Void,
        onDiagnostic: (@Sendable (String) -> Void)? = nil
    ) {
        lock.withLockUnchecked {
            self.onDevicesChanged = onDevicesChanged
            self.onInputReport = onInputReport
            self.onDisconnected = onDisconnected
            self.onDiagnostic = onDiagnostic
        }
    }

    func startDiscovery() {
        let alreadyRunning = lock.withLockUnchecked { manager != nil }
        guard !alreadyRunning else { return }

        let newManager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDVendorIDKey: USBDeviceDescriptor.robobloqVendorID,
            kIOHIDProductIDKey: USBDeviceDescriptor.hidProductID,
            kIOHIDPrimaryUsagePageKey: Self.vendorUsagePage,
            kIOHIDPrimaryUsageKey: Self.vendorUsage
        ]
        IOHIDManagerSetDeviceMatching(newManager, matching as CFDictionary)

        // Retain self for the lifetime of the active IOHIDManager; released inside cancel handler.
        let retainedContext = Unmanaged.passRetained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(newManager, hidDeviceMatchedCallback, retainedContext)
        IOHIDManagerRegisterDeviceRemovalCallback(newManager, hidDeviceRemovedCallback, retainedContext)
        IOHIDManagerSetDispatchQueue(newManager, eventQueue)
        IOHIDManagerSetCancelHandler(newManager) {
            // Keep manager strongly retained until cancellation completes, then release context.
            _ = newManager
            Unmanaged<IOKitHIDTransport>.fromOpaque(retainedContext).release()
        }

        lock.withLockUnchecked {
            self.manager = newManager
        }
        IOHIDManagerActivate(newManager)
    }

    func stopDiscovery() {
        let (existingManager, existingActive): (IOHIDManager?, ActiveConnection?) = lock.withLockUnchecked {
            let m = self.manager
            self.manager = nil
            self.matchedByID.removeAll()
            let conn = self.activeConnection
            conn?.isClosing = true
            self.activeConnection = nil
            return (m, conn)
        }

        if let existingActive {
            IOHIDDeviceCancel(existingActive.device)
        }
        if let existingManager {
            IOHIDManagerCancel(existingManager)
        }
    }

    func open(device descriptor: USBDeviceDescriptor) async throws {
        await close()

        let matchedDevice: IOHIDDevice? = lock.withLockUnchecked {
            matchedByID[descriptor.id]?.device
        }
        guard let matchedDevice else {
            throw USBTransportError.deviceNotFound(descriptor.name)
        }

        let service = IOHIDDeviceGetService(matchedDevice)
        guard service != MACH_PORT_NULL,
              let hidDevice = IOHIDDeviceCreate(kCFAllocatorDefault, service) else {
            throw USBTransportError.openFailed(
                deviceName: descriptor.name,
                reason: "Could not create HID device instance for service"
            )
        }

        // Prefer exclusive ownership of the vendor lighting collection (0xFF00 / 1) so other
        // HID clients (e.g. a lingering browser OpenDX tab) cannot interleave conflicting frames;
        // fall back cleanly to shared open if seizure is unavailable.
        let seizeResult = IOHIDDeviceOpen(hidDevice, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        let openResult: IOReturn
        let openDiagnostic: String
        if seizeResult == kIOReturnSuccess {
            openResult = seizeResult
            openDiagnostic = "HID opened exclusively (seized) for \(descriptor.name)"
            logger.info("HID opened exclusively (seized) for \(descriptor.name, privacy: .public)")
        } else {
            openResult = IOHIDDeviceOpen(hidDevice, IOOptionBits(kIOHIDOptionsTypeNone))
            let seizeCode = Self.formatIOReturn(seizeResult)
            openDiagnostic = "HID exclusive seize failed (\(seizeCode)); opened shared for \(descriptor.name) — close other OpenDX/HID apps if strip flickers"
            logger.warning("HID exclusive seize failed (\(seizeCode, privacy: .public)); opened shared for \(descriptor.name, privacy: .public)")
        }
        guard openResult == kIOReturnSuccess else {
            throw USBTransportError.openFailed(
                deviceName: descriptor.name,
                reason: Self.formatIOReturn(openResult)
            )
        }
        let diagnosticCallback: (@Sendable (String) -> Void)? = lock.withLockUnchecked { onDiagnostic }
        diagnosticCallback?(openDiagnostic)

        let rxBuffer = HIDInputBuffer(capacity: WireProtocol.hidReportSize)
        let closeGroup = DispatchGroup()
        closeGroup.enter()

        let connection = ActiveConnection(
            descriptor: descriptor,
            device: hidDevice,
            rxBuffer: rxBuffer,
            closeGroup: closeGroup
        )

        // Retain self until device cancel handler completes so the C callback context stays valid.
        let retainedContext = Unmanaged.passRetained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(
            hidDevice,
            rxBuffer.pointer,
            WireProtocol.hidReportSize,
            hidInputReportCallback,
            retainedContext
        )
        IOHIDDeviceSetDispatchQueue(hidDevice, eventQueue)
        IOHIDDeviceSetCancelHandler(hidDevice) {
            IOHIDDeviceClose(hidDevice, IOOptionBits(kIOHIDOptionsTypeNone))
            rxBuffer.deallocateIfNeeded()
            closeGroup.leave()
            Unmanaged<IOKitHIDTransport>.fromOpaque(retainedContext).release()
        }

        lock.withLockUnchecked {
            self.activeConnection = connection
        }
        IOHIDDeviceActivate(hidDevice)
    }

    func close() async {
        let existingActive: ActiveConnection? = lock.withLockUnchecked {
            guard let conn = self.activeConnection else { return nil }
            conn.isClosing = true
            self.activeConnection = nil
            return conn
        }
        guard let existingActive else { return }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            existingActive.closeGroup.notify(queue: eventQueue) {
                continuation.resume()
            }
            IOHIDDeviceCancel(existingActive.device)
        }
    }

    func sendHIDOutputReport(_ report: [UInt8]) async throws {
        guard !report.isEmpty else { return }
        let chunks: [[UInt8]]
        if report.count == WireProtocol.hidReportSize {
            chunks = [report]
        } else {
            chunks = WireProtocol.splitHIDOutputReports(report)
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writeQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: USBTransportError.notConnected)
                    return
                }
                let active: ActiveConnection? = self.lock.withLockUnchecked {
                    guard let conn = self.activeConnection, !conn.isClosing else { return nil }
                    return conn
                }
                guard let active else {
                    continuation.resume(throwing: USBTransportError.notConnected)
                    return
                }

                for (index, chunk) in chunks.enumerated() {
                    let result: IOReturn = chunk.withUnsafeBytes { rawBuffer in
                        guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                            return kIOReturnBadArgument
                        }
                        return IOHIDDeviceSetReport(
                            active.device,
                            kIOHIDReportTypeOutput,
                            0,
                            base,
                            WireProtocol.hidReportSize
                        )
                    }
                    if result != kIOReturnSuccess {
                        let reason = Self.formatIOReturn(result)
                        if Self.isDisconnectIOReturn(result) {
                            continuation.resume(throwing: USBTransportError.deviceDisconnected(reason))
                        } else {
                            continuation.resume(throwing: USBTransportError.writeFailed(reason: reason))
                        }
                        return
                    }
                    if index + 1 < chunks.count {
                        usleep(useconds_t(WireProtocol.hidContinuationDelayMilliseconds * 1000))
                    }
                }
                continuation.resume()
            }
        }
    }

    fileprivate func handleDeviceMatched(_ device: IOHIDDevice) {
        guard Self.isVendorLightingInterface(device) else { return }
        let descriptor = Self.makeDescriptor(for: device)

        let (snapshot, callback): ([USBDeviceDescriptor], (@Sendable ([USBDeviceDescriptor]) -> Void)?) = lock.withLockUnchecked {
            matchedByID[descriptor.id] = MatchedEntry(descriptor: descriptor, device: device)
            let devices = matchedByID.values.map(\.descriptor).sorted { $0.id < $1.id }
            return (devices, onDevicesChanged)
        }
        callback?(snapshot)
    }

    fileprivate func handleDeviceRemoved(_ device: IOHIDDevice) {
        let removedID = Self.makeDescriptor(for: device).id

        let (snapshot, devicesCallback, disconnectedActive, disconnectedCallback): (
            [USBDeviceDescriptor],
            (@Sendable ([USBDeviceDescriptor]) -> Void)?,
            ActiveConnection?,
            (@Sendable (String, String?) -> Void)?
        ) = lock.withLockUnchecked {
            if matchedByID.removeValue(forKey: removedID) == nil {
                if let pair = matchedByID.first(where: { CFEqual($0.value.device, device) }) {
                    matchedByID.removeValue(forKey: pair.key)
                }
            }
            let devices = matchedByID.values.map(\.descriptor).sorted { $0.id < $1.id }
            var activeToCancel: ActiveConnection?
            if let active = activeConnection, !active.isClosing,
               active.descriptor.id == removedID || !matchedByID.keys.contains(active.descriptor.id) {
                active.isClosing = true
                activeConnection = nil
                activeToCancel = active
            }
            return (devices, onDevicesChanged, activeToCancel, onDisconnected)
        }

        if let disconnectedActive {
            IOHIDDeviceCancel(disconnectedActive.device)
            disconnectedCallback?(disconnectedActive.descriptor.id, "USB-HID controller unplugged")
        }
        devicesCallback?(snapshot)
    }

    fileprivate func handleInputReport(
        sender: IOHIDDevice,
        bytes: [UInt8]
    ) {
        let callback: (@Sendable ([UInt8]) -> Void)? = lock.withLockUnchecked {
            guard let active = activeConnection, !active.isClosing, CFEqual(active.device, sender) else {
                return nil
            }
            return onInputReport
        }
        guard let callback else { return }
        let trimmed = WireProtocol.trimHIDInputReport(bytes)
        guard !trimmed.isEmpty else { return }
        callback(trimmed)
    }

    private static func isVendorLightingInterface(_ device: IOHIDDevice) -> Bool {
        guard intProperty(device, key: kIOHIDVendorIDKey) == USBDeviceDescriptor.robobloqVendorID,
              intProperty(device, key: kIOHIDProductIDKey) == USBDeviceDescriptor.hidProductID else {
            return false
        }
        let usagePage = intProperty(device, key: kIOHIDPrimaryUsagePageKey)
        let usage = intProperty(device, key: kIOHIDPrimaryUsageKey)
        // Explicitly reject the boot keyboard collection (0x01 / 0x06).
        if usagePage == Int(kHIDPage_GenericDesktop) && usage == Int(kHIDUsage_GD_Keyboard) {
            return false
        }
        if IOHIDDeviceConformsTo(device, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) {
            return false
        }
        return usagePage == vendorUsagePage && usage == vendorUsage
    }

    private static func makeDescriptor(for device: IOHIDDevice) -> USBDeviceDescriptor {
        let vendorID = intProperty(device, key: kIOHIDVendorIDKey) ?? USBDeviceDescriptor.robobloqVendorID
        let productID = intProperty(device, key: kIOHIDProductIDKey) ?? USBDeviceDescriptor.hidProductID
        let locationID = intProperty(device, key: kIOHIDLocationIDKey)
        let rawName = stringProperty(device, key: kIOHIDProductKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (rawName?.isEmpty == false) ? rawName! : "Robobloq HID LED"

        let id: String
        if let locationID {
            id = String(format: "hid:0x%08x", locationID)
        } else if let uniqueID = intProperty(device, key: kIOHIDUniqueIDKey) {
            id = "hid:uid-\(uniqueID)"
        } else {
            id = "hid:ptr-\(ObjectIdentifier(device).hashValue)"
        }

        return USBDeviceDescriptor(
            id: id,
            name: name,
            transportKind: .hid,
            vendorID: vendorID,
            productID: productID,
            locationID: locationID,
            serialPath: nil
        )
    }

    private static func intProperty(_ device: IOHIDDevice, key: String) -> Int? {
        guard let value = IOHIDDeviceGetProperty(device, key as CFString) else { return nil }
        return (value as? NSNumber)?.intValue
    }

    private static func stringProperty(_ device: IOHIDDevice, key: String) -> String? {
        IOHIDDeviceGetProperty(device, key as CFString) as? String
    }

    private static func isDisconnectIOReturn(_ code: IOReturn) -> Bool {
        code == kIOReturnNotAttached
            || code == kIOReturnNoDevice
            || code == kIOReturnNotOpen
            || code == kIOReturnAborted
    }

    private static func formatIOReturn(_ code: IOReturn) -> String {
        String(format: "IOReturn(0x%08x)", UInt32(bitPattern: code))
    }
}

private func hidDeviceMatchedCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard result == kIOReturnSuccess, let context else { return }
    let transport = Unmanaged<IOKitHIDTransport>.fromOpaque(context).takeUnretainedValue()
    transport.handleDeviceMatched(device)
}

private func hidDeviceRemovedCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard let context else { return }
    let transport = Unmanaged<IOKitHIDTransport>.fromOpaque(context).takeUnretainedValue()
    transport.handleDeviceRemoved(device)
}

private func hidInputReportCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex
) {
    guard result == kIOReturnSuccess,
          reportLength > 0,
          let context,
          let sender else {
        return
    }
    let transport = Unmanaged<IOKitHIDTransport>.fromOpaque(context).takeUnretainedValue()
    let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
    let bytes = Array(UnsafeBufferPointer(start: report, count: Int(reportLength)))
    transport.handleInputReport(sender: device, bytes: bytes)
}
