import Foundation
import OpenDXCore
import os

final class NativeUSBControllerTransportAdapter: ControllerTransportAdapter, @unchecked Sendable {
    private static let startupCoalesceDelayMilliseconds = 50

    private let hidTransport = IOKitHIDTransport()
    private let serialTransport = POSIXSerialTransport()
    private let lock = OSAllocatedUnfairLock()
    private var hidDevices: [USBDeviceDescriptor] = []
    private var serialDevices: [USBDeviceDescriptor] = []
    private var activeKind: ConnectionType?
    private var eventHandler: (@Sendable (ControllerTransportEvent) -> Void)?
    private var isCoalescingStartup: Bool = false
    private var startupCoalesceWorkItem: DispatchWorkItem?
    private var lastEmittedDevices: [USBDeviceDescriptor]?

    private let coordinationQueue = DispatchQueue(
        label: "com.jamesdelfini.OpenDXRemastered.usb.coordination",
        qos: .userInitiated
    )

    init() {
        hidTransport.setCallbacks(
            onDevicesChanged: { [weak self] devices in
                self?.updateHIDDevices(devices)
            },
            onInputReport: { [weak self] report in
                self?.emit(.receivedHIDInputReport(report))
            },
            onDisconnected: { [weak self] deviceID, reason in
                self?.handleSubtransportDisconnected(kind: .hid, deviceID: deviceID, reason: reason)
            }
        )

        serialTransport.setCallbacks(
            onDevicesChanged: { [weak self] devices in
                self?.updateSerialDevices(devices)
            },
            onReceivedBytes: { [weak self] bytes in
                self?.emit(.receivedSerialBytes(bytes))
            },
            onDisconnected: { [weak self] deviceID, reason in
                self?.handleSubtransportDisconnected(kind: .serial, deviceID: deviceID, reason: reason)
            }
        )
    }

    var attachedDevices: [USBDeviceDescriptor] {
        lock.withLockUnchecked {
            hidDevices + serialDevices
        }
    }

    func setEventHandler(_ handler: @escaping @Sendable (ControllerTransportEvent) -> Void) {
        lock.withLockUnchecked {
            self.eventHandler = handler
        }
    }

    func startDiscovery() {
        let workItem = DispatchWorkItem { [weak self] in
            self?.finishStartupCoalescing()
        }
        lock.withLockUnchecked {
            self.startupCoalesceWorkItem?.cancel()
            self.isCoalescingStartup = true
            self.startupCoalesceWorkItem = workItem
            self.lastEmittedDevices = nil
        }

        hidTransport.startDiscovery()
        serialTransport.startDiscovery()

        coordinationQueue.asyncAfter(
            deadline: .now() + .milliseconds(Self.startupCoalesceDelayMilliseconds),
            execute: workItem
        )
    }

    func stopDiscovery() {
        let workItem: DispatchWorkItem? = lock.withLockUnchecked {
            let item = self.startupCoalesceWorkItem
            self.startupCoalesceWorkItem = nil
            self.isCoalescingStartup = false
            self.activeKind = nil
            self.hidDevices.removeAll()
            self.serialDevices.removeAll()
            self.lastEmittedDevices = nil
            return item
        }
        workItem?.cancel()
        hidTransport.stopDiscovery()
        serialTransport.stopDiscovery()
    }

    func open(device: USBDeviceDescriptor) async throws {
        await close()

        switch device.transportKind {
        case .hid:
            try await hidTransport.open(device: device)
        case .serial:
            try await serialTransport.open(device: device)
        }

        lock.withLockUnchecked {
            self.activeKind = device.transportKind
        }
    }

    func close() async {
        let previousKind: ConnectionType? = lock.withLockUnchecked {
            let current = self.activeKind
            self.activeKind = nil
            return current
        }

        switch previousKind {
        case .hid:
            await hidTransport.close()
        case .serial:
            await serialTransport.close()
        case nil:
            await hidTransport.close()
            await serialTransport.close()
        }
    }

    func sendHIDOutputReport(_ report: [UInt8]) async throws {
        let currentKind: ConnectionType? = lock.withLockUnchecked { activeKind }
        guard let currentKind else {
            throw USBTransportError.notConnected
        }
        guard currentKind == .hid else {
            throw USBTransportError.transportMismatch(expected: .hid, actual: currentKind)
        }
        try await hidTransport.sendHIDOutputReport(report)
    }

    func sendSerialBytes(_ bytes: [UInt8]) async throws {
        let currentKind: ConnectionType? = lock.withLockUnchecked { activeKind }
        guard let currentKind else {
            throw USBTransportError.notConnected
        }
        guard currentKind == .serial else {
            throw USBTransportError.transportMismatch(expected: .serial, actual: currentKind)
        }
        try await serialTransport.sendSerialBytes(bytes)
    }

    private func updateHIDDevices(_ devices: [USBDeviceDescriptor]) {
        let emission: ([USBDeviceDescriptor], (@Sendable (ControllerTransportEvent) -> Void)?)? = lock.withLockUnchecked {
            self.hidDevices = devices
            guard !self.isCoalescingStartup else { return nil }
            let merged = self.hidDevices + self.serialDevices
            guard self.lastEmittedDevices != merged else { return nil }
            self.lastEmittedDevices = merged
            return (merged, self.eventHandler)
        }
        if let (merged, handler) = emission {
            handler?(.devicesChanged(merged))
        }
    }

    private func updateSerialDevices(_ devices: [USBDeviceDescriptor]) {
        let emission: ([USBDeviceDescriptor], (@Sendable (ControllerTransportEvent) -> Void)?)? = lock.withLockUnchecked {
            self.serialDevices = devices
            guard !self.isCoalescingStartup else { return nil }
            let merged = self.hidDevices + self.serialDevices
            guard self.lastEmittedDevices != merged else { return nil }
            self.lastEmittedDevices = merged
            return (merged, self.eventHandler)
        }
        if let (merged, handler) = emission {
            handler?(.devicesChanged(merged))
        }
    }

    private func finishStartupCoalescing() {
        let emission: ([USBDeviceDescriptor], (@Sendable (ControllerTransportEvent) -> Void)?)? = lock.withLockUnchecked {
            guard self.isCoalescingStartup else { return nil }
            self.isCoalescingStartup = false
            self.startupCoalesceWorkItem = nil
            let merged = self.hidDevices + self.serialDevices
            self.lastEmittedDevices = merged
            return (merged, self.eventHandler)
        }
        if let (merged, handler) = emission {
            handler?(.devicesChanged(merged))
        }
    }

    private func handleSubtransportDisconnected(kind: ConnectionType, deviceID: String, reason: String?) {
        let handler: (@Sendable (ControllerTransportEvent) -> Void)? = lock.withLockUnchecked {
            guard self.activeKind == kind else { return nil }
            self.activeKind = nil
            return self.eventHandler
        }
        handler?(.disconnected(deviceID: deviceID, errorDescription: reason))
    }

    private func emit(_ event: ControllerTransportEvent) {
        let handler: (@Sendable (ControllerTransportEvent) -> Void)? = lock.withLockUnchecked { eventHandler }
        handler?(event)
    }
}
