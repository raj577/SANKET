"""Stock context permissions, classification, and the Groq data boundary."""

from __future__ import annotations

import json
import uuid

import httpx
import pytest
from pydantic import SecretStr

from app.core.config import get_settings
from app.services import candidate_context_service, stock_sector_service

from .conftest import API
from .test_candidate_history import _seed


@pytest.fixture()
def classifications(monkeypatch, tmp_path, client):
    csv_file = tmp_path / "constituents.csv"
    csv_file.write_text(
        "Company Name,Industry,Symbol,Series\nAlpha Ltd,Information Technology,ALPHA,EQ\n",
        encoding="utf-8-sig",
    )
    settings = get_settings()
    monkeypatch.setattr(settings, "stock_sector_csv_path", str(csv_file))
    monkeypatch.setattr(settings, "groq_api_key", None)
    monkeypatch.setattr(stock_sector_service, "_constituents", None)
    monkeypatch.setattr(stock_sector_service, "_refresh_at", 0.0)
    candidate_context_service._select_highlights.cache_clear()
    yield settings
    candidate_context_service._select_highlights.cache_clear()


def test_stock_context_sends_only_event_labels_and_renders_selected_facts(
    client, admin_headers, db_session, classifications, monkeypatch,
):
    seed = _seed(db_session)
    candidate = seed["alpha"]
    candidate.reason = "PRIVATE SHORTLIST REASON"
    db_session.commit()
    monkeypatch.setattr(classifications, "groq_api_key", SecretStr("sample-test-key"))
    calls = []

    def mock_completion(url, *, headers, json, timeout):
        assert url == "https://api.groq.com/openai/v1/chat/completions"
        assert headers == {"Authorization": "Bearer sample-test-key"}
        calls.append(json)
        return httpx.Response(
            200,
            request=httpx.Request("POST", url),
            json={"choices": [{"message": {"content": '{"fact_ids":["direction_change","previous_scan"]}'}}]},
        )

    monkeypatch.setattr(candidate_context_service.httpx, "post", mock_completion)
    endpoint = f"{API}/admin/candidates/{candidate.id}/context"
    response = client.post(endpoint, headers=admin_headers)
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["sector"] == "Information Technology"
    assert body["sector_status"] == "classified"
    assert body["sector_source"] == "configured_csv"
    assert body["company_name"] == "Alpha Ltd"
    assert body["ai_status"] == "ready"
    assert body["highlights"] == [
        "The recorded direction changed from SHORT to LONG.",
        "This symbol also appeared in the previous strategy run.",
    ]
    assert body["previous_seen_at"]
    assert "PRIVATE SHORTLIST REASON" not in response.text
    for route in (f"{API}/admin/candidates/{candidate.id}", f"{API}/admin/candidates"):
        visible = client.get(route, headers=admin_headers)
        assert visible.status_code == 200
        data = visible.json()
        rows = data.get("items", [data])
        assert all({"reason", "grade", "score", "confirmation_count"}.isdisjoint(row) for row in rows)
        assert "PRIVATE SHORTLIST REASON" not in visible.text
    assert set(json.loads(calls[0]["messages"][1]["content"])) == {
        "direction_change", "previous_scan", "recent_scan_days", "current_direction",
    }
    outbound = json.dumps(calls)
    for private_value in (candidate.reason, candidate.symbol, str(candidate.id), "confirmation_count"):
        assert private_value not in outbound

    assert client.post(endpoint, headers=admin_headers).json() == body
    assert len(calls) == 1


def test_missing_groq_key_preserves_classification_and_history(
    client, admin_headers, db_session, classifications, monkeypatch,
):
    def unexpected_call(*args, **kwargs):
        pytest.fail("Groq was called without a key")

    monkeypatch.setattr(candidate_context_service.httpx, "post", unexpected_call)
    seed = _seed(db_session)
    response = client.post(f"{API}/admin/candidates/{seed['alpha'].id}/context", headers=admin_headers)
    assert response.status_code == 200, response.text
    assert response.json()["ai_status"] == "not_configured"
    assert response.json()["sector_status"] == "classified"
    assert response.json()["highlights"]


def test_unsupported_ai_fact_and_missing_sector_have_safe_fallbacks(
    client, admin_headers, db_session, classifications, monkeypatch,
):
    monkeypatch.setattr(classifications, "groq_api_key", SecretStr("sample-test-key"))

    def invalid_completion(url, **kwargs):
        return httpx.Response(
            200,
            request=httpx.Request("POST", url),
            json={"choices": [{"message": {"content": '{"fact_ids":["direction_change"]}'}}]},
        )

    monkeypatch.setattr(candidate_context_service.httpx, "post", invalid_completion)
    seed = _seed(db_session)
    response = client.post(f"{API}/admin/candidates/{seed['delta'].id}/context", headers=admin_headers)
    assert response.status_code == 200, response.text
    assert response.json()["ai_status"] == "unavailable"
    assert response.json()["sector_status"] == "unlisted"
    assert response.json()["sector"] is None
    assert all("changed" not in highlight for highlight in response.json()["highlights"])
    assert stock_sector_service.lookup_sector("NSE:NIFTY50-INDEX") == ("index", None)


def test_common_sectors_resolve_from_snapshot_without_network(classifications, monkeypatch):
    monkeypatch.setattr(classifications, "stock_sector_csv_path", None)

    def unexpected_get(*args, **kwargs):
        pytest.fail("A bundled symbol should resolve without a request to the classification feed")

    monkeypatch.setattr(stock_sector_service.httpx, "get", unexpected_get)
    for symbol, expected in [
        ("NSE:WIPRO-EQ", "Information Technology"),
        ("HDFCBANK", "Financial Services"),
        ("M&M", "Automobile and Auto Components"),
    ]:
        status, item = stock_sector_service.lookup_sector(symbol)
        assert status == "classified"
        assert item is not None and item.sector == expected and item.source == "nifty_snapshot"


def test_stock_context_uses_snapshot_if_configured_file_cannot_be_read(
    client, admin_headers, db_session, classifications, monkeypatch, tmp_path,
):
    monkeypatch.setattr(classifications, "stock_sector_csv_path", str(tmp_path / "missing.csv"))
    candidate = _seed(db_session)["alpha"]
    candidate.symbol = "WIPRO"
    db_session.commit()

    response = client.post(f"{API}/admin/candidates/{candidate.id}/context", headers=admin_headers)
    assert response.status_code == 200, response.text
    assert response.json()["sector"] == "Information Technology"
    assert response.json()["sector_source"] == "nifty_snapshot"


def test_unknown_symbol_is_unlisted_if_the_feed_is_down(classifications, monkeypatch):
    monkeypatch.setattr(classifications, "stock_sector_csv_path", None)

    def feed_timeout(*args, **kwargs):
        raise httpx.ConnectTimeout("Test timeout")

    monkeypatch.setattr(stock_sector_service.httpx, "get", feed_timeout)
    assert stock_sector_service.lookup_sector("UNLISTED-TEST-SYMBOL") == ("unlisted", None)


def test_unknown_candidate_and_non_admin_are_rejected(client, admin_headers):
    endpoint = f"{API}/admin/candidates/{uuid.uuid4()}/context"
    assert client.post(endpoint).status_code == 401
    create = client.post(
        f"{API}/admin/users",
        headers=admin_headers,
        json={"name": "Test User", "email": "user@sensibullplatform.com", "role": "USER", "password": "pass-123456"},
    )
    assert create.status_code in (200, 201), create.text
    login = client.post(
        f"{API}/auth/login", json={"email": "user@sensibullplatform.com", "password": "pass-123456"},
    )
    assert login.status_code == 200, login.text
    user_headers = {"Authorization": f"Bearer {login.json()['access_token']}"}
    assert client.post(endpoint, headers=user_headers).status_code == 403
    assert client.post(endpoint, headers=admin_headers).status_code == 404
