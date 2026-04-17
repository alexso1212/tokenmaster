#!/bin/bash
# xs-session-edit-title.sh — 弹 AppleScript 对话框，手动编辑 session 三标题
# 调用方：SwiftBar 子菜单 "编辑标题" 按钮
# 用法：xs-session-edit-title.sh <session_id>

set +e

SESSION_ID="$1"
MAP_FILE="$HOME/.claude/session-window-map.json"

if [ -z "$SESSION_ID" ]; then
    osascript -e 'display notification "缺少 session_id" with title "CC 编辑标题"'
    exit 1
fi

# 读现有值，拼成三行文本
CURRENT=$(python3 - "$SESSION_ID" "$MAP_FILE" <<'PY'
import json, sys
sid, map_file = sys.argv[1], sys.argv[2]
try:
    with open(map_file) as f:
        m = json.load(f)
    e = m.get(sid, {})
except Exception:
    e = {}
project = e.get("project", "")
summary = e.get("summary", "")
hook = e.get("hook", "")
# 三行格式，AppleScript 会把 \n 渲染成换行
print(f"项目: {project}\n剧情: {summary}\n记忆: {hook}")
PY
)

SHORT_ID="${SESSION_ID:0:12}..."

# 弹对话框，用户编辑三行
RESULT=$(osascript <<AS 2>/dev/null
try
    set defaultText to "$CURRENT"
    set theDialog to display dialog ¬
        "编辑 session 三标题：" & return & ¬
        "（session: $SHORT_ID）" & return & return & ¬
        "每行格式 → 字段: 内容" & return & ¬
        "项目: 分类标签" & return & ¬
        "剧情: 一句话总结" & return & ¬
        "记忆: 印象最深的那一下" ¬
        default answer defaultText ¬
        with title "CC 编辑标题" ¬
        buttons {"取消", "保存"} ¬
        default button "保存"
    if button returned of theDialog is "保存" then
        return text returned of theDialog
    else
        return ""
    end if
on error
    return ""
end try
AS
)

[ -z "$RESULT" ] && exit 0

# 解析三行，写回映射
python3 - "$SESSION_ID" "$MAP_FILE" "$RESULT" <<'PY'
import json, sys, time

sid = sys.argv[1]
map_file = sys.argv[2]
raw = sys.argv[3]

try:
    with open(map_file) as f:
        m = json.load(f)
except (FileNotFoundError, json.JSONDecodeError):
    m = {}

entry = m.get(sid, {})

for line in raw.splitlines():
    line = line.strip()
    if not line or ":" not in line:
        continue
    key, _, value = line.partition(":")
    key = key.strip()
    value = value.strip()
    if key in ("项目", "project"):
        entry["project"] = value
    elif key in ("剧情", "summary"):
        entry["summary"] = value
    elif key in ("记忆", "hook"):
        entry["hook"] = value

entry["title_updated_at"] = int(time.time())
m[sid] = entry

with open(map_file, "w") as f:
    json.dump(m, f, indent=2, ensure_ascii=False)
PY

osascript -e "display notification \"标题已更新\" with title \"CC 编辑标题\"" 2>/dev/null
exit 0
