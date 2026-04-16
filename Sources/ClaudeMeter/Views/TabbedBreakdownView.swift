import SwiftUI

struct TabbedBreakdownView: View {
    let modelRows: [ModelRow]
    let projectRows: [ProjectRow]
    let selectedTab: BreakdownTab
    let onTabChange: (BreakdownTab) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Breakdown", selection: Binding(
                get: { selectedTab },
                set: { onTabChange($0) }
            )) {
                Text("Models").tag(BreakdownTab.models)
                Text("Projects").tag(BreakdownTab.projects)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch selectedTab {
            case .models:
                modelBreakdownContent
            case .projects:
                projectBreakdownContent
            }
        }
        .padding(16)
        .frame(maxWidth: 320, alignment: .leading)
    }

    @ViewBuilder
    private var modelBreakdownContent: some View {
        if modelRows.isEmpty {
            Text("No data")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            ForEach(modelRows) { row in
                HStack(spacing: 6) {
                    Text(formatChannel(row.channel))
                        .font(.caption)
                        .frame(width: 60, alignment: .leading)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(.quaternary)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(colorForChannel(row.channel))
                                .frame(width: max(0, geo.size.width * row.fraction))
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

    @ViewBuilder
    private var projectBreakdownContent: some View {
        let colors: [Color] = [.blue, .orange, .green, .purple, .pink, .cyan]
        if projectRows.isEmpty {
            Text("No data")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            ForEach(Array(projectRows.prefix(8).enumerated()), id: \.element.id) { index, row in
                HStack(spacing: 6) {
                    let displayName = row.project.count > 14
                        ? String(row.project.prefix(13)) + "..."
                        : row.project
                    Text(displayName)
                        .font(.caption)
                        .frame(width: 90, alignment: .leading)
                        .lineLimit(1)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(.quaternary)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(colors[index % colors.count])
                                .frame(width: max(0, geo.size.width * row.fraction))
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
            if projectRows.count > 8 {
                Text("and \(projectRows.count - 8) more...")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func colorForChannel(_ channel: String) -> Color {
        if channel.contains("opus") { return .red }
        if channel.contains("sonnet") { return .blue }
        if channel.contains("haiku") { return .green }
        if channel.contains("codex") { return .purple }
        return .gray
    }
}
