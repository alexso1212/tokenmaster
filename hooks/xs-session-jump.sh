#!/bin/bash
# xs-session-jump.sh — 接收 session_id，跳转到对应 cmux workspace，或 resume 已结束 session
# 调用方：SwiftBar "CC Cost" 插件的子菜单按钮
# 用法：xs-session-jump.sh <session_id>

set +e
exec 2>>/tmp/xs-session-jump.err

SESSION_ID="$1"
MAP_FILE="$HOME/.claude/session-window-map.json"
CMUX_BIN="/Applications/cmux.app/Contents/Resources/bin/cmux"
DB="$HOME/.claude/monitor/unified.db"
PROJECTS_DIR="$HOME/.claude/projects"

notify() {
    osascript -e "display notification \"$1\" with title \"CC 跳转\"" 2>/dev/null
}

if [ -z "$SESSION_ID" ]; then
    notify "缺少 session_id"
    exit 1
fi

if [ ! -x "$CMUX_BIN" ]; then
    notify "cmux 未安装"
    exit 1
fi

# 1. 先尝试从映射文件查坐标
ENTRY=$(python3 -c "
import json
try:
    with open('$MAP_FILE') as f:
        m = json.load(f)
    e = m.get('$SESSION_ID')
    if e:
        print(json.dumps(e))
except Exception:
    pass
" 2>/dev/null)

if [ -n "$ENTRY" ]; then
    WS=$(echo "$ENTRY" | python3 -c "import json,sys; print(json.load(sys.stdin).get('workspace_ref') or '')" 2>/dev/null)
    PANE=$(echo "$ENTRY" | python3 -c "import json,sys; print(json.load(sys.stdin).get('pane_ref') or '')" 2>/dev/null)

    if [ -n "$WS" ]; then
        # 先把 cmux 带前台，再切 workspace/pane
        open -a cmux
        sleep 0.2
        "$CMUX_BIN" select-workspace --workspace "$WS" 2>/dev/null
        [ -n "$PANE" ] && "$CMUX_BIN" focus-pane --pane "$PANE" 2>/dev/null
        exit 0
    fi
fi

# 2. 未记录/已结束：弹 AppleScript 确认框询问是否 resume
CHOICE=$(osascript <<AS 2>/dev/null
try
    set shortId to "$SESSION_ID"
    if length of shortId > 16 then
        set shortId to (characters 1 thru 12 of shortId as string) & "..."
    end if
    display dialog "该 session 未记录或已结束：" & return & shortId & return & return & "是否在新 cmux workspace 里 resume？" ¬
        buttons {"取消", "Resume"} ¬
        default button "Resume" ¬
        with title "CC 跳转"
    return button returned of result
on error
    return "cancel"
end try
AS
)

[ "$CHOICE" != "Resume" ] && exit 0

# 3. 从 ~/.claude/projects 反推 cwd（目录名是 / 转 - 的 cwd）
CWD=""
JSONL=$(find "$PROJECTS_DIR" -maxdepth 3 -name "${SESSION_ID}.jsonl" -type f 2>/dev/null | head -1)
if [ -n "$JSONL" ]; then
    DIR_KEY=$(basename "$(dirname "$JSONL")")
    # -Users-alex-Projects-foo -> /Users/alex/Projects/foo
    CWD="/$(echo "$DIR_KEY" | sed 's/^-//; s/-/\//g')"
    [ ! -d "$CWD" ] && CWD=""
fi
CWD="${CWD:-$HOME}"

# 4. 新建 workspace 并跑 claude --resume
open -a cmux
sleep 0.2
"$CMUX_BIN" new-workspace --cwd "$CWD" --command "claude --resume $SESSION_ID" 2>/dev/null

exit 0
