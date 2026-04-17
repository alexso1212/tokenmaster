#!/bin/bash
# install.sh — Install the collector daemon via launchd
# Usage: ./install.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
COLLECTOR="$SCRIPT_DIR/collector.py"
DB_DIR="$HOME/.claude/monitor"
PLIST_NAME="com.claude-meter.collector"
PLIST_PATH="$HOME/Library/LaunchAgents/$PLIST_NAME.plist"

echo "claude-meter collector installer"
echo "================================"

# Check Python 3
if ! command -v python3 &>/dev/null; then
    echo "Error: python3 not found. Install Python 3 first."
    exit 1
fi

# Create DB directory
mkdir -p "$DB_DIR"

# Initialize database schema
if [ ! -f "$DB_DIR/unified.db" ]; then
    echo "Creating database..."
    python3 -c "
import sqlite3
conn = sqlite3.connect('$DB_DIR/unified.db')
with open('$SCRIPT_DIR/schema.sql') as f:
    conn.executescript(f.read())
conn.close()
print('Database created at $DB_DIR/unified.db')
"
else
    echo "Database already exists at $DB_DIR/unified.db"
fi

# Copy collector files to ~/.claude/monitor/
echo "Installing collector to $DB_DIR/"
cp "$COLLECTOR" "$DB_DIR/collector.py"
cp "$SCRIPT_DIR/cost_calculator.py" "$DB_DIR/cost_calculator.py"
cp "$SCRIPT_DIR/schema.sql" "$DB_DIR/schema.sql"

# Create launchd plist
cat > "$PLIST_PATH" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$PLIST_NAME</string>
    <key>ProgramArguments</key>
    <array>
        <string>$(which python3)</string>
        <string>$DB_DIR/collector.py</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>$DB_DIR/collector.stdout.log</string>
    <key>StandardErrorPath</key>
    <string>$DB_DIR/collector.stderr.log</string>
    <key>WorkingDirectory</key>
    <string>$DB_DIR</string>
</dict>
</plist>
EOF

# Load the daemon
launchctl unload "$PLIST_PATH" 2>/dev/null || true
launchctl load "$PLIST_PATH"

echo ""
echo "Collector installed and running!"
echo "  Database: $DB_DIR/unified.db"
echo "  Logs:     $DB_DIR/collector.log"
echo "  Daemon:   $PLIST_NAME"
echo ""
echo "To check status: launchctl list | grep claude-meter"
echo "To stop:         launchctl unload $PLIST_PATH"
