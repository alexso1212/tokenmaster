#!/bin/bash
# xs-session-register.sh — SessionStart 触发，记录 session_id → cmux refs 映射
# 用途：SwiftBar "CC Cost" 插件里点击 session 时，能精确跳转到对应 cmux workspace/pane
# 输出文件：~/.claude/session-window-map.json
# 静默失败，不阻断 Claude 启动

set +e
exec 2>>/tmp/xs-session-register.err

MAP_FILE="$HOME/.claude/session-window-map.json"
CMUX_BIN="/Applications/cmux.app/Contents/Resources/bin/cmux"

# 读 stdin JSON（SessionStart hook 传入 {session_id, cwd, hook_event_name, ...}）
INPUT=$(cat)
[ -z "$INPUT" ] && exit 0

# cmux 不存在则跳过（用户可能换 terminal）
[ ! -x "$CMUX_BIN" ] && exit 0

# 跑 cmux identify 拿 caller refs（当前 Claude 进程所在的 workspace/pane）
CMUX_INFO=$("$CMUX_BIN" identify 2>/dev/null)
[ -z "$CMUX_INFO" ] && exit 0

python3 - <<PY
import json, os, time, sys

input_raw = """$INPUT"""
cmux_raw = """$CMUX_INFO"""
map_file = "$MAP_FILE"

try:
    hook_data = json.loads(input_raw)
except Exception:
    sys.exit(0)

session_id = hook_data.get("session_id", "").strip()
if not session_id:
    sys.exit(0)

try:
    cmux = json.loads(cmux_raw)
except Exception:
    sys.exit(0)

caller = cmux.get("caller") or {}
if not caller:
    sys.exit(0)

# 读已有映射
try:
    with open(map_file) as f:
        mapping = json.load(f)
except (FileNotFoundError, json.JSONDecodeError):
    mapping = {}

mapping[session_id] = {
    "workspace_ref": caller.get("workspace_ref"),
    "pane_ref": caller.get("pane_ref"),
    "window_ref": caller.get("window_ref"),
    "surface_ref": caller.get("surface_ref"),
    "tab_ref": caller.get("tab_ref"),
    "cwd": hook_data.get("cwd") or os.getcwd(),
    "registered_at": int(time.time()),
    "event": hook_data.get("hook_event_name", ""),
}

# 写回（保持字典 key 稳定顺序，最新的在末尾）
try:
    with open(map_file, "w") as f:
        json.dump(mapping, f, indent=2, ensure_ascii=False)
except Exception:
    pass
PY

exit 0
