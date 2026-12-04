"""device_events.actor / device_media_assignments.assigned_by

Revision ID: 0012
Revises: 0011
Create Date: 2026-11-21

Activity module: who caused each event. `actor` is the display name of
the user behind an event (denormalized text on purpose: it must survive
user deactivation and reads without a join); device-originated events
(heartbeats, offline sweep) keep it NULL. `assigned_by` is the user who
made the vigente assignment, so the `media_changed` confirmation that a
heartbeat emits can attribute the content change to that person.
"""

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0012"
down_revision: Union[str, None] = "0011"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    with op.batch_alter_table("device_events") as batch_op:
        batch_op.add_column(sa.Column("actor", sa.String(length=100), nullable=True))

    with op.batch_alter_table("device_media_assignments") as batch_op:
        batch_op.add_column(
            sa.Column("assigned_by", sa.String(length=100), nullable=True)
        )


def downgrade() -> None:
    with op.batch_alter_table("device_media_assignments") as batch_op:
        batch_op.drop_column("assigned_by")

    with op.batch_alter_table("device_events") as batch_op:
        batch_op.drop_column("actor")
