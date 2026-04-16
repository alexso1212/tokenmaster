import SwiftUI

struct CostOverviewCard: View {
    let today: CostSummary
    let week: CostSummary
    let month: CostSummary
    let dbError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("COST OVERVIEW")
                .font(.caption.smallCaps())
                .foregroundStyle(.tertiary)

            // Today row — larger/bolder
            HStack {
                Text("Today")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(formatCost(today.total))
                    .font(.system(.title2, design: .monospaced).bold())
                    .monospacedDigit()
            }

            // This Week row
            HStack {
                Text("This Week")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(formatCost(week.total))
                    .font(.system(.body, design: .monospaced))
                    .monospacedDigit()
            }

            // This Month row
            HStack {
                Text("This Month")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(formatCost(month.total))
                    .font(.system(.body, design: .monospaced))
                    .monospacedDigit()
            }

            Divider()

            // Claude / Codex breakdown
            HStack(spacing: 12) {
                Text("Claude \(formatCost(today.claude))")
                if today.codex != 0 {
                    Text("Codex \(formatCost(today.codex))")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            // DB error warning
            if let error = dbError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .frame(maxWidth: 320, alignment: .leading)
    }
}
