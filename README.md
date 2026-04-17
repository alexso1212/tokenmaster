# claude-meter

A native macOS menubar app that tracks your AI coding costs in real-time.

Built with Swift, zero external dependencies. Reads usage data from Claude Code sessions and displays it in a sleek popover dashboard with animated equalizer icon.

## Features

- **Animated equalizer icon** in the menubar — bars pulse when sessions are active, colors shift from green to rainbow as spending increases
- **Three-tab dashboard**: Overview, Breakdown, Sessions
- **Cost overview** with today/week/month totals and Claude vs Codex split
- **Daily cost chart** (Swift Charts) with bar chart + cumulative line, 7D/30D toggle
- **Model breakdown** with gradient progress bars (Opus/Sonnet/Haiku/Codex)
- **Project breakdown** aggregated from session metadata
- **Session list** with expand-to-reveal details (project, summary, memory hook)
- **Session actions**: jump to cmux workspace, copy session ID, edit title, open in Finder
- **30-second auto-refresh** with instant refresh on panel open
- **Visual polish**: material cards, numeric flip transitions, spring animations, copy feedback

## Requirements

- macOS 14.0+
- Swift 5.10+
- Claude Code CLI (the data source)

## Quick Start

```bash
# 1. Clone
git clone https://github.com/nicerloop/claude-meter.git
cd claude-meter

# 2. Install the collector daemon (reads Claude Code sessions, writes to SQLite)
cd collector && ./install.sh && cd ..

# 3. Build and run
swift build -c release
.build/release/ClaudeMeter
```

The app appears in your menubar with an equalizer icon. Click it to open the dashboard.

## How It Works

```
Claude Code sessions (.jsonl)
        |
        v
  collector.py (daemon, every 30s)
        |
        v
  unified.db (SQLite, WAL mode)
        |
        v
  ClaudeMeter.app (reads DB, displays dashboard)
```

1. **Collector daemon** (`collector/`) scans `~/.claude/projects/` for session JSONL files, parses token usage, calculates costs using the pricing table, and writes to `~/.claude/monitor/unified.db`

2. **ClaudeMeter app** (`Sources/`) reads the SQLite database in read-only mode (no write conflicts with the collector) and renders the dashboard

## Data Sources

| Source | What it tracks | Cost |
|--------|---------------|------|
| Claude Code CLI | Opus, Sonnet, Haiku usage | Real API cost |
| Codex CLI | GPT-5.4 family usage | $0 (subscription), shadow cost tracked |
| Gemini CLI | Gemini Pro/Flash | $0 (subscription), usage tracked |

**Not tracked**: Cursor IDE, standalone API calls, web-based chat. The collector only reads Claude Code and Codex session files.

## Pricing

Costs are calculated using official API rates:

| Model | Input | Output | Cache Write | Cache Read |
|-------|-------|--------|-------------|------------|
| Claude Opus | $5/M | $25/M | $6.25-10/M | $0.50/M |
| Claude Sonnet | $3/M | $15/M | $3.75-6/M | $0.30/M |
| Claude Haiku | $1/M | $5/M | $1.25-2/M | $0.10/M |
| Codex (subscription) | $0 | $0 | $0 | $0 |

Codex models show $0 real cost (included in subscription). A "shadow cost" field tracks what API-equivalent pricing would be.

## Optional: Session Metadata

For richer session info (project names, summaries, jump-to-workspace), install the optional hooks:

```bash
# Copy hooks to your Claude Code hooks directory
cp hooks/xs-session-title.sh ~/.claude/hooks/
cp hooks/xs-session-register.sh ~/.claude/hooks/
cp hooks/xs-session-jump.sh ~/.claude/hooks/
cp hooks/xs-session-edit-title.sh ~/.claude/hooks/
cp hooks/xs-session-cleanup.sh ~/.claude/hooks/
mkdir -p ~/.claude/hooks/lib
cp hooks/lib/xs_project_rules.py ~/.claude/hooks/lib/

# Add to Claude Code settings.json
# See hooks/README.md for configuration
```

Without hooks, sessions show truncated IDs instead of project names. All cost data works regardless.

## Architecture

```
Sources/ClaudeMeter/
  App/
    ClaudeMeterApp.swift      # @main entry point
    AppDelegate.swift         # NSStatusItem + NSPopover lifecycle
    StatusItemController.swift # Menubar icon + observation
    EqualizerIcon.swift       # Custom 4-bar animated icon
    MenuBuilder.swift         # Legacy NSMenu builder (unused in popover mode)
    MenuHostingView.swift     # NSHostingView with vibrancy
  Data/
    SQLiteReader.swift        # Actor-isolated SQLite3 C API wrapper
    MetricsStore.swift        # @Observable data model
    SessionMapper.swift       # Reads session-window-map.json
    ActiveSessionDetector.swift # Scans JSONL for active sessions
    RefreshTimer.swift        # 30s periodic refresh
  Views/
    DashboardView.swift       # Main popover view with tabs
    CostOverviewCard.swift    # Today/week/month costs
    CostChartView.swift       # Swift Charts bar + line
    ModelBreakdownView.swift  # Model distribution
    ProjectBreakdownView.swift # Project distribution
  Utilities/
    Formatters.swift          # Cost/token/time formatting
```

**Key design decisions:**
- `NSPopover` (not `NSMenu`) for the panel — enables interactive SwiftUI controls
- `actor SQLiteReader` for thread-safe database access
- `@Observable` (not Combine) for reactive state — Swift 6 ready
- Zero SPM dependencies — `sqlite3` and `Charts` are system frameworks
- Read-only DB access — collector daemon owns all writes

## Development

```bash
swift build          # Debug build
swift build -c release  # Release build (268KB binary)
swift test           # Run tests (when available)
```

## License

MIT
