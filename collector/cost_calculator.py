"""
Cost Calculator — 模型单价表 + 自动计算 cost_usd / shadow_cost_usd。

定价来源：
  Claude: https://platform.claude.com/docs/en/docs/build-with-claude/prompt-caching
  OpenAI: https://developers.openai.com/api/docs/pricing
"""

# Price per million tokens (USD)
# Claude: cache_write_5m = 1.25x input, cache_write_1h = 2x input, cache_read = 0.1x input
# OpenAI: cached_input = 0.1x input
MODEL_PRICES = {
    # Claude models (Anthropic) — real cost
    "claude_opus": {
        "input": 5.0,
        "cache_write_5m": 6.25,
        "cache_write_1h": 10.0,
        "cache_read": 0.50,
        "output": 25.0,
    },
    "claude_sonnet": {
        "input": 3.0,
        "cache_write_5m": 3.75,
        "cache_write_1h": 6.0,
        "cache_read": 0.30,
        "output": 15.0,
    },
    "claude_haiku": {
        "input": 1.0,
        "cache_write_5m": 1.25,
        "cache_write_1h": 2.0,
        "cache_read": 0.10,
        "output": 5.0,
    },
    # Codex/OpenAI (Pro subscription — real cost $0, shadow cost at API price)
    "codex_5_4": {
        "input": 0.0, "cache_write_5m": 0.0, "cache_write_1h": 0.0, "cache_read": 0.0, "output": 0.0,
    },
    "codex_mini": {
        "input": 0.0, "cache_write_5m": 0.0, "cache_write_1h": 0.0, "cache_read": 0.0, "output": 0.0,
    },
    "codex_pro": {
        "input": 0.0, "cache_write_5m": 0.0, "cache_write_1h": 0.0, "cache_read": 0.0, "output": 0.0,
    },
    "codex_nano": {
        "input": 0.0, "cache_write_5m": 0.0, "cache_write_1h": 0.0, "cache_read": 0.0, "output": 0.0,
    },
    # Gemini (Ultra subscription — counted as $0 but track usage)
    "gemini_pro": {
        "input": 0.0, "cache_write_5m": 0.0, "cache_write_1h": 0.0, "cache_read": 0.0, "output": 0.0,
    },
    # OpenClaw internal
    "openclaw": {
        "input": 0.0, "cache_write_5m": 0.0, "cache_write_1h": 0.0, "cache_read": 0.0, "output": 0.0,
    },
}

# Shadow prices — "what it would cost at API rates" for subscription models
# Used for cross-model cost comparison only, not real billing
SHADOW_PRICES = {
    "codex_5_4": {"input": 2.50, "cached_input": 0.25, "output": 15.0},
    "codex_mini": {"input": 0.75, "cached_input": 0.075, "output": 4.50},
    "codex_pro": {"input": 30.0, "cached_input": 0.0, "output": 180.0},
    "codex_nano": {"input": 0.20, "cached_input": 0.02, "output": 1.25},
}

# Channel name normalization
CHANNEL_ALIASES = {
    # Claude
    "claude-opus-4-6": "claude_opus",
    "claude-opus-4-5": "claude_opus",
    "claude-sonnet-4-6": "claude_sonnet",
    "claude-sonnet-4-5": "claude_sonnet",
    "claude-haiku-4-5": "claude_haiku",
    # Codex / OpenAI — match versioned model strings from logs
    "gpt-5.4": "codex_5_4",
    "gpt-5.4-mini": "codex_mini",
    "gpt-5.4-pro": "codex_pro",
    "gpt-5.4-nano": "codex_nano",
    "gpt-4.1-mini": "codex_mini",
    # Gemini
    "gemini-2.5-pro": "gemini_pro",
    "gemini-2.5-flash": "gemini_pro",
}


def normalize_channel(raw: str) -> str:
    """Normalize model/channel name to canonical form.

    Handles versioned model names like 'gpt-5.4-mini-2026-03-17'
    by stripping date suffixes before lookup.
    """
    if raw in MODEL_PRICES:
        return raw
    if raw in CHANNEL_ALIASES:
        return CHANNEL_ALIASES[raw]

    # Strip date suffix: 'gpt-5.4-mini-2026-03-17' → 'gpt-5.4-mini'
    import re
    stripped = re.sub(r"-\d{4}-\d{2}-\d{2}$", "", raw)
    if stripped in CHANNEL_ALIASES:
        return CHANNEL_ALIASES[stripped]

    return raw


def calculate_cost(
    channel: str,
    input_tokens: int = 0,
    output_tokens: int = 0,
    cache_creation_tokens: int = 0,
    cache_read_tokens: int = 0,
) -> float:
    """Calculate real cost in USD."""
    ch = normalize_channel(channel)
    prices = MODEL_PRICES.get(ch)
    if not prices:
        return 0.0

    cost = (
        input_tokens * prices["input"] / 1_000_000
        + cache_creation_tokens * prices["cache_write_5m"] / 1_000_000
        + cache_read_tokens * prices["cache_read"] / 1_000_000
        + output_tokens * prices["output"] / 1_000_000
    )
    return round(cost, 6)


def calculate_shadow_cost(
    channel: str,
    input_tokens: int = 0,
    output_tokens: int = 0,
    cache_read_tokens: int = 0,
) -> float:
    """Calculate shadow cost — API-equivalent price for subscription models.

    For Claude models, shadow cost = real cost (already paying API rates).
    For Codex/Gemini models, returns what it would cost at API prices.
    """
    ch = normalize_channel(channel)

    shadow = SHADOW_PRICES.get(ch)
    if shadow:
        # Codex: non-cached input + cached input + output
        non_cached_input = max(0, input_tokens - cache_read_tokens)
        cost = (
            non_cached_input * shadow["input"] / 1_000_000
            + cache_read_tokens * shadow["cached_input"] / 1_000_000
            + output_tokens * shadow["output"] / 1_000_000
        )
        return round(cost, 6)

    # For Claude models, shadow cost = real cost
    return calculate_cost(ch, input_tokens, output_tokens, 0, cache_read_tokens)
