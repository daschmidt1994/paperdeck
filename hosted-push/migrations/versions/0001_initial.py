"""Initial schema."""

import sqlalchemy as sa
from alembic import op

revision = "0001"
down_revision = None
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "challenges",
        sa.Column("nonce_hash", sa.String(64), primary_key=True),
        sa.Column("expires_at", sa.DateTime(), nullable=False),
    )
    op.create_index("ix_challenges_expires_at", "challenges", ["expires_at"])
    op.create_table(
        "installations",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("secret_hash", sa.String(64), nullable=False),
        sa.Column("fcm_token_enc", sa.LargeBinary(), nullable=False),
        sa.Column("platform", sa.String(16), nullable=False),
        sa.Column("locale", sa.String(35), nullable=False),
        sa.Column("created_at", sa.DateTime(), nullable=False),
        sa.Column("last_seen_at", sa.DateTime(), nullable=False),
        sa.Column("gone_at", sa.DateTime(), nullable=True),
    )
    op.create_index("ix_installations_last_seen_at", "installations", ["last_seen_at"])
    op.create_index("ix_installations_gone_at", "installations", ["gone_at"])
    op.create_table(
        "instances",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("webhook_secret_hash", sa.String(64), nullable=False),
        sa.Column("salt", sa.LargeBinary(), nullable=False),
        sa.Column("created_at", sa.DateTime(), nullable=False),
        sa.Column("last_hook_at", sa.DateTime(), nullable=True),
        sa.Column("blocked", sa.Boolean(), nullable=False),
        sa.Column("orphaned_at", sa.DateTime(), nullable=True),
    )
    op.create_table(
        "memberships",
        sa.Column(
            "installation_id",
            sa.String(36),
            sa.ForeignKey("installations.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column(
            "instance_id", sa.String(36), sa.ForeignKey("instances.id", ondelete="CASCADE"), primary_key=True
        ),
        sa.Column("user_hash", sa.String(64), nullable=True),
        sa.Column("enabled", sa.Boolean(), nullable=False),
        sa.Column("quiet_start", sa.String(5), nullable=True),
        sa.Column("quiet_end", sa.String(5), nullable=True),
        sa.Column("quiet_tz", sa.String(64), nullable=True),
        sa.Column("created_at", sa.DateTime(), nullable=False),
    )
    op.create_index("ix_memberships_instance_id", "memberships", ["instance_id"])
    op.create_table(
        "reminders",
        sa.Column(
            "installation_id",
            sa.String(36),
            sa.ForeignKey("installations.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column(
            "instance_id", sa.String(36), sa.ForeignKey("instances.id", ondelete="CASCADE"), primary_key=True
        ),
        sa.Column("key", sa.String(120), primary_key=True),
        sa.Column("doc_id", sa.Integer(), nullable=True),
        sa.Column("fire_at", sa.DateTime(), nullable=False),
        sa.Column("due_at", sa.DateTime(), nullable=False),
        sa.Column("attempts", sa.Integer(), nullable=False),
        sa.Column("fired_at", sa.DateTime(), nullable=True),
    )
    op.create_index("ix_reminders_instance_id", "reminders", ["instance_id"])
    op.create_index("ix_reminders_due", "reminders", ["fired_at", "due_at"])
    op.create_table(
        "events",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "instance_id", sa.String(36), sa.ForeignKey("instances.id", ondelete="CASCADE"), nullable=False
        ),
        sa.Column("type", sa.String(32), nullable=False),
        sa.Column("doc_id", sa.Integer(), nullable=False),
        sa.Column("created_at", sa.DateTime(), nullable=False),
    )
    op.create_index("ix_events_created_at", "events", ["created_at"])
    op.create_index("ix_events_dedup", "events", ["instance_id", "type", "doc_id"])


def downgrade() -> None:
    for table in ("events", "reminders", "memberships", "instances", "installations", "challenges"):
        op.drop_table(table)
