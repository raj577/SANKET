"""Store notification events and deliver them outside the business transaction."""
from __future__ import annotations

import asyncio
import uuid
from dataclasses import dataclass
from datetime import datetime
from functools import lru_cache

from sqlalchemy import delete, select, update
from sqlalchemy.dialects.postgresql import insert as postgres_insert
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.logging import get_logger
from app.core.security import token_digest
from app.core.timeutils import utcnow
from app.db.session import get_sessionmaker
from app.models.enums import Role, ScanStatus, ScanType
from app.models.notification import PushDevice, PushEvent
from app.models.scan import ScanRun
from app.models.user import User

logger = get_logger(__name__)


def _insert(db: Session, model):
    if db.get_bind().dialect.name == "sqlite":
        return sqlite_insert(model)
    return postgres_insert(model)


def register_device(db: Session, user: User, token: str, previous_token: str | None) -> None:
    statement = _insert(db, PushDevice).values(
        token_hash=token_digest(token),
        token=token,
        user_id=user.id,
        token_version=user.token_version,
        registered_at=utcnow(),
    )
    db.execute(statement.on_conflict_do_update(
        index_elements=[PushDevice.token_hash],
        set_={
            "token": statement.excluded.token,
            "user_id": statement.excluded.user_id,
            "token_version": statement.excluded.token_version,
            "registered_at": statement.excluded.registered_at,
        },
    ))
    if previous_token and previous_token != token:
        remove_device(db, user.id, previous_token)


def remove_device(db: Session, user_id: uuid.UUID, token: str) -> None:
    db.execute(delete(PushDevice).where(
        PushDevice.token_hash == token_digest(token),
        PushDevice.user_id == user_id,
    ))


def _queue(
    db: Session, *, key: str, title: str, body: str, data: dict[str, str], admin_only: bool = False
) -> None:
    if not get_settings().firebase_project_id:
        return
    # Flush existing business changes before opening the savepoint so a
    # notification schema failure cannot be confused with a business failure.
    db.flush()
    try:
        with db.begin_nested():
            db.execute(_insert(db, PushEvent).values(
                key=key, title=title, body=body, data=data, admin_only=admin_only, created_at=utcnow(),
            ).on_conflict_do_nothing(index_elements=[PushEvent.key]))
    except Exception as error:  # noqa: BLE001 - notification failure must not block the action
        logger.warning("push_event_queue_failed", extra={"type": type(error).__name__, "key": key})


def queue_scan_result(db: Session, scan: ScanRun) -> None:
    failed = scan.status == ScanStatus.FAILED.value
    pattern = scan.scan_type == ScanType.AVWAP_PATTERN.value
    scan_name = "AVWAP pattern scan" if pattern else "OI scan"
    body = f"{scan_name} could not finish. Open the scan for details."
    if not failed:
        count = f"{scan.successful_symbols} processed"
        if scan.failed_symbols:
            count += f", {scan.failed_symbols} failed"
        body = f"{scan_name}: {count}."
    _queue(
        db, key=f"scan:{scan.id}",
        title="Scan failed" if failed else "Scan finished",
        body=body,
        data={
            "event": "scan_failed" if failed else "scan_completed",
            "scan_id": str(scan.id),
            "status": scan.status,
        },
        admin_only=True,
    )


def queue_published_signal(db: Session, signal_id: uuid.UUID, symbol: str) -> None:
    _queue(
        db, key=f"published:{signal_id}", title="New stock pick",
        body=f"{symbol} is now available in the user panel.",
        data={"event": "signal_published", "signal_id": str(signal_id), "symbol": symbol},
    )


def queue_target_hit(db: Session, signal_id: uuid.UUID, symbol: str) -> None:
    _queue(
        db, key=f"target:{signal_id}", title="Target hit",
        body=f"{symbol} reached its target.",
        data={"event": "target_hit", "signal_id": str(signal_id), "symbol": symbol},
    )


@dataclass(frozen=True)
class _Delivery:
    title: str
    body: str
    data: dict[str, str]
    attempted_at: datetime
    tokens: list[str]


def _claim_next() -> _Delivery | None:
    # Mark the oldest event atomically. Multiple workers can run without
    # delivering the same event twice, even after a process restart.
    next_key = (
        select(PushEvent.key)
        .where(PushEvent.attempted_at.is_(None))
        .order_by(PushEvent.created_at, PushEvent.key)
        .limit(1)
        .scalar_subquery()
    )
    attempted_at = utcnow()
    with get_sessionmaker()() as db:
        event = db.scalars(
            update(PushEvent)
            .where(PushEvent.key == next_key, PushEvent.attempted_at.is_(None))
            .values(attempted_at=attempted_at)
            .returning(PushEvent)
        ).one_or_none()
        if event is None:
            return None
        devices = select(PushDevice.token).join(User, User.id == PushDevice.user_id).where(
            User.is_active.is_(True), PushDevice.token_version == User.token_version,
        )
        if event.admin_only:
            devices = devices.where(User.role == Role.ADMIN.value)
        tokens = list(db.scalars(devices))
        delivery = _Delivery(event.title, event.body, event.data, attempted_at, tokens)
        db.commit()
        return delivery


@lru_cache(maxsize=1)
def _firebase_app(project_id: str):
    import firebase_admin
    from firebase_admin import credentials

    path = get_settings().firebase_credentials_file
    credential = credentials.Certificate(path) if path else None

    return firebase_admin.initialize_app(
        credential=credential,
        options={"projectId": project_id, "httpTimeout": 10}, name="sanket-push",
    )


def _send(delivery: _Delivery, project_id: str) -> None:
    from firebase_admin import messaging

    app = _firebase_app(project_id)
    for start in range(0, len(delivery.tokens), 100):
        batch = delivery.tokens[start : start + 100]
        response = messaging.send_each_for_multicast(
            messaging.MulticastMessage(
                tokens=batch,
                notification=messaging.Notification(title=delivery.title, body=delivery.body),
                data=delivery.data,
                android=messaging.AndroidConfig(priority="high"),
            ),
            app=app,
        )
        invalid = [
            token_digest(token)
            for token, result in zip(batch, response.responses, strict=True)
            if isinstance(result.exception, messaging.UnregisteredError)
        ]
        if invalid:
            with get_sessionmaker()() as db:
                db.execute(delete(PushDevice).where(
                    PushDevice.token_hash.in_(invalid),
                    PushDevice.registered_at <= delivery.attempted_at,
                ))
                db.commit()
        other_failures = response.failure_count - len(invalid)
        if other_failures:
            logger.warning("push_delivery_failed", extra={
                "event": delivery.data["event"], "failed": other_failures,
            })


def _deliver_pending(project_id: str) -> None:
    for _ in range(8):
        delivery = _claim_next()
        if delivery is None:
            return
        if delivery.tokens:
            try:
                _send(delivery, project_id)
            except Exception as error:  # noqa: BLE001 - never log registration tokens
                logger.warning("push_delivery_failed", extra={
                    "event": delivery.data["event"], "type": type(error).__name__,
                })


async def run_worker(ready: asyncio.Event, project_id: str) -> None:
    await ready.wait()
    while True:
        try:
            await asyncio.to_thread(_deliver_pending, project_id)
        except Exception as error:  # noqa: BLE001 - a temporary database failure is recoverable
            logger.warning("push_worker_failed", extra={"type": type(error).__name__})
        await asyncio.sleep(3)


def notify_scan_failed(scan_id: uuid.UUID, message: str | None) -> None:
    logger.warning("scan_failed", extra={"scan_id": str(scan_id), "error": message})


def notify_signal_published(signal_id: uuid.UUID, symbol: str) -> None:
    logger.info("signal_published", extra={"signal_id": str(signal_id), "symbol": symbol})


def notify_signal_event(signal_id: uuid.UUID, event: str, symbol: str) -> None:
    logger.info("signal_event", extra={"signal_id": str(signal_id), "event": event, "symbol": symbol})
