import AppKit
import OpenQuikCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let terminationFlushTimeoutMilliseconds = 450

    private let session: OpenQuikSession
    private var mainWindowController: MainWindowController?
    private var statusItemController: StatusItemController?
    private var hasStartedTermination = false
    private var hasRepliedToTermination = false

    override init() {
        let environment = ProductionEnvironmentFactory.makeEnvironment()
        self.session = OpenQuikSession(environment: environment)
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
        hasRepliedToTermination = false

        let timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.terminationFlushTimeoutMilliseconds))
            guard !Task.isCancelled else { return }
            self?.completeTermination(for: sender)
        }

        Task { @MainActor [weak self] in
            await self?.session.prepareForTermination()
            timeoutTask.cancel()
            self?.completeTermination(for: sender)
        }

        return .terminateLater
    }

    private func completeTermination(for sender: NSApplication) {
        guard !hasRepliedToTermination else { return }
        hasRepliedToTermination = true
        sender.reply(toApplicationShouldTerminate: true)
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
