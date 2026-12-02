"""Verify durable push routing without contacting Firebase."""
from __future__ import annotations

import uuid
from decimal import Decimal

from sqlalchemy import select

from app.core.config import get_settings
from app.market_data.price_tracker import apply_price_tick
from app.models.notification import PushDevice, PushEvent
from app.models.signal import PublishedSignal
from app.services import notification_service

from .conftest import API, COLLECTOR_HEADERS
from .test_pipeline import _create_and_upload


def test_push_flow_respects_roles_and_deduplicates_results(
    client, admin_headers, sample_csv_bytes, db_session, monkeypatch
):
    monkeypatch.setattr(get_settings(), "firebase_project_id", "test-firebase-project")
    device_path = f"{API}/notifications/device"
    assert client.put(device_path, json={"token": "unknown-device"}).status_code == 401
    assert client.put(device_path, headers=admin_headers, json={"token": "admin-old-device"}).status_code == 204
    assert client.put(
        device_path, headers=admin_headers,
        json={"token": "admin-device", "previous_token": "admin-old-device"},
    ).status_code == 204

    for name in ["reader", "signedout"]:
        account = {"email": f"{name}@sensibullplatform.com", "password": "sample-pass123"}
        assert client.post(
            f"{API}/admin/users", headers=admin_headers, json={"name": name, **account},
        ).status_code == 201
        login = client.post(f"{API}/auth/login", json=account).json()
        assert client.put(
            device_path, headers={"Authorization": f"Bearer {login['access_token']}"},
            json={"token": f"{name}-device", "previous_token": "admin-device"},
        ).status_code == 204
        if name == "signedout":
            assert client.post(
                f"{API}/auth/logout", json={"refresh_token": login["refresh_token"]},
            ).status_code == 200
        else:
            reader_headers = {"Authorization": f"Bearer {login['access_token']}"}
    assert client.post(
        f"{device_path}/remove", headers=reader_headers, json={"token": "admin-device"},
    ).status_code == 204

    scan_id = _create_and_upload(client, sample_csv_bytes)
    for _ in range(2):
        assert client.post(
            f"{API}/collector/scans/{scan_id}/complete", headers=COLLECTOR_HEADERS,
            json={"status": "COMPLETED"},
        ).status_code == 200
    assert db_session.scalars(select(PushEvent.key)).all() == [f"scan:{scan_id}"]

    candidate = client.get(
        f"{API}/admin/candidates", headers=admin_headers, params={"scan_id": scan_id, "direction": "LONG"},
    ).json()["items"][0]
    candidate_path = f"{API}/admin/candidates/{candidate['id']}"
    assert client.post(f"{candidate_path}/approve", headers=admin_headers).status_code == 200
    assert db_session.scalars(select(PushEvent.key)).all() == [f"scan:{scan_id}"]

    entry = Decimal(str(candidate["scan_ltp"]))
    result = client.post(
        f"{candidate_path}/publish", headers=admin_headers,
        json={"entry_price": str(entry), "target_price": str(entry * 2), "stop_loss": str(entry / 2)},
    )
    assert result.status_code == 200, result.text
    signal_id = result.json()["id"]
    signal = db_session.get(PublishedSignal, uuid.UUID(signal_id))
    assert apply_price_tick(db_session, signal, entry * 2)["event"] == "TARGET_HIT"
    assert apply_price_tick(db_session, signal, entry * 3)["event"] is None
    assert client.post(
        f"{API}/admin/signals/{signal_id}/close", headers=admin_headers,
        json={"outcome": "TARGET_HIT"},
    ).status_code == 200

    deliveries = {}

    def capture(message, project):
        assert project == "test-firebase-project"
        deliveries[message.data["event"]] = (message.data, set(message.tokens), message.body)

    monkeypatch.setattr(notification_service, "_send", capture)
    notification_service._deliver_pending("test-firebase-project")
    assert set(deliveries) == {"scan_completed", "signal_published", "target_hit"}
    assert deliveries["scan_completed"][0]["scan_id"] == scan_id
    assert deliveries["scan_completed"][1] == {"admin-device"}
    for event in ["signal_published", "target_hit"]:
        data, receivers, body = deliveries[event]
        assert data["signal_id"] == signal_id
        assert receivers == {"admin-device", "reader-device"}
        assert candidate["symbol"] in body
    assert notification_service._claim_next() is None
    assert len(db_session.scalars(select(PushEvent.key)).all()) == 3

    assert client.post(
        f"{device_path}/remove", headers=reader_headers, json={"token": "reader-device"},
    ).status_code == 204
    assert set(db_session.scalars(select(PushDevice.token))) == {"admin-device", "signedout-device"}
