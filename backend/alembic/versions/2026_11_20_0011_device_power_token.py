"""devices.power_token / power_pair_name (Samsung TV pairing)

Revision ID: 0011
Revises: 0010
Create Date: 2026-11-20

Samsung TVs grant a pairing token per (TV, requester name); the
backend stores both so a name change (docker, new context) is
detectable: the dialog is only requested again when the server stops
answering with the stored pair.
"""

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0011"
down_revision: Union[str, None] = "0010"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    with op.batch_alter_table("devices") as batch_op:
        batch_op.add_column(
            sa.Column("power_token", sa.String(length=64), nullable=True)
        )
        batch_op.add_column(
            sa.Column("power_pair_name", sa.String(length=100), nullable=True)
        )


def downgrade() -> None:
    with op.batch_alter_table("devices") as batch_op:
        batch_op.drop_column("power_pair_name")
        batch_op.drop_column("power_token")
