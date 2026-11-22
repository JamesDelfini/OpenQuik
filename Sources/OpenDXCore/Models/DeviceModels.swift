import Foundation

public struct USBDeviceDescriptor: Identifiable, Hashable, Codable, Sendable {
    public static let robobloqVendorID = 0x1A86
    public static let hidProductID = 0xFE07
    public static let serialProductID = 0xFE0C

    public let id: String
    public let name: String
    public let transportKind: ConnectionType
    public let vendorID: Int
    public let productID: Int
    public let locationID: Int?
    public let serialPath: String?

    public init(
        id: String,
        name: String,
        transportKind: ConnectionType,
        vendorID: Int = USBDeviceDescriptor.robobloqVendorID,
        productID: Int? = nil,
        locationID: Int? = nil,
        serialPath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.transportKind = transportKind
        self.vendorID = vendorID
        self.productID = productID ?? (transportKind == .hid ? Self.hidProductID : Self.serialProductID)
        self.locationID = locationID
        self.serialPath = serialPath
    }
}

public struct DeviceInfo: Equatable, Hashable, Sendable {
    public let deviceID: String
    public let displaySizeInches: Int
    public let ledCount: Int
    public let uuidHex: String
    public let firmwareMajor: Int
    public let firmwareMinor: Int
    public let firmwarePatch: Int

    public init(
        deviceID: String,
        displaySizeInches: Int,
        ledCount: Int,
        uuidHex: String,
        firmwareMajor: Int,
        firmwareMinor: Int,
        firmwarePatch: Int
    ) {
        self.deviceID = deviceID
        self.displaySizeInches = displaySizeInches
        self.ledCount = ledCount
        self.uuidHex = uuidHex
        self.firmwareMajor = firmwareMajor
        self.firmwareMinor = firmwareMinor
        self.firmwarePatch = firmwarePatch
    }

    public var firmwareVersion: String {
        "\(firmwareMajor).\(firmwareMinor).\(firmwarePatch)"
    }

    public var firmwareNumber: Int {
        firmwareMajor * 10000 + firmwareMinor * 100 + firmwarePatch
    }

    public var recommendedTransport: SendTransport {
        firmwareNumber > 10002 ? .sc : .rb
    }
}

public enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(USBDeviceDescriptor)
    case connected(USBDeviceDescriptor)

    public var connectedDevice: USBDeviceDescriptor? {
        if case let .connected(device) = self { return device }
        return nil
    }

    public var isConnected: Bool {
        connectedDevice != nil
    }
}

public struct TelemetryStats: Equatable, Sendable {
    public var sentFPS: Int
    public var bytesPerFrame: Int

    public init(sentFPS: Int = 0, bytesPerFrame: Int = 0) {
        self.sentFPS = sentFPS
        self.bytesPerFrame = bytesPerFrame
    }
}

public struct DebugLogEntry: Identifiable, Equatable, Sendable {
    public let id: UInt64
    public let timestamp: TimeInterval
    public let message: String

    public init(id: UInt64, timestamp: TimeInterval, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.message = message
    }
}

public enum PermissionStatus: String, Equatable, Sendable {
    case authorized
    case notDetermined
    case denied
    case restricted
    case unknown
}

public enum AudioInputKind: String, Equatable, Sendable {
    case systemAudio
    case microphone
}

public struct AudioTargetApplication: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: String { bundleIdentifier }
    public let bundleIdentifier: String
    public let displayName: String
    public let isPlayingAudio: Bool
    public let isRunning: Bool

    public init(
        bundleIdentifier: String,
        displayName: String,
        isPlayingAudio: Bool = false,
        isRunning: Bool = true
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.isPlayingAudio = isPlayingAudio
        self.isRunning = isRunning
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.bundleIdentifier = try c.decode(String.self, forKey: .bundleIdentifier)
        self.displayName = try c.decode(String.self, forKey: .displayName)
        self.isPlayingAudio = try c.decodeIfPresent(Bool.self, forKey: .isPlayingAudio) ?? false
        self.isRunning = try c.decodeIfPresent(Bool.self, forKey: .isRunning) ?? true
    }

    public var asAudioTarget: AudioTarget {
        .application(bundleIdentifier: bundleIdentifier, displayName: displayName)
    }

    public func matchesSearchQuery(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        return displayName.localizedCaseInsensitiveContains(trimmed)
            || bundleIdentifier.localizedCaseInsensitiveContains(trimmed)
    }

    public static func sortedForDisplay<S: Sequence>(_ targets: S) -> [AudioTargetApplication]
        where S.Element == AudioTargetApplication
    {
        targets.sorted { lhs, rhs in
            if lhs.isPlayingAudio != rhs.isPlayingAudio {
                return lhs.isPlayingAudio && !rhs.isPlayingAudio
            }
            let nameOrder = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return lhs.bundleIdentifier.localizedCaseInsensitiveCompare(rhs.bundleIdentifier) == .orderedAscending
        }
    }
}

public enum AudioCaptureStartResult: Equatable, Sendable {
    case attached
    case waitingForTarget
}

public struct AudioPCMChunk: Equatable, Sendable {
    public let samples: [Float]
    public let sampleRate: Double

    public init(samples: [Float], sampleRate: Double) {
        self.samples = samples
        self.sampleRate = sampleRate
    }
}

public struct DisplayDescriptor: Identifiable, Hashable, Codable, Sendable {
    public var id: UInt32 { displayID }
    public let displayID: UInt32
    public let uuid: String?
    public let name: String
    public let width: Int
    public let height: Int
    public let isMain: Bool

    public init(
        displayID: UInt32,
        uuid: String?,
        name: String,
        width: Int,
        height: Int,
        isMain: Bool
    ) {
        self.displayID = displayID
        self.uuid = uuid
        self.name = name
        self.width = width
        self.height = height
        self.isMain = isMain
    }
}

public struct ScreenFrame: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// Tightly packed RGB bytes (`width * height * 3`).
    public let rgbBytes: [UInt8]

    public init(width: Int, height: Int, rgbBytes: [UInt8]) {
        self.width = width
        self.height = height
        self.rgbBytes = rgbBytes
    }
}

public enum LaunchAtLoginStatus: String, Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval
    case unavailable
}

public enum SystemLifecycleEvent: Equatable, Sendable {
    case systemWillSleep
    case screensDidSleep
    case systemDidWake
    case screensDidWake
}

public enum ControllerTransportEvent: Equatable, Sendable {
    case devicesChanged([USBDeviceDescriptor])
    case receivedHIDInputReport([UInt8])
    case receivedSerialBytes([UInt8])
    case disconnected(deviceID: String, errorDescription: String?)
    case diagnostic(String)
}
