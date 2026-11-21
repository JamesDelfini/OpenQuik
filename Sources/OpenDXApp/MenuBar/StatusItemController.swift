import AppKit
import Observation
import SwiftUI
import OpenDXCore

@MainActor
final class StatusItemController: NSObject {
    private let session: OpenDXSession
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let onOpenMainWindow: () -> Void
    private let onQuit: () -> Void

    init(
        session: OpenDXSession,
        onOpenMainWindow: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.session = session
        self.onOpenMainWindow = onOpenMainWindow
        self.onQuit = onQuit
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        configurePopover()
        configureStatusButton()
        observeSessionForIconUpdates()
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.appearance = NSAppearance(named: .darkAqua)
        let rootView = MenuBarPopoverView(
            session: session,
            onOpenMainWindow: { [weak self] in
                self?.popover.performClose(nil)
                self?.onOpenMainWindow()
            },
            onQuit: { [weak self] in
                self?.popover.performClose(nil)
                self?.onQuit()
            }
        )
        popover.contentViewController = NSHostingController(rootView: rootView)
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusIcon()
    }

    private func observeSessionForIconUpdates() {
        withObservationTracking {
            _ = session.connectionState
            _ = session.settings.power
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateStatusIcon()
                self.observeSessionForIconUpdates()
            }
        }
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let isConnected = session.connectionState.isConnected
        let isPowerOn = session.settings.power

        let symbolName: String
        let accessibilityText: String
        let isTemplate: Bool
        let tintColor: NSColor?

        if isConnected && isPowerOn {
            symbolName = "lightbulb.fill"
            accessibilityText = "\(AppBranding.displayName) — Connected, Lights On"
            isTemplate = false
            tintColor = NSColor.systemYellow
        } else if isConnected {
            symbolName = "lightbulb.slash"
            accessibilityText = "\(AppBranding.displayName) — Connected, Lights Off"
            isTemplate = true
            tintColor = nil
        } else {
            symbolName = "lightbulb"
            accessibilityText = "\(AppBranding.displayName) — Disconnected"
            isTemplate = true
            tintColor = nil
        }

        if let baseImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityText) {
            if let tintColor {
                let config = NSImage.SymbolConfiguration(paletteColors: [tintColor])
                let tinted = baseImage.withSymbolConfiguration(config) ?? baseImage
                tinted.isTemplate = false
                button.image = tinted
            } else {
                baseImage.isTemplate = isTemplate
                button.image = baseImage
            }
        }
        button.toolTip = accessibilityText
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
