import SwiftUI

struct ProjectBreakdownView: View {
    let rows: [ProjectRow]

    private let barColors: [Color] = [.blue, .orange, .green, .purple, .pink, .cyan]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PROJECT BREAKDOWN (30 DAYS)")
                .font(.caption.smallCaps())
                .foregroundStyle(.tertiary)

            if rows.isEmpty {
                Text("No data")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                let displayed = Array(rows.prefix(8))
                ForEach(Array(displayed.enumerated()), id: \.element.id) { index, row in
                    HStack(spacing: 6) {
                        Text(truncatedProjectName(row.project))
                            .font(.caption)
                            .frame(width: 90, alignment: .leading)

                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(.quaternary.opacity(1))
                                    .frame(height: 6)

                                RoundedRectangle(cornerRadius: 3)
                                    .fill(barColors[index % barColors.count])
                                    .frame(width: geometry.size.width * row.fraction, height: 6)
                            }
                        }
                        .frame(height: 6)

                        Text(formatCost(row.costUsd))
                            .font(.system(.caption, design: .monospaced))
                            .frame(width: 50, alignment: .trailing)

                        Text(String(format: "%.0f%%", row.fraction * 100))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 35, alignment: .trailing)
                    }
                }

                if rows.count > 8 {
                    Text("and \(rows.count - 8) more...")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: 320)
    }

    private func truncatedProjectName(_ name: String) -> String {
        let display = name.isEmpty ? "(none)" : name
        if display.count <= 14 {
            return display
        }
        return String(display.prefix(13)) + "…"
    }
}
