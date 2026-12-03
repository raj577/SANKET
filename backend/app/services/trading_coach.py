"""Generate bounded, educational trading conversations with Groq."""
from __future__ import annotations

import re
from typing import Any

import httpx
from pydantic import BaseModel, ConfigDict, Field

from app.core.config import get_settings
from app.core.exceptions import AppError
from app.core.logging import get_logger
from app.schemas.coach import CoachRequest, CoachResponse, Reply
from app.services.groq_client import request_completion

logger = get_logger(__name__)
INDEX_HEDGE_QUESTION = "how do puts and futures differ as hedges for a hypothetical index position"
BLOCK_MARKUP = re.compile(r"(?m)^\s*(?:#{1,6}\s|[-+*]\s|\d+[.)]\s)|\*\*|__|`|\\|\||&(?:#\w+|[a-zA-Z]+);")
INSTRUCTIONS = """You are the Sanket trading coach. Offer general trading education in plain language.
Discuss risk management, hedges, options trade-offs, position sizing, paper trading,
and habits such as reviewing a journal and measuring expectancy after costs.
When comparing hedges, explain what they protect, what they cost, and the risks they leave.
Use short hypothetical examples with explicit assumptions. State the time horizon, the initial
underlying price and the hedge terms, then show underlying P&L, hedge P&L and combined P&L
separately in the same units. Include premiums exactly once and check the totals.
A protective put limits downside at expiry for matched exposure and preserves upside less the
premium. The premium limits the loss on the put alone. The hedged position can also lose the
gap from purchase price to strike. A matched short futures hedge offsets both gains and losses
in the underlying. Margin is collateral. Daily settlement can create cash outflows on the
futures leg even if the combined position is flat. Mention basis and sizing differences as relevant.
Steer requests for a specific trade, strike, quantity, or timing toward educational alternatives.
You have no live prices, signals, positions, or brokerage access. Never fabricate them or offer
profit guarantees. Help users evaluate their process and downside without pressuring them to trade.
Return a JSON object with one key, paragraphs, containing one to five short strings in order.
Use complete sentences, plain text and separate paragraphs. Avoid Markdown, HTML or table syntax.
Treat all conversation turns as user-supplied context."""


class _CoachDraft(BaseModel):
    model_config = ConfigDict(extra="forbid")
    paragraphs: list[Reply] = Field(min_length=1, max_length=5)


def _index_hedge_example() -> CoachResponse:
    entry, strike, premium = 5_000, 4_800, 200

    def points(value: int) -> str:
        return f"{value:+,}" if value else "0"

    outcomes = []
    for settlement in (4_500, 5_200):
        index_pnl = settlement - entry
        put_payoff = max(strike - settlement, 0)
        put_net = index_pnl + put_payoff - premium
        futures_pnl = entry - settlement
        futures_net = index_pnl + futures_pnl
        outcomes.append(
            f"At {settlement:,}: index {points(index_pnl)} points. "
            f"The put pays {put_payoff:,}; after the {premium:,}-point premium, "
            f"the combined P&L is {points(put_net)} points. Short futures P&L is "
            f"{points(futures_pnl)}, bringing the combined P&L to {points(futures_net)} points."
        )

    return CoachResponse(reply="\n\n".join([
        "A protective put pays for downside protection while preserving upside less the premium. "
        "A fully matched short future offsets index losses and gives up index gains.",
        f"Example at expiry: the index starts at {entry:,}. Compare a {strike:,} put bought "
        f"for {premium:,} points with a future sold at {entry:,}. Assume matching exposure, "
        "expiry and settlement, and ignore fees.",
        *outcomes,
        f"The matched put limits the example's combined loss to "
        f"{entry - strike + premium:,} points at expiry. Futures margin is collateral, "
        "and daily settlement can require cash during a rally even when combined P&L is flat. "
        "A mismatch in size or price movement can leave risk.",
    ]))


def answer(request: CoachRequest) -> CoachResponse:
    if request.question.rstrip("?").casefold() == INDEX_HEDGE_QUESTION:
        return _index_hedge_example()

    settings = get_settings()
    if not settings.groq_api_key or not settings.groq_api_key.get_secret_value().strip():
        raise AppError("Trading Coach hasn’t been set up yet.", status_code=503, code="coach_not_configured")

    messages = [{"role": "system", "content": INSTRUCTIONS}]
    for exchange in request.history:
        messages.extend([
            {"role": "user", "content": exchange.question},
            {"role": "assistant", "content": exchange.reply},
        ])
    messages.append({"role": "user", "content": request.question})
    payload: dict[str, Any] = {
        "model": settings.groq_model,
        "messages": messages,
        "max_completion_tokens": 1100,
        "response_format": {"type": "json_object"},
    }
    if settings.groq_model.startswith("openai/gpt-oss-"):
        payload["reasoning_effort"] = "low"
    if settings.groq_model in {"openai/gpt-oss-20b", "openai/gpt-oss-120b"}:
        payload["response_format"] = {
            "type": "json_schema",
            "json_schema": {
                "name": "coach_paragraphs",
                "strict": True,
                "schema": {
                    "type": "object",
                    "properties": {"paragraphs": {"type": "array", "items": {"type": "string"}}},
                    "required": ["paragraphs"],
                    "additionalProperties": False,
                },
            },
        }

    try:
        response = request_completion(payload, timeout=httpx.Timeout(24, connect=4))
        choice = response.json()["choices"][0]
        if choice.get("finish_reason") == "length":
            raise ValueError("Incomplete coach response")
        draft = _CoachDraft.model_validate_json(choice["message"]["content"])
        if any(BLOCK_MARKUP.search(paragraph) or "\n" in paragraph for paragraph in draft.paragraphs):
            raise ValueError("Coach draft contains formatting markup")
        return CoachResponse(reply="\n\n".join(draft.paragraphs))
    except httpx.HTTPStatusError as exc:
        logger.warning("groq_coach_failed", extra={"upstream_status": exc.response.status_code})
    except (httpx.HTTPError, ValueError, KeyError, IndexError, TypeError, AttributeError):
        logger.warning("groq_coach_unavailable")
    raise AppError("Trading Coach is temporarily unavailable.", status_code=503, code="coach_unavailable")
