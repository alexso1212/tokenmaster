import SwiftUI

struct ModelBreakdownView: View {
    let rows: [ModelRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("MODEL BREAKDOWN (30 DAYS)")
                .font(.caption.smallCaps())
                .foregroundStyle(.tertiary)

            if rows.isEmpty {
                Text("No data")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                ForEach(rows) { row in
                    HStack(spacing: 6) {
                        Text(formatChannel(row.channel))
                            .font(.caption)
                            .frame(width: 60, alignment: .leading)

                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(.quaternary.opacity(1))
                                    .frame(height: 6)

                                RoundedRectangle(cornerRadius: 3)
                                    .fill(barColor(for: row.channel))
                                    .frame(width: geometry.size.width * row.fraction, height: 6)
                            }
                        }
                        .frame(height: 6)

                        Text(formatCost(row.costUsd))
                            .font(.system(.caption, design: .monospaced))
                            .frame(width: 60, alignment: .trailing)

                        Text(String(format: "%.0f%%", row.fraction * 100))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 35, alignment: .trailing)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: 320)
    }

    private func barColor(for channel: String) -> Color {
        if channel.contains("opus") { return .red }
        if channel.contains("sonnet") { return .blue }
        if channel.contains("haiku") { return .green }
        if channel.contains("codex") { return .purple }
        return .gray
    }
}
