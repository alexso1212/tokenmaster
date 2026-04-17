#!/bin/bash
# xs-session-cleanup.sh — 批量清理 session：从 menubar 列表移除 + 可选删 jsonl
# 调用方：SwiftBar "清理 session..." 菜单按钮
# 安全策略：不删 unified.db cost 数据（保留月度统计），只清 map entry + jsonl

set +e

MAP_FILE="$HOME/.claude/session-window-map.json"
PROJECTS_DIR="$HOME/.claude/projects"

notify() {
    osascript -e "display notification \"$1\" with title \"CC 清理\"" 2>/dev/null
}

# Step 1: 选择删除范围
MODE=$(osascript <<'AS' 2>/dev/null
try
    set modeChoice to choose from list {"3 天前的 session", "7 天前的 session", "30 天前的 session", "手动勾选要删的"} ¬
        with title "CC 清理 session" ¬
        with prompt "选择清理范围：" ¬
        default items {"7 天前的 session"}
    if modeChoice is false then return ""
    return item 1 of modeChoice
on error
    return ""
end try
AS
)

[ -z "$MODE" ] && exit 0

# Step 2: 用 Python 筛选 + 弹确认 + 执行删除
python3 - "$MODE" "$MAP_FILE" "$PROJECTS_DIR" <<'PY'
import json, os, sys, subprocess, time
from datetime import datetime, timezone

mode = sys.argv[1]
map_file = sys.argv[2]
projects_dir = sys.argv[3]

try:
    with open(map_file) as f:
        mapping = json.load(f)
except (FileNotFoundError, json.JSONDecodeError):
    mapping = {}

if not mapping:
    subprocess.run([
        "osascript", "-e",
        'display notification "没有 session 可以清理" with title "CC 清理"'
    ])
    sys.exit(0)

now_ts = int(time.time())
DAY = 86400

# 按 mode 筛选
if mode.startswith("3"):
    cutoff = now_ts - 3 * DAY
elif mode.startswith("7"):
    cutoff = now_ts - 7 * DAY
elif mode.startswith("30"):
    cutoff = now_ts - 30 * DAY
else:
    cutoff = None  # 手动模式，不过滤时间

candidates = []
for sid, entry in mapping.items():
    # 用 title_updated_at 或 registered_at 作为时间参考
    ts = entry.get("title_updated_at") or entry.get("registered_at") or 0
    if cutoff is not None and ts > cutoff:
        continue  # 太新，不在清理范围
    project = (entry.get("project") or "").strip() or "?"
    summary = (entry.get("summary") or "").strip()
    label = f"[{project}]"
    if summary:
        label += f" {summary[:30]}"
    short_sid = sid[:8] + ".." + sid[-4:] if len(sid) > 14 else sid
    # 时间显示
    if ts > 0:
        dt = datetime.fromtimestamp(ts)
        age = (now_ts - ts) // DAY
        time_str = f"{age}天前" if age > 0 else "今天"
    else:
        time_str = "未知"
    display = f"{label} | {short_sid} | {time_str}"
    candidates.append((sid, display))

if not candidates:
    subprocess.run([
        "osascript", "-e",
        f'display notification "该范围内没有 session" with title "CC 清理"'
    ])
    sys.exit(0)

# 手动模式：弹 choose from list 多选
# 时间模式：也弹 choose from list，预选全部
items_str = ", ".join(f'"{d}"' for _, d in candidates)
preselect = items_str  # 时间模式预选全部

applescript = f'''
try
    set theList to {{{items_str}}}
    set defaultItems to {{{preselect}}}
    set chosen to choose from list theList \\
        with title "CC 清理 session" \\
        with prompt "选中的将从 menubar 列表删除（{len(candidates)} 条）：\\n（cost 数据保留，不影响月度统计）" \\
        default items defaultItems \\
        with multiple selections allowed
    if chosen is false then return ""
    set output to ""
    repeat with i in chosen
        set output to output & i & "||"
    end repeat
    return output
on error errMsg
    return ""
end try
'''

result = subprocess.run(
    ["osascript", "-e", applescript],
    capture_output=True, text=True, timeout=120,
)
chosen_raw = result.stdout.strip()
if not chosen_raw:
    sys.exit(0)

# 解析选中的 display text → 找回 session_id
chosen_displays = set(chosen_raw.split("||"))
to_delete = []
for sid, display in candidates:
    if display in chosen_displays:
        to_delete.append(sid)

if not to_delete:
    sys.exit(0)

# 确认删除
confirm_script = f'''
try
    display dialog "确认删除 {len(to_delete)} 条 session？\\n\\n从 menubar 列表移除。\\nCost 数据保留不变。\\n\\n是否同时删除 jsonl 对话记录文件？" \\
        buttons {{"取消", "只清列表", "清列表 + 删 jsonl"}} \\
        default button "只清列表" \\
        with title "CC 清理确认"
    return button returned of result
on error
    return ""
end try
'''
confirm_result = subprocess.run(
    ["osascript", "-e", confirm_script],
    capture_output=True, text=True, timeout=30,
)
action = confirm_result.stdout.strip()
if not action or action == "取消":
    sys.exit(0)

delete_jsonl = (action == "清列表 + 删 jsonl")

# 执行删除
deleted_map = 0
deleted_jsonl = 0
for sid in to_delete:
    # 从 map 删除
    if sid in mapping:
        del mapping[sid]
        deleted_map += 1
    # 可选删 jsonl
    if delete_jsonl:
        for root, dirs, files in os.walk(projects_dir):
            fname = f"{sid}.jsonl"
            full = os.path.join(root, fname)
            if os.path.isfile(full):
                try:
                    os.remove(full)
                    deleted_jsonl += 1
                except OSError:
                    pass

# 写回 map
with open(map_file, "w") as f:
    json.dump(mapping, f, indent=2, ensure_ascii=False)

msg = f"已清理 {deleted_map} 条 session"
if delete_jsonl:
    msg += f"，删除 {deleted_jsonl} 个 jsonl 文件"
subprocess.run([
    "osascript", "-e",
    f'display notification "{msg}" with title "CC 清理"'
])
PY

exit 0
