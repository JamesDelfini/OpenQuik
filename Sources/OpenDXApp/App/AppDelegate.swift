import AppKit
import OpenDXCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let session: OpenDXSession
    private var mainWindowController: MainWindowController?
    private var statusItemController: StatusItemController?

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

        session.startDiscovery()
        session.startRenderLoop()

        if !session.settings.hasLaunchedBefore {
            openMainWindow()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        session.stopRenderLoop()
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
