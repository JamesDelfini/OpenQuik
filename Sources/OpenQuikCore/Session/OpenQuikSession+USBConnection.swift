import Foundation

public extension USBDeviceDescriptor {
    var shortEndpointLabel: String? {
        if let serialPath, !serialPath.isEmpty {
            return URL(fileURLWithPath: serialPath).lastPathComponent
        }
        if let locationID {
            return String(format: "0x%08X", locationID)
        }
        return nil
    }

    func menuLabel(among devices: [USBDeviceDescriptor]) -> String {
        let base = "\(name) (\(transportKind.displayName))"
        let hasDuplicate = devices.filter { $0.name == name && $0.transportKind == transportKind }.count > 1
        if hasDuplicate, let endpoint = shortEndpointLabel {
            return "\(base) — \(endpoint)"
        }
        return base
    }
}

public extension OpenQuikSession {
    func startDiscovery() {
        isDiscoveryActive = true
        environment.controllerTransport.startDiscovery()
        attachedDevices = environment.controllerTransport.attachedDevices
        scheduleAutoConnectIfNeeded()
    }

    func stopDiscovery() {
        isDiscoveryActive = false
        autoConnectTask?.cancel()
        autoConnectTask = nil
        environment.controllerTransport.stopDiscovery()
    }

    func connect(to device: USBDeviceDescriptor, queryDeviceInfo: Bool = true) async throws {
        autoConnectTask?.cancel()
        autoConnectTask = nil
        userDisconnectedManually = false
        try await performConnect(
            to: device,
            queryDeviceInfo: queryDeviceInfo,
            persistTransportPreference: true
        )
    }

    @discardableResult
    func connectPreferredDevice(queryDeviceInfo: Bool = true) async -> Bool {
        autoConnectTask?.cancel()
        autoConnectTask = nil
        userDisconnectedManually = false
        return await connectPreferredCandidate(
            queryDeviceInfo: queryDeviceInfo,
            persistOnFallback: false
        )
    }

    func disconnect() async {
        userDisconnectedManually = true
        autoConnectTask?.cancel()
        autoConnectTask = nil
        connectionGeneration &+= 1
        await environment.controllerTransport.close()
        clearConnectionState(statusMessage: nil)
    }

    @discardableResult
    func readDeviceInfo() async -> DeviceInfo? {
        guard let device = connectionState.connectedDevice else { return nil }
        let capturedGeneration = connectionGeneration
        streamingPauseCount += 1
        defer { streamingPauseCount = max(0, streamingPauseCount - 1) }

        enum DeviceInfoSendOutcome {
            case aborted
            case sent(UInt8)
            case failed(any Error)
        }

        let sendOutcome: DeviceInfoSendOutcome = await withSerializedWireWrite {
            guard connectionGeneration == capturedGeneration,
                  connectionState.connectedDevice?.id == device.id else {
                return .aborted
            }
            rxBuffer.withLock { $0.removeAll(keepingCapacity: true) }
            let reqFrame = WireProtocol.rbFrame(action: .readDeviceInfo, seq: sequence.next())
            let seq = reqFrame[3]
            do {
                try await sendWireFrame(reqFrame, to: device)
                return .sent(seq)
            } catch {
                return .failed(error)
            }
        }

        let reqSeq: UInt8
        switch sendOutcome {
        case .aborted:
            return nil
        case let .sent(seq):
            reqSeq = seq
        case let .failed(error):
            await handleWriteError(error, for: device)
            return nil
        }

        let deadline = environment.clock.now + Double(WireProtocol.deviceInfoTimeoutMilliseconds) / 1000.0
        var resolved: DeviceInfo?

        while true {
            guard connectionGeneration == capturedGeneration,
                  connectionState.connectedDevice?.id == device.id else {
                return nil
            }
            let snapshot = rxBuffer.withLock { $0 }
            let match = WireProtocol.findDeviceInfoReply(in: snapshot, expectedSeq: reqSeq)
            if let exact = match.exact {
                resolved = exact
                break
            }
            let remaining = deadline - environment.clock.now
            if remaining <= 0 {
                resolved = match.fallback
                break
            }
            let stepMs = max(1, min(10, Int((remaining * 1000.0).rounded(.up))))
            await environment.clock.sleep(milliseconds: stepMs)
        }

        guard connectionGeneration == capturedGeneration,
              connectionState.connectedDevice?.id == device.id else {
            return nil
        }

        if let info = resolved {
            deviceInfo = info
            if (1...253).contains(info.ledCount) {
                settings.ledCount = info.ledCount
                if previewColors.count != info.ledCount {
                    previewColors = Array(repeating: .black, count: info.ledCount)
                }
            }
            settings.transport = info.recommendedTransport
            invalidateFrameCache()
            scheduleSettingsSave()
            appendDebugLog("Device info: id=\(info.deviceID) leds=\(info.ledCount) fw=\(info.firmwareVersion)")
        }
        return resolved
    }
}

extension OpenQuikSession {
    var activeOrConnectingDevice: USBDeviceDescriptor? {
        switch connectionState {
        case .disconnected:
            return nil
        case let .connecting(device), let .connected(device):
            return device
        }
    }

    func preferredCandidates() -> [USBDeviceDescriptor] {
        let primary = attachedDevices.filter { $0.transportKind == settings.connType }
        let fallback = attachedDevices.filter { $0.transportKind == settings.connType.opposite }
        return primary + fallback
    }

    func scheduleAutoConnectIfNeeded() {
        guard isDiscoveryActive,
              !userDisconnectedManually,
              !isSystemAsleep,
              !isTerminating,
              connectionState == .disconnected,
              !attachedDevices.isEmpty else {
            return
        }
        let previousTask = autoConnectTask
        previousTask?.cancel()
        autoConnectTask = Task { @MainActor [weak self] in
            if let previousTask {
                await previousTask.value
            }
            guard let self, !Task.isCancelled else { return }
            defer { self.autoConnectTask = nil }
            guard self.isDiscoveryActive,
                  !self.userDisconnectedManually,
                  !self.isSystemAsleep,
                  !self.isTerminating,
                  self.connectionState == .disconnected else {
                return
            }
            _ = await self.connectPreferredCandidate(
                queryDeviceInfo: true,
                persistOnFallback: false
            )
        }
    }

    static let maxConsecutiveWriteErrors = 3

    func connectPreferredCandidate(
        queryDeviceInfo: Bool,
        persistOnFallback: Bool
    ) async -> Bool {
        let candidates = preferredCandidates()
        guard !candidates.isEmpty else { return false }

        for target in candidates {
            if Task.isCancelled { return false }
            let shouldPersist = persistOnFallback || (target.transportKind == settings.connType)
            do {
                try await performConnect(
                    to: target,
                    queryDeviceInfo: queryDeviceInfo,
                    persistTransportPreference: shouldPersist
                )
                return true
            } catch {
                // performConnect already logged the error and updated statusMessage; try next candidate
                continue
            }
        }
        return false
    }

    func handleWriteError(_ error: any Error, for device: USBDeviceDescriptor) async {
        guard connectionState.connectedDevice?.id == device.id else { return }
        appendDebugLog("Write error (\(device.name)): \(error.localizedDescription)")
        consecutiveWriteErrors += 1

        let isFatal = (error as? USBTransportError)?.isFatalDisconnect ?? false
        if isFatal || consecutiveWriteErrors >= Self.maxConsecutiveWriteErrors {
            connectionGeneration &+= 1
            let capturedGeneration = connectionGeneration
            streamingPauseCount += 1
            await environment.controllerTransport.close()
            streamingPauseCount = max(0, streamingPauseCount - 1)
            guard connectionGeneration == capturedGeneration else { return }
            clearConnectionState(
                statusMessage: "Connection lost (\(device.name)): \(error.localizedDescription)"
            )
            appendDebugLog("Disconnected after write error: \(error.localizedDescription)")
        }
    }

    func performConnect(
        to device: USBDeviceDescriptor,
        queryDeviceInfo: Bool,
        persistTransportPreference: Bool
    ) async throws {
        connectionGeneration &+= 1
        let capturedGeneration = connectionGeneration

        if connectionState != .disconnected {
            await environment.controllerTransport.close()
            deviceInfo = nil
            stats = TelemetryStats()
            sentFramesInWindow = 0
            fpsWindowStart = nil
            consecutiveWriteErrors = 0
            connectionState = .disconnected
            updateStreamingActivityAssertion()
        }

        connectionState = .connecting(device)
        do {
            try await environment.controllerTransport.open(device: device)
        } catch {
            if connectionGeneration == capturedGeneration {
                clearConnectionState(
                    statusMessage: "Could not connect to \(device.name): \(error.localizedDescription)"
                )
                appendDebugLog("Connect failed (\(device.name)): \(error.localizedDescription)")
            }
            throw error
        }

        guard connectionGeneration == capturedGeneration else {
            await environment.controllerTransport.close()
            return
        }

        connectionState = .connected(device)
        statusMessage = nil
        consecutiveWriteErrors = 0
        if persistTransportPreference {
            settings.connType = device.transportKind
            scheduleSettingsSave()
        }
        invalidateFrameCache()
        fpsWindowStart = environment.clock.now
        sentFramesInWindow = 0
        appendDebugLog("Connected to \(device.name) (\(device.transportKind.displayName))")
        updateStreamingActivityAssertion()
        if queryDeviceInfo {
            _ = await readDeviceInfo()
        }
        guard connectionGeneration == capturedGeneration,
              connectionState.connectedDevice?.id == device.id else {
            return
        }
        await handleControllerConnectedForLifecycle()
    }

    func clearConnectionState(statusMessage newMessage: String?) {
        connectionState = .disconnected
        deviceInfo = nil
        stats = TelemetryStats()
        sentFramesInWindow = 0
        fpsWindowStart = nil
        consecutiveWriteErrors = 0
        if musicSyncStatus.isControllerMicActive {
            musicSyncStatus = .stopped
        }
        invalidateFrameCache()
        updateStreamingActivityAssertion()
        statusMessage = newMessage
    }

    func handleDevicesChanged(_ devices: [USBDeviceDescriptor]) async {
        let previousIDs = Set(attachedDevices.map(\.id))
        let addedDevices = devices.filter { !previousIDs.contains($0.id) }
        attachedDevices = devices

        if let activeDevice = activeOrConnectingDevice,
           !devices.contains(where: { $0.id == activeDevice.id }) {
            connectionGeneration &+= 1
            let capturedGeneration = connectionGeneration
            let previousTask = autoConnectTask
            previousTask?.cancel()
            autoConnectTask = nil

            streamingPauseCount += 1
            if let previousTask {
                await previousTask.value
            }
            await environment.controllerTransport.close()
            streamingPauseCount = max(0, streamingPauseCount - 1)

            guard connectionGeneration == capturedGeneration else { return }
            clearConnectionState(statusMessage: "\(activeDevice.name) disconnected")
            appendDebugLog("Device removed: \(activeDevice.name)")

            if !addedDevices.isEmpty {
                scheduleAutoConnectIfNeeded()
            }
            return
        }

        if !addedDevices.isEmpty {
            scheduleAutoConnectIfNeeded()
        }
    }

    func handleTransportDisconnected(deviceID: String, errorDescription: String?) async {
        guard activeOrConnectingDevice?.id == deviceID else { return }
        connectionGeneration &+= 1
        let capturedGeneration = connectionGeneration
        autoConnectTask?.cancel()
        autoConnectTask = nil

        streamingPauseCount += 1
        await environment.controllerTransport.close()
        streamingPauseCount = max(0, streamingPauseCount - 1)

        guard connectionGeneration == capturedGeneration else { return }
        clearConnectionState(statusMessage: errorDescription)
        if let errorDescription {
            appendDebugLog("Disconnected: \(errorDescription)")
        } else {
            appendDebugLog("Disconnected")
        }
    }
}
