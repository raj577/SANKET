"""Mobile push device registration for the signed-in account."""
from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, Depends, Response
from pydantic import BaseModel, StringConstraints
from sqlalchemy.orm import Session

from app.core.deps import get_current_user
from app.db.session import get_db
from app.models.user import User
from app.services import notification_service

router = APIRouter(prefix="/notifications", tags=["notifications"])
DeviceToken = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=1024, pattern=r"^\S+$")]


class DeviceRemoval(BaseModel):
    token: DeviceToken


class DeviceRegistration(DeviceRemoval):
    previous_token: DeviceToken | None = None


@router.put("/device", status_code=204, response_class=Response)
def register_device(
    body: DeviceRegistration, db: Session = Depends(get_db), user: User = Depends(get_current_user)
) -> None:
    notification_service.register_device(db, user, body.token, body.previous_token)
    db.commit()


@router.post("/device/remove", status_code=204, response_class=Response)
def remove_device(
    body: DeviceRemoval, db: Session = Depends(get_db), user: User = Depends(get_current_user)
) -> None:
    notification_service.remove_device(db, user.id, body.token)
    db.commit()
