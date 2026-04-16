import SwiftUI
import Charts

struct CostChartView: View {
    let dailyCosts: [DailyCost]
    let selectedDays: Int
    let onToggleDays: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header with toggle
            HStack {
                Text("DAILY COST")
                    .font(.caption.smallCaps())
                    .foregroundStyle(.tertiary)

                Spacer()

                Button(action: onToggleDays) {
                    Text(selectedDays == 7 ? "7D" : "30D")
                        .font(.system(.caption2, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary)
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
            }

            if dailyCosts.isEmpty {
                Text("No data")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(height: 100)
            } else {
                Chart {
                    ForEach(dailyCosts) { day in
                        BarMark(
                            x: .value("Date", day.date, unit: .day),
                            y: .value("Cost", day.costUsd)
                        )
                        .foregroundStyle(
                            .linearGradient(
                                colors: [.blue.opacity(0.6), .blue.opacity(0.3)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .cornerRadius(2)
                    }

                    ForEach(dailyCosts) { day in
                        LineMark(
                            x: .value("Date", day.date, unit: .day),
                            y: .value("Cumulative", day.cumulativeCost)
                        )
                        .foregroundStyle(.orange.opacity(0.8))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.catmullRom)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisValueLabel {
                            if let cost = value.as(Double.self) {
                                Text("$\(cost, specifier: "%.0f")")
                                    .font(.system(.caption2, design: .monospaced))
                            }
                        }
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: selectedDays <= 7 ? 1 : 5)) { value in
                        AxisValueLabel(
                            format: selectedDays <= 7
                                ? .dateTime.weekday(.abbreviated)
                                : .dateTime.month(.abbreviated).day()
                        )
                        .font(.caption2)
                        AxisGridLine()
                    }
                }
                .chartLegend(.hidden)
                .frame(height: 120)

                // Legend
                HStack(spacing: 12) {
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(.blue.opacity(0.5))
                            .frame(width: 12, height: 8)
                        Text("Daily")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 4) {
                        Rectangle()
                            .fill(.orange.opacity(0.8))
                            .frame(width: 12, height: 2)
                        Text("Cumulative")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if let last = dailyCosts.last {
                        Text("Total: $\(last.cumulativeCost, specifier: "%.2f")")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: 320, alignment: .leading)
    }
}
