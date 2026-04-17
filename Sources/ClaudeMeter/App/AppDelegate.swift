import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var store: MetricsStore!
    private var reader: SQLiteReader!
    private var refreshTimer: RefreshTimer!
    private var statusController: StatusItemController!
    private var popover: NSPopover!

    private var dbPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.claude/monitor/unified.db"
    }

    private var jumpScript: String {
        FileManager.default.homeDirectoryForCurrentUser.path + "/.claude/hooks/xs-session-jump.sh"
    }

    private var editScript: String {
        FileManager.default.homeDirectoryForCurrentUser.path + "/.claude/hooks/xs-session-edit-title.sh"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hide from Dock
        NSApp.setActivationPolicy(.accessory)

        // Status item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        // Data layer
        store = MetricsStore()
        reader = SQLiteReader(dbPath: dbPath)

        Task {
            do {
                try await reader.open()
            } catch {
                store.dbError = error.localizedDescription
            }
        }

        // Timer (30s refresh)
        refreshTimer = RefreshTimer(interval: 30, store: store, reader: reader)
        refreshTimer.start()

        // Status item controller (icon + color)
        statusController = StatusItemController(statusItem: statusItem, store: store)
        statusController.startObserving()

        // Popover
        popover = NSPopover()
        popover.contentSize = NSSize(width: 340, height: 420)
        popover.behavior = .transient
        popover.animates = true

        let dashboardView = DashboardView(
            store: store,
            onRefresh: { [weak self] in
                guard let self else { return }
                Task { await self.refreshTimer.refreshNow() }
            },
            onQuit: { NSApp.terminate(nil) },
            jumpScript: jumpScript,
            editScript: editScript
        )
        popover.contentViewController = NSHostingController(rootView: dashboardView)

        // Click handler
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover)
        }
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }

        if popover.isShown {
            popover.performClose(nil)
        } else {
            // Refresh on open
            Task { await refreshTimer.refreshNow() }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
