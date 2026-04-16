import SwiftUI

struct SessionListView: View {
    let sessions: [SessionInfo]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let activeCount = sessions.filter(\.isActive).count
            Text("SESSIONS (\(activeCount) active)")
                .font(.caption.smallCaps())
                .foregroundStyle(.tertiary)

            if sessions.isEmpty {
                Text("No sessions")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sessions.prefix(15)) { session in
                    SessionRow(session: session)
                }

                if sessions.count > 15 {
                    Text("\(sessions.count - 15) more...")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: 320, alignment: .leading)
    }
}

struct SessionRow: View {
    let session: SessionInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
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
            }

            HStack {
                if !session.summary.isEmpty {
                    Text(session.summary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else if !session.hook.isEmpty {
                    Text(session.hook)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer()

                Text("\(formatRelativeTime(session.lastTimestamp)) · \(session.turns) turns")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }
}
