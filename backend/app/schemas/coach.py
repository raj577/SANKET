"""Trading coach request and response models."""
from __future__ import annotations

from typing import Annotated

from pydantic import BaseModel, ConfigDict, Field, StringConstraints

Question = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=1000)]
Reply = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=4000)]


class CoachExchange(BaseModel):
    model_config = ConfigDict(extra="forbid")

    question: Question
    reply: Reply


class CoachRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    question: Question
    history: list[CoachExchange] = Field(default_factory=list, max_length=4)


class CoachResponse(BaseModel):
    reply: Reply
