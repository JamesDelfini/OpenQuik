import Foundation
import OpenDXCore

/// Placeholder transport adapter until Ticket 02 plugs in native IOKit HID & POSIX Serial.
final class PlaceholderControllerTransportAdapter: ControllerTransportAdapter, Sendable {
    var attachedDevices: [USBDeviceDescriptor] { [] }
    func setEventHandler(_ handler: @escaping @Sendable (ControllerTransportEvent) -> Void) {}
    func startDiscovery() {}
    func stopDiscovery() {}
    func open(device: USBDeviceDescriptor) async throws {}
    func close() async {}
    func sendHIDOutputReport(_ report: [UInt8]) async throws {}
    func sendSerialBytes(_ bytes: [UInt8]) async throws {}
}

/// Placeholder audio capture adapter until Ticket 04 plugs in Core Audio Process Tap & AVAudioEngine.
final class PlaceholderAudioCaptureAdapter: AudioCaptureAdapter, Sendable {
    func authorizationStatus(for source: AudioInputKind) -> PermissionStatus { .notDetermined }
    func requestAuthorization(for source: AudioInputKind) async -> Bool { false }
    func startCapture(
        source: AudioInputKind,
        handler: @escaping @Sendable (AudioPCMChunk) -> Void
    ) async throws {}
    func stopCapture() async {}
}

/// Placeholder screen capture adapter until Ticket 05 plugs in ScreenCaptureKit.
final class PlaceholderScreenCaptureAdapter: ScreenCaptureAdapter, Sendable {
    func preflightPermission() -> Bool { false }
    func listDisplays() async throws -> [DisplayDescriptor] { [] }
    func setDisplayChangeHandler(_ handler: @escaping @Sendable ([DisplayDescriptor]) -> Void) {}
    func startCapture(
        displayID: UInt32,
        fps: Int,
        frameHandler: @escaping @Sendable (ScreenFrame) -> Void,
        errorHandler: @escaping @Sendable (String) -> Void
    ) async throws {}
    func stopCapture() async {}
}

/// Baseline system lifecycle adapter supporting App Nap suppression while streaming.
/// Extended in Ticket 07 with NSWorkspace sleep/wake & SMAppService Launch at Login.
final class PlaceholderSystemLifecycleAdapter: SystemLifecycleAdapter, @unchecked Sendable {
    private let lock = NSLock()
    private var activityToken: NSObjectProtocol?

    var launchAtLoginStatus: LaunchAtLoginStatus { .disabled }
    func setLaunchAtLogin(_ enabled: Bool) throws {}
    func setEventHandler(_ handler: @escaping @Sendable (SystemLifecycleEvent) -> Void) {}
    func startObserving() {}
    func stopObserving() {}

    func beginStreamingActivity(reason: String) {
        lock.lock()
        defer { lock.unlock() }
        guard activityToken == nil else { return }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: reason
        )
    }

    func endStreamingActivity() {
        lock.lock()
        let existing = activityToken
        activityToken = nil
        lock.unlock()
        if let existing {
            ProcessInfo.processInfo.endActivity(existing)
        }
    }
}
