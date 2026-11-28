import AppKit
import Foundation
import OpenQuikCore
import ServiceManagement

enum LaunchAtLoginError: Error, LocalizedError {
    case requiresAppBundle

    var errorDescription: String? {
        "Launch at Login requires running \(AppBranding.displayName) from an installed .app bundle."
    }
}

/// Native macOS lifecycle adapter providing SMAppService Launch at Login,
/// NSWorkspace sleep/wake notifications, and ProcessInfo App Nap prevention.
final class NativeSystemLifecycleAdapter: SystemLifecycleAdapter, @unchecked Sendable {
    private let lock = NSLock()
    private var eventHandler: (@Sendable (SystemLifecycleEvent) -> Void)?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var activityToken: NSObjectProtocol?

    private static var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.caseInsensitiveCompare("app") == .orderedSame
    }

    var launchAtLoginStatus: LaunchAtLoginStatus {
        guard Self.isRunningFromAppBundle else {
            return .unavailable
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered:
            return .disabled
        case .notFound:
            return .unavailable
        @unknown default:
            return .unavailable
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) throws {
        guard Self.isRunningFromAppBundle else {
            throw LaunchAtLoginError.requiresAppBundle
        }
        if enabled {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
        } else {
            if SMAppService.mainApp.status != .notRegistered {
                try SMAppService.mainApp.unregister()
            }
        }
    }

    func setEventHandler(_ handler: @escaping @Sendable (SystemLifecycleEvent) -> Void) {
        lock.lock()
        eventHandler = handler
        lock.unlock()
    }

    func startObserving() {
        lock.lock()
        guard workspaceObservers.isEmpty else {
            lock.unlock()
            return
        }

        let center = NSWorkspace.shared.notificationCenter
        let mappings: [(Notification.Name, SystemLifecycleEvent)] = [
            (NSWorkspace.willSleepNotification, .systemWillSleep),
            (NSWorkspace.screensDidSleepNotification, .screensDidSleep),
            (NSWorkspace.didWakeNotification, .systemDidWake),
            (NSWorkspace.screensDidWakeNotification, .screensDidWake)
        ]

        workspaceObservers = mappings.map { name, event in
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.emit(event)
            }
        }
        lock.unlock()
    }

    func stopObserving() {
        lock.lock()
        let observers = workspaceObservers
        workspaceObservers.removeAll()
        lock.unlock()

        let center = NSWorkspace.shared.notificationCenter
        for observer in observers {
            center.removeObserver(observer)
        }
    }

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

    private func emit(_ event: SystemLifecycleEvent) {
        lock.lock()
        let handler = eventHandler
        lock.unlock()
        handler?(event)
    }

    deinit {
        stopObserving()
        endStreamingActivity()
    }
}
