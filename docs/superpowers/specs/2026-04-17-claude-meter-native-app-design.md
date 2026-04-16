# claude-meter: Native macOS Menubar App

**Date:** 2026-04-17
**Status:** Approved
**Author:** Alex (brainstorming with Claude)

## Overview

A native Swift menubar app that monitors Claude Code API usage costs in real-time. Reads from an existing SQLite database populated by a Python collector daemon. Replaces the current SwiftBar-based plugin with a polished, zero-dependency native experience.

**Target audience:** Claude Code power users who want visibility into their API spending.

## Decisions

| Decision | Choice | Rationale |
|----------|--------|-----------|
| Open source scope | Core (app + collector) + optional hooks | Clean install experience; hooks add session management for advanced users |
| Technology | Native Swift menubar app | GitHub appeal, real popup panels, charts, animations |
| Visual style | Raycast/Arc (vibrancy, rounded cards, subtle animations) | Modern developer aesthetic |
| Panel approach | NSMenu + NSHostingView (not NSPopover) | Proven by CodexBar; free vibrancy; simpler than NSPopover |
| Data source | SQLite read-only from unified.db | Collector owns writes; app only reads |
| Dependencies | Zero external SPM deps | sqlite3 is system lib, Swift Charts is system framework; `swift build` just works |

## Architecture

```
claude-meter/
├── Package.swift                    # Swift Package, macOS 14+, zero external deps
├── Sources/
│   ├── App/                         # Entry + AppKit glue (~5 files)
│   │   ├── ClaudeMeterApp.swift     # @main, AppDelegate adaptor
│   │   ├── AppDelegate.swift        # NSStatusItem + NSMenu assembly
│   │   ├── StatusItemController.swift  # Menubar icon rendering + animation driver
│   │   ├── MenuBuilder.swift        # NSMenu assembly, SwiftUI → NSHostingView
│   │   └── MenuHostingView.swift    # NSHostingView subclass with allowsVibrancy = true
│   │
│   ├── Views/                       # SwiftUI views (~8 files)
│   │   ├── CostOverviewCard.swift   # Today/week/month cost cards
│   │   ├── CostChartView.swift      # Swift Charts bar/line chart
│   │   ├── ModelBreakdownView.swift # Model distribution (progress bars)
│   │   ├── ProjectBreakdownView.swift  # Project distribution (progress bars)
│   │   ├── SessionListView.swift    # Session table (active markers + submenus)
│   │   ├── SessionDetailView.swift  # Single session expanded detail
│   │   ├── BudgetGaugeView.swift    # Budget arc gauge
│   │   └── SettingsView.swift       # Preferences (budget thresholds, refresh rate)
│   │
│   ├── Data/                        # Data layer (~4 files)
│   │   ├── MetricsStore.swift       # @Observable, core data model
│   │   ├── SQLiteReader.swift       # Native sqlite3 C API wrapper, read-only
│   │   ├── SessionMapper.swift      # Reads session-window-map.json
│   │   └── RefreshTimer.swift       # 30s periodic refresh + manual refresh
│   │
│   └── Utilities/                   # Utilities (~3 files)
│       ├── DisplayLinkDriver.swift  # CVDisplayLink for icon animation
│       ├── MouseTracker.swift       # NSTrackingArea with .activeAlways
│       └── Formatters.swift         # Money/token/time formatting
│
├── Resources/
│   └── Assets.xcassets              # SF Symbol config + brand colors
│
├── collector/                       # Python collector (core, ships with app)
│   ├── collector.py
│   ├── cost_calculator.py
│   ├── schema.sql
│   └── install.sh                   # launchd plist installer
│
├── hooks/                           # Optional extensions
│   ├── README.md                    # Per-hook docs + install instructions
│   ├── xs-session-title.sh
│   ├── xs-session-register.sh
│   └── lib/xs_project_rules.py
│
└── README.md                        # Install guide with screenshots
```

**Estimated size:** ~20 Swift files, ~2000 lines of Swift code.

## Menubar Icon & Status

The menubar permanently displays: `[icon] $XX.XX`

### State Machine

| State | Icon | Color | Animation |
|-------|------|-------|-----------|
| Idle, cost < $5 | `chart.bar.fill` SF Symbol | System green `#34C759` | None |
| Idle, $5-$20 | `chart.bar.fill` | System yellow `#FFD60A` | None |
| Idle, cost > $20 | `chart.bar.fill` | System red `#FF453A` | None |
| Active session(s) | `chart.bar.fill` | Keeps cost color | Braille dots rotation at 12fps (4-frame: `⠋⠙⠹⠸`) |
| DB unreachable | `exclamationmark.triangle` | Gray | None |

**Thresholds configurable** in Settings (defaults: $5 / $20).

**Animation:** DisplayLinkDriver increments `animationPhase: Int` at ~83ms intervals (12fps). Maps to braille character sequence. DisplayLink stops when no active sessions (power savings).

**Cost text follows icon color**, font Menlo 12pt.

## Popup Panel Layout

Fixed width **320pt** NSMenu. Each card is an NSMenuItem with SwiftUI content via MenuHostingView (`allowsVibrancy = true`).

### Card 1: Cost Overview

```
Today     $12.34    [budget progress bar if set]
This Week $67.89
This Month $234.56

Claude $210.23  Codex $24.33
```

- Budget progress bar only appears when user has set a daily budget
- Small text Claude/Codex breakdown below

### Card 2: Cost Chart (Swift Charts)

- Default: last 7 days bar chart
- Hover shows tooltip (date + cost) via NSTrackingArea + `.activeAlways`
- Bottom tabs: [7D] [30D] [All] to switch time range
- Chart height: 130pt

### Card 3: Model Breakdown

```
opus-4-6    ████████░░ $156  62%
sonnet-4-6  ████░░░░░░  $54  21%
haiku-4-5   ██░░░░░░░░  $24   9%
```

Progress bars with percentage labels. 30-day window.

### Card 4: Sessions

```
● claude-meter    opus $2.3   3m ago
● TraCoach        son  $0.8  12m ago
○ Rupai           opus $5.1   2h ago
○ main            son  $0.3   5h ago

▾ Show all 25 sessions
```

- Green dot = active (JSONL modified within 5 min), hollow = inactive
- Click session → submenu with: project/summary/hook text, jump to cmux, copy session_id, open in Finder, edit title
- Default shows 4-6 sessions (active first, then by recency)
- "Show all" expands to 25

### Card 5: Bottom Bar

`Settings   Refresh   About`

## Data Layer

### SQLiteReader

- Opens with `sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil)`
- `sqlite3_busy_timeout(db, 250)` to avoid WAL write contention
- All queries execute on background thread, results dispatched to `@MainActor`
- DB path configurable (default: `~/.claude/monitor/unified.db`)

### MetricsStore (@Observable)

Core fields:
- `todayCost`, `weekCost`, `monthCost` — `CostSummary` struct (claude: Double, codex: Double)
- `modelBreakdown` — `[(channel: String, cost: Double)]`
- `projectBreakdown` — `[(project: String, cost: Double)]`
- `sessions` — `[SessionInfo]` (id, cost, turns, lastTs, channel, isActive)
- `dailyCosts` — `[(date: Date, cost: Double)]` for chart
- `budget` — `BudgetConfig?` (daily/weekly/monthly limits)

### SessionMapper

- Reads `~/.claude/session-window-map.json` (465KB, ~2900 entries)
- Parsed once on refresh, provides project/summary/hook for each session_id
- File missing → sessions show truncated session_id, no crash

### RefreshTimer

- 30s Timer (matches current SwiftBar cadence)
- Immediate refresh when menu opens
- Manual refresh button
- No FileSystemEvents (30s granularity is sufficient)

### Active Session Detection

- Scans `~/.claude/projects/*/*.jsonl` for files modified within 5 minutes
- Returns set of active session_ids
- Same logic as current SwiftBar plugin

## Error Handling

| Scenario | Behavior |
|----------|----------|
| DB file missing | Menubar shows `exclamationmark.triangle` gray icon, panel shows install guide |
| DB read error | Keep last successful data, menubar unchanged, panel footer shows "Last updated: Xm ago" |
| session-window-map.json missing | Session list shows session_id prefix only, cost data unaffected |
| Collector not running | Data goes stale; "Last updated" footer makes this visible |

## Phased Delivery

### Phase 1 — MVP (this session)

- Menubar icon + today cost with color thresholds
- Popup panel: Cost Overview card + Model Breakdown card
- SQLiteReader reads unified.db
- 30s timer refresh
- `swift build` compiles and runs

### Phase 2 — Charts + Sessions

- Swift Charts bar chart (7D/30D toggle + hover tooltip)
- Session list (active markers, expandable detail submenu)
- SessionMapper reads session-window-map.json
- DisplayLinkDriver for active session icon animation

### Phase 3 — Budget + Polish

- Budget system (Settings: daily/weekly/monthly limits)
- Budget progress bar + over-limit menubar color change
- macOS notification on approaching/exceeding budget
- Interactive session timeline view

### Phase 4 — Open Source Ready

- collector/ + install.sh packaged
- hooks/ optional extensions + documentation
- README with screenshots
- Homebrew formula (`brew install --cask claude-meter`)
- GitHub Actions CI (swift build + swift test)

## Technical Constraints

- **macOS 14+ target** (required for Swift Charts + @Observable)
- **Zero external SPM dependencies** (sqlite3 is system lib, Charts is system framework)
- **Read-only DB access** (collector daemon owns all writes)
- **Swift 6 strict concurrency** enabled
- **Data flow:** unified.db → SQLiteReader → MetricsStore(@Observable) → SwiftUI Views

## Key Patterns (from CodexBar research)

1. **MenuHostingView**: `NSHostingView` subclass with `override var allowsVibrancy: Bool { true }` — gives free vibrancy compositing over menu background
2. **Content height measurement**: `NSHostingController.sizeThatFits(in:)` before setting `hosting.frame` — lets SwiftUI content drive menu item height
3. **Mouse tracking in menus**: `NSTrackingArea` with `.activeAlways` (not `.activeInKeyWindow`) — menus are non-key windows, so `.activeInKeyWindow` drops events
4. **DisplayLink animation**: `CVDisplayLink` callback dispatched to `@MainActor` via `Task` — drives `animationPhase` at configurable FPS
5. **Lifecycle keepalive**: 1x1 invisible window to keep SwiftUI lifecycle alive for Settings scene
6. **@Observable over ObservableObject**: Swift 5.9+ `@Observable` macro, no Combine — cleaner, Swift 6 ready

## Non-Goals (explicitly excluded)

- Multi-provider support (Copilot, Gemini, Cursor) — this is Claude Code specific
- Browser cookie reading — we read SQLite, not JSONL/cookies
- Auto-update (Sparkle) — keep it simple for v1, manual update via git pull
- iOS/iPadOS companion — macOS only
