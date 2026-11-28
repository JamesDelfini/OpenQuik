import AppKit
import SwiftUI
import OpenQuikCore

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    init(session: OpenQuikSession) {
        let hostingController = NSHostingController(rootView: MainWindowView(session: session))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = AppBranding.displayName
        window.contentViewController = hostingController
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 780, height: 540)
        window.center()

        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndActivate() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Keep app and streaming loop alive in the menu bar when main window closes.
    }
}
