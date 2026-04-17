#!/bin/bash
# xs-session-title.sh — 从 Claude 最新回复里提取 session 三标题并写入映射
# 触发：Stop 事件（每轮回复完成后）
#
# 两级行为：
#   1. 优先：扫当前 session jsonl 找 <!--session-meta project=X summary=Y hook=Z-->
#      注释块（Claude 主动写出来的），把三字段合并入映射
#   2. Fallback：没 meta 块时，从 jsonl 里的 cwd + entrypoint 自动推断 project，
#      只填 project（summary/hook 留空），让后台 session 也能被正确分类
#
# 输出：合并写入 ~/.claude/session-window-map.json 对应 session_id 的 entry

set +e
exec 2>>/tmp/xs-session-title.err

python3 <<'PY'
import glob
import json
import os
import re
import sys
from datetime import datetime, timezone

HOME = os.path.expanduser("~")
PROJECTS_DIR = os.path.join(HOME, ".claude", "projects")
MAP_FILE = os.path.join(HOME, ".claude", "session-window-map.json")

# 共享推断规则
sys.path.insert(0, os.path.join(HOME, ".claude", "hooks", "lib"))
from xs_project_rules import PLACEHOLDER_PROJECTS, infer_project


# ---- 找当前 session 的 jsonl ----
try:
    jsonl_files = glob.glob(os.path.join(PROJECTS_DIR, "**", "*.jsonl"), recursive=True)
    if not jsonl_files:
        sys.exit(0)
    latest = max(jsonl_files, key=os.path.getmtime)
except Exception:
    sys.exit(0)

session_id = os.path.basename(latest).replace(".jsonl", "")

# ---- 扫 jsonl：meta 注释块 + cwd + entrypoint（一次遍历全拿）----
last_meta_text = None
first_cwd = ""
first_entrypoint = ""
try:
    with open(latest, "r", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except Exception:
                continue
            if not first_cwd:
                first_cwd = obj.get("cwd") or ""
            if not first_entrypoint:
                first_entrypoint = obj.get("entrypoint") or ""
            msg = obj.get("message", {})
            if msg.get("role") == "assistant":
                for block in msg.get("content", []):
                    if block.get("type") == "text":
                        text = block.get("text", "")
                        if "session-meta" in text:
                            last_meta_text = text
except Exception:
    sys.exit(0)

# ---- 解析 meta 块 ----
fields = {}
if last_meta_text:
    match = re.search(
        r"<!--\s*session-meta\s*(.*?)-->",
        last_meta_text,
        re.DOTALL | re.IGNORECASE,
    )
    if match:
        for raw in match.group(1).splitlines():
            raw = raw.strip()
            if not raw or ":" not in raw:
                continue
            key, _, value = raw.partition(":")
            key = key.strip().lower()
            value = value.strip()
            if key in ("project", "summary", "hook") and value:
                fields[key] = value

# ---- 读已有映射 ----
try:
    with open(MAP_FILE) as f:
        mapping = json.load(f)
except (FileNotFoundError, json.JSONDecodeError):
    mapping = {}

entry = mapping.get(session_id, {})
existing_project = (entry.get("project") or "").strip()

# ---- 从 cmux 抓 workspace 标题（最优质的 project 来源）----
cmux_title = ""
try:
    import subprocess
    CMUX_BIN = "/Applications/cmux.app/Contents/Resources/bin/cmux"
    cmux_raw = subprocess.check_output([CMUX_BIN, "identify"], text=True, timeout=3)
    cmux_info = json.loads(cmux_raw)
    caller_ws = (cmux_info.get("caller") or {}).get("workspace_ref", "")
    caller_pane = (cmux_info.get("caller") or {}).get("pane_ref", "")
    caller_surface = (cmux_info.get("caller") or {}).get("surface_ref", "")
    caller_tab = (cmux_info.get("caller") or {}).get("tab_ref", "")
    caller_window = (cmux_info.get("caller") or {}).get("window_ref", "")

    # 补全 cmux refs（即使 register hook 没跑过）
    if caller_ws:
        entry.setdefault("workspace_ref", caller_ws)
        entry.setdefault("pane_ref", caller_pane)
        entry.setdefault("surface_ref", caller_surface)
        entry.setdefault("tab_ref", caller_tab)
        entry.setdefault("window_ref", caller_window)

    # 从 tree 拿当前 workspace 标题
    if caller_ws:
        tree_raw = subprocess.check_output(
            [CMUX_BIN, "tree", "--workspace", caller_ws], text=True, timeout=3
        )
        ws_match = re.search(r'workspace ' + re.escape(caller_ws) + r'\s+"([^"]*)"', tree_raw)
        if ws_match:
            raw_title = ws_match.group(1).strip()
            # 去掉 cmux 前缀状态符号
            raw_title = re.sub(r'^[^\w\u4e00-\u9fff]+', '', raw_title).strip()
            if raw_title and raw_title != "Claude Code":
                cmux_title = raw_title
                entry["cmux_title"] = cmux_title
except Exception:
    pass

# ---- 合并策略 ----
# summary / hook 只能由 meta 块提供，没 meta 就不动
if "summary" in fields:
    entry["summary"] = fields["summary"]
if "hook" in fields:
    entry["hook"] = fields["hook"]

# project 优先级：meta > cmux标题 > 已有实质标题 > cwd fallback
if "project" in fields:
    entry["project"] = fields["project"]
elif cmux_title and existing_project in PLACEHOLDER_PROJECTS:
    entry["project"] = cmux_title
elif existing_project and existing_project not in PLACEHOLDER_PROJECTS:
    pass  # 已有实质标题，保留不动
else:
    entry["project"] = infer_project(first_cwd, first_entrypoint)

entry.setdefault("summary", "")
entry.setdefault("hook", "")
if first_cwd and not entry.get("cwd"):
    entry["cwd"] = first_cwd
if first_entrypoint and not entry.get("entrypoint"):
    entry["entrypoint"] = first_entrypoint
entry["title_updated_at"] = int(datetime.now(timezone.utc).timestamp())
mapping[session_id] = entry

try:
    with open(MAP_FILE, "w") as f:
        json.dump(mapping, f, indent=2, ensure_ascii=False)
except Exception:
    pass
PY

exit 0
