import Foundation

public enum USBTransportError: LocalizedError, Equatable, Sendable {
    case deviceNotFound(String)
    case openFailed(deviceName: String, reason: String)
    case notConnected
    case transportMismatch(expected: ConnectionType, actual: ConnectionType)
    case deviceDisconnected(String)
    case writeFailed(reason: String)

    public var isFatalDisconnect: Bool {
        switch self {
        case .notConnected, .deviceDisconnected, .deviceNotFound:
            return true
        case .openFailed, .transportMismatch, .writeFailed:
            return false
        }
    }

    public var errorDescription: String? {
        switch self {
        case let .deviceNotFound(name):
            return "USB device not found: \(name)"
        case let .openFailed(deviceName, reason):
            return "Failed to open \(deviceName): \(reason)"
        case .notConnected:
            return "No USB controller is currently open"
        case let .transportMismatch(expected, actual):
            return "Transport mismatch: expected \(expected.displayName), active device is \(actual.displayName)"
        case let .deviceDisconnected(reason):
            return "USB controller disconnected: \(reason)"
        case let .writeFailed(reason):
            return "USB write failed: \(reason)"
        }
    }
}
