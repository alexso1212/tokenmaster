import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var store: MetricsStore!
    private var reader: SQLiteReader!
    private var refreshTimer: RefreshTimer!
    private var menuBuilder: MenuBuilder!
    private var statusController: StatusItemController!

    private var dbPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.claude/monitor/unified.db"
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

        // Menu builder
        menuBuilder = MenuBuilder()

        // Click handler
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(toggleMenu)
        }
    }

    @objc private func toggleMenu() {
        // Refresh immediately on menu open
        Task {
            await refreshTimer.refreshNow()
        }

        // Build fresh menu with latest state
        let menu = menuBuilder.buildMenu(
            store: store,
            onRefresh: { [weak self] in
                guard let self else { return }
                Task {
                    await self.refreshTimer.refreshNow()
                }
            },
            onToggleDays: { [weak self] in
                guard let self else { return }
                store.chartDays = store.chartDays == 7 ? 30 : 7
                Task {
                    await self.refreshTimer.refreshNow()
                }
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        // Show menu via temporary assignment
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }
}
