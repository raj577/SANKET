"""Trading Coach endpoint for signed-in accounts."""
from __future__ import annotations

from fastapi import APIRouter, Depends

from app.core.config import get_settings
from app.core.deps import get_current_user
from app.core.exceptions import AppError
from app.core.ratelimit import SlidingWindowLimiter
from app.models.user import User
from app.schemas.coach import CoachRequest, CoachResponse
from app.services import trading_coach

router = APIRouter(prefix="/coach", tags=["coach"])
chat_limiter = SlidingWindowLimiter(limit=8)


@router.post("/chat", response_model=CoachResponse)
def chat(payload: CoachRequest, user: User = Depends(get_current_user)) -> CoachResponse:
    if get_settings().rate_limit_enabled and not chat_limiter.allow(str(user.id)):
        raise AppError("Too many messages. Try again shortly.", status_code=429, code="rate_limited")
    return trading_coach.answer(payload)
