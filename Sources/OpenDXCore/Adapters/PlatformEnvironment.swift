import Foundation

public protocol CancellableToken: Sendable {
    func cancel()
}

public protocol ControllerTransportAdapter: Sendable {
    var attachedDevices: [USBDeviceDescriptor] { get }
    func setEventHandler(_ handler: @escaping @Sendable (ControllerTransportEvent) -> Void)
    func startDiscovery()
    func stopDiscovery()
    func open(device: USBDeviceDescriptor) async throws
    func close() async
    func sendHIDOutputReport(_ report: [UInt8]) async throws
    func sendSerialBytes(_ bytes: [UInt8]) async throws
}

public protocol AudioCaptureAdapter: Sendable {
    func authorizationStatus(for source: AudioInputKind) -> PermissionStatus
    func requestAuthorization(for source: AudioInputKind) async -> Bool
    func listAudioTargets() -> [AudioTargetApplication]
    func setTargetListChangeHandler(_ handler: @escaping @Sendable ([AudioTargetApplication]) -> Void)
    func setTargetProcessChangeHandler(_ handler: @escaping @Sendable (String) -> Void)
    func startCapture(
        source: AudioInputKind,
        target: AudioTarget,
        handler: @escaping @Sendable (AudioPCMChunk) -> Void
    ) async throws -> AudioCaptureStartResult
    func stopCapture() async
}

public extension AudioCaptureAdapter {
    func setTargetProcessChangeHandler(_ handler: @escaping @Sendable (String) -> Void) {}
}

public protocol ScreenCaptureAdapter: Sendable {
    func preflightPermission() -> Bool
    func listDisplays() async throws -> [DisplayDescriptor]
    func setDisplayChangeHandler(_ handler: @escaping @Sendable ([DisplayDescriptor]) -> Void)
    func startCapture(
        displayID: UInt32,
        fps: Int,
        frameHandler: @escaping @Sendable (ScreenFrame) -> Void,
        errorHandler: @escaping @Sendable (String) -> Void
    ) async throws
    func stopCapture() async
}

public protocol SystemLifecycleAdapter: Sendable {
    var launchAtLoginStatus: LaunchAtLoginStatus { get }
    func setLaunchAtLogin(_ enabled: Bool) throws
    func setEventHandler(_ handler: @escaping @Sendable (SystemLifecycleEvent) -> Void)
    func startObserving()
    func stopObserving()
    func beginStreamingActivity(reason: String)
    func endStreamingActivity()
}

public protocol SettingsStore: Sendable {
    func load() -> Data?
    func save(_ data: Data)
}

public protocol ClockAdapter: Sendable {
    var now: TimeInterval { get }
    func wallClockNow() -> TimeInterval
    func sleep(milliseconds: Int) async
    func scheduleRepeating(
        intervalMilliseconds: Int,
        action: @escaping @Sendable () -> Void
    ) -> any CancellableToken
    func scheduleOnce(
        delayMilliseconds: Int,
        action: @escaping @Sendable () -> Void
    ) -> any CancellableToken
}

public extension ClockAdapter {
    func wallClockNow() -> TimeInterval {
        Date().timeIntervalSince1970
    }
}

public struct PlatformEnvironment: Sendable {
    public let controllerTransport: any ControllerTransportAdapter
    public let audioCapture: any AudioCaptureAdapter
    public let screenCapture: any ScreenCaptureAdapter
    public let systemLifecycle: any SystemLifecycleAdapter
    public let settingsStore: any SettingsStore
    public let clock: any ClockAdapter

    public init(
        controllerTransport: any ControllerTransportAdapter,
        audioCapture: any AudioCaptureAdapter,
        screenCapture: any ScreenCaptureAdapter,
        systemLifecycle: any SystemLifecycleAdapter,
        settingsStore: any SettingsStore,
        clock: any ClockAdapter
    ) {
        self.controllerTransport = controllerTransport
        self.audioCapture = audioCapture
        self.screenCapture = screenCapture
        self.systemLifecycle = systemLifecycle
        self.settingsStore = settingsStore
        self.clock = clock
    }
}
