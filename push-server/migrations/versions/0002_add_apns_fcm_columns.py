"""add apns and fcm columns to devices

Revision ID: 0002
Revises: 0001
Create Date: 2026-12-20 08:00:00.000000
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0002"
down_revision: str | None = "0001"
branch_labels: Sequence[str] | None = None
depends_on: Sequence[str] | None = None


def upgrade() -> None:
    with op.batch_alter_table("devices", schema=None) as batch_op:
        batch_op.add_column(sa.Column("apns_token_enc", sa.Text(), nullable=True))
        batch_op.add_column(sa.Column("apns_environment", sa.String(length=20), nullable=True))
        batch_op.add_column(sa.Column("fcm_token_enc", sa.Text(), nullable=True))


def downgrade() -> None:
    with op.batch_alter_table("devices", schema=None) as batch_op:
        batch_op.drop_column("fcm_token_enc")
        batch_op.drop_column("apns_environment")
        batch_op.drop_column("apns_token_enc")
