import Foundation
import Observation

internal struct DisplayIdentity: Equatable, Sendable {
    let displayID: UInt32?
    let uuid: String?
    let name: String?

    init(displayID: UInt32? = nil, uuid: String?, name: String?) {
        self.displayID = displayID
        self.uuid = uuid
        self.name = name
    }

    init(_ descriptor: DisplayDescriptor) {
        self.displayID = descriptor.displayID
        self.uuid = descriptor.uuid
        self.name = descriptor.name
    }
}

@MainActor
@Observable
internal final class ScreenSyncState {
    var availableDisplays: [DisplayDescriptor] = []
    var selectedDisplayID: UInt32?
    var activeCaptureDisplay: DisplayIdentity?
    var lastInterruptedDisplay: DisplayIdentity?
    var disconnectedDisplay: DisplayIdentity?
    var pausedForDisconnect: Bool = false
    var latestFrame: ScreenFrame?
    var statusText: String = "Stopped"
    var errorMessage: String?

    @ObservationIgnored
    let frameBox = ScreenFrameBox()
}

extension OpenQuikSession {
    public nonisolated static let screenRecordingPermissionMessage =
        "Screen Recording permission required. Enable access in System Settings → Privacy & Security → Screen & System Audio Recording."

    internal func configureScreenSync() {
        environment.screenCapture.setDisplayChangeHandler { [weak self] displays in
            Task { @MainActor [weak self] in
                await self?.handleDisplaysChanged(displays)
            }
        }
    }

    public var availableDisplays: [DisplayDescriptor] {
        screenSyncState.availableDisplays
    }

    public var selectedDisplayID: UInt32? {
        screenSyncState.selectedDisplayID
    }

    public var selectedDisplay: DisplayDescriptor? {
        guard let id = screenSyncState.selectedDisplayID else { return nil }
        return screenSyncState.availableDisplays.first(where: { $0.displayID == id })
    }

    public var latestScreenFrame: ScreenFrame? {
        screenSyncState.latestFrame ?? screenSyncState.frameBox.snapshot().frame
    }

    public var screenSyncStatus: String {
        screenSyncState.statusText
    }

    public var screenSyncError: String? {
        screenSyncState.errorMessage
    }

    public var hasScreenRecordingPermission: Bool {
        environment.screenCapture.preflightPermission()
    }

    public var screenLEDPlacements: [ScreenLEDPlacement] {
        ScreenSyncRenderer.layoutLEDs(layout: settings.screenLayout, depth: settings.depth)
    }

    public var screenLayoutMismatchWarning: String? {
        ScreenSyncRenderer.layoutMismatchWarning(
            layout: settings.screenLayout,
            ledCount: settings.clampedLEDCount
        )
    }

    public func setScreenSyncStyle(_ style: ScreenSyncStyle) {
        updateSettings { $0.syncStyle = style }
    }

    public func setScreenSmoothing(_ smooth: Int) {
        updateSettings { $0.smooth = max(0, min(95, smooth)) }
    }

    public func setScreenSaturationBoost(_ boost: Int) {
        updateSettings { $0.satBoost = max(0, min(100, boost)) }
    }

    public func setScreenEdgeDepth(_ depth: Int) {
        updateSettings { $0.depth = max(3, min(40, depth)) }
    }

    public func setScreenBlackCutoff(_ cutoff: Int) {
        updateSettings { $0.blackCut = max(0, min(60, cutoff)) }
    }

    public func setScreenLayout(_ layout: ScreenLayout) {
        let clamped = ScreenLayout(
            left: max(0, min(253, layout.left)),
            top: max(0, min(253, layout.top)),
            right: max(0, min(253, layout.right)),
            bottom: max(0, min(253, layout.bottom)),
            start: layout.start,
            direction: layout.direction
        )
        updateSettings { $0.screenLayout = clamped }
    }

    public func setScreenLayoutSides(
        left: Int? = nil,
        top: Int? = nil,
        right: Int? = nil,
        bottom: Int? = nil
    ) {
        updateSettings { s in
            if let left { s.screenLayout.left = max(0, min(253, left)) }
            if let top { s.screenLayout.top = max(0, min(253, top)) }
            if let right { s.screenLayout.right = max(0, min(253, right)) }
            if let bottom { s.screenLayout.bottom = max(0, min(253, bottom)) }
        }
    }

    public func setScreenLayoutStartCorner(_ corner: StartCorner) {
        updateSettings { $0.screenLayout.start = corner }
    }

    public func setScreenLayoutDirection(_ direction: WalkDirection) {
        updateSettings { $0.screenLayout.direction = direction }
    }

    public func applyAutoScreenLayout(sides: Int) {
        let computed = ScreenSyncRenderer.autoLayout(sides: sides, ledCount: settings.clampedLEDCount)
        updateSettings { $0.screenLayout = computed }
    }

    public func refreshDisplays() async {
        do {
            let displays = try await environment.screenCapture.listDisplays()
            screenSyncState.availableDisplays = displays
            screenSyncState.selectedDisplayID = resolveDisplay(in: displays)?.displayID
        } catch {
            let msg = formatScreenCaptureError(error)
            screenSyncState.errorMessage = msg
            statusMessage = msg
            appendDebugLog("Display refresh failed: \(error.localizedDescription)")
        }
    }

    public func selectDisplay(id: UInt32) async {
        guard let display = screenSyncState.availableDisplays.first(where: { $0.displayID == id }) else {
            return
        }
        await selectDisplay(display)
    }

    public func selectDisplay(_ display: DisplayDescriptor) async {
        screenSyncState.selectedDisplayID = display.displayID
        clearDisconnectTracking()

        updateSettings { s in
            s.selectedDisplayUUID = display.uuid
            s.selectedDisplayName = display.name
        }

        if isScreenCaptureRunning && screenSyncState.activeCaptureDisplay?.displayID != display.displayID {
            await startCaptureOnDisplay(display)
        }
    }

    public func startScreenSync(requireExistingPermission: Bool = false) async {
        if requireExistingPermission && !environment.screenCapture.preflightPermission() {
            let msg = Self.screenRecordingPermissionMessage
            isScreenCaptureRunning = false
            screenSyncState.statusText = "Permission required"
            screenSyncState.errorMessage = msg
            statusMessage = msg
            appendDebugLog("Screen Sync auto-resume skipped: Screen Recording permission not granted")
            return
        }

        let displays: [DisplayDescriptor]
        do {
            displays = try await environment.screenCapture.listDisplays()
        } catch {
            let msg = formatScreenCaptureError(error)
            isScreenCaptureRunning = false
            screenSyncState.statusText = "Permission required"
            screenSyncState.errorMessage = msg
            statusMessage = msg
            appendDebugLog("Screen Sync listDisplays failed: \(error.localizedDescription)")
            return
        }

        screenSyncState.availableDisplays = displays
        guard let target = resolveDisplay(in: displays) else {
            let msg = environment.screenCapture.preflightPermission()
                ? "No displays available for Screen Sync."
                : Self.screenRecordingPermissionMessage
            isScreenCaptureRunning = false
            screenSyncState.statusText = "No display"
            screenSyncState.errorMessage = msg
            statusMessage = msg
            return
        }

        screenSyncState.selectedDisplayID = target.displayID
        clearDisconnectTracking()

        await startCaptureOnDisplay(target)
    }

    public func stopScreenSync() async {
        clearDisconnectTracking()
        screenSyncState.frameBox.clearAndReset()
        screenSyncState.latestFrame = nil
        screenSyncState.activeCaptureDisplay = nil
        screenSyncState.statusText = "Stopped"
        isScreenCaptureRunning = false
        await environment.screenCapture.stopCapture()
        invalidateFrameCache()
    }

    private func clearDisconnectTracking() {
        screenSyncState.pausedForDisconnect = false
        screenSyncState.disconnectedDisplay = nil
        screenSyncState.lastInterruptedDisplay = nil
    }

    private func startCaptureOnDisplay(_ target: DisplayDescriptor) async {
        if isScreenCaptureRunning {
            await environment.screenCapture.stopCapture()
        }

        let captureFPS = min(30, settings.clampedFPS)
        let generation = screenSyncState.frameBox.beginCaptureGeneration()
        let frameBox = screenSyncState.frameBox

        do {
            try await environment.screenCapture.startCapture(
                displayID: target.displayID,
                fps: captureFPS,
                frameHandler: { [weak self] frame in
                    guard frameBox.storeFrame(frame, forGeneration: generation) else { return }
                    Task { @MainActor [weak self] in
                        guard let self, self.screenSyncState.frameBox.currentGeneration == generation else { return }
                        self.screenSyncState.latestFrame = frame
                    }
                },
                errorHandler: { [weak self] message in
                    Task { @MainActor [weak self] in
                        self?.handleCaptureStreamError(message, generation: generation)
                    }
                }
            )

            disarmWaitingMusicSyncIfNeeded()
            updateSettings { s in
                s.mode = .screen
                s.selectedDisplayUUID = target.uuid
                s.selectedDisplayName = target.name
            }
            invalidateFrameCache()
            screenSyncState.selectedDisplayID = target.displayID
            screenSyncState.activeCaptureDisplay = DisplayIdentity(target)
            screenSyncState.statusText = "Capturing \(target.name)"
            screenSyncState.errorMessage = nil
            statusMessage = nil
            isScreenCaptureRunning = true
            appendDebugLog("Screen Sync started on \(target.name) (\(target.width)×\(target.height))")
        } catch {
            screenSyncState.frameBox.clearAndReset()
            screenSyncState.latestFrame = nil
            screenSyncState.activeCaptureDisplay = nil
            let msg = formatScreenCaptureError(error)
            screenSyncState.statusText = environment.screenCapture.preflightPermission() ? "Error" : "Permission required"
            screenSyncState.errorMessage = msg
            statusMessage = msg
            isScreenCaptureRunning = false
            appendDebugLog("Screen Sync start failed: \(error.localizedDescription)")
        }
    }

    private func handleCaptureStreamError(_ message: String, generation: UInt64) {
        guard screenSyncState.frameBox.currentGeneration == generation else { return }
        screenSyncState.lastInterruptedDisplay = screenSyncState.activeCaptureDisplay

        screenSyncState.frameBox.clearAndReset()
        screenSyncState.latestFrame = nil
        screenSyncState.activeCaptureDisplay = nil
        isScreenCaptureRunning = false
        invalidateFrameCache()

        let formatted = "Screen Sync stopped: \(message)"
        screenSyncState.statusText = "Stopped"
        screenSyncState.errorMessage = formatted
        statusMessage = formatted
        appendDebugLog(formatted)
    }

    private func pauseForDisconnectedDisplay(
        _ lost: DisplayIdentity,
        remainingDisplays displays: [DisplayDescriptor],
        stopActiveCapture: Bool
    ) async {
        let lostUUID = lost.uuid ?? settings.selectedDisplayUUID
        let lostName = lost.name ?? settings.selectedDisplayName ?? "Selected display"

        if stopActiveCapture {
            screenSyncState.frameBox.clearAndReset()
            screenSyncState.latestFrame = nil
            screenSyncState.activeCaptureDisplay = nil
            isScreenCaptureRunning = false
            invalidateFrameCache()
        }
        screenSyncState.lastInterruptedDisplay = nil
        screenSyncState.pausedForDisconnect = true
        screenSyncState.disconnectedDisplay = DisplayIdentity(uuid: lostUUID, name: lostName)
        screenSyncState.selectedDisplayID = resolveDisplay(in: displays)?.displayID

        let msg = "Display \"\(lostName)\" disconnected. Screen Sync paused."
        screenSyncState.statusText = "Display disconnected"
        screenSyncState.errorMessage = msg
        statusMessage = msg
        appendDebugLog(msg)

        if stopActiveCapture {
            await environment.screenCapture.stopCapture()
        }
    }

    private func handleDisplaysChanged(_ displays: [DisplayDescriptor]) async {
        screenSyncState.availableDisplays = displays

        if isScreenCaptureRunning,
           let activeDisplay = screenSyncState.activeCaptureDisplay,
           let activeID = activeDisplay.displayID {
            if !displays.contains(where: { $0.displayID == activeID }) {
                await pauseForDisconnectedDisplay(
                    activeDisplay,
                    remainingDisplays: displays,
                    stopActiveCapture: true
                )
                return
            }
        } else if !isScreenCaptureRunning,
                  let interrupted = screenSyncState.lastInterruptedDisplay,
                  let interruptedID = interrupted.displayID,
                  !displays.contains(where: { $0.displayID == interruptedID }) {
            await pauseForDisconnectedDisplay(
                interrupted,
                remainingDisplays: displays,
                stopActiveCapture: false
            )
            return
        }

        screenSyncState.selectedDisplayID = resolveDisplay(in: displays)?.displayID

        if screenSyncState.pausedForDisconnect && settings.mode == .screen {
            if let recovered = matchDisconnectedDisplay(in: displays) {
                screenSyncState.pausedForDisconnect = false
                screenSyncState.disconnectedDisplay = nil
                screenSyncState.selectedDisplayID = recovered.displayID
                if environment.screenCapture.preflightPermission() {
                    await startCaptureOnDisplay(recovered)
                } else {
                    let msg = Self.screenRecordingPermissionMessage
                    screenSyncState.statusText = "Permission required"
                    screenSyncState.errorMessage = msg
                    statusMessage = msg
                }
            }
        }
    }

    private func resolveDisplay(in displays: [DisplayDescriptor]) -> DisplayDescriptor? {
        if let savedUUID = settings.selectedDisplayUUID, !savedUUID.isEmpty,
           let byUUID = displays.first(where: { $0.uuid == savedUUID }) {
            return byUUID
        }
        if let savedName = settings.selectedDisplayName, !savedName.isEmpty,
           let byName = displays.first(where: { $0.name == savedName }) {
            return byName
        }
        if let currentID = screenSyncState.selectedDisplayID,
           let current = displays.first(where: { $0.displayID == currentID }) {
            return current
        }
        return displays.first(where: { $0.isMain }) ?? displays.first
    }

    private func matchDisconnectedDisplay(in displays: [DisplayDescriptor]) -> DisplayDescriptor? {
        guard let disconnected = screenSyncState.disconnectedDisplay else { return nil }
        if let uuid = disconnected.uuid, !uuid.isEmpty,
           let byUUID = displays.first(where: { $0.uuid == uuid }) {
            return byUUID
        }
        if let name = disconnected.name, !name.isEmpty,
           let byName = displays.first(where: { $0.name == name }) {
            return byName
        }
        return nil
    }

    private func formatScreenCaptureError(_ error: Error) -> String {
        let desc = error.localizedDescription
        if !environment.screenCapture.preflightPermission()
            || desc.localizedCaseInsensitiveContains("permission")
            || desc.localizedCaseInsensitiveContains("declined") {
            return Self.screenRecordingPermissionMessage
        }
        return "Screen Sync error: \(desc)"
    }
}
