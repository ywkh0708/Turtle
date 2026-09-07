from typing import Optional

from fastapi import Depends, Header, HTTPException
from sqlmodel import Session, select

from . import models
from .core.db import get_session
from .core.security import decode_token


def get_current_user(
    authorization: Optional[str] = Header(default=None),
    session: Session = Depends(get_session),
) -> models.User:
    """Accept either a JWT (app login) or a per-user API token (agent/MCP)."""
    if not authorization or not authorization.lower().startswith("bearer "):
        raise HTTPException(status_code=401, detail="Missing bearer token")
    token = authorization.split(" ", 1)[1].strip()

    row = session.exec(select(models.ApiToken).where(models.ApiToken.token == token)).first()
    if row:
        user = session.get(models.User, row.user_id)
        if user:
            return user

    uid = decode_token(token)
    if uid:
        user = session.get(models.User, uid)
        if user:
            return user

    raise HTTPException(status_code=401, detail="Invalid token")
