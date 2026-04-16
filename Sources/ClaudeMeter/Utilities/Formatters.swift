import Foundation

func formatCost(_ usd: Double) -> String {
    String(format: "$%.2f", usd)
}

func formatTokens(_ count: Int) -> String {
    if count >= 1_000_000 {
        let millions = Double(count) / 1_000_000.0
        return String(format: "%.1fM", millions)
    } else if count >= 1_000 {
        let thousands = Double(count) / 1_000.0
        return String(format: "%.1fK", thousands)
    } else {
        return "\(count)"
    }
}

func formatRelativeTime(_ unixSeconds: Int64) -> String {
    let now = Int64(Date().timeIntervalSince1970)
    let diff = now - unixSeconds

    switch diff {
    case ..<60:
        return "\(diff)s ago"
    case 60..<3600:
        return "\(diff / 60)m ago"
    case 3600..<86400:
        return "\(diff / 3600)h ago"
    default:
        return "\(diff / 86400)d ago"
    }
}

func formatChannel(_ channel: String) -> String {
    if channel.hasPrefix("claude_") {
        return String(channel.dropFirst("claude_".count))
    } else if channel.hasPrefix("codex_") {
        return "codex-" + String(channel.dropFirst("codex_".count))
    }
    return channel
}
