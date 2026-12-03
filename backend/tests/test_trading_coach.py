"""Trading Coach protects provider access and forwards bounded conversations."""
from __future__ import annotations

import httpx
import pytest
from pydantic import SecretStr

from app.core.config import get_settings
from app.services import groq_client

from .conftest import API

CHAT = f"{API}/coach/chat"


def _user_headers(client):
    signup = client.post(f"{API}/auth/user/signup", json={
        "name": "Coach Reader", "email": "coach-reader@example.org", "password": "readerpass123",
    })
    assert signup.status_code == 201
    return {"Authorization": f"Bearer {signup.json()['access_token']}"}


def test_coach_requires_authentication_and_valid_payload(client, monkeypatch):
    def unexpected_provider_call(*args, **kwargs):
        raise AssertionError("Provider called for a rejected request")

    monkeypatch.setattr(groq_client.httpx, "post", unexpected_provider_call)
    headers = _user_headers(client)
    assert client.post(CHAT, json={"question": "Explain collars"}).status_code == 401
    assert client.post(CHAT, headers=headers, json={"question": " "}).status_code == 422
    assert client.post(CHAT, headers=headers, json={"question": "x" * 1001}).status_code == 422
    assert client.post(CHAT, headers=headers, json={
        "question": "Explain collars", "history": [{"question": "q", "reply": "a"}] * 5,
    }).status_code == 422


@pytest.mark.parametrize("role", ["user", "admin"])
def test_coach_returns_the_reply_and_forwards_only_chat_context(client, admin_headers, monkeypatch, role):
    monkeypatch.setattr(get_settings(), "groq_api_key", SecretStr("test-coach-key"))
    captured = {}

    def completion(url, *, headers, json, timeout):
        assert url == groq_client.GROQ_CHAT_URL
        assert headers == {"Authorization": "Bearer test-coach-key"}
        captured.update(json)
        return httpx.Response(
            200,
            json={"choices": [{"message": {"content": "  Compare the net premium and downside. "}}]},
            request=httpx.Request("POST", url),
        )

    monkeypatch.setattr(groq_client.httpx, "post", completion)
    headers = admin_headers if role == "admin" else _user_headers(client)
    response = client.post(CHAT, headers=headers, json={
        "question": "How do costs compare?",
        "history": [{"question": "Explain a collar.", "reply": "A collar can cap upside."}],
    })
    assert response.status_code == 200
    assert response.json() == {"reply": "Compare the net premium and downside."}
    system, *turns = captured["messages"]
    assert system["role"] == "system"
    assert "profit guarantees" in system["content"]
    assert turns == [
        {"role": "user", "content": "Explain a collar."},
        {"role": "assistant", "content": "A collar can cap upside."},
        {"role": "user", "content": "How do costs compare?"},
    ]
    assert "coach-reader@example.org" not in str(captured)


def test_coach_reports_missing_key_and_keeps_provider_errors_private(client, monkeypatch):
    settings = get_settings()
    monkeypatch.setattr(settings, "groq_api_key", None)
    headers = _user_headers(client)
    question = {"question": "Explain a collar."}
    unavailable = client.post(CHAT, headers=headers, json=question)
    assert unavailable.status_code == 503
    assert unavailable.json()["code"] == "coach_not_configured"

    monkeypatch.setattr(settings, "groq_api_key", SecretStr("test-coach-key"))

    def failure(url, **kwargs):
        return httpx.Response(
            429, json={"error": "private provider message"}, request=httpx.Request("POST", url)
        )

    monkeypatch.setattr(groq_client.httpx, "post", failure)
    unavailable = client.post(CHAT, headers=headers, json=question)
    assert unavailable.status_code == 503
    assert unavailable.json()["code"] == "coach_unavailable"
    assert "private provider message" not in unavailable.text
