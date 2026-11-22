import AppKit
import AudioToolbox
import AVFoundation
import CoreAudio
import Darwin
import Foundation
import OpenDXCore

/// Native macOS audio capture adapter:
/// - `.systemAudio`: Core Audio Process Tap (`AudioHardwareCreateProcessTap` + tap-only aggregate device)
///   supporting either **All Mac Audio** (global tap excluding OpenDX Remastered) or a single
///   application **Audio Target** (stereo process mixdown across the app and its audio helper processes).
/// - `.microphone`: `AVAudioEngine` input tap with `AVCaptureDevice` permission preflight/request.
final class NativeAudioCaptureAdapter: AudioCaptureAdapter, @unchecked Sendable {
    private struct ActiveProcessTap {
        var target: AudioTarget
        var tappedProcessObjectIDs: Set<AudioObjectID>
        var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
        var aggregateDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
        var ioProcID: AudioDeviceIOProcID?
    }

    private struct ActiveMicrophone {
        let engine: AVAudioEngine
    }

    private struct CoreAudioProcessInfo {
        let objectID: AudioObjectID
        let pid: pid_t
        let bundleIdentifier: String?
        let isRunningOutput: Bool
    }

    private struct ObservingResources {
        let workspaceObservers: [NSObjectProtocol]
        let processListBlock: AudioObjectPropertyListenerBlock?
        let outputListeners: [AudioObjectID: AudioObjectPropertyListenerBlock]
    }

    private let stateQueueKey = DispatchSpecificKey<UInt8>()
    private let stateQueue = DispatchQueue(
        label: "\(AppBranding.bundleIdentifier).audio.state",
        qos: .userInitiated
    )
    private let listenerQueue = DispatchQueue(
        label: "\(AppBranding.bundleIdentifier).audio.listeners",
        qos: .utility
    )
    private let ioQueue = DispatchQueue(
        label: "\(AppBranding.bundleIdentifier).audio.io",
        qos: .userInteractive
    )

    private var activeTap: ActiveProcessTap?
    private var activeMic: ActiveMicrophone?

    private var targetListChangeHandler: (@Sendable ([AudioTargetApplication]) -> Void)?
    private var targetProcessChangeHandler: (@Sendable (String) -> Void)?
    private var isObservingTargets = false
    private var processListListenerBlock: AudioObjectPropertyListenerBlock?
    private var perProcessOutputListeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pendingTargetRefreshWorkItem: DispatchWorkItem?
    private var pendingTargetProcessChangeWorkItem: DispatchWorkItem?

    init() {
        stateQueue.setSpecific(key: stateQueueKey, value: 1)
    }

    deinit {
        let cleanup: ObservingResources
        if DispatchQueue.getSpecific(key: stateQueueKey) != nil {
            cleanup = takeObservingResourcesLocked()
            tearDownActiveCaptureLocked()
        } else {
            cleanup = stateQueue.sync {
                let resources = takeObservingResourcesLocked()
                tearDownActiveCaptureLocked()
                return resources
            }
        }
        Self.removeObservingResources(cleanup, listenerQueue: listenerQueue)
    }

    func authorizationStatus(for source: AudioInputKind) -> PermissionStatus {
        switch source {
        case .systemAudio:
            // macOS provides no public preflight API for NSAudioCaptureUsageDescription.
            // First user-initiated AudioHardwareCreateProcessTap triggers the OS prompt;
            // OpenDXSession tracks persisted `hasConfirmedSystemAudioPermission` for auto-resume.
            return .unknown
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .authorized
            case .notDetermined: return .notDetermined
            case .denied: return .denied
            case .restricted: return .restricted
            @unknown default: return .unknown
            }
        }
    }

    func requestAuthorization(for source: AudioInputKind) async -> Bool {
        switch source {
        case .systemAudio:
            // System audio prompt is triggered by Core Audio on tap creation.
            return true
        case .microphone:
            return await AVCaptureDevice.requestAccess(for: .audio)
        }
    }

    func listAudioTargets() -> [AudioTargetApplication] {
        Self.enumerateAudioTargets()
    }

    func setTargetListChangeHandler(_ handler: @escaping @Sendable ([AudioTargetApplication]) -> Void) {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.targetListChangeHandler = handler
            self.startObservingTargetsLocked()
        }
    }

    func setTargetProcessChangeHandler(_ handler: @escaping @Sendable (String) -> Void) {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.targetProcessChangeHandler = handler
            self.startObservingTargetsLocked()
        }
    }

    func startCapture(
        source: AudioInputKind,
        target: AudioTarget,
        handler: @escaping @Sendable (AudioPCMChunk) -> Void
    ) async throws -> AudioCaptureStartResult {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<AudioCaptureStartResult, Error>) in
            stateQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.tearDownActiveCaptureLocked()
                do {
                    let result: AudioCaptureStartResult
                    switch source {
                    case .systemAudio:
                        result = try self.startCoreAudioProcessTapLocked(target: target, handler: handler)
                    case .microphone:
                        try self.startMicrophoneEngineLocked(handler: handler)
                        result = .attached
                    }
                    continuation.resume(returning: result)
                } catch {
                    self.tearDownActiveCaptureLocked()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stopCapture() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            stateQueue.async { [weak self] in
                self?.tearDownActiveCaptureLocked()
                continuation.resume()
            }
        }
    }

    // MARK: - Live Target & Core Audio Process Observation

    private func handleTargetTopologyChanged() {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.syncPerProcessOutputListenersLocked()
            self.evaluateActiveTapProcessesLocked()
            self.scheduleTargetListRefreshLocked()
        }
    }

    private func startObservingTargetsLocked() {
        guard !isObservingTargets else { return }
        isObservingTargets = true

        var processListAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let listBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handleTargetTopologyChanged()
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &processListAddress,
            listenerQueue,
            listBlock
        )
        if status == noErr {
            processListListenerBlock = listBlock
        }

        syncPerProcessOutputListenersLocked()

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let workspaceNotifications: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification
        ]
        workspaceObservers = workspaceNotifications.map { name in
            workspaceCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.handleTargetTopologyChanged()
            }
        }
    }

    private func evaluateActiveTapProcessesLocked() {
        guard let tap = activeTap,
              case let .application(targetBundleID, _) = tap.target else {
            return
        }

        let currentMatchedIDs = Set(Self.matchedCoreAudioProcessObjectIDs(forBundleIdentifier: targetBundleID))
        if currentMatchedIDs == tap.tappedProcessObjectIDs {
            pendingTargetProcessChangeWorkItem?.cancel()
            pendingTargetProcessChangeWorkItem = nil
            return
        }

        if currentMatchedIDs.isEmpty {
            // Targeted app quit or all audio helper processes disappeared: tear down the stale tap immediately.
            pendingTargetProcessChangeWorkItem?.cancel()
            pendingTargetProcessChangeWorkItem = nil
            tearDownActiveCaptureLocked()
            targetProcessChangeHandler?(targetBundleID)
            return
        }

        // Helper process respawned or a new audio helper joined: coalesce rapid churn before re-attaching.
        pendingTargetProcessChangeWorkItem?.cancel()
        let expectedBundleID = targetBundleID
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingTargetProcessChangeWorkItem = nil
            guard let activeTap = self.activeTap,
                  case let .application(activeBundleID, _) = activeTap.target,
                  activeBundleID == expectedBundleID else {
                return
            }
            let latestMatchedIDs = Set(Self.matchedCoreAudioProcessObjectIDs(forBundleIdentifier: activeBundleID))
            guard latestMatchedIDs != activeTap.tappedProcessObjectIDs else {
                return
            }
            if latestMatchedIDs.isEmpty {
                self.tearDownActiveCaptureLocked()
            }
            self.targetProcessChangeHandler?(activeBundleID)
        }
        pendingTargetProcessChangeWorkItem = workItem
        stateQueue.asyncAfter(deadline: .now() + .milliseconds(120), execute: workItem)
    }

    private func takeObservingResourcesLocked() -> ObservingResources {
        pendingTargetRefreshWorkItem?.cancel()
        pendingTargetRefreshWorkItem = nil
        pendingTargetProcessChangeWorkItem?.cancel()
        pendingTargetProcessChangeWorkItem = nil
        targetListChangeHandler = nil
        targetProcessChangeHandler = nil

        let capturedObservers = workspaceObservers
        workspaceObservers.removeAll()

        let capturedProcessListBlock = processListListenerBlock
        processListListenerBlock = nil

        let capturedOutputListeners = perProcessOutputListeners
        perProcessOutputListeners.removeAll()

        isObservingTargets = false
        return ObservingResources(
            workspaceObservers: capturedObservers,
            processListBlock: capturedProcessListBlock,
            outputListeners: capturedOutputListeners
        )
    }

    private static func removeObservingResources(
        _ resources: ObservingResources,
        listenerQueue: DispatchQueue
    ) {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in resources.workspaceObservers {
            workspaceCenter.removeObserver(observer)
        }

        if let listBlock = resources.processListBlock {
            var processListAddress = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyProcessObjectList,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &processListAddress,
                listenerQueue,
                listBlock
            )
        }

        var outputAddress = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        for (objectID, block) in resources.outputListeners {
            _ = AudioObjectRemovePropertyListenerBlock(
                objectID,
                &outputAddress,
                listenerQueue,
                block
            )
        }
    }

    private func syncPerProcessOutputListenersLocked() {
        let currentIDs = Set(Self.queryCoreAudioProcessObjectIDs())
        var outputAddress = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        for (objectID, block) in perProcessOutputListeners where !currentIDs.contains(objectID) {
            _ = AudioObjectRemovePropertyListenerBlock(objectID, &outputAddress, listenerQueue, block)
            perProcessOutputListeners.removeValue(forKey: objectID)
        }

        for objectID in currentIDs where perProcessOutputListeners[objectID] == nil {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.stateQueue.async { [weak self] in
                    self?.scheduleTargetListRefreshLocked()
                }
            }
            let status = AudioObjectAddPropertyListenerBlock(
                objectID,
                &outputAddress,
                listenerQueue,
                block
            )
            if status == noErr {
                perProcessOutputListeners[objectID] = block
            }
        }
    }

    private func scheduleTargetListRefreshLocked() {
        pendingTargetRefreshWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, let handler = self.targetListChangeHandler else { return }
            let targets = Self.enumerateAudioTargets()
            handler(targets)
        }
        pendingTargetRefreshWorkItem = workItem
        stateQueue.asyncAfter(deadline: .now() + .milliseconds(120), execute: workItem)
    }

    // MARK: - Running Application Discovery & Multi-Process Matching

    private static func isSelfApplication(bundleIdentifier: String?, pid: pid_t) -> Bool {
        if pid == ProcessInfo.processInfo.processIdentifier {
            return true
        }
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else {
            return false
        }
        let lower = bundleIdentifier.lowercased()
        if lower == AppBranding.bundleIdentifier.lowercased() {
            return true
        }
        if let mainBundleID = Bundle.main.bundleIdentifier?.lowercased(), lower == mainBundleID {
            return true
        }
        return false
    }

    private static func bundleIDMatches(_ candidate: String?, targetBundleID: String) -> Bool {
        guard let candidate, !candidate.isEmpty else { return false }
        let lowerCandidate = candidate.lowercased()
        let lowerTarget = targetBundleID.lowercased()
        return lowerCandidate == lowerTarget || lowerCandidate.hasPrefix("\(lowerTarget).")
    }

    private static func parentPID(of pid: pid_t) -> pid_t? {
        guard pid > 1 else { return nil }
        var info = proc_bsdinfo()
        let expectedSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let actualSize = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, expectedSize)
        guard actualSize == expectedSize else { return nil }
        let ppid = pid_t(info.pbi_ppid)
        return ppid > 1 && ppid != pid ? ppid : nil
    }

    private static func processBelongsToApplication(
        _ process: CoreAudioProcessInfo,
        targetBundleID: String,
        targetPIDs: Set<pid_t>,
        pidToBundleID: [pid_t: String],
        parentCache: inout [pid_t: pid_t?]
    ) -> Bool {
        if isSelfApplication(bundleIdentifier: process.bundleIdentifier, pid: process.pid) {
            return false
        }
        if targetPIDs.contains(process.pid) {
            return true
        }
        if bundleIDMatches(process.bundleIdentifier, targetBundleID: targetBundleID) {
            return true
        }
        if let workspaceBundleID = pidToBundleID[process.pid],
           bundleIDMatches(workspaceBundleID, targetBundleID: targetBundleID) {
            return true
        }

        // Walk parent-PID ancestry for multi-process audio helpers (Chrome, Edge, Arc, Spotify, Electron).
        var currentPID = process.pid
        var visited: Set<pid_t> = [currentPID]
        for _ in 0..<16 {
            let nextParent: pid_t?
            if let cached = parentCache[currentPID] {
                nextParent = cached
            } else {
                let queried = parentPID(of: currentPID)
                parentCache[currentPID] = queried
                nextParent = queried
            }
            guard let parent = nextParent, visited.insert(parent).inserted else {
                break
            }
            if targetPIDs.contains(parent) {
                return true
            }
            if let parentBundleID = pidToBundleID[parent],
               bundleIDMatches(parentBundleID, targetBundleID: targetBundleID) {
                return true
            }
            currentPID = parent
        }
        return false
    }

    private static func enumerateAudioTargets() -> [AudioTargetApplication] {
        let runningApps = NSWorkspace.shared.runningApplications
        var pidToBundleID: [pid_t: String] = [:]
        var desktopAppsByBundleID: [String: (displayName: String, pids: Set<pid_t>)] = [:]

        for app in runningApps {
            let pid = app.processIdentifier
            let bundleID = app.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let bundleID, !bundleID.isEmpty {
                pidToBundleID[pid] = bundleID
            }

            guard app.activationPolicy == .regular,
                  let bundleID, !bundleID.isEmpty,
                  !isSelfApplication(bundleIdentifier: bundleID, pid: pid) else {
                continue
            }

            let rawName = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let displayName = rawName.isEmpty ? bundleID : rawName

            if var existing = desktopAppsByBundleID[bundleID] {
                existing.pids.insert(pid)
                if existing.displayName == bundleID && displayName != bundleID {
                    existing.displayName = displayName
                }
                desktopAppsByBundleID[bundleID] = existing
            } else {
                desktopAppsByBundleID[bundleID] = (displayName: displayName, pids: [pid])
            }
        }

        let coreAudioProcesses = queryCoreAudioProcesses()
        var parentCache: [pid_t: pid_t?] = [:]

        var targets: [AudioTargetApplication] = []
        targets.reserveCapacity(desktopAppsByBundleID.count)

        for (bundleID, appInfo) in desktopAppsByBundleID {
            let isPlaying = coreAudioProcesses.contains { process in
                process.isRunningOutput && processBelongsToApplication(
                    process,
                    targetBundleID: bundleID,
                    targetPIDs: appInfo.pids,
                    pidToBundleID: pidToBundleID,
                    parentCache: &parentCache
                )
            }
            targets.append(
                AudioTargetApplication(
                    bundleIdentifier: bundleID,
                    displayName: appInfo.displayName,
                    isPlayingAudio: isPlaying
                )
            )
        }

        return AudioTargetApplication.sortedForDisplay(targets)
    }

    private static func matchedCoreAudioProcessObjectIDs(forBundleIdentifier targetBundleID: String) -> [AudioObjectID] {
        let runningApps = NSWorkspace.shared.runningApplications
        var pidToBundleID: [pid_t: String] = [:]
        var targetPIDs: Set<pid_t> = []

        for app in runningApps {
            let pid = app.processIdentifier
            guard let bundleID = app.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !bundleID.isEmpty else {
                continue
            }
            pidToBundleID[pid] = bundleID
            if bundleIDMatches(bundleID, targetBundleID: targetBundleID),
               !isSelfApplication(bundleIdentifier: bundleID, pid: pid) {
                targetPIDs.insert(pid)
            }
        }

        let coreAudioProcesses = queryCoreAudioProcesses()
        var parentCache: [pid_t: pid_t?] = [:]
        var matched: [AudioObjectID] = []
        var seen: Set<AudioObjectID> = []

        for process in coreAudioProcesses {
            guard processBelongsToApplication(
                process,
                targetBundleID: targetBundleID,
                targetPIDs: targetPIDs,
                pidToBundleID: pidToBundleID,
                parentCache: &parentCache
            ) else {
                continue
            }
            if seen.insert(process.objectID).inserted {
                matched.append(process.objectID)
            }
        }
        return matched
    }

    private static func queryCoreAudioProcessObjectIDs() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        )
        guard sizeStatus == noErr, dataSize > 0 else { return [] }
        let count = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        guard count > 0 else { return [] }

        var objectIDs = [AudioObjectID](repeating: AudioObjectID(kAudioObjectUnknown), count: count)
        var actualSize = dataSize
        let dataStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &actualSize,
            &objectIDs
        )
        guard dataStatus == noErr else { return [] }
        let validCount = min(count, Int(actualSize) / MemoryLayout<AudioObjectID>.size)
        return objectIDs.prefix(validCount).filter { $0 != AudioObjectID(kAudioObjectUnknown) }
    }

    private static func queryCoreAudioProcesses() -> [CoreAudioProcessInfo] {
        queryCoreAudioProcessObjectIDs().map { objectID in
            CoreAudioProcessInfo(
                objectID: objectID,
                pid: processPID(for: objectID),
                bundleIdentifier: processBundleIdentifier(for: objectID),
                isRunningOutput: processIsRunningOutput(for: objectID)
            )
        }
    }

    private static func processPID(for processObjectID: AudioObjectID) -> pid_t {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        let status = AudioObjectGetPropertyData(processObjectID, &address, 0, nil, &size, &pid)
        return status == noErr ? pid : 0
    }

    private static func processBundleIdentifier(for processObjectID: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfString: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(processObjectID, &address, 0, nil, &size, &cfString)
        guard status == noErr, let retained = cfString?.takeRetainedValue() else {
            return nil
        }
        let trimmed = (retained as String).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func processIsRunningOutput(for processObjectID: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var isRunning: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(processObjectID, &address, 0, nil, &size, &isRunning)
        return status == noErr && isRunning != 0
    }

    // MARK: - Core Audio Process Tap (macOS 14.2+)

    private static let maxProcessTapCreationAttempts = 3

    private func createProcessTapLocked(
        for target: AudioTarget
    ) throws -> (description: CATapDescription, tapID: AudioObjectID, tappedProcessIDs: Set<AudioObjectID>)? {
        switch target {
        case .allSystemAudio:
            let excludedProcesses = currentProcessExcludedAudioObjects()
            let tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: excludedProcesses)
            tapDescription.name = "\(AppBranding.displayName) System Audio Tap"
            tapDescription.isPrivate = true
            tapDescription.muteBehavior = .unmuted

            var tapID = AudioObjectID(kAudioObjectUnknown)
            let tapStatus = AudioHardwareCreateProcessTap(tapDescription, &tapID)
            guard tapStatus == noErr, tapID != AudioObjectID(kAudioObjectUnknown) else {
                throw Self.classifyProcessTapError(tapStatus, stage: "creating Core Audio process tap")
            }
            return (tapDescription, tapID, [])

        case let .application(bundleIdentifier, displayName):
            var lastStatus: OSStatus = noErr
            for attempt in 0..<Self.maxProcessTapCreationAttempts {
                let matchedProcessIDs = Self.matchedCoreAudioProcessObjectIDs(forBundleIdentifier: bundleIdentifier)
                guard !matchedProcessIDs.isEmpty else {
                    return nil
                }
                let tapDescription = CATapDescription(stereoMixdownOfProcesses: matchedProcessIDs)
                tapDescription.name = "\(AppBranding.displayName) Audio Tap (\(displayName))"
                tapDescription.isPrivate = true
                tapDescription.muteBehavior = .unmuted

                var tapID = AudioObjectID(kAudioObjectUnknown)
                let tapStatus = AudioHardwareCreateProcessTap(tapDescription, &tapID)
                if tapStatus == noErr && tapID != AudioObjectID(kAudioObjectUnknown) {
                    return (tapDescription, tapID, Set(matchedProcessIDs))
                }

                lastStatus = tapStatus
                guard tapStatus == kAudioHardwareBadObjectError else {
                    throw Self.classifyProcessTapError(tapStatus, stage: "creating Core Audio process tap")
                }

                // Multi-process helper exit mid-creation: retry with fresh IDs; only wait if no processes remain.
                if attempt + 1 == Self.maxProcessTapCreationAttempts,
                   Self.matchedCoreAudioProcessObjectIDs(forBundleIdentifier: bundleIdentifier).isEmpty {
                    return nil
                }
            }
            throw Self.classifyProcessTapError(lastStatus, stage: "creating Core Audio process tap")
        }
    }

    private func startCoreAudioProcessTapLocked(
        target: AudioTarget,
        handler: @escaping @Sendable (AudioPCMChunk) -> Void
    ) throws -> AudioCaptureStartResult {
        guard let createdTap = try createProcessTapLocked(for: target) else {
            return .waitingForTarget
        }
        let tapDescription = createdTap.description
        let tapID = createdTap.tapID
        let tappedProcessIDs = createdTap.tappedProcessIDs

        var tapState = ActiveProcessTap(
            target: target,
            tappedProcessObjectIDs: tappedProcessIDs,
            tapID: tapID
        )
        activeTap = tapState

        var format = AudioStreamBasicDescription()
        var formatAddress = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let formatStatus = AudioObjectGetPropertyData(
            tapID,
            &formatAddress,
            0,
            nil,
            &formatSize,
            &format
        )
        guard formatStatus == noErr, format.mSampleRate > 0 else {
            throw AudioCaptureError.hardwareFailure(
                .systemAudio,
                "Could not read Core Audio tap stream format (OSStatus \(formatStatus))."
            )
        }

        let aggregateUID = "\(AppBranding.bundleIdentifier).tap.\(UUID().uuidString)"
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey as String: "\(AppBranding.displayName) Audio Tap",
            kAudioAggregateDeviceUIDKey as String: aggregateUID,
            kAudioAggregateDeviceIsPrivateKey as String: true,
            kAudioAggregateDeviceIsStackedKey as String: false,
            kAudioAggregateDeviceTapAutoStartKey as String: false,
            kAudioAggregateDeviceTapListKey as String: [
                [
                    kAudioSubTapUIDKey as String: tapDescription.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey as String: true
                ]
            ]
        ]

        var aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(
            aggregateDescription as CFDictionary,
            &aggregateDeviceID
        )
        guard aggStatus == noErr, aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) else {
            throw Self.classifyProcessTapError(aggStatus, stage: "creating tap aggregate device")
        }
        tapState.aggregateDeviceID = aggregateDeviceID
        activeTap = tapState

        let capturedFormat = format
        var ioProcID: AudioDeviceIOProcID?
        let ioProcStatus = AudioDeviceCreateIOProcIDWithBlock(
            &ioProcID,
            aggregateDeviceID,
            ioQueue
        ) { _, inInputData, _, _, _ in
            let mono = Self.extractMonoSamples(from: inInputData, format: capturedFormat)
            guard !mono.isEmpty else { return }
            handler(AudioPCMChunk(samples: mono, sampleRate: capturedFormat.mSampleRate))
        }
        guard ioProcStatus == noErr, let createdIOProc = ioProcID else {
            throw Self.classifyProcessTapError(ioProcStatus, stage: "attaching audio I/O proc")
        }
        tapState.ioProcID = createdIOProc
        activeTap = tapState

        let startStatus = AudioDeviceStart(aggregateDeviceID, createdIOProc)
        guard startStatus == noErr else {
            throw Self.classifyProcessTapError(startStatus, stage: "starting system audio tap")
        }

        return .attached
    }

    private func currentProcessExcludedAudioObjects() -> [AudioObjectID] {
        var pid = ProcessInfo.processInfo.processIdentifier
        var processObjectID = AudioObjectID(kAudioObjectUnknown)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var propSize = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            UInt32(MemoryLayout<pid_t>.size),
            &pid,
            &propSize,
            &processObjectID
        )
        if status == noErr && processObjectID != AudioObjectID(kAudioObjectUnknown) {
            return [processObjectID]
        }
        return []
    }

    private static func classifyProcessTapError(_ status: OSStatus, stage: String) -> AudioCaptureError {
        if status == kAudioHardwareIllegalOperationError || status == OSStatus(-66748) {
            return .permissionDenied(
                .systemAudio,
                "System audio capture was denied by macOS. Enable \(AppBranding.displayName) in System Settings → Privacy & Security → Screen & System Audio Recording, then click Start."
            )
        }
        return .hardwareFailure(
            .systemAudio,
            "System audio capture failed while \(stage) (OSStatus \(status)). Check System Settings → Privacy & Security → Screen & System Audio Recording."
        )
    }

    private static func extractMonoSamples(
        from inputData: UnsafePointer<AudioBufferList>,
        format: AudioStreamBasicDescription
    ) -> [Float] {
        let bufferList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        guard !bufferList.isEmpty else { return [] }

        let isFloat = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isNonInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let channels = max(1, Int(format.mChannelsPerFrame))

        if isFloat {
            if isNonInterleaved {
                guard let ch0Data = bufferList[0].mData else { return [] }
                let frameCount = Int(bufferList[0].mDataByteSize) / MemoryLayout<Float>.size
                guard frameCount > 0 else { return [] }
                let ch0 = ch0Data.assumingMemoryBound(to: Float.self)

                if bufferList.count >= 2, let ch1Data = bufferList[1].mData {
                    let ch1Frames = Int(bufferList[1].mDataByteSize) / MemoryLayout<Float>.size
                    let count = min(frameCount, ch1Frames)
                    let ch1 = ch1Data.assumingMemoryBound(to: Float.self)
                    var mono = [Float](repeating: 0, count: count)
                    for i in 0..<count {
                        mono[i] = 0.5 * (ch0[i] + ch1[i])
                    }
                    return mono
                } else {
                    return Array(UnsafeBufferPointer(start: ch0, count: frameCount))
                }
            } else {
                guard let rawData = bufferList[0].mData else { return [] }
                let totalFloats = Int(bufferList[0].mDataByteSize) / MemoryLayout<Float>.size
                let frameCount = totalFloats / channels
                guard frameCount > 0 else { return [] }
                let ptr = rawData.assumingMemoryBound(to: Float.self)

                if channels == 1 {
                    return Array(UnsafeBufferPointer(start: ptr, count: frameCount))
                } else if channels == 2 {
                    var mono = [Float](repeating: 0, count: frameCount)
                    for i in 0..<frameCount {
                        mono[i] = 0.5 * (ptr[i * 2] + ptr[i * 2 + 1])
                    }
                    return mono
                } else {
                    let invChannels = 1.0 / Float(channels)
                    var mono = [Float](repeating: 0, count: frameCount)
                    for i in 0..<frameCount {
                        var sum: Float = 0
                        let base = i * channels
                        for c in 0..<channels {
                            sum += ptr[base + c]
                        }
                        mono[i] = sum * invChannels
                    }
                    return mono
                }
            }
        }

        let isSignedInt = (format.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0
        if isSignedInt && format.mBitsPerChannel == 16 {
            let scale: Float = 1.0 / 32768.0
            if isNonInterleaved {
                guard let ch0Data = bufferList[0].mData else { return [] }
                let frameCount = Int(bufferList[0].mDataByteSize) / MemoryLayout<Int16>.size
                guard frameCount > 0 else { return [] }
                let ch0 = ch0Data.assumingMemoryBound(to: Int16.self)

                if bufferList.count >= 2, let ch1Data = bufferList[1].mData {
                    let count = min(frameCount, Int(bufferList[1].mDataByteSize) / MemoryLayout<Int16>.size)
                    let ch1 = ch1Data.assumingMemoryBound(to: Int16.self)
                    var mono = [Float](repeating: 0, count: count)
                    for i in 0..<count {
                        mono[i] = 0.5 * (Float(ch0[i]) + Float(ch1[i])) * scale
                    }
                    return mono
                } else {
                    var mono = [Float](repeating: 0, count: frameCount)
                    for i in 0..<frameCount {
                        mono[i] = Float(ch0[i]) * scale
                    }
                    return mono
                }
            } else {
                guard let rawData = bufferList[0].mData else { return [] }
                let totalSamples = Int(bufferList[0].mDataByteSize) / MemoryLayout<Int16>.size
                let frameCount = totalSamples / channels
                guard frameCount > 0 else { return [] }
                let ptr = rawData.assumingMemoryBound(to: Int16.self)
                let invChannels = scale / Float(channels)
                var mono = [Float](repeating: 0, count: frameCount)
                for i in 0..<frameCount {
                    var sum: Float = 0
                    let base = i * channels
                    for c in 0..<channels {
                        sum += Float(ptr[base + c])
                    }
                    mono[i] = sum * invChannels
                }
                return mono
            }
        }

        return []
    }

    // MARK: - Mac Microphone via AVAudioEngine

    private func startMicrophoneEngineLocked(
        handler: @escaping @Sendable (AudioPCMChunk) -> Void
    ) throws {
        let authStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        guard authStatus == .authorized else {
            throw AudioCaptureError.permissionDenied(
                .microphone,
                "Microphone permission required. Enable \(AppBranding.displayName) in System Settings → Privacy & Security → Microphone, then click Start."
            )
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw AudioCaptureError.unavailable(
                .microphone,
                "No active microphone input device was found on this Mac."
            )
        }

        let sampleRate = format.sampleRate
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            let frameLength = Int(buffer.frameLength)
            guard frameLength > 0 else { return }
            let channelCount = Int(buffer.format.channelCount)

            if let floatData = buffer.floatChannelData {
                if channelCount >= 2 {
                    let ch0 = floatData[0]
                    let ch1 = floatData[1]
                    var mono = [Float](repeating: 0, count: frameLength)
                    for i in 0..<frameLength {
                        mono[i] = 0.5 * (ch0[i] + ch1[i])
                    }
                    handler(AudioPCMChunk(samples: mono, sampleRate: sampleRate))
                } else {
                    let mono = Array(UnsafeBufferPointer(start: floatData[0], count: frameLength))
                    handler(AudioPCMChunk(samples: mono, sampleRate: sampleRate))
                }
            } else if let int16Data = buffer.int16ChannelData {
                let scale: Float = 1.0 / 32768.0
                let ch0 = int16Data[0]
                var mono = [Float](repeating: 0, count: frameLength)
                if channelCount >= 2 {
                    let ch1 = int16Data[1]
                    for i in 0..<frameLength {
                        mono[i] = 0.5 * (Float(ch0[i]) + Float(ch1[i])) * scale
                    }
                } else {
                    for i in 0..<frameLength {
                        mono[i] = Float(ch0[i]) * scale
                    }
                }
                handler(AudioPCMChunk(samples: mono, sampleRate: sampleRate))
            }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            engine.stop()
            throw AudioCaptureError.hardwareFailure(
                .microphone,
                "Could not start Mac microphone capture: \(error.localizedDescription)"
            )
        }

        activeMic = ActiveMicrophone(engine: engine)
    }

    // MARK: - Teardown

    private func tearDownActiveCaptureLocked() {
        pendingTargetProcessChangeWorkItem?.cancel()
        pendingTargetProcessChangeWorkItem = nil

        if let mic = activeMic {
            mic.engine.inputNode.removeTap(onBus: 0)
            mic.engine.stop()
            activeMic = nil
        }

        if let tap = activeTap {
            // Exact Core Audio teardown order:
            // AudioDeviceStop -> AudioDeviceDestroyIOProcID -> AudioHardwareDestroyAggregateDevice -> AudioHardwareDestroyProcessTap
            if tap.aggregateDeviceID != AudioObjectID(kAudioObjectUnknown), let ioProc = tap.ioProcID {
                _ = AudioDeviceStop(tap.aggregateDeviceID, ioProc)
                _ = AudioDeviceDestroyIOProcID(tap.aggregateDeviceID, ioProc)
            }
            if tap.aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
                _ = AudioHardwareDestroyAggregateDevice(tap.aggregateDeviceID)
            }
            if tap.tapID != AudioObjectID(kAudioObjectUnknown) {
                _ = AudioHardwareDestroyProcessTap(tap.tapID)
            }
            activeTap = nil
        }
    }
}
