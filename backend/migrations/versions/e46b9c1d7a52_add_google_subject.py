"""Associate existing user accounts with a Google subject.

Revision ID: e46b9c1d7a52
Revises: d51f8e3a726b
"""
from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision = "e46b9c1d7a52"
down_revision = "d51f8e3a726b"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("users", sa.Column("google_subject", sa.String(255), nullable=True))
    op.create_index(op.f("ix_users_google_subject"), "users", ["google_subject"], unique=True)


def downgrade() -> None:
    op.drop_index(op.f("ix_users_google_subject"), table_name="users")
    op.drop_column("users", "google_subject")
