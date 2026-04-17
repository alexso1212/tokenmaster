import AppKit
import SwiftUI

enum DashboardTab: String, CaseIterable, Hashable {
    case overview = "Overview"
    case breakdown = "Breakdown"
    case sessions = "Sessions"
}

struct DashboardView: View {
    @Bindable var store: MetricsStore
    let onRefresh: () -> Void
    let onQuit: () -> Void
    let jumpScript: String
    let editScript: String

    @State private var selectedTab: DashboardTab = .overview

    var body: some View {
        VStack(spacing: 0) {
            // Tab picker
            Picker("", selection: $selectedTab) {
                ForEach(DashboardTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider()

            // Tab content
            ScrollView {
                switch selectedTab {
                case .overview:
                    overviewContent
                case .breakdown:
                    breakdownContent
                case .sessions:
                    sessionsContent
                }
            }

            Divider()

            // Bottom bar
            HStack {
                if let last = store.lastRefreshed {
                    let ago = Int(Date().timeIntervalSince(last))
                    Text(ago < 60 ? "\(ago)s ago" : "\(ago / 60)m ago")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button("Refresh") { onRefresh() }
                    .buttonStyle(.plain)
                    .font(.caption)
                Button("Quit") { onQuit() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(width: 340, height: 420)
    }

    @ViewBuilder
    private var overviewContent: some View {
        CostOverviewCard(
            today: store.todayCost,
            week: store.weekCost,
            month: store.monthCost,
            dbError: store.dbError
        )

        Divider().padding(.horizontal, 16)

        CostChartView(
            dailyCosts: store.dailyCosts,
            selectedDays: store.chartDays,
            onToggleDays: {
                store.chartDays = store.chartDays == 7 ? 30 : 7
                onRefresh()
            }
        )
    }

    @ViewBuilder
    private var breakdownContent: some View {
        ModelBreakdownView(rows: store.modelBreakdown)

        Divider().padding(.horizontal, 16)

        ProjectBreakdownView(rows: store.projectBreakdown)
    }

    @ViewBuilder
    private var sessionsContent: some View {
        VStack(alignment: .leading, spacing: 2) {
            let activeCount = store.sessions.filter(\.isActive).count
            Text("SESSIONS (\(activeCount) active)")
                .font(.caption.smallCaps())
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 16)
                .padding(.top, 8)

            if store.sessions.isEmpty {
                Text("No sessions")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
            } else {
                ForEach(store.sessions.prefix(20)) { session in
                    SessionRowPopover(
                        session: session,
                        jumpScript: jumpScript,
                        editScript: editScript
                    )
                }
                if store.sessions.count > 20 {
                    Text("... and \(store.sessions.count - 20) more")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
                }
            }
        }
        .padding(.bottom, 8)
    }
}

struct SessionRowPopover: View {
    let session: SessionInfo
    let jumpScript: String
    let editScript: String
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Main row — clickable to expand
            Button(action: {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isExpanded.toggle()
                }
            }) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(session.isActive ? Color.green : Color.gray.opacity(0.3))
                        .frame(width: 6, height: 6)

                    Text(session.project.isEmpty ? String(session.sessionId.prefix(12)) : session.project)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer()

                    Text(formatChannel(session.channel))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)

                    Text(formatCost(session.cost))
                        .font(.system(.caption, design: .monospaced))
                        .monospacedDigit()

                    Text(formatRelativeTime(session.lastTimestamp))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .frame(width: 45, alignment: .trailing)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Expanded detail
            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    if !session.summary.isEmpty {
                        Text(session.summary)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !session.hook.isEmpty {
                        Text(session.hook)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .italic()
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // Action buttons
                    HStack(spacing: 12) {
                        if FileManager.default.isExecutableFile(atPath: jumpScript) {
                            Button("Jump") {
                                let task = Process()
                                task.executableURL = URL(fileURLWithPath: "/bin/bash")
                                task.arguments = [jumpScript, session.sessionId]
                                try? task.run()
                            }
                            .font(.caption2)
                        }

                        Button("Copy ID") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(session.sessionId, forType: .string)
                        }
                        .font(.caption2)

                        if FileManager.default.isExecutableFile(atPath: editScript) {
                            Button("Edit") {
                                let task = Process()
                                task.executableURL = URL(fileURLWithPath: "/bin/bash")
                                task.arguments = [editScript, session.sessionId]
                                try? task.run()
                            }
                            .font(.caption2)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.blue)
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 6)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}
