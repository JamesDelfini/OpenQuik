import Darwin
import Foundation
import IOKit
import IOKit.serial
import IOKit.usb
import OpenDXCore
import os

final class POSIXSerialTransport: @unchecked Sendable {
    private static let readBufferSize = 512
    private static let writePollTimeoutMs: Int32 = 500

    private final class ActiveConnection: @unchecked Sendable {
        let descriptor: USBDeviceDescriptor
        let fd: Int32
        let readSource: any DispatchSourceRead
        let closeGroup: DispatchGroup
        var isClosing: Bool = false

        init(
            descriptor: USBDeviceDescriptor,
            fd: Int32,
            readSource: any DispatchSourceRead,
            closeGroup: DispatchGroup
        ) {
            self.descriptor = descriptor
            self.fd = fd
            self.readSource = readSource
            self.closeGroup = closeGroup
        }
    }

    private let lock = OSAllocatedUnfairLock()
    private var notificationPort: IONotificationPortRef?
    private var addedIterator: io_iterator_t = 0
    private var removedIterator: io_iterator_t = 0
    private var devicesByID: [String: USBDeviceDescriptor] = [:]
    private var deviceIDByEntryID: [UInt64: String] = [:]
    private var activeConnection: ActiveConnection?
    private var onDevicesChanged: (@Sendable ([USBDeviceDescriptor]) -> Void)?
    private var onReceivedBytes: (@Sendable ([UInt8]) -> Void)?
    private var onDisconnected: (@Sendable (String, String?) -> Void)?

    private let eventQueue = DispatchQueue(
        label: "com.jamesdelfini.OpenDXRemastered.serial.events",
        qos: .userInitiated
    )
    private let ioQueue = DispatchQueue(
        label: "com.jamesdelfini.OpenDXRemastered.serial.io",
        qos: .userInitiated
    )
    private let writeQueue = DispatchQueue(
        label: "com.jamesdelfini.OpenDXRemastered.serial.write",
        qos: .userInteractive
    )

    deinit {
        stopDiscovery()
    }

    var attachedDevices: [USBDeviceDescriptor] {
        lock.withLockUnchecked {
            devicesByID.values.sorted { $0.id < $1.id }
        }
    }

    func setCallbacks(
        onDevicesChanged: @escaping @Sendable ([USBDeviceDescriptor]) -> Void,
        onReceivedBytes: @escaping @Sendable ([UInt8]) -> Void,
        onDisconnected: @escaping @Sendable (String, String?) -> Void
    ) {
        lock.withLockUnchecked {
            self.onDevicesChanged = onDevicesChanged
            self.onReceivedBytes = onReceivedBytes
            self.onDisconnected = onDisconnected
        }
    }

    func startDiscovery() {
        let alreadyRunning = lock.withLockUnchecked { notificationPort != nil }
        guard !alreadyRunning else { return }

        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, eventQueue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var addedIter: io_iterator_t = 0
        var removedIter: io_iterator_t = 0

        // Each IOServiceAddMatchingNotification consumes one matching dictionary reference.
        let matchAdded = IOServiceMatching(kIOSerialBSDServiceValue)
        let krAdd = IOServiceAddMatchingNotification(
            port,
            kIOFirstMatchNotification,
            matchAdded,
            serialDevicesAddedCallback,
            refcon,
            &addedIter
        )

        let matchRemoved = IOServiceMatching(kIOSerialBSDServiceValue)
        let krRemove = IOServiceAddMatchingNotification(
            port,
            kIOTerminatedNotification,
            matchRemoved,
            serialDevicesRemovedCallback,
            refcon,
            &removedIter
        )

        guard krAdd == KERN_SUCCESS, krRemove == KERN_SUCCESS else {
            if addedIter != 0 { IOObjectRelease(addedIter) }
            if removedIter != 0 { IOObjectRelease(removedIter) }
            IONotificationPortDestroy(port)
            return
        }

        let capturedAdded = addedIter
        let capturedRemoved = removedIter
        lock.withLockUnchecked {
            self.notificationPort = port
            self.addedIterator = capturedAdded
            self.removedIterator = capturedRemoved
        }

        // Drain both iterators immediately to enumerate existing ports and arm hot-plug notifications.
        drainAddedIterator(capturedAdded)
        drainRemovedIterator(capturedRemoved)
    }

    func stopDiscovery() {
        let (port, addedIter, removedIter, active): (IONotificationPortRef?, io_iterator_t, io_iterator_t, ActiveConnection?) = lock.withLockUnchecked {
            let p = self.notificationPort
            let a = self.addedIterator
            let r = self.removedIterator
            let conn = self.activeConnection
            self.notificationPort = nil
            self.addedIterator = 0
            self.removedIterator = 0
            self.devicesByID.removeAll()
            self.deviceIDByEntryID.removeAll()
            conn?.isClosing = true
            self.activeConnection = nil
            return (p, a, r, conn)
        }

        if let active {
            active.readSource.cancel()
        }
        // Tear down notification port & iterators serialized on eventQueue so no IOKit callback can race teardown.
        if port != nil || addedIter != 0 || removedIter != 0 {
            nonisolated(unsafe) let portToDestroy = port
            eventQueue.async {
                if addedIter != 0 {
                    IOObjectRelease(addedIter)
                }
                if removedIter != 0 {
                    IOObjectRelease(removedIter)
                }
                if let portToDestroy {
                    IONotificationPortDestroy(portToDestroy)
                }
            }
        }
    }

    func open(device descriptor: USBDeviceDescriptor) async throws {
        await close()

        guard let path = descriptor.serialPath, !path.isEmpty else {
            throw USBTransportError.openFailed(
                deviceName: descriptor.name,
                reason: "Missing serial callout path"
            )
        }

        let fd: Int32 = try await withCheckedThrowingContinuation { continuation in
            writeQueue.async {
                do {
                    let openedFD = try Self.openAndConfigureSerialPort(path: path, deviceName: descriptor.name)
                    continuation.resume(returning: openedFD)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }

        let closeGroup = DispatchGroup()
        closeGroup.enter()

        let readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
        let connection = ActiveConnection(
            descriptor: descriptor,
            fd: fd,
            readSource: readSource,
            closeGroup: closeGroup
        )

        readSource.setEventHandler { [weak self, weak connection] in
            guard let self, let connection else { return }
            self.handleReadReady(for: connection)
        }

        // CRITICAL: Darwin.close(fd) happens strictly inside setCancelHandler so fd is never closed while monitored.
        readSource.setCancelHandler {
            Darwin.close(fd)
            closeGroup.leave()
        }

        lock.withLockUnchecked {
            self.activeConnection = connection
        }
        readSource.resume()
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
            existingActive.closeGroup.notify(queue: ioQueue) {
                continuation.resume()
            }
            existingActive.readSource.cancel()
        }
    }

    func sendSerialBytes(_ bytes: [UInt8]) async throws {
        guard !bytes.isEmpty else { return }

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

                let fd = active.fd
                let result: Result<Void, Error> = bytes.withUnsafeBytes { rawBuf in
                    guard let basePtr = rawBuf.baseAddress else { return .success(()) }
                    var offset = 0
                    while offset < bytes.count {
                        let stillOpen: Bool = self.lock.withLockUnchecked {
                            guard let current = self.activeConnection,
                                  current === active,
                                  !current.isClosing else {
                                return false
                            }
                            return true
                        }
                        if !stillOpen {
                            return .failure(USBTransportError.notConnected)
                        }

                        let written = Darwin.write(fd, basePtr.advanced(by: offset), bytes.count - offset)
                        if written > 0 {
                            offset += written
                            continue
                        }
                        if written == 0 {
                            return .failure(USBTransportError.deviceDisconnected("Serial port closed"))
                        }

                        let err = errno
                        if err == EINTR {
                            continue
                        }
                        if err == EAGAIN || err == EWOULDBLOCK {
                            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                            let pollResult = Darwin.poll(&pfd, 1, Self.writePollTimeoutMs)
                            if pollResult > 0 {
                                if (pfd.revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                                    return .failure(USBTransportError.deviceDisconnected("Serial port hung up"))
                                }
                                continue
                            } else if pollResult == 0 {
                                return .failure(USBTransportError.writeFailed(reason: "Serial write timed out"))
                            } else if errno == EINTR {
                                continue
                            } else {
                                let pollErr = errno
                                return .failure(Self.classifyWriteErrno(pollErr))
                            }
                        }

                        return .failure(Self.classifyWriteErrno(err))
                    }
                    return .success(())
                }

                switch result {
                case .success:
                    continuation.resume()
                case let .failure(error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func handleReadReady(for connection: ActiveConnection) {
        var buffer = [UInt8](repeating: 0, count: Self.readBufferSize)
        var accumulated: [UInt8] = []
        var disconnectReason: String?

        while true {
            let count = buffer.withUnsafeMutableBytes { rawBuf -> Int in
                guard let base = rawBuf.baseAddress else { return 0 }
                return Darwin.read(connection.fd, base, Self.readBufferSize)
            }
            if count > 0 {
                accumulated.append(contentsOf: buffer[0..<count])
                continue
            }
            if count == 0 {
                disconnectReason = "USB-Serial controller unplugged"
                break
            }
            let err = errno
            if err == EINTR {
                continue
            }
            if err == EAGAIN || err == EWOULDBLOCK {
                break
            }
            disconnectReason = "Serial read error: \(String(cString: strerror(err)))"
            break
        }

        if !accumulated.isEmpty {
            let callback: (@Sendable ([UInt8]) -> Void)? = lock.withLockUnchecked {
                guard let active = activeConnection, active === connection, !active.isClosing else {
                    return nil
                }
                return onReceivedBytes
            }
            callback?(accumulated)
        }

        if let disconnectReason {
            let disconnectCallback: (@Sendable (String, String?) -> Void)? = lock.withLockUnchecked {
                guard let active = activeConnection, active === connection, !active.isClosing else {
                    return nil
                }
                active.isClosing = true
                activeConnection = nil
                return onDisconnected
            }
            if let disconnectCallback {
                connection.readSource.cancel()
                disconnectCallback(connection.descriptor.id, disconnectReason)
            }
        }
    }

    fileprivate func drainAddedIterator(_ iterator: io_iterator_t) {
        var changed = false
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }

            guard let vid = Self.usbIntProperty(service: service, key: kUSBVendorID),
                  let pid = Self.usbIntProperty(service: service, key: kUSBProductID),
                  vid == USBDeviceDescriptor.robobloqVendorID,
                  pid == USBDeviceDescriptor.serialProductID,
                  let calloutPath = Self.stringProperty(service: service, key: kIOCalloutDeviceKey),
                  !calloutPath.isEmpty else {
                continue
            }

            let rawName = Self.usbStringProperty(service: service, key: kUSBProductString)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (rawName?.isEmpty == false) ? rawName! : "Robobloq Serial"
            let locationID = Self.usbIntProperty(service: service, key: "locationID")

            let descriptor = USBDeviceDescriptor(
                id: "serial:\(calloutPath)",
                name: name,
                transportKind: .serial,
                vendorID: vid,
                productID: pid,
                locationID: locationID,
                serialPath: calloutPath
            )

            var entryID: UInt64 = 0
            let hasEntryID = (IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS)
            let capturedEntryID = entryID

            let didChange: Bool = lock.withLockUnchecked {
                var mutated = false
                if devicesByID[descriptor.id] != descriptor {
                    devicesByID[descriptor.id] = descriptor
                    mutated = true
                }
                if hasEntryID {
                    deviceIDByEntryID[capturedEntryID] = descriptor.id
                }
                return mutated
            }
            if didChange {
                changed = true
            }
        }

        if changed {
            let (snapshot, callback): ([USBDeviceDescriptor], (@Sendable ([USBDeviceDescriptor]) -> Void)?) = lock.withLockUnchecked {
                (devicesByID.values.sorted { $0.id < $1.id }, onDevicesChanged)
            }
            callback?(snapshot)
        }
    }

    fileprivate func drainRemovedIterator(_ iterator: io_iterator_t) {
        var changed = false
        var disconnectedActive: ActiveConnection?

        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }

            var entryID: UInt64 = 0
            let hasEntryID = (IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS)
            let capturedEntryID = entryID
            let calloutPath = Self.stringProperty(service: service, key: kIOCalloutDeviceKey)

            let (didChange, removedActive): (Bool, ActiveConnection?) = lock.withLockUnchecked {
                let deviceID: String?
                if hasEntryID, let mapped = deviceIDByEntryID.removeValue(forKey: capturedEntryID) {
                    deviceID = mapped
                } else if let calloutPath {
                    deviceID = "serial:\(calloutPath)"
                } else {
                    deviceID = nil
                }

                guard let deviceID else { return (false, nil) }
                let removed = devicesByID.removeValue(forKey: deviceID) != nil
                var activeToCancel: ActiveConnection?
                if let active = activeConnection, !active.isClosing, active.descriptor.id == deviceID {
                    active.isClosing = true
                    activeConnection = nil
                    activeToCancel = active
                }
                return (removed, activeToCancel)
            }
            if didChange {
                changed = true
            }
            if let removedActive {
                disconnectedActive = removedActive
            }
        }

        if let disconnectedActive {
            let callback: (@Sendable (String, String?) -> Void)? = lock.withLockUnchecked { onDisconnected }
            disconnectedActive.readSource.cancel()
            callback?(disconnectedActive.descriptor.id, "USB-Serial controller unplugged")
        }

        if changed {
            let (snapshot, callback): ([USBDeviceDescriptor], (@Sendable ([USBDeviceDescriptor]) -> Void)?) = lock.withLockUnchecked {
                (devicesByID.values.sorted { $0.id < $1.id }, onDevicesChanged)
            }
            callback?(snapshot)
        }
    }

    private static func openAndConfigureSerialPort(path: String, deviceName: String) throws -> Int32 {
        let fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else {
            let reason = String(cString: strerror(errno))
            throw USBTransportError.openFailed(deviceName: deviceName, reason: reason)
        }

        var tty = termios()
        guard tcgetattr(fd, &tty) == 0 else {
            let reason = "tcgetattr failed: \(String(cString: strerror(errno)))"
            Darwin.close(fd)
            throw USBTransportError.openFailed(deviceName: deviceName, reason: reason)
        }

        cfmakeraw(&tty)
        cfsetispeed(&tty, speed_t(B115200))
        cfsetospeed(&tty, speed_t(B115200))
        tty.c_cflag = (tty.c_cflag & ~tcflag_t(CSIZE | PARENB | CSTOPB | CRTSCTS)) | tcflag_t(CS8 | CLOCAL | CREAD)
        // Verified Darwin <sys/termios.h>: VMIN == 16, VTIME == 17
        tty.c_cc.16 = 0
        tty.c_cc.17 = 0

        guard tcsetattr(fd, TCSANOW, &tty) == 0 else {
            let reason = "tcsetattr failed: \(String(cString: strerror(errno)))"
            Darwin.close(fd)
            throw USBTransportError.openFailed(deviceName: deviceName, reason: reason)
        }

        // Assert DTR (required by CH340/WCH USB-Serial Robobloq controllers).
        var modemStatus: Int32 = 0
        if ioctl(fd, UInt(TIOCMGET), &modemStatus) == 0 {
            modemStatus |= TIOCM_DTR
            _ = ioctl(fd, UInt(TIOCMSET), &modemStatus)
        }

        _ = tcflush(fd, TCIOFLUSH)
        return fd
    }

    private static func classifyWriteErrno(_ err: Int32) -> USBTransportError {
        let message = String(cString: strerror(err))
        switch err {
        case ENXIO, EIO, EBADF, ENODEV, EPIPE:
            return .deviceDisconnected(message)
        default:
            return .writeFailed(reason: message)
        }
    }

    private static func stringProperty(service: io_object_t, key: String) -> String? {
        guard let cfValue = IORegistryEntryCreateCFProperty(
            service,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }
        return cfValue as? String
    }

    private static func usbIntProperty(service: io_object_t, key: String) -> Int? {
        guard let cfValue = IORegistryEntrySearchCFProperty(
            service,
            kIOServicePlane,
            key as CFString,
            kCFAllocatorDefault,
            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        ) else {
            return nil
        }
        return (cfValue as? NSNumber)?.intValue
    }

    private static func usbStringProperty(service: io_object_t, key: String) -> String? {
        guard let cfValue = IORegistryEntrySearchCFProperty(
            service,
            kIOServicePlane,
            key as CFString,
            kCFAllocatorDefault,
            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        ) else {
            return nil
        }
        return cfValue as? String
    }
}

private func serialDevicesAddedCallback(refcon: UnsafeMutableRawPointer?, iterator: io_iterator_t) {
    guard let refcon else { return }
    let transport = Unmanaged<POSIXSerialTransport>.fromOpaque(refcon).takeUnretainedValue()
    transport.drainAddedIterator(iterator)
}

private func serialDevicesRemovedCallback(refcon: UnsafeMutableRawPointer?, iterator: io_iterator_t) {
    guard let refcon else { return }
    let transport = Unmanaged<POSIXSerialTransport>.fromOpaque(refcon).takeUnretainedValue()
    transport.drainRemovedIterator(iterator)
}
