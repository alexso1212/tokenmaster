import AppKit
import SwiftUI

enum DashboardTab: String, CaseIterable, Hashable {
    case overview = "Overview"
    case breakdown = "Breakdown"
    case sessions = "Sessions"
}

// MARK: - Card style

struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(.ultraThinMaterial)
                    .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
            )
    }
}

extension View {
    func cardStyle() -> some View {
        modifier(CardStyle())
    }
}

// MARK: - DashboardView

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

            // Tab content with animation
            ScrollView {
                Group {
                    switch selectedTab {
                    case .overview:
                        overviewContent
                    case .breakdown:
                        breakdownContent
                    case .sessions:
                        sessionsContent
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: selectedTab)
            }

            Divider()

            // Bottom bar
            HStack(spacing: 16) {
                if let last = store.lastRefreshed {
                    let ago = Int(Date().timeIntervalSince(last))
                    Text(ago < 60 ? "\(ago)s ago" : "\(ago / 60)m ago")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Refresh data")

                Button(action: onQuit) {
                    Image(systemName: "xmark.circle")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Quit Claude Meter")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(width: 340, height: 420)
    }

    @ViewBuilder
    private var overviewContent: some View {
        VStack(spacing: 12) {
            CostOverviewCard(
                today: store.todayCost,
                week: store.weekCost,
                month: store.monthCost,
                dbError: store.dbError
            )
            .cardStyle()

            CostChartView(
                dailyCosts: store.dailyCosts,
                selectedDays: store.chartDays,
                onToggleDays: {
                    store.chartDays = store.chartDays == 7 ? 30 : 7
                    onRefresh()
                }
            )
            .cardStyle()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var breakdownContent: some View {
        VStack(spacing: 12) {
            ModelBreakdownView(rows: store.modelBreakdown)
                .cardStyle()

            ProjectBreakdownView(rows: store.projectBreakdown)
                .cardStyle()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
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

// MARK: - SessionRowPopover

struct SessionRowPopover: View {
    let session: SessionInfo
    let jumpScript: String
    let editScript: String
    @State private var isExpanded = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Main row — clickable to expand
            Button(action: {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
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

                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.quaternary)
                        .frame(width: 12)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .background(
                    session.isActive
                        ? Color.green.opacity(0.06)
                        : Color.clear
                )
                .cornerRadius(6)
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
                            Button(action: {
                                let task = Process()
                                task.executableURL = URL(fileURLWithPath: "/bin/bash")
                                task.arguments = [jumpScript, session.sessionId]
                                try? task.run()
                            }) {
                                Label("Jump", systemImage: "arrow.right.circle")
                                    .font(.caption2)
                            }
                        }

                        Button(action: {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(session.sessionId, forType: .string)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                copied = false
                            }
                        }) {
                            Label(copied ? "Copied!" : "Copy ID", systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                                .font(.caption2)
                        }
                        .foregroundStyle(copied ? .green : .blue)

                        if FileManager.default.isExecutableFile(atPath: editScript) {
                            Button(action: {
                                let task = Process()
                                task.executableURL = URL(fileURLWithPath: "/bin/bash")
                                task.arguments = [editScript, session.sessionId]
                                try? task.run()
                            }) {
                                Label("Edit", systemImage: "pencil.circle")
                                    .font(.caption2)
                            }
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
