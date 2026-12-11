"""Phase D2.7 authoritative 21-table schema migration for PostgreSQL and SQLite."""

from __future__ import annotations

from alembic import op
from telemetry.db_compat import POSTGRES_SCHEMA_SQL

revision = "0001_phase_d2_7_initial"
down_revision = None
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    if bind.dialect.name == "postgresql":
        for stmt in POSTGRES_SCHEMA_SQL.strip().split(";"):
            if stmt.strip():
                op.execute(stmt)
    else:
        from web import server

        with server.db():
            pass


def downgrade() -> None:
    # Destructive downgrade intentionally withheld to preserve telemetry & audit logs.
    pass
