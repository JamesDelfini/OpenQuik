import Foundation
import os
import OpenQuikCore

final class FakeCancellableToken: CancellableToken, Sendable {
    private let onCancel: @Sendable () -> Void
    private let cancelled = OSAllocatedUnfairLock(initialState: false)

    init(onCancel: @escaping @Sendable () -> Void = {}) {
        self.onCancel = onCancel
    }

    var isCancelled: Bool {
        cancelled.withLock { $0 }
    }

    func cancel() {
        let shouldFire = cancelled.withLock { state -> Bool in
            if state { return false }
            state = true
            return true
        }
        if shouldFire {
            onCancel()
        }
    }
}

final class FakeClock: ClockAdapter, Sendable {
    private struct ScheduledItem {
        let id: UInt64
        let fireTime: TimeInterval
        let action: @Sendable () -> Void
        var cancelled: Bool = false
    }

    private struct State {
        var now: TimeInterval
        var wallClock: TimeInterval
        var nextID: UInt64 = 1
        var recordedSleepsMilliseconds: [Int] = []
        var oneShotTimers: [ScheduledItem] = []
        var repeatingIntervalsMilliseconds: [Int] = []
        var activeRepeatingID: UInt64?
        var activeRepeatingAction: (@Sendable () -> Void)?
    }

    private let state: OSAllocatedUnfairLock<State>

    init(
        initialTime: TimeInterval = 100.0,
        initialWallClock: TimeInterval = 1_735_689_600.0
    ) {
        self.state = OSAllocatedUnfairLock(
            initialState: State(now: initialTime, wallClock: initialWallClock)
        )
    }

    var now: TimeInterval {
        state.withLock { $0.now }
    }

    func wallClockNow() -> TimeInterval {
        state.withLock { $0.wallClock }
    }

    func setWallClock(_ timestamp: TimeInterval) {
        state.withLock { $0.wallClock = timestamp }
    }

    var recordedSleepsMilliseconds: [Int] {
        state.withLock { $0.recordedSleepsMilliseconds }
    }

    var repeatingIntervalsMilliseconds: [Int] {
        state.withLock { $0.repeatingIntervalsMilliseconds }
    }

    func fireRepeatingTick() {
        let action = state.withLock { $0.activeRepeatingAction }
        action?()
    }

    func clearRecordedSleeps() {
        state.withLock { $0.recordedSleepsMilliseconds.removeAll() }
    }

    func advance(by seconds: TimeInterval) {
        let dueActions: [@Sendable () -> Void] = state.withLock { s in
            s.now += seconds
            s.wallClock += seconds
            var ready: [@Sendable () -> Void] = []
            var remaining: [ScheduledItem] = []
            for item in s.oneShotTimers {
                if item.cancelled { continue }
                if item.fireTime <= s.now + 1e-9 {
                    ready.append(item.action)
                } else {
                    remaining.append(item)
                }
            }
            s.oneShotTimers = remaining
            return ready
        }
        for action in dueActions {
            action()
        }
    }

    func sleep(milliseconds: Int) async {
        state.withLock { s in
            s.recordedSleepsMilliseconds.append(milliseconds)
        }
        advance(by: Double(milliseconds) / 1000.0)
        await Task.yield()
    }

    func scheduleRepeating(
        intervalMilliseconds: Int,
        action: @escaping @Sendable () -> Void
    ) -> any CancellableToken {
        let tokenID = state.withLock { s -> UInt64 in
            let id = s.nextID
            s.nextID += 1
            s.repeatingIntervalsMilliseconds.append(intervalMilliseconds)
            s.activeRepeatingID = id
            s.activeRepeatingAction = action
            return id
        }
        return FakeCancellableToken { [weak self] in
            self?.state.withLock { s in
                if s.activeRepeatingID == tokenID {
                    s.activeRepeatingID = nil
                    s.activeRepeatingAction = nil
                }
            }
        }
    }

    func scheduleOnce(
        delayMilliseconds: Int,
        action: @escaping @Sendable () -> Void
    ) -> any CancellableToken {
        let id = state.withLock { s -> UInt64 in
            let id = s.nextID
            s.nextID += 1
            s.oneShotTimers.append(
                ScheduledItem(
                    id: id,
                    fireTime: s.now + Double(delayMilliseconds) / 1000.0,
                    action: action
                )
            )
            return id
        }
        return FakeCancellableToken { [weak self] in
            self?.state.withLock { s in
                if let idx = s.oneShotTimers.firstIndex(where: { $0.id == id }) {
                    s.oneShotTimers[idx].cancelled = true
                }
            }
        }
    }
}

final class FakeSettingsStore: SettingsStore, Sendable {
    private struct State {
        var storedData: Data?
        var saveCount: Int = 0
    }

    private let state: OSAllocatedUnfairLock<State>

    init(initialData: Data? = nil) {
        self.state = OSAllocatedUnfairLock(initialState: State(storedData: initialData))
    }

    var storedData: Data? {
        state.withLock { $0.storedData }
    }

    var saveCount: Int {
        state.withLock { $0.saveCount }
    }

    func load() -> Data? {
        state.withLock { $0.storedData }
    }

    func save(_ data: Data) {
        state.withLock { s in
            s.storedData = data
            s.saveCount += 1
        }
    }
}

final class FakeControllerTransport: ControllerTransportAdapter, Sendable {
    private struct State {
        var devices: [USBDeviceDescriptor] = []
        var openedDevice: USBDeviceDescriptor?
        var openHistory: [USBDeviceDescriptor] = []
        var closeCount: Int = 0
        var eventHandler: (@Sendable (ControllerTransportEvent) -> Void)?
        var sentHIDReports: [[UInt8]] = []
        var sentSerialFrames: [[UInt8]] = []
        var onSendHID: (@Sendable ([UInt8], FakeControllerTransport) -> Void)?
        var onSendSerial: (@Sendable ([UInt8], FakeControllerTransport) -> Void)?
        var onOpen: (@Sendable (USBDeviceDescriptor) throws -> Void)?
        var onWriteError: (@Sendable () throws -> Void)?
        var holdWrites: Bool = false
        var heldWriteContinuations: [CheckedContinuation<Void, Never>] = []
        var inFlightWriteCount: Int = 0
        var discoveryStarted: Bool = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    init(devices: [USBDeviceDescriptor] = []) {
        state.withLock { $0.devices = devices }
    }

    var attachedDevices: [USBDeviceDescriptor] {
        state.withLock { $0.devices }
    }

    var openedDevice: USBDeviceDescriptor? {
        state.withLock { $0.openedDevice }
    }

    var openHistory: [USBDeviceDescriptor] {
        state.withLock { $0.openHistory }
    }

    var closeCount: Int {
        state.withLock { $0.closeCount }
    }

    var sentHIDReports: [[UInt8]] {
        state.withLock { $0.sentHIDReports }
    }

    var sentSerialFrames: [[UInt8]] {
        state.withLock { $0.sentSerialFrames }
    }

    var inFlightWriteCount: Int {
        state.withLock { $0.inFlightWriteCount }
    }

    var discoveryStarted: Bool {
        state.withLock { $0.discoveryStarted }
    }

    func clearSent() {
        state.withLock { s in
            s.sentHIDReports.removeAll()
            s.sentSerialFrames.removeAll()
        }
    }

    func setHoldWrites(_ hold: Bool) {
        state.withLock { $0.holdWrites = hold }
    }

    func releaseNextHeldWrite() {
        let cont: CheckedContinuation<Void, Never>? = state.withLock { s in
            guard !s.heldWriteContinuations.isEmpty else { return nil }
            return s.heldWriteContinuations.removeFirst()
        }
        cont?.resume()
    }

    func releaseAllHeldWrites() {
        let conts: [CheckedContinuation<Void, Never>] = state.withLock { s in
            let all = s.heldWriteContinuations
            s.heldWriteContinuations.removeAll()
            return all
        }
        for c in conts { c.resume() }
    }

    func setOnSendHID(_ handler: (@Sendable ([UInt8], FakeControllerTransport) -> Void)?) {
        state.withLock { $0.onSendHID = handler }
    }

    func setOnSendSerial(_ handler: (@Sendable ([UInt8], FakeControllerTransport) -> Void)?) {
        state.withLock { $0.onSendSerial = handler }
    }

    func setOnOpen(_ handler: (@Sendable (USBDeviceDescriptor) throws -> Void)?) {
        state.withLock { $0.onOpen = handler }
    }

    func setOnWriteError(_ handler: (@Sendable () throws -> Void)?) {
        state.withLock { $0.onWriteError = handler }
    }

    func emit(_ event: ControllerTransportEvent) {
        let handler = state.withLock { s -> (@Sendable (ControllerTransportEvent) -> Void)? in
            if case let .devicesChanged(devices) = event {
                s.devices = devices
            }
            return s.eventHandler
        }
        handler?(event)
    }

    func setEventHandler(_ handler: @escaping @Sendable (ControllerTransportEvent) -> Void) {
        state.withLock { $0.eventHandler = handler }
    }

    func startDiscovery() {
        state.withLock { $0.discoveryStarted = true }
    }

    func stopDiscovery() {
        state.withLock { $0.discoveryStarted = false }
    }

    func open(device: USBDeviceDescriptor) async throws {
        let openHook = state.withLock { $0.onOpen }
        if let openHook {
            try openHook(device)
        }
        state.withLock { s in
            s.openedDevice = device
            s.openHistory.append(device)
        }
    }

    func close() async {
        state.withLock { s in
            s.openedDevice = nil
            s.closeCount += 1
        }
    }

    func sendHIDOutputReport(_ report: [UInt8]) async throws {
        let writeErrorHook = state.withLock { $0.onWriteError }
        if let writeErrorHook {
            try writeErrorHook()
        }
        let (shouldHold, hook) = state.withLock { s -> (Bool, (@Sendable ([UInt8], FakeControllerTransport) -> Void)?) in
            s.inFlightWriteCount += 1
            s.sentHIDReports.append(report)
            return (s.holdWrites, s.onSendHID)
        }
        defer {
            state.withLock { $0.inFlightWriteCount -= 1 }
        }
        if shouldHold {
            await withCheckedContinuation { cont in
                state.withLock { $0.heldWriteContinuations.append(cont) }
            }
        }
        hook?(report, self)
    }

    func sendSerialBytes(_ bytes: [UInt8]) async throws {
        let writeErrorHook = state.withLock { $0.onWriteError }
        if let writeErrorHook {
            try writeErrorHook()
        }
        let (shouldHold, hook) = state.withLock { s -> (Bool, (@Sendable ([UInt8], FakeControllerTransport) -> Void)?) in
            s.inFlightWriteCount += 1
            s.sentSerialFrames.append(bytes)
            return (s.holdWrites, s.onSendSerial)
        }
        defer {
            state.withLock { $0.inFlightWriteCount -= 1 }
        }
        if shouldHold {
            await withCheckedContinuation { cont in
                state.withLock { $0.heldWriteContinuations.append(cont) }
            }
        }
        hook?(bytes, self)
    }
}

final class FakeAudioCapture: AudioCaptureAdapter, Sendable {
    struct StartCall: Equatable, Sendable {
        let source: AudioInputKind
        let target: AudioTarget
    }

    private struct State {
        var authStatuses: [AudioInputKind: PermissionStatus] = [
            .systemAudio: .unknown,
            .microphone: .authorized
        ]
        var requestResults: [AudioInputKind: Bool] = [
            .systemAudio: true,
            .microphone: true
        ]
        var availableTargets: [AudioTargetApplication] = []
        var listAudioTargetsCallCount: Int = 0
        var targetListChangeHandler: (@Sendable ([AudioTargetApplication]) -> Void)?
        var targetProcessChangeHandler: (@Sendable (String) -> Void)?
        var startError: (any Error)?
        var startResult: AudioCaptureStartResult = .attached
        var startResultHandler: (@Sendable (AudioInputKind, AudioTarget) -> AudioCaptureStartResult)?
        var holdStartCapturePredicate: (@Sendable (AudioInputKind, AudioTarget) -> Bool)?
        var heldStartContinuations: [CheckedContinuation<Void, Never>] = []
        var holdPostAttachPredicate: (@Sendable (AudioInputKind, AudioTarget) -> Bool)?
        var heldPostAttachContinuations: [CheckedContinuation<Void, Never>] = []
        var inFlightStartCaptureCount: Int = 0
        var activeSource: AudioInputKind?
        var activeTarget: AudioTarget?
        var activeHandler: (@Sendable (AudioPCMChunk) -> Void)?
        var startedSources: [AudioInputKind] = []
        var startedCaptures: [StartCall] = []
        var authorizationRequests: [AudioInputKind] = []
        var stopCount: Int = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var activeSource: AudioInputKind? {
        state.withLock { $0.activeSource }
    }

    var activeTarget: AudioTarget? {
        state.withLock { $0.activeTarget }
    }

    var startedSources: [AudioInputKind] {
        state.withLock { $0.startedSources }
    }

    var startedCaptures: [StartCall] {
        state.withLock { $0.startedCaptures }
    }

    var listAudioTargetsCallCount: Int {
        state.withLock { $0.listAudioTargetsCallCount }
    }

    var authorizationRequests: [AudioInputKind] {
        state.withLock { $0.authorizationRequests }
    }

    var stopCount: Int {
        state.withLock { $0.stopCount }
    }

    var inFlightStartCaptureCount: Int {
        state.withLock { $0.inFlightStartCaptureCount }
    }

    var heldStartCaptureCount: Int {
        state.withLock { $0.heldStartContinuations.count }
    }

    var heldPostAttachStartCaptureCount: Int {
        state.withLock { $0.heldPostAttachContinuations.count }
    }

    func setHoldStartCapture(_ predicate: (@Sendable (AudioInputKind, AudioTarget) -> Bool)?) {
        state.withLock { $0.holdStartCapturePredicate = predicate }
    }

    func setHoldStartCaptureAfterAttach(_ predicate: (@Sendable (AudioInputKind, AudioTarget) -> Bool)?) {
        state.withLock { $0.holdPostAttachPredicate = predicate }
    }

    func releaseNextHeldStartCapture() {
        let cont: CheckedContinuation<Void, Never>? = state.withLock { s in
            guard !s.heldStartContinuations.isEmpty else { return nil }
            return s.heldStartContinuations.removeFirst()
        }
        cont?.resume()
    }

    func releaseAllHeldStartCaptures() {
        let conts: [CheckedContinuation<Void, Never>] = state.withLock { s in
            let all = s.heldStartContinuations
            s.heldStartContinuations.removeAll()
            return all
        }
        for c in conts { c.resume() }
    }

    func releaseAllHeldPostAttachStartCaptures() {
        let conts: [CheckedContinuation<Void, Never>] = state.withLock { s in
            let all = s.heldPostAttachContinuations
            s.heldPostAttachContinuations.removeAll()
            return all
        }
        for c in conts { c.resume() }
    }

    func setAuthorizationStatus(_ status: PermissionStatus, for source: AudioInputKind) {
        state.withLock { $0.authStatuses[source] = status }
    }

    func setRequestAuthorizationResult(_ granted: Bool, for source: AudioInputKind) {
        state.withLock { $0.requestResults[source] = granted }
    }

    func setAvailableTargets(_ targets: [AudioTargetApplication]) {
        state.withLock { $0.availableTargets = targets }
    }

    func emitTargetListChanged(_ targets: [AudioTargetApplication]) {
        let handler = state.withLock { s -> (@Sendable ([AudioTargetApplication]) -> Void)? in
            s.availableTargets = targets
            return s.targetListChangeHandler
        }
        handler?(targets)
    }

    func emitTargetProcessChanged(_ bundleIdentifier: String) {
        let handler = state.withLock { $0.targetProcessChangeHandler }
        handler?(bundleIdentifier)
    }

    func setStartError(_ error: (any Error)?) {
        state.withLock { $0.startError = error }
    }

    func setStartResult(_ result: AudioCaptureStartResult) {
        state.withLock { $0.startResult = result }
    }

    func setStartResultHandler(_ handler: (@Sendable (AudioInputKind, AudioTarget) -> AudioCaptureStartResult)?) {
        state.withLock { $0.startResultHandler = handler }
    }

    func pushPCM(_ chunk: AudioPCMChunk) {
        let handler = state.withLock { $0.activeHandler }
        handler?(chunk)
    }

    func authorizationStatus(for source: AudioInputKind) -> PermissionStatus {
        state.withLock { $0.authStatuses[source] ?? .notDetermined }
    }

    func requestAuthorization(for source: AudioInputKind) async -> Bool {
        state.withLock { s -> Bool in
            s.authorizationRequests.append(source)
            let granted = s.requestResults[source] ?? false
            s.authStatuses[source] = granted ? .authorized : .denied
            return granted
        }
    }

    func listAudioTargets() -> [AudioTargetApplication] {
        state.withLock { s in
            s.listAudioTargetsCallCount += 1
            return s.availableTargets
        }
    }

    func setTargetListChangeHandler(_ handler: @escaping @Sendable ([AudioTargetApplication]) -> Void) {
        state.withLock { $0.targetListChangeHandler = handler }
    }

    func setTargetProcessChangeHandler(_ handler: @escaping @Sendable (String) -> Void) {
        state.withLock { $0.targetProcessChangeHandler = handler }
    }

    func startCapture(
        source: AudioInputKind,
        target: AudioTarget,
        handler: @escaping @Sendable (AudioPCMChunk) -> Void
    ) async throws -> AudioCaptureStartResult {
        let shouldHold: Bool = state.withLock { s in
            s.inFlightStartCaptureCount += 1
            return s.holdStartCapturePredicate?(source, target) ?? false
        }
        defer {
            state.withLock { $0.inFlightStartCaptureCount -= 1 }
        }
        if shouldHold {
            await withCheckedContinuation { cont in
                state.withLock { $0.heldStartContinuations.append(cont) }
            }
        }
        let (outcome, shouldHoldAfterAttach): (Result<AudioCaptureStartResult, any Error>, Bool) = state.withLock { s in
            if let err = s.startError {
                return (.failure(err), false)
            }
            let result = s.startResultHandler?(source, target) ?? s.startResult
            s.startedSources.append(source)
            s.startedCaptures.append(StartCall(source: source, target: target))
            switch result {
            case .attached:
                s.activeSource = source
                s.activeTarget = target
                s.activeHandler = handler
            case .waitingForTarget:
                s.activeSource = nil
                s.activeTarget = nil
                s.activeHandler = nil
            }
            let holdAfter = result == .attached && (s.holdPostAttachPredicate?(source, target) ?? false)
            return (.success(result), holdAfter)
        }
        if shouldHoldAfterAttach {
            await withCheckedContinuation { cont in
                state.withLock { $0.heldPostAttachContinuations.append(cont) }
            }
        }
        return try outcome.get()
    }

    func stopCapture() async {
        state.withLock { s in
            s.activeSource = nil
            s.activeTarget = nil
            s.activeHandler = nil
            s.stopCount += 1
        }
    }
}

final class FakeScreenCapture: ScreenCaptureAdapter, Sendable {
    private struct State {
        var permissionGranted: Bool = true
        var displays: [DisplayDescriptor] = []
        var listDisplaysError: (any Error)?
        var startCaptureError: (any Error)?
        var listDisplaysCallCount: Int = 0
        var startCaptureCalls: [(displayID: UInt32, fps: Int)] = []
        var stopCaptureCallCount: Int = 0
        var activeDisplayID: UInt32?
        var displayChangeHandler: (@Sendable ([DisplayDescriptor]) -> Void)?
        var frameHandler: (@Sendable (ScreenFrame) -> Void)?
        var errorHandler: (@Sendable (String) -> Void)?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    init(
        displays: [DisplayDescriptor] = [],
        permissionGranted: Bool = true
    ) {
        state.withLock { s in
            s.displays = displays
            s.permissionGranted = permissionGranted
        }
    }

    var startCaptureCalls: [(displayID: UInt32, fps: Int)] {
        state.withLock { $0.startCaptureCalls }
    }

    var stopCaptureCallCount: Int {
        state.withLock { $0.stopCaptureCallCount }
    }

    var listDisplaysCallCount: Int {
        state.withLock { $0.listDisplaysCallCount }
    }

    var activeDisplayID: UInt32? {
        state.withLock { $0.activeDisplayID }
    }

    func setPermissionGranted(_ granted: Bool) {
        state.withLock { $0.permissionGranted = granted }
    }

    func setDisplays(_ displays: [DisplayDescriptor]) {
        state.withLock { $0.displays = displays }
    }

    func setListDisplaysError(_ error: (any Error)?) {
        state.withLock { $0.listDisplaysError = error }
    }

    func setStartCaptureError(_ error: (any Error)?) {
        state.withLock { $0.startCaptureError = error }
    }

    func emitDisplaysChanged(_ displays: [DisplayDescriptor]) {
        let handler = state.withLock { s -> (@Sendable ([DisplayDescriptor]) -> Void)? in
            s.displays = displays
            return s.displayChangeHandler
        }
        handler?(displays)
    }

    func emitFrame(_ frame: ScreenFrame) {
        let handler = state.withLock { $0.frameHandler }
        handler?(frame)
    }

    func emitStreamError(_ message: String) {
        let handler = state.withLock { s -> (@Sendable (String) -> Void)? in
            s.activeDisplayID = nil
            s.frameHandler = nil
            return s.errorHandler
        }
        handler?(message)
    }

    func preflightPermission() -> Bool {
        state.withLock { $0.permissionGranted }
    }

    func listDisplays() async throws -> [DisplayDescriptor] {
        let result: Result<[DisplayDescriptor], any Error> = state.withLock { s in
            s.listDisplaysCallCount += 1
            if let error = s.listDisplaysError {
                return .failure(error)
            }
            return .success(s.displays)
        }
        return try result.get()
    }

    func setDisplayChangeHandler(_ handler: @escaping @Sendable ([DisplayDescriptor]) -> Void) {
        state.withLock { $0.displayChangeHandler = handler }
    }

    func startCapture(
        displayID: UInt32,
        fps: Int,
        frameHandler: @escaping @Sendable (ScreenFrame) -> Void,
        errorHandler: @escaping @Sendable (String) -> Void
    ) async throws {
        let err: (any Error)? = state.withLock { s in
            s.startCaptureCalls.append((displayID: displayID, fps: fps))
            if let error = s.startCaptureError {
                return error
            }
            s.activeDisplayID = displayID
            s.frameHandler = frameHandler
            s.errorHandler = errorHandler
            return nil
        }
        if let err {
            throw err
        }
    }

    func stopCapture() async {
        state.withLock { s in
            s.stopCaptureCallCount += 1
            s.activeDisplayID = nil
            s.frameHandler = nil
            s.errorHandler = nil
        }
    }
}

final class FakeSystemLifecycle: SystemLifecycleAdapter, Sendable {
    private struct State {
        var streamingActivityActive: Bool = false
        var beginActivityReasons: [String] = []
        var endActivityCount: Int = 0
        var launchAtLoginStatus: LaunchAtLoginStatus = .disabled
        var nextStatusAfterEnable: LaunchAtLoginStatus = .enabled
        var setLaunchAtLoginCalls: [Bool] = []
        var setLaunchAtLoginError: (any Error)?
        var eventHandler: (@Sendable (SystemLifecycleEvent) -> Void)?
        var isObserving: Bool = false
        var startObservingCount: Int = 0
        var stopObservingCount: Int = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    var streamingActivityActive: Bool {
        state.withLock { $0.streamingActivityActive }
    }

    var beginActivityReasons: [String] {
        state.withLock { $0.beginActivityReasons }
    }

    var endActivityCount: Int {
        state.withLock { $0.endActivityCount }
    }

    var isObserving: Bool {
        state.withLock { $0.isObserving }
    }

    var startObservingCount: Int {
        state.withLock { $0.startObservingCount }
    }

    var stopObservingCount: Int {
        state.withLock { $0.stopObservingCount }
    }

    var setLaunchAtLoginCalls: [Bool] {
        state.withLock { $0.setLaunchAtLoginCalls }
    }

    var launchAtLoginStatus: LaunchAtLoginStatus {
        state.withLock { $0.launchAtLoginStatus }
    }

    func setSimulatedLaunchAtLoginStatus(_ status: LaunchAtLoginStatus) {
        state.withLock { $0.launchAtLoginStatus = status }
    }

    func setNextStatusAfterEnable(_ status: LaunchAtLoginStatus) {
        state.withLock { $0.nextStatusAfterEnable = status }
    }

    func setLaunchAtLoginError(_ error: (any Error)?) {
        state.withLock { $0.setLaunchAtLoginError = error }
    }

    func emit(_ event: SystemLifecycleEvent) {
        let handler = state.withLock { $0.eventHandler }
        handler?(event)
    }

    func setLaunchAtLogin(_ enabled: Bool) throws {
        let errorToThrow: (any Error)? = state.withLock { s in
            s.setLaunchAtLoginCalls.append(enabled)
            if let err = s.setLaunchAtLoginError {
                return err
            }
            s.launchAtLoginStatus = enabled ? s.nextStatusAfterEnable : .disabled
            return nil
        }
        if let errorToThrow {
            throw errorToThrow
        }
    }

    func setEventHandler(_ handler: @escaping @Sendable (SystemLifecycleEvent) -> Void) {
        state.withLock { $0.eventHandler = handler }
    }

    func startObserving() {
        state.withLock { s in
            s.isObserving = true
            s.startObservingCount += 1
        }
    }

    func stopObserving() {
        state.withLock { s in
            s.isObserving = false
            s.stopObservingCount += 1
        }
    }

    func beginStreamingActivity(reason: String) {
        state.withLock { s in
            s.streamingActivityActive = true
            s.beginActivityReasons.append(reason)
        }
    }

    func endStreamingActivity() {
        state.withLock { s in
            s.streamingActivityActive = false
            s.endActivityCount += 1
        }
    }
}

struct TestHarness {
    let transport: FakeControllerTransport
    let audio: FakeAudioCapture
    let screen: FakeScreenCapture
    let lifecycle: FakeSystemLifecycle
    let store: FakeSettingsStore
    let clock: FakeClock
    let environment: PlatformEnvironment

    init(
        devices: [USBDeviceDescriptor] = [],
        initialSettingsData: Data? = nil,
        initialTime: TimeInterval = 100.0,
        initialWallClock: TimeInterval = 1_735_689_600.0
    ) {
        self.transport = FakeControllerTransport(devices: devices)
        self.audio = FakeAudioCapture()
        self.screen = FakeScreenCapture()
        self.lifecycle = FakeSystemLifecycle()
        self.store = FakeSettingsStore(initialData: initialSettingsData)
        self.clock = FakeClock(initialTime: initialTime, initialWallClock: initialWallClock)
        self.environment = PlatformEnvironment(
            controllerTransport: transport,
            audioCapture: audio,
            screenCapture: screen,
            systemLifecycle: lifecycle,
            settingsStore: store,
            clock: clock
        )
    }

    @MainActor
    func makeSession() -> OpenQuikSession {
        OpenQuikSession(environment: environment)
    }
}
