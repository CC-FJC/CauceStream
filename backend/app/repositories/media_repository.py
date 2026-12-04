"""Media data access."""

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import Media


class MediaRepository:
    """All media queries. No business rules here."""

    def __init__(self, session: AsyncSession) -> None:
        self.session = session

    async def add(self, media: Media) -> Media:
        self.session.add(media)
        await self.session.flush()
        return media

    async def get_by_id(self, media_id: int) -> Media | None:
        return await self.session.get(Media, media_id)

    async def names_by_ids(self, media_ids: list[int]) -> dict[int, str]:
        """Media id -> name for a batch of ids, in one query. Ids
        without a library row (deleted media) are simply absent."""
        if not media_ids:
            return {}
        rows = await self.session.execute(
            select(Media.id, Media.name).where(Media.id.in_(media_ids))
        )
        return {media_id: name for media_id, name in rows}

    async def list_all(self, limit: int, offset: int) -> list[Media]:
        result = await self.session.scalars(
            select(Media)
            .order_by(Media.id.desc())
            .limit(limit)
            .offset(offset)
        )
        return list(result)

    async def delete(self, media: Media) -> None:
        await self.session.delete(media)
