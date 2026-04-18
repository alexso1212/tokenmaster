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
    @State private var showDoctor = false
    @State private var selectedSessionIds: Set<String> = []
    @State private var batchResuming = false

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
        .popover(isPresented: $showDoctor) {
            DoctorView()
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
        VStack(alignment: .leading, spacing: 0) {
            // Toolbar
            sessionsToolbar
            Divider().padding(.horizontal, 12)

            if store.sessions.isEmpty {
                Text("No sessions")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            } else {
                ForEach(store.sessions.prefix(30)) { session in
                    SessionRowSelectable(
                        session: session,
                        isSelected: selectedSessionIds.contains(session.sessionId),
                        jumpScript: jumpScript,
                        editScript: editScript,
                        onToggle: {
                            if selectedSessionIds.contains(session.sessionId) {
                                selectedSessionIds.remove(session.sessionId)
                            } else {
                                selectedSessionIds.insert(session.sessionId)
                            }
                        }
                    )
                }
                if store.sessions.count > 30 {
                    Text("... and \(store.sessions.count - 30) more")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
                }
            }

            // Batch action bar
            if !selectedSessionIds.isEmpty {
                Divider().padding(.horizontal, 12)
                batchActionBar
            }
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var sessionsToolbar: some View {
        let activeCount = store.sessions.filter(\.isActive).count
        let inactiveCount = store.sessions.count - activeCount
        let inactiveSessions = store.sessions.filter { !$0.isActive }

        HStack(spacing: 8) {
            // Header
            Text("\(activeCount) active / \(inactiveCount) closed")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            Spacer()

            // Quick select: last closed sessions
            if inactiveCount > 0 {
                Button(action: {
                    selectedSessionIds = Set(inactiveSessions.map(\.sessionId))
                }) {
                    Text("Select Closed")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.blue)
            }

            // Deselect all
            if !selectedSessionIds.isEmpty {
                Button(action: { selectedSessionIds.removeAll() }) {
                    Text("Clear")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            // Doctor button — prominent
            Button(action: { showDoctor = true }) {
                HStack(spacing: 3) {
                    Image(systemName: "stethoscope")
                    Text("Doctor")
                }
                .font(.caption2)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.blue)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var batchActionBar: some View {
        let count = selectedSessionIds.count

        HStack(spacing: 10) {
            Text("\(count) selected")
                .font(.caption.bold())
                .foregroundStyle(.secondary)

            Spacer()

            if batchResuming {
                ProgressView()
                    .controlSize(.small)
                Text("Resuming...")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Button(action: batchResume) {
                    HStack(spacing: 4) {
                        Image(systemName: "play.circle.fill")
                        Text("Resume \(count)")
                    }
                    .font(.caption.bold())
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(.green)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.green.opacity(0.06))
    }

    private func batchResume() {
        guard FileManager.default.isExecutableFile(atPath: jumpScript) else { return }
        batchResuming = true
        let ids = Array(selectedSessionIds)

        Task.detached {
            for (i, sid) in ids.enumerated() {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/bin/bash")
                task.arguments = [jumpScript, sid]
                try? task.run()
                task.waitUntilExit()
                // Stagger to avoid cmux race conditions
                if i < ids.count - 1 {
                    try? await Task.sleep(for: .seconds(1.5))
                }
            }
            await MainActor.run {
                batchResuming = false
                selectedSessionIds.removeAll()
            }
        }
    }
}

// MARK: - SessionRowSelectable

struct SessionRowSelectable: View {
    let session: SessionInfo
    let isSelected: Bool
    let jumpScript: String
    let editScript: String
    let onToggle: () -> Void

    @State private var isExpanded = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                // Checkbox
                Button(action: onToggle) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.caption)
                        .foregroundStyle(isSelected ? Color.green : Color.gray.opacity(0.3))
                }
                .buttonStyle(.plain)
                .frame(width: 24)
                .padding(.leading, 8)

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
                    .padding(.trailing, 12)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected
                          ? Color.green.opacity(0.08)
                          : session.isActive ? Color.green.opacity(0.04) : Color.clear)
            )
            .padding(.horizontal, 4)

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
                .padding(.leading, 36)
                .padding(.trailing, 12)
                .padding(.bottom, 6)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}
