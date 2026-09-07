from uuid import uuid4

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlmodel import Session, select

from .. import models
from ..core.db import get_session
from ..core.security import create_access_token, hash_password, verify_password
from ..deps import get_current_user

router = APIRouter(prefix="/auth", tags=["auth"])


class Credentials(BaseModel):
    email: str
    password: str


class TokenIn(BaseModel):
    name: str = ""


@router.post("/register")
def register(body: Credentials, session: Session = Depends(get_session)):
    existing = session.exec(select(models.User).where(models.User.email == body.email)).first()
    if existing:
        raise HTTPException(400, "Email already registered")
    user = models.User(email=body.email, password_hash=hash_password(body.password))
    session.add(user)
    session.commit()
    session.refresh(user)
    return {"id": user.id, "email": user.email}


@router.post("/login")
def login(body: Credentials, session: Session = Depends(get_session)):
    user = session.exec(select(models.User).where(models.User.email == body.email)).first()
    if not user or not verify_password(body.password, user.password_hash):
        raise HTTPException(401, "Invalid credentials")
    return {"access_token": create_access_token(user.id), "token_type": "bearer"}


@router.post("/tokens")
def create_token(
    body: TokenIn,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    """Create a long-lived per-user API token for the agent / MCP server."""
    token = models.ApiToken(user_id=user.id, token=uuid4().hex + uuid4().hex, name=body.name)
    session.add(token)
    session.commit()
    return {"token": token.token, "name": token.name}


@router.get("/me")
def me(user: models.User = Depends(get_current_user)):
    return {"id": user.id, "email": user.email}
