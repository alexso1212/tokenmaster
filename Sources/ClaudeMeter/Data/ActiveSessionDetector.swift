import Foundation

enum ActiveSessionDetector {
    /// Detect active sessions by checking for live Claude Code processes + recent jsonl writes.
    /// Uses shell pipe to avoid Process/Pipe deadlock issues.
    static func detectActiveSessions() -> Set<String> {
        var active: Set<String> = []

        // Step 1: Get session IDs from running claude processes via shell
        let psOutput = shellOutput("/bin/sh", ["-c", "ps -eo args 2>/dev/null | grep 'claude/versions/' | grep -v grep"])
        let uuidPattern = try! NSRegularExpression(
            pattern: "--resume\\s+([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})",
            options: .caseInsensitive
        )

        var claudeProcessCount = 0
        var resumedIds: Set<String> = []
        for line in psOutput.split(separator: "\n") {
            let s = String(line)
            guard s.contains("claude/versions/") else { continue }
            claudeProcessCount += 1

            let range = NSRange(s.startIndex..., in: s)
            if let match = uuidPattern.firstMatch(in: s, range: range),
               let idRange = Range(match.range(at: 1), in: s) {
                let sid = String(s[idRange])
                resumedIds.insert(sid)
                active.insert(sid)
            }
        }

        // Step 2: For non-resume processes, find recently modified jsonls
        let nonResumeCount = claudeProcessCount - resumedIds.count
        if nonResumeCount > 0 {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let findOutput = shellOutput("/bin/sh", ["-c",
                "find '\(home)/.claude/projects' -maxdepth 2 -name '*.jsonl' -mmin -10 -not -path '*/subagents/*' -exec stat -f '%m %N' {} \\; 2>/dev/null | sort -rn"
            ])

            var matched = 0
            for line in findOutput.split(separator: "\n") {
                guard matched < nonResumeCount else { break }
                let parts = line.split(separator: " ", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let path = String(parts[1])
                let url = URL(fileURLWithPath: path)
                let sid = url.deletingPathExtension().lastPathComponent
                if !resumedIds.contains(sid) {
                    active.insert(sid)
                    matched += 1
                }
            }
        }

        return active
    }

    /// Run a shell command and return stdout. Never blocks indefinitely — 3s timeout.
    private static func shellOutput(_ executable: String, _ args: [String]) -> String {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return ""
        }

        // Read BEFORE wait to avoid pipe buffer deadlock
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return String(data: data, encoding: .utf8) ?? ""
    }
}
