import SwiftUI

// MARK: - Data Model

struct DoctorIssue: Identifiable, Sendable {
    var id: String { "\(type)-\(workspace)" }
    var type: String
    var workspace: String
    var detail: String
    var suggested: String
    var action: String  // after fix
}

struct DoctorResult: Sendable {
    var totalWorkspaces: Int
    var issuesFound: Int
    var issuesFixed: Int
    var issues: [DoctorIssue]
    var isClean: Bool { issuesFound == 0 }
}

// MARK: - Runner

@MainActor
final class DoctorRunner: ObservableObject {
    enum State: Sendable {
        case idle
        case running
        case done(DoctorResult)
        case error(String)
    }

    @Published var state: State = .idle

    private var doctorScript: String {
        FileManager.default.homeDirectoryForCurrentUser.path
            + "/.claude/hooks/xs-session-doctor.sh"
    }

    func run(fix: Bool) {
        guard FileManager.default.isExecutableFile(atPath: doctorScript) else {
            state = .error("Doctor script not found")
            return
        }
        state = .running
        Task.detached { [doctorScript, fix] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [doctorScript, fix ? "--fix" : "--check"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice

            do {
                try process.run()
                process.waitUntilExit()

                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    await MainActor.run { self.state = .error("Invalid JSON output") }
                    return
                }

                let summary = json["summary"] as? [String: Any] ?? [:]
                let rawIssues = json["issues"] as? [[String: Any]] ?? []
                let rawFixed = json["fixed"] as? [[String: Any]] ?? []

                var issues: [DoctorIssue] = []
                for raw in rawIssues {
                    let type = raw["type"] as? String ?? "unknown"
                    let ws = raw["workspace"] as? String ?? ""
                    let detail: String
                    let suggested: String

                    switch type {
                    case "bad_title":
                        detail = "Title: \(raw["current"] as? String ?? "?")"
                        suggested = raw["suggested"] as? String ?? ""
                    case "stale_resume_title":
                        detail = "Title: \(raw["current"] as? String ?? "?")"
                        suggested = raw["suggested"] as? String ?? ""
                    case "empty_shell":
                        detail = "Session: \(String((raw["session_id"] as? String ?? "?").prefix(12)))"
                        suggested = "Resume or close"
                    case "stuck_restore":
                        detail = "Stuck on restore confirmation"
                        suggested = "Confirm restore"
                    case "duplicate_mapping":
                        let count = raw["count"] as? Int ?? 0
                        detail = "\(count) sessions mapped"
                        suggested = "Keep newest"
                    case "stale_mappings":
                        let count = raw["count"] as? Int ?? 0
                        detail = "\(count) orphaned refs"
                        suggested = "Clear stale refs"
                    default:
                        detail = type
                        suggested = ""
                    }

                    // Check if this issue was fixed
                    let fixAction = rawFixed.first { f in
                        (f["type"] as? String) == type
                            && (f["workspace"] as? String ?? "") == ws
                    }
                    let action = fixAction?["action"] as? String ?? ""

                    issues.append(DoctorIssue(
                        type: type, workspace: ws, detail: detail,
                        suggested: suggested, action: action
                    ))
                }

                let result = DoctorResult(
                    totalWorkspaces: summary["total_workspaces"] as? Int ?? 0,
                    issuesFound: summary["issues_found"] as? Int ?? 0,
                    issuesFixed: summary["issues_fixed"] as? Int ?? 0,
                    issues: issues
                )

                await MainActor.run { self.state = .done(result) }
            } catch {
                await MainActor.run { self.state = .error(error.localizedDescription) }
            }
        }
    }
}

// MARK: - View

struct DoctorView: View {
    @StateObject private var runner = DoctorRunner()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Image(systemName: "stethoscope")
                    .font(.title3)
                    .foregroundStyle(.blue)
                Text("Session Doctor")
                    .font(.headline)
                Spacer()
                Button(action: { dismiss() }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider()

            // Content
            ScrollView {
                VStack(spacing: 12) {
                    switch runner.state {
                    case .idle:
                        idleContent
                    case .running:
                        runningContent
                    case .done(let result):
                        resultContent(result)
                    case .error(let msg):
                        errorContent(msg)
                    }
                }
                .padding(16)
            }

            Divider()

            // Actions
            HStack(spacing: 12) {
                Spacer()
                switch runner.state {
                case .idle:
                    Button("Diagnose") { runner.run(fix: false) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                case .running:
                    ProgressView()
                        .controlSize(.small)
                case .done(let result):
                    if result.issuesFound > 0 && result.issuesFixed == 0 {
                        Button("Fix All") { runner.run(fix: true) }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.small)
                    }
                    Button("Rescan") { runner.run(fix: false) }
                        .controlSize(.small)
                case .error:
                    Button("Retry") { runner.run(fix: false) }
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(width: 340, height: 360)
        .onAppear {
            runner.run(fix: false)
        }
    }

    @ViewBuilder
    private var idleContent: some View {
        VStack(spacing: 8) {
            Image(systemName: "stethoscope")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Scan workspaces for issues")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
    }

    @ViewBuilder
    private var runningContent: some View {
        VStack(spacing: 8) {
            ProgressView()
            Text("Scanning workspaces...")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
    }

    @ViewBuilder
    private func resultContent(_ result: DoctorResult) -> some View {
        // Summary card
        HStack(spacing: 16) {
            statBadge(label: "Workspaces", value: "\(result.totalWorkspaces)", color: .blue)
            statBadge(label: "Issues", value: "\(result.issuesFound)",
                      color: result.issuesFound > 0 ? .orange : .green)
            if result.issuesFixed > 0 {
                statBadge(label: "Fixed", value: "\(result.issuesFixed)", color: .green)
            }
        }

        if result.isClean {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Text("All workspaces healthy")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 8)
        } else {
            // Issue list
            ForEach(result.issues) { issue in
                issueRow(issue)
            }
        }
    }

    @ViewBuilder
    private func errorContent(_ msg: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(.red)
            Text(msg)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
    }

    @ViewBuilder
    private func statBadge(label: String, value: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .foregroundStyle(color)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func issueRow(_ issue: DoctorIssue) -> some View {
        HStack(spacing: 8) {
            Image(systemName: issueIcon(issue.type))
                .font(.caption)
                .foregroundStyle(issue.action.isEmpty ? .orange : .green)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(issueLabel(issue.type))
                    .font(.caption.bold())
                if !issue.workspace.isEmpty {
                    Text(issue.workspace)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(issue.detail)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                if !issue.action.isEmpty {
                    Text("Fixed: \(issue.action)")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
            }

            Spacer()
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(issue.action.isEmpty
                      ? Color.orange.opacity(0.08)
                      : Color.green.opacity(0.08))
        )
    }

    private func issueIcon(_ type: String) -> String {
        switch type {
        case "bad_title": return "tag.slash"
        case "stale_resume_title": return "arrow.triangle.2.circlepath"
        case "empty_shell": return "terminal"
        case "stuck_restore": return "pause.circle"
        case "duplicate_mapping": return "doc.on.doc"
        case "stale_mappings": return "link.badge.plus"
        default: return "questionmark.circle"
        }
    }

    private func issueLabel(_ type: String) -> String {
        switch type {
        case "bad_title": return "Missing Title"
        case "stale_resume_title": return "Stale Resume Title"
        case "empty_shell": return "Empty Shell"
        case "stuck_restore": return "Stuck Restore"
        case "duplicate_mapping": return "Duplicate Mapping"
        case "stale_mappings": return "Stale References"
        default: return type
        }
    }
}
