import Foundation

struct SessionMeta: Sendable {
    var project: String
    var summary: String
    var hook: String
}

@MainActor
final class SessionMapper {
    private var map: [String: SessionMeta] = [:]

    private var mapPath: String {
        FileManager.default.homeDirectoryForCurrentUser.path + "/.claude/session-window-map.json"
    }

    func reload() {
        guard let data = FileManager.default.contents(atPath: mapPath) else { return }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        var newMap: [String: SessionMeta] = [:]
        for (sid, value) in json {
            guard let dict = value as? [String: Any] else { continue }
            let project = (dict["project"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let summary = (dict["summary"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let hook = (dict["hook"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            newMap[sid] = SessionMeta(project: project, summary: summary, hook: hook)
        }
        map = newMap
    }

    func meta(for sessionId: String) -> SessionMeta? {
        map[sessionId]
    }

    var allEntries: [String: SessionMeta] { map }
}
