"""Select candidate history highlights with Groq and render verified facts locally."""

from __future__ import annotations

import json
from functools import lru_cache

import httpx

from app.core.config import get_settings
from app.core.logging import get_logger
from app.market_data.pick_reference import reference_for
from app.schemas.scan import CandidateHistoryOut, CandidateStockContextOut
from app.services.stock_sector_service import lookup_sector

GROQ_CHAT_URL = "https://api.groq.com/openai/v1/chat/completions"
_MAX_HIGHLIGHTS = 3
_FACT_DESCRIPTIONS = {
    "direction_change": "The recorded scan direction changed since an earlier scan day",
    "previous_scan": "The stock appeared in the immediately preceding scan",
    "recent_scan_days": "The stock appeared on one of the two preceding scan days",
    "earlier_direction": "The latest earlier scan-day direction is recorded",
    "current_direction": "The current scan direction is recorded",
    "no_prior_appearance": "No earlier appearance is recorded in the comparison window",
}
logger = get_logger(__name__)


@lru_cache(maxsize=128)
def _select_highlights(model: str, fact_ids: tuple[str, ...]) -> tuple[str, ...]:
    key = get_settings().groq_api_key
    assert key is not None
    # Only generic event descriptions leave the app. Values and wording stay local.
    response = httpx.post(
        GROQ_CHAT_URL,
        headers={"Authorization": f"Bearer {key.get_secret_value().strip()}"},
        json={
            "model": model,
            "reasoning_effort": "low",
            "max_completion_tokens": 512,
            "messages": [
                {
                    "role": "system",
                    "content": (
                        "Select one to three concise, non-redundant scan-history facts in "
                        "order of relevance. Prioritize a direction change over a repeat "
                        "appearance, and a repeat appearance over the current direction. "
                        "Return only fact IDs from the supplied set, with no duplicates."
                    ),
                },
                {
                    "role": "user",
                    "content": json.dumps({fact_id: _FACT_DESCRIPTIONS[fact_id] for fact_id in fact_ids}),
                },
            ],
            "response_format": {
                "type": "json_schema",
                "json_schema": {
                    "name": "scan_history_highlights",
                    "strict": True,
                    "schema": {
                        "type": "object",
                        "properties": {"fact_ids": {"type": "array", "items": {
                            "type": "string", "enum": list(fact_ids),
                        }}},
                        "required": ["fact_ids"],
                        "additionalProperties": False,
                    },
                },
            },
        },
        timeout=httpx.Timeout(9, connect=3),
    )
    response.raise_for_status()
    result = json.loads(response.json()["choices"][0]["message"]["content"])
    selected = result["fact_ids"]
    if (
        not isinstance(selected, list)
        or not 1 <= len(selected) <= _MAX_HIGHLIGHTS
        or any(not isinstance(fact_id, str) or fact_id not in fact_ids for fact_id in selected)
        or len(set(selected)) != len(selected)
    ):
        raise ValueError("Unexpected stock context response")
    return tuple(selected)


def _history_facts(direction: str, history: CandidateHistoryOut) -> dict[str, str]:
    facts: dict[str, str] = {}
    earlier_direction = history.previous_direction
    if earlier_direction in ("LONG", "SHORT") and earlier_direction != direction:
        facts["direction_change"] = f"The recorded direction changed from {earlier_direction} to {direction}."
    if history.in_previous_scan:
        facts["previous_scan"] = "This symbol also appeared in the previous strategy run."
    if history.in_last_2_days:
        facts["recent_scan_days"] = "This symbol appeared on one of the two preceding strategy dates."
    if earlier_direction in ("LONG", "SHORT") and "direction_change" not in facts:
        facts["earlier_direction"] = f"The latest earlier scan-day direction was {earlier_direction}."
    if not history.in_previous_scan and not history.in_last_2_days:
        facts["no_prior_appearance"] = "No earlier appearance was recorded in the comparison window."
    facts["current_direction"] = f"The recorded direction for this scan was {direction}."
    return facts


def stock_context(
    symbol: str, direction: str, history: CandidateHistoryOut,
) -> CandidateStockContextOut:
    sector_status, classification = lookup_sector(symbol)
    facts = _history_facts(direction, history)
    fact_ids = tuple(facts)
    context = CandidateStockContextOut(
        company_name=classification.company_name if classification else None,
        sector=classification.sector if classification else None,
        sector_status=sector_status,
        sector_source=classification.source if classification else None,
        market_reference=reference_for(symbol),
        previous_seen_at=history.previous_seen_at,
        highlights=[facts[fact_id] for fact_id in fact_ids[:_MAX_HIGHLIGHTS]],
        ai_status="not_configured",
    )
    settings = get_settings()
    if not settings.groq_api_key or not settings.groq_api_key.get_secret_value().strip():
        return context
    try:
        selected = _select_highlights(settings.groq_model, fact_ids)
    except httpx.HTTPStatusError as exc:
        logger.warning("groq_stock_context_failed", extra={"upstream_status": exc.response.status_code})
        context.ai_status = "unavailable"
    except (httpx.HTTPError, ValueError, KeyError, IndexError, TypeError):
        logger.warning("groq_stock_context_unavailable")
        context.ai_status = "unavailable"
    else:
        context.highlights = [facts[fact_id] for fact_id in selected]
        context.ai_status = "ready"
    return context
