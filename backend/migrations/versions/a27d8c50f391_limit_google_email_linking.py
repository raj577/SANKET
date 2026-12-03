"""Distinguish provisioned accounts from self-registered accounts.

Revision ID: a27d8c50f391
Revises: e46b9c1d7a52
"""
from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision = "a27d8c50f391"
down_revision = "e46b9c1d7a52"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "users",
        sa.Column("allow_google_email_link", sa.Boolean(), nullable=False, server_default=sa.true()),
    )


def downgrade() -> None:
    op.drop_column("users", "allow_google_email_link")
