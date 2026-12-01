"""Public end-of-day market observations associated with the displayed symbol."""

from datetime import date

from pydantic import BaseModel


class PickMarketReference(BaseModel):
    futures_session: date | None = None
    futures_open_interest: int | None = None
    delivery_session: date | None = None
    delivery_percent: float | None = None
