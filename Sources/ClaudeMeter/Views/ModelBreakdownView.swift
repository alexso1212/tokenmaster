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
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(.quaternary.opacity(1))
                                    .frame(height: 8)

                                RoundedRectangle(cornerRadius: 4)
                                    .fill(
                                        LinearGradient(
                                            colors: gradientForChannel(row.channel),
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: max(0, geometry.size.width * row.fraction), height: 8)
                                    .animation(.easeOut(duration: 0.5), value: row.fraction)
                            }
                        }
                        .frame(height: 8)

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

    private func gradientForChannel(_ channel: String) -> [Color] {
        if channel.contains("opus") { return [Color.red.opacity(0.7), Color.red] }
        if channel.contains("sonnet") { return [Color.blue.opacity(0.7), Color.blue] }
        if channel.contains("haiku") { return [Color.green.opacity(0.7), Color.green] }
        if channel.contains("codex") { return [Color.purple.opacity(0.7), Color.purple] }
        return [Color.gray.opacity(0.7), Color.gray]
    }
}
