import AppKit
import SwiftUI

@MainActor
final class MenuBuilder {

    private let jumpScript: String = {
        FileManager.default.homeDirectoryForCurrentUser.path + "/.claude/hooks/xs-session-jump.sh"
    }()

    private let editScript: String = {
        FileManager.default.homeDirectoryForCurrentUser.path + "/.claude/hooks/xs-session-edit-title.sh"
    }()

    private let projectsDir: String = {
        FileManager.default.homeDirectoryForCurrentUser.path + "/.claude/projects"
    }()

    func buildMenu(
        store: MetricsStore,
        onRefresh: @escaping () -> Void,
        onToggleDays: @escaping () -> Void,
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

        // Card 2: Daily Cost Chart
        let chartCard = CostChartView(
            dailyCosts: store.dailyCosts,
            selectedDays: store.chartDays,
            onToggleDays: onToggleDays
        )
        menu.addItem(makeMenuHostingItem(content: chartCard))

        menu.addItem(.separator())

        // Card 3: Model Breakdown
        let modelCard = ModelBreakdownView(rows: store.modelBreakdown)
        menu.addItem(makeMenuHostingItem(content: modelCard))

        menu.addItem(.separator())

        // Card 4: Project Breakdown
        let projectCard = ProjectBreakdownView(rows: store.projectBreakdown)
        menu.addItem(makeMenuHostingItem(content: projectCard))

        menu.addItem(.separator())

        // Section 4: Sessions (native NSMenuItems with submenus)
        let activeCount = store.sessions.filter(\.isActive).count
        let headerItem = NSMenuItem(title: "Sessions (\(activeCount) active)", action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        let headerAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        headerItem.attributedTitle = NSAttributedString(string: "Sessions (\(activeCount) active)", attributes: headerAttrs)
        menu.addItem(headerItem)

        if store.sessions.isEmpty {
            let empty = NSMenuItem(title: "  No sessions", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for session in store.sessions.prefix(20) {
                let item = buildSessionItem(session)
                menu.addItem(item)
            }
            if store.sessions.count > 20 {
                let more = NSMenuItem(title: "  ... and \(store.sessions.count - 20) more", action: nil, keyEquivalent: "")
                more.isEnabled = false
                menu.addItem(more)
            }
        }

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
        let refreshHandler = MenuActionHandler(action: onRefresh)
        let refreshItem = NSMenuItem(title: "Refresh", action: #selector(MenuActionHandler.invoke), keyEquivalent: "r")
        refreshItem.target = refreshHandler
        refreshItem.representedObject = refreshHandler
        menu.addItem(refreshItem)

        // Quit
        let quitHandler = MenuActionHandler(action: onQuit)
        let quitItem = NSMenuItem(title: "Quit Claude Meter", action: #selector(MenuActionHandler.invoke), keyEquivalent: "q")
        quitItem.target = quitHandler
        quitItem.representedObject = quitHandler
        menu.addItem(quitItem)

        return menu
    }

    // MARK: - Session Item with Submenu

    private func buildSessionItem(_ session: SessionInfo) -> NSMenuItem {
        // Main row: "● project  model  $cost  time"
        let dot = session.isActive ? "\u{25CF}" : "\u{25CB}"  // ● or ○
        let project = session.project.isEmpty ? String(session.sessionId.prefix(12)) : session.project
        let model = formatChannel(session.channel)
        let cost = formatCost(session.cost)
        let time = formatRelativeTime(session.lastTimestamp)

        let title = "\(dot) \(project)"
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")

        // Attributed title: dot colored, project name, then right-aligned model + cost + time
        let fullText = "\(dot) \(project)  \(model)  \(cost)  \(time)"
        let attributed = NSMutableAttributedString(string: fullText)

        let baseFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let smallFont = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        attributed.addAttribute(.font, value: baseFont, range: NSRange(location: 0, length: fullText.count))

        // Color the dot
        let dotColor: NSColor = session.isActive ? .systemGreen : .tertiaryLabelColor
        attributed.addAttribute(.foregroundColor, value: dotColor, range: NSRange(location: 0, length: 1))

        // Dim the model/cost/time part
        let suffixText = "\(model)  \(cost)  \(time)"
        if let suffixRange = fullText.range(of: suffixText) {
            let nsRange = NSRange(suffixRange, in: fullText)
            attributed.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: nsRange)
            attributed.addAttribute(.font, value: smallFont, range: nsRange)
        }

        item.attributedTitle = attributed

        // Submenu with actions
        let submenu = NSMenu()

        // Session metadata
        if !session.project.isEmpty {
            let projItem = NSMenuItem(title: "Project: \(session.project)", action: nil, keyEquivalent: "")
            projItem.isEnabled = false
            submenu.addItem(projItem)
        }
        if !session.summary.isEmpty {
            let sumItem = NSMenuItem(title: "Summary: \(session.summary)", action: nil, keyEquivalent: "")
            sumItem.isEnabled = false
            submenu.addItem(sumItem)
        }
        if !session.hook.isEmpty {
            let hookItem = NSMenuItem(title: "Hook: \(session.hook)", action: nil, keyEquivalent: "")
            hookItem.isEnabled = false
            let hookAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.tertiaryLabelColor,
            ]
            hookItem.attributedTitle = NSAttributedString(string: "Hook: \(session.hook)", attributes: hookAttrs)
            submenu.addItem(hookItem)
        }

        if !session.project.isEmpty || !session.summary.isEmpty || !session.hook.isEmpty {
            submenu.addItem(.separator())
        }

        // Session ID (dimmed)
        let idItem = NSMenuItem(title: session.sessionId, action: nil, keyEquivalent: "")
        idItem.isEnabled = false
        let idAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor,
        ]
        idItem.attributedTitle = NSAttributedString(string: session.sessionId, attributes: idAttrs)
        submenu.addItem(idItem)

        submenu.addItem(.separator())

        // Action: Jump to cmux
        if FileManager.default.isExecutableFile(atPath: jumpScript) {
            let jumpLabel = session.project.isEmpty ? "Resume (new workspace)" : "Jump to cmux workspace"
            let jumpHandler = MenuActionHandler {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/bin/bash")
                task.arguments = [self.jumpScript, session.sessionId]
                try? task.run()
            }
            let jumpItem = NSMenuItem(title: jumpLabel, action: #selector(MenuActionHandler.invoke), keyEquivalent: "")
            jumpItem.target = jumpHandler
            jumpItem.representedObject = jumpHandler
            submenu.addItem(jumpItem)
        }

        // Action: Copy session_id
        let copyHandler = MenuActionHandler {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(session.sessionId, forType: .string)
        }
        let copyItem = NSMenuItem(title: "Copy session_id", action: #selector(MenuActionHandler.invoke), keyEquivalent: "")
        copyItem.target = copyHandler
        copyItem.representedObject = copyHandler
        submenu.addItem(copyItem)

        // Action: Edit title
        if FileManager.default.isExecutableFile(atPath: editScript) {
            let editHandler = MenuActionHandler {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/bin/bash")
                task.arguments = [self.editScript, session.sessionId]
                try? task.run()
            }
            let editItem = NSMenuItem(title: "Edit title", action: #selector(MenuActionHandler.invoke), keyEquivalent: "")
            editItem.target = editHandler
            editItem.representedObject = editHandler
            submenu.addItem(editItem)
        }

        // Action: Open in Finder (find cwd from jsonl path)
        let cwdPath = findCwd(for: session.sessionId)
        if let cwd = cwdPath, FileManager.default.fileExists(atPath: cwd) {
            let cwdShort = cwd.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
            let finderHandler = MenuActionHandler {
                NSWorkspace.shared.open(URL(fileURLWithPath: cwd))
            }
            let finderItem = NSMenuItem(title: "Open in Finder (\(cwdShort))", action: #selector(MenuActionHandler.invoke), keyEquivalent: "")
            finderItem.target = finderHandler
            finderItem.representedObject = finderHandler
            submenu.addItem(finderItem)
        }

        item.submenu = submenu
        return item
    }

    // MARK: - Helpers

    private func findCwd(for sessionId: String) -> String? {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(atPath: projectsDir) else { return nil }
        for dir in dirs {
            let candidate = "\(projectsDir)/\(dir)/\(sessionId).jsonl"
            if fm.fileExists(atPath: candidate) {
                // Dir name is cwd with / replaced by -
                // e.g. -Users-alex-Projects-foo -> /Users/alex/Projects/foo
                guard dir.hasPrefix("-") else { continue }
                return "/" + dir.dropFirst().replacingOccurrences(of: "-", with: "/")
            }
        }
        return nil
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
