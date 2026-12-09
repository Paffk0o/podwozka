"""at most one active account per phone number

Revision ID: 0010
Revises: 0009
Create Date: 2026-12-09 12:00:00.000000
"""

from collections.abc import Sequence

from alembic import op

revision: str = "0010"
down_revision: str | None = "0009"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    # Keep the phone on the oldest active row (created_at, then id); clear it on the rest.
    op.execute(
        """
        UPDATE users SET phone = NULL, phone_verified = false
        WHERE id IN (
            SELECT id FROM (
                SELECT id, row_number() OVER (
                    PARTITION BY phone ORDER BY created_at, id
                ) AS rn
                FROM users
                WHERE deleted_at IS NULL AND phone IS NOT NULL
            ) ranked
            WHERE rn > 1
        )
        """
    )
    op.create_index(
        "uq_users_phone_active",
        "users",
        ["phone"],
        unique=True,
        postgresql_where="deleted_at IS NULL AND phone IS NOT NULL",
    )


def downgrade() -> None:
    # The duplicate cleanup in upgrade() is not reversible: cleared phones stay cleared.
    op.drop_index(
        "uq_users_phone_active",
        table_name="users",
        postgresql_where="deleted_at IS NULL AND phone IS NOT NULL",
    )
