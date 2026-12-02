"""Store experimental OI watchlists by scan.

Revision ID: f28c3d91a640
Revises: b7d3e9c14a20
"""
from __future__ import annotations

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import JSONB

revision = "f28c3d91a640"
down_revision = "b7d3e9c14a20"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "experimental_watchlists",
        sa.Column("scan_id", sa.Uuid(), nullable=False),
        sa.Column("items", sa.JSON().with_variant(JSONB(), "postgresql"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.ForeignKeyConstraint(
            ["scan_id"],
            ["scan_runs.id"],
            name=op.f("fk_experimental_watchlists_scan_id_scan_runs"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("scan_id", name=op.f("pk_experimental_watchlists")),
    )


def downgrade() -> None:
    op.drop_table("experimental_watchlists")
