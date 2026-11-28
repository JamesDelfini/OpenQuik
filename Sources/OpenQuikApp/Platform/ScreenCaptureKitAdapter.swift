import AppKit
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import OpenQuikCore
import ScreenCaptureKit

enum ScreenCaptureKitError: LocalizedError {
    case permissionDenied
    case displayNotFound(UInt32)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return OpenQuikSession.screenRecordingPermissionMessage
        case let .displayNotFound(id):
            return "Display \(id) is no longer available."
        }
    }
}

final class ScreenCaptureKitAdapter: NSObject, ScreenCaptureAdapter, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var displayChangeHandler: (@Sendable ([DisplayDescriptor]) -> Void)?
    private var activeStream: SCStream?
    private var frameHandler: (@Sendable (ScreenFrame) -> Void)?
    private var errorHandler: (@Sendable (String) -> Void)?
    private var pendingRefreshTask: Task<Void, Never>?

    private let sampleQueue = DispatchQueue(
        label: "\(AppBranding.bundleIdentifier).ScreenCaptureSamples",
        qos: .userInteractive
    )
    private var screenParamsObserver: NSObjectProtocol?

    private static let displayReconfigCallback: CGDisplayReconfigurationCallBack = { _, flags, userInfo in
        guard !flags.contains(.beginConfigurationFlag),
              let userInfo else {
            return
        }
        let adapter = Unmanaged<ScreenCaptureKitAdapter>.fromOpaque(userInfo).takeUnretainedValue()
        adapter.scheduleDisplayRefresh()
    }

    override init() {
        super.init()
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRegisterReconfigurationCallback(Self.displayReconfigCallback, userInfo)

        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.scheduleDisplayRefresh()
        }
    }

    deinit {
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRemoveReconfigurationCallback(Self.displayReconfigCallback, userInfo)
        if let observer = screenParamsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        let pending = lock.withLock { () -> Task<Void, Never>? in
            let existing = pendingRefreshTask
            pendingRefreshTask = nil
            return existing
        }
        pending?.cancel()
    }

    func preflightPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    func listDisplays() async throws -> [DisplayDescriptor] {
        if CGPreflightScreenCaptureAccess() {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(
                    false,
                    onScreenWindowsOnly: true
                )
                let names = await MainActor.run { Self.localizedNamesByDisplayID() }
                let descriptors = content.displays.map { display in
                    let id = display.displayID
                    return DisplayDescriptor(
                        displayID: id,
                        uuid: Self.displayUUID(for: id),
                        name: names[id] ?? "Display \(id)",
                        width: display.width,
                        height: display.height,
                        isMain: CGDisplayIsMain(id) != 0
                    )
                }
                return Self.sortDisplays(descriptors)
            } catch {
                // Fall back to CoreGraphics enumeration if ScreenCaptureKit fails unexpectedly
                return await Self.enumerateCoreGraphicsDisplays()
            }
        }
        // Avoid triggering an unsolicited macOS TCC prompt simply for listing connected displays
        return await Self.enumerateCoreGraphicsDisplays()
    }

    func setDisplayChangeHandler(_ handler: @escaping @Sendable ([DisplayDescriptor]) -> Void) {
        lock.withLock {
            displayChangeHandler = handler
        }
    }

    func startCapture(
        displayID: UInt32,
        fps: Int,
        frameHandler: @escaping @Sendable (ScreenFrame) -> Void,
        errorHandler: @escaping @Sendable (String) -> Void
    ) async throws {
        await stopCapture()

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
        } catch {
            if Self.isPermissionError(error) || !CGPreflightScreenCaptureAccess() {
                throw ScreenCaptureKitError.permissionDenied
            }
            throw error
        }

        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenCaptureKitError.displayNotFound(displayID)
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = ScreenSyncRenderer.captureWidth
        config.height = ScreenSyncRenderer.captureHeight
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let clampedFPS = max(1, min(30, fps))
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(clampedFPS))
        config.showsCursor = false
        config.capturesAudio = false
        config.queueDepth = 3

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)

        lock.withLock {
            activeStream = stream
            self.frameHandler = frameHandler
            self.errorHandler = errorHandler
        }

        do {
            try await stream.startCapture()
        } catch {
            lock.withLock {
                if activeStream === stream {
                    activeStream = nil
                    self.frameHandler = nil
                    self.errorHandler = nil
                }
            }
            if Self.isPermissionError(error) || !CGPreflightScreenCaptureAccess() {
                throw ScreenCaptureKitError.permissionDenied
            }
            throw error
        }
    }

    func stopCapture() async {
        let streamToStop = lock.withLock { () -> SCStream? in
            let current = activeStream
            activeStream = nil
            frameHandler = nil
            errorHandler = nil
            return current
        }

        if let streamToStop {
            try? await streamToStop.stopCapture()
        }
    }

    // MARK: - SCStreamOutput

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen, CMSampleBufferIsValid(sampleBuffer) else { return }

        guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: false
        ) as? [[SCStreamFrameInfo: Any]],
              let attachments = attachmentsArray.first,
              let statusRaw = attachments[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw),
              status == .complete else {
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)

        guard let frame = ScreenSyncRenderer.makeFrameFromBGRA(
            baseAddress: baseAddress,
            byteCount: height * bytesPerRow,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow
        ) else {
            return
        }

        let handler = lock.withLock { () -> (@Sendable (ScreenFrame) -> Void)? in
            guard activeStream === stream else { return nil }
            return frameHandler
        }
        handler?(frame)
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let handler = lock.withLock { () -> (@Sendable (String) -> Void)? in
            guard activeStream === stream else { return nil }
            let h = errorHandler
            activeStream = nil
            frameHandler = nil
            errorHandler = nil
            return h
        }
        handler?(error.localizedDescription)
    }

    // MARK: - Display Enumeration & Reconfiguration Helpers

    private func scheduleDisplayRefresh() {
        lock.withLock {
            pendingRefreshTask?.cancel()
            pendingRefreshTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, let self else { return }
                let displays = (try? await self.listDisplays()) ?? []
                let handler = self.lock.withLock { self.displayChangeHandler }
                handler?(displays)
            }
        }
    }

    private static func enumerateCoreGraphicsDisplays() async -> [DisplayDescriptor] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            return []
        }
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displayIDs, &count) == .success else {
            return []
        }
        let ids = Array(displayIDs.prefix(Int(count)))
        let names = await MainActor.run { localizedNamesByDisplayID() }
        let descriptors = ids.map { id in
            DisplayDescriptor(
                displayID: id,
                uuid: displayUUID(for: id),
                name: names[id] ?? "Display \(id)",
                width: CGDisplayPixelsWide(id),
                height: CGDisplayPixelsHigh(id),
                isMain: CGDisplayIsMain(id) != 0
            )
        }
        return sortDisplays(descriptors)
    }

    @MainActor
    private static func localizedNamesByDisplayID() -> [CGDirectDisplayID: String] {
        var map: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                map[CGDirectDisplayID(num.uint32Value)] = screen.localizedName
            }
        }
        return map
    }

    private static func displayUUID(for displayID: CGDirectDisplayID) -> String? {
        guard let cfUUID = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(kCFAllocatorDefault, cfUUID) as String?
    }

    private static func sortDisplays(_ displays: [DisplayDescriptor]) -> [DisplayDescriptor] {
        displays.sorted { lhs, rhs in
            if lhs.isMain != rhs.isMain {
                return lhs.isMain
            }
            return lhs.displayID < rhs.displayID
        }
    }

    private static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain,
           nsError.code == SCStreamError.userDeclined.rawValue {
            return true
        }
        let desc = nsError.localizedDescription
        return desc.localizedCaseInsensitiveContains("declined")
            || desc.localizedCaseInsensitiveContains("permission")
            || desc.localizedCaseInsensitiveContains("TCC")
    }
}
