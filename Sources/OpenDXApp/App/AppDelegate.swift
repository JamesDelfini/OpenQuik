import AppKit
import OpenDXCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let terminationFlushTimeoutMilliseconds = 450

    private let session: OpenDXSession
    private var mainWindowController: MainWindowController?
    private var statusItemController: StatusItemController?
    private var hasStartedTermination = false

    override init() {
        let environment = ProductionEnvironmentFactory.makeEnvironment()
        self.session = OpenDXSession(environment: environment)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItemController = StatusItemController(
            session: session,
            onOpenMainWindow: { [weak self] in
                self?.openMainWindow()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        let shouldOpenWindow = session.prepareLaunch()
        if shouldOpenWindow {
            openMainWindow()
        }

        Task { @MainActor [weak self] in
            await self?.session.resumeSavedModeOnLaunch()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !hasStartedTermination else {
            return .terminateLater
        }
        hasStartedTermination = true

        var didReply = false
        let completeTermination: @MainActor () -> Void = {
            guard !didReply else { return }
            didReply = true
            sender.reply(toApplicationShouldTerminate: true)
        }

        let timeoutTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Self.terminationFlushTimeoutMilliseconds))
            guard !Task.isCancelled else { return }
            completeTermination()
        }

        Task { @MainActor [weak self] in
            await self?.session.prepareForTermination()
            timeoutTask.cancel()
            completeTermination()
        }

        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        session.stopRenderLoop()
        session.stopLifecycleObserving()
        session.stopDiscovery()
        session.flushPendingSettingsSave()
    }

    private func openMainWindow() {
        if mainWindowController == nil {
            mainWindowController = MainWindowController(session: session)
        }
        mainWindowController?.showAndActivate()
    }
}
