import Foundation
import Observation

struct CostSummary: Sendable {
    var claude: Double
    var codex: Double
    var total: Double { claude + codex }

    static let zero = CostSummary(claude: 0, codex: 0)
}

struct ModelRow: Sendable, Identifiable {
    var id: String { channel }
    var channel: String
    var costUsd: Double
    var fraction: Double
}

struct SessionInfo: Sendable, Identifiable {
    var id: String { sessionId }
    var sessionId: String
    var cost: Double
    var turns: Int
    var lastTimestamp: Int64
    var channel: String
    var isActive: Bool
    var project: String
    var summary: String
    var hook: String
}

struct ProjectRow: Sendable, Identifiable {
    var id: String { project }
    var project: String
    var costUsd: Double
    var fraction: Double
}

struct DailyCost: Sendable, Identifiable {
    var id: String { dateString }
    var dateString: String
    var date: Date
    var costUsd: Double
    var cumulativeCost: Double
}

enum BreakdownTab: Int, Sendable, CaseIterable {
    case models = 0
    case projects = 1
}

@Observable
@MainActor
final class MetricsStore {
    var todayCost: CostSummary = .zero
    var weekCost: CostSummary = .zero
    var monthCost: CostSummary = .zero
    var modelBreakdown: [ModelRow] = []
    var sessions: [SessionInfo] = []
    var projectBreakdown: [ProjectRow] = []
    var dailyCosts: [DailyCost] = []
    var selectedTab: BreakdownTab = .models
    var chartDays: Int = 7
    var lastRefreshed: Date? = nil
    var dbError: String? = nil

    var totalTodayCost: Double { todayCost.total }

    func refresh(reader: SQLiteReader, sessionMapper: SessionMapper) async {
        do {
            fputs("[CM] refresh start\n", stderr)
            let raw = try await reader.queryCostSummary()
            fputs("[CM] got cost summary: today=\(raw.claudeToday)\n", stderr)
            todayCost = CostSummary(claude: raw.claudeToday, codex: raw.codexToday)
            weekCost = CostSummary(claude: raw.claudeWeek, codex: raw.codexWeek)
            monthCost = CostSummary(claude: raw.claudeMonth, codex: raw.codexMonth)

            let rawModels = try await reader.queryModelBreakdown()
            let totalCost = rawModels.reduce(0.0) { $0 + $1.costUsd }
            modelBreakdown = rawModels.map { row in
                ModelRow(
                    channel: row.channel,
                    costUsd: row.costUsd,
                    fraction: totalCost > 0 ? row.costUsd / totalCost : 0
                )
            }

            // Reload session metadata from disk
            sessionMapper.reload()

            let rawSessions = try await reader.querySessions()
            fputs("[CM] got \(rawSessions.count) sessions\n", stderr)
            let activeSessions = await Task.detached {
                ActiveSessionDetector.detectActiveSessions()
            }.value
            fputs("[CM] active sessions: \(activeSessions.count)\n", stderr)

            sessions = rawSessions.map { raw in
                let meta = sessionMapper.meta(for: raw.sessionId)
                return SessionInfo(
                    sessionId: raw.sessionId,
                    cost: raw.cost,
                    turns: raw.turns,
                    lastTimestamp: raw.lastTimestamp,
                    channel: raw.channel,
                    isActive: activeSessions.contains(raw.sessionId),
                    project: meta?.project ?? "",
                    summary: meta?.summary ?? "",
                    hook: meta?.hook ?? ""
                )
            }

            // Project breakdown: 30-day full query, not limited to session list
            let allSessionCosts = try await reader.querySessionCosts(days: 30)
            var projectCosts: [String: Double] = [:]
            for (sid, cost) in allSessionCosts {
                let meta = sessionMapper.meta(for: sid)
                let key = (meta?.project ?? "").isEmpty ? "(unknown)" : meta!.project
                projectCosts[key, default: 0] += cost
            }
            let totalProjectCost = projectCosts.values.reduce(0, +)
            projectBreakdown = projectCosts
                .map { project, cost in
                    ProjectRow(
                        project: project,
                        costUsd: cost,
                        fraction: totalProjectCost > 0 ? cost / totalProjectCost : 0
                    )
                }
                .sorted { $0.costUsd > $1.costUsd }

            // Daily cost history
            let chartDaysValue = chartDays
            let rawDaily = try await reader.queryDailyCosts(days: chartDaysValue)
            let dateFormatter = DateFormatter()
            dateFormatter.dateFormat = "yyyy-MM-dd"

            var cumulative = 0.0
            dailyCosts = rawDaily.map { raw in
                cumulative += raw.costUsd
                return DailyCost(
                    dateString: raw.dateString,
                    date: dateFormatter.date(from: raw.dateString) ?? Date(),
                    costUsd: raw.costUsd,
                    cumulativeCost: cumulative
                )
            }

            dbError = nil
            lastRefreshed = Date()
        } catch {
            dbError = error.localizedDescription
            NSLog("[ClaudeMeter] refresh error: %@", error.localizedDescription)
        }
    }
}
