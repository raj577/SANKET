"""Send a chat completion request using the backend's Groq credentials."""
from __future__ import annotations

from typing import Any

import httpx

from app.core.config import get_settings

GROQ_CHAT_URL = "https://api.groq.com/openai/v1/chat/completions"


def request_completion(payload: dict[str, Any], *, timeout: httpx.Timeout) -> httpx.Response:
    key = get_settings().groq_api_key
    assert key is not None
    response = httpx.post(
        GROQ_CHAT_URL,
        headers={"Authorization": f"Bearer {key.get_secret_value().strip()}"},
        json=payload,
        timeout=timeout,
    )
    response.raise_for_status()
    return response
