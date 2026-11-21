import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import OpenDXCore

/// Native macOS audio capture adapter:
/// - `.systemAudio`: Core Audio Process Tap (`AudioHardwareCreateProcessTap` + tap-only aggregate device)
///   capturing all Mac system output (speakers, headphones, Bluetooth, HDMI/DisplayPort) without virtual drivers.
/// - `.microphone`: `AVAudioEngine` input tap with `AVCaptureDevice` permission preflight/request.
final class NativeAudioCaptureAdapter: AudioCaptureAdapter, @unchecked Sendable {
    private struct ActiveProcessTap {
        var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
        var aggregateDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
        var ioProcID: AudioDeviceIOProcID?
    }

    private struct ActiveMicrophone {
        let engine: AVAudioEngine
    }

    private let stateQueue = DispatchQueue(
        label: "com.jamesdelfini.OpenDXRemastered.audio.state",
        qos: .userInitiated
    )
    private let ioQueue = DispatchQueue(
        label: "com.jamesdelfini.OpenDXRemastered.audio.io",
        qos: .userInteractive
    )

    private var activeTap: ActiveProcessTap?
    private var activeMic: ActiveMicrophone?

    deinit {
        stateQueue.sync {
            tearDownActiveCaptureLocked()
        }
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

    func startCapture(
        source: AudioInputKind,
        handler: @escaping @Sendable (AudioPCMChunk) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            stateQueue.async { [self] in
                tearDownActiveCaptureLocked()
                do {
                    switch source {
                    case .systemAudio:
                        try startCoreAudioProcessTapLocked(handler: handler)
                    case .microphone:
                        try startMicrophoneEngineLocked(handler: handler)
                    }
                    continuation.resume()
                } catch {
                    tearDownActiveCaptureLocked()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stopCapture() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            stateQueue.async { [self] in
                tearDownActiveCaptureLocked()
                continuation.resume()
            }
        }
    }

    // MARK: - Core Audio Process Tap (macOS 14.2+)

    private func startCoreAudioProcessTapLocked(
        handler: @escaping @Sendable (AudioPCMChunk) -> Void
    ) throws {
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

        var tapState = ActiveProcessTap(tapID: tapID)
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
