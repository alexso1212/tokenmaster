import SwiftUI

struct ProjectBreakdownView: View {
    let rows: [ProjectRow]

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
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(.quaternary.opacity(1))
                                    .frame(height: 8)

                                RoundedRectangle(cornerRadius: 4)
                                    .fill(
                                        LinearGradient(
                                            colors: gradientForIndex(index),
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

    private func gradientForIndex(_ index: Int) -> [Color] {
        let palettes: [[Color]] = [
            [.blue.opacity(0.7), .blue],
            [.orange.opacity(0.7), .orange],
            [.green.opacity(0.7), .green],
            [.purple.opacity(0.7), .purple],
            [.pink.opacity(0.7), .pink],
            [.cyan.opacity(0.7), .cyan],
        ]
        return palettes[index % palettes.count]
    }

    private func truncatedProjectName(_ name: String) -> String {
        let display = name.isEmpty ? "(none)" : name
        if display.count <= 14 {
            return display
        }
        return String(display.prefix(13)) + "…"
    }
}
