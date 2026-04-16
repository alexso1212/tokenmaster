import Foundation

enum ActiveSessionDetector {
    static let activeWindowSeconds: TimeInterval = 300 // 5 minutes

    static func detectActiveSessions() -> Set<String> {
        let projectsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects")

        var active: Set<String> = []
        let now = Date().timeIntervalSince1970
        let fm = FileManager.default

        guard let enumerator = fm.enumerator(
            at: projectsDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return active }

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl" else { continue }
            guard let attrs = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]),
                  let modDate = attrs.contentModificationDate else { continue }

            if now - modDate.timeIntervalSince1970 < activeWindowSeconds {
                // session_id is the filename without .jsonl
                let sessionId = fileURL.deletingPathExtension().lastPathComponent
                active.insert(sessionId)
            }
        }

        return active
    }
}
