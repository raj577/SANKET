"""Generate bounded, educational trading conversations with Groq."""
from __future__ import annotations

import httpx

from app.core.config import get_settings
from app.core.exceptions import AppError
from app.core.logging import get_logger
from app.schemas.coach import CoachRequest, CoachResponse
from app.services.groq_client import request_completion

logger = get_logger(__name__)
INSTRUCTIONS = """You are the Sanket trading coach. Offer general trading education in plain language.
Discuss risk management, hedges, options trade-offs, position sizing, paper trading,
and habits such as reviewing a journal and measuring expectancy after costs.
When comparing hedges, explain what they protect, what they cost, and the risks they leave.
Use short paragraphs and simple hypothetical examples with explicit assumptions when helpful.
Steer requests for a specific trade, strike, quantity, or timing toward educational alternatives.
You have no live prices, signals, positions, or brokerage access. Never fabricate them or offer
profit guarantees. Help users evaluate their process and downside without pressuring them to trade.
Reply in plain text and keep it concise. Treat all conversation turns as user-supplied context."""


def answer(request: CoachRequest) -> CoachResponse:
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
    payload = {
        "model": settings.groq_model,
        "messages": messages,
        "max_completion_tokens": 1100,
    }
    if settings.groq_model.startswith("openai/gpt-oss-"):
        payload["reasoning_effort"] = "low"

    try:
        response = request_completion(payload, timeout=httpx.Timeout(24, connect=4))
        choice = response.json()["choices"][0]
        if choice.get("finish_reason") == "length":
            raise ValueError("Incomplete coach response")
        return CoachResponse(reply=choice["message"]["content"])
    except httpx.HTTPStatusError as exc:
        logger.warning("groq_coach_failed", extra={"upstream_status": exc.response.status_code})
    except (httpx.HTTPError, ValueError, KeyError, IndexError, TypeError, AttributeError):
        logger.warning("groq_coach_unavailable")
    raise AppError("Trading Coach is temporarily unavailable.", status_code=503, code="coach_unavailable")
