"""
xs_project_rules.py — Claude Code session cwd → project 名称的共享推断规则。

被以下脚本 import：
  - ~/.claude/hooks/xs-session-backfill.py（一次性批量回填）
  - ~/.claude/hooks/xs-session-title.sh 里的 inline Python（每轮 Stop 自动填）

规则更新时只改这一处。
"""

from __future__ import annotations

# cwd 前缀 → project 名字（按先长后短、先具体后宽泛的顺序匹配）
PROJECT_RULES: list[tuple[str, str]] = [
    ("/Users/alex/.claude/monitor", "claude-meter"),
    ("/Users/alex/.claude/hooks", "claude-meter·hooks"),
    ("/Users/alex/.hermes", "Hermes"),
    ("/Users/alex/Projects/deltapex-frontend", "deltapex-frontend"),
    ("/Users/alex/Projects/tracoach", "TraCoach"),
    ("/Users/alex/Projects/deltaflow", "DeltaFlow"),
    ("/Users/alex/Projects/rupai", "Rupai"),
    ("/Users/alex/Projects/vibecraft", "Vibecraft"),
    ("/Users/alex/Projects/buddyai", "BuddyAI"),
    ("/Users/alex/Projects/ari", "Ari管家"),
    ("/Users/alex/Projects/pixelbuddy", "PixelBuddy"),
    ("/Users/alex/Projects/session-command-center", "SCC"),
    ("/Users/alex/Projects", "Projects"),
    ("/Users/alex/全自动自媒体/matrix-reposter", "自媒体·reposter"),
    ("/Users/alex/全自动自媒体", "自媒体"),
    ("/Users/alex/wechat_channel", "微信视频号"),
    ("/Users/alex/obsydian", "Obsidian"),
    ("/Users/alex/公司知识库", "公司知识库"),
    ("/Users/alex/.openclaw", "OpenClaw"),
    ("/Users/alex/Desktop", "Desktop"),
    ("/private/tmp", "tmp"),
]

# 这些值被视为"占位符"，backfill --overwrite-unknown 时会被重算
PLACEHOLDER_PROJECTS: set[str] = {
    "未分类",
    "alex",
    "Projects",
    "Users",
    "",
    "后台·裸终端",  # 旧版误分类名，保留以便过渡期清理
    "后台·unknown",
    "后台·cli",
    "后台·terminal",
}


def infer_project(cwd: str, entrypoint: str = "") -> str:
    """按 (cwd, entrypoint) 推断 project 名字。

    语义约定：
      - cwd = `/`            → 真·后台（SDK subprocess 没设 cwd）
      - cwd = `/Users/alex`  → 按 entrypoint 细分：
          - SDK 子进程 → `后台·SDK`
          - 手动 cli   → `主目录·杂项`（Alex 在 cmux 主目录开的日常对话）
      - 其他 cwd              → 查 PROJECT_RULES 前缀匹配
      - 都匹配不上            → 最后两级目录名（去掉 Users/alex 噪音）
    """
    if cwd in ("", "/"):
        return "后台·SDK" if entrypoint.startswith("sdk") else "后台·未知"

    if cwd in ("/Users/alex", "/Users/alex/"):
        if entrypoint.startswith("sdk"):
            return "后台·SDK"
        return "主目录·杂项"

    for prefix, name in PROJECT_RULES:
        if cwd == prefix or cwd.startswith(prefix + "/"):
            return name

    parts = [p for p in cwd.split("/") if p]
    if not parts:
        return "未分类"
    tail = parts[-2:] if len(parts) >= 2 else parts[-1:]
    tail = [t for t in tail if t not in ("Users", "alex")]
    result = "·".join(tail) if tail else parts[-1]
    return result or "未分类"
