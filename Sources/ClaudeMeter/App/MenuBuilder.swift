import AppKit
import SwiftUI

@MainActor
final class MenuBuilder {

    func buildMenu(
        store: MetricsStore,
        onRefresh: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) -> NSMenu {
        let menu = NSMenu()
        menu.minimumWidth = 320

        // Card 1: Cost Overview
        let costCard = CostOverviewCard(
            today: store.todayCost,
            week: store.weekCost,
            month: store.monthCost,
            dbError: store.dbError
        )
        menu.addItem(makeMenuHostingItem(content: costCard))

        menu.addItem(.separator())

        // Card 2: Model Breakdown
        let modelCard = ModelBreakdownView(rows: store.modelBreakdown)
        menu.addItem(makeMenuHostingItem(content: modelCard))

        menu.addItem(.separator())

        // Card 3: Project Breakdown
        let projectCard = ProjectBreakdownView(rows: store.projectBreakdown)
        menu.addItem(makeMenuHostingItem(content: projectCard))

        menu.addItem(.separator())

        // Card 4: Session List
        let sessionCard = SessionListView(sessions: store.sessions)
        menu.addItem(makeMenuHostingItem(content: sessionCard))

        menu.addItem(.separator())

        // Footer: last updated
        let footerText: String
        if let last = store.lastRefreshed {
            let ago = Int(Date().timeIntervalSince(last))
            footerText = ago < 60 ? "Updated \(ago)s ago" : "Updated \(ago / 60)m ago"
        } else {
            footerText = "Never updated"
        }
        let footerItem = NSMenuItem(title: footerText, action: nil, keyEquivalent: "")
        footerItem.isEnabled = false
        let footerAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor,
        ]
        footerItem.attributedTitle = NSAttributedString(string: footerText, attributes: footerAttrs)
        menu.addItem(footerItem)

        menu.addItem(.separator())

        // Refresh
        let refreshItem = NSMenuItem(title: "Refresh", action: nil, keyEquivalent: "r")
        refreshItem.target = nil
        let refreshAction = onRefresh
        let refreshHandler = MenuActionHandler(action: refreshAction)
        refreshItem.target = refreshHandler
        refreshItem.action = #selector(MenuActionHandler.invoke)
        refreshItem.representedObject = refreshHandler
        menu.addItem(refreshItem)

        // Quit
        let quitItem = NSMenuItem(title: "Quit Claude Meter", action: nil, keyEquivalent: "q")
        let quitHandler = MenuActionHandler(action: onQuit)
        quitItem.target = quitHandler
        quitItem.action = #selector(MenuActionHandler.invoke)
        quitItem.representedObject = quitHandler
        menu.addItem(quitItem)

        return menu
    }
}

// Helper to bridge closure actions to NSMenuItem targets
final class MenuActionHandler: NSObject {
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
    }

    @objc func invoke() {
        action()
    }
}
