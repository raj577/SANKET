"""Device registrations and deduplicated push notification events."""
from __future__ import annotations

import uuid
from datetime import datetime

from sqlalchemy import Boolean, DateTime, ForeignKey, Index, Integer, String, Text, Uuid
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base, JSONType, TimestampMixin


class PushDevice(Base):
    __tablename__ = "push_devices"

    token_hash: Mapped[str] = mapped_column(String(64), primary_key=True)
    token: Mapped[str] = mapped_column(Text, nullable=False)
    user_id: Mapped[uuid.UUID] = mapped_column(
        Uuid(as_uuid=True), ForeignKey("users.id", ondelete="CASCADE"), index=True, nullable=False
    )
    token_version: Mapped[int] = mapped_column(Integer, nullable=False)
    registered_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)


class PushEvent(TimestampMixin, Base):
    __tablename__ = "push_events"
    __table_args__ = (Index("ix_push_events_pending", "attempted_at", "created_at"),)

    key: Mapped[str] = mapped_column(String(64), primary_key=True)
    title: Mapped[str] = mapped_column(String(80), nullable=False)
    body: Mapped[str] = mapped_column(String(160), nullable=False)
    data: Mapped[dict[str, str]] = mapped_column(JSONType, nullable=False)
    admin_only: Mapped[bool] = mapped_column(Boolean, nullable=False)
    attempted_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
