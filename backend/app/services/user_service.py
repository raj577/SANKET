"""User, refresh-token and password workflow."""
from __future__ import annotations

import secrets
import uuid
from dataclasses import dataclass
from datetime import timedelta

from sqlalchemy import func, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.exceptions import AuthError, ConflictError, NotFoundError, ValidationError
from app.core.security import (
    create_access_token,
    create_refresh_token,
    decode_token,
    hash_password,
    token_digest,
    verify_password,
)
from app.core.timeutils import ensure_aware, utcnow
from app.models.enums import Role
from app.models.user import RefreshToken, User
from app.services.google_auth import GoogleIdentity


@dataclass
class TokenPair:
    access_token: str
    refresh_token: str
    token_type: str = "bearer"


def _store_refresh(db: Session, user: User, refresh_token: str) -> None:
    settings = get_settings()
    db.add(
        RefreshToken(
            user_id=user.id,
            token_hash=token_digest(refresh_token),
            expires_at=utcnow() + timedelta(days=settings.refresh_token_days),
        )
    )


def issue_tokens(db: Session, user: User) -> TokenPair:
    version = int(user.token_version or 0)
    access = create_access_token(str(user.id), user.role, version)
    refresh = create_refresh_token(str(user.id), user.role, version)
    _store_refresh(db, user, refresh)
    db.commit()
    return TokenPair(access_token=access, refresh_token=refresh)


def authenticate(db: Session, email: str, password: str) -> User:
    user = get_user_by_email(db, email)
    if user is None or not verify_password(password, user.password_hash):
        raise AuthError("Invalid email or password")
    if not user.is_active:
        raise AuthError("Account is disabled")
    return user


def require_regular_user(user: User | None) -> User:
    if user is None or user.role != Role.USER.value or not user.is_active:
        raise AuthError("An active user account is required", status_code=403)
    return user


def authenticate_google(db: Session, identity: GoogleIdentity, *, allow_signup: bool = False) -> User:
    linked_user = db.scalar(select(User).where(User.google_subject == identity.subject))
    if linked_user is not None:
        return require_regular_user(linked_user)

    # Google may have verified an external address in the past without
    # controlling it today. Only link addresses Google hosts.
    if not identity.authoritative_email:
        raise AuthError("A Gmail or Google Workspace address is required", status_code=403)
    existing = get_user_by_email(db, identity.email)
    if existing is None and allow_signup:
        return _register_google_user(db, identity)
    user = require_regular_user(existing)
    if user.google_subject == identity.subject:
        return user
    if not user.allow_google_email_link:
        raise ConflictError("An account already exists. Sign in using its original method.")
    db.execute(
        update(User)
        .where(
            User.id == user.id,
            User.google_subject.is_(None),
            User.allow_google_email_link.is_(True),
            User.role == Role.USER.value,
            User.is_active.is_(True),
        )
        .values(google_subject=identity.subject)
    )
    db.refresh(user)
    if user.google_subject != identity.subject:
        raise AuthError("An active user account is required", status_code=403)
    return require_regular_user(user)


def _check_registration_email(email: str) -> None:
    admin_email = get_settings().bootstrap_admin_email or ""
    if email.strip().lower() == admin_email.strip().lower():
        raise ConflictError("An account already exists. Sign in using its original method.")


def _register_google_user(db: Session, identity: GoogleIdentity) -> User:
    _check_registration_email(identity.email)
    user = User(
        name=identity.name or identity.email.split("@", 1)[0][:120],
        email=identity.email,
        google_subject=identity.subject,
        allow_google_email_link=False,
        password_hash=hash_password(secrets.token_urlsafe(48)),
        role=Role.USER.value,
        is_active=True,
    )
    db.add(user)
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        linked = db.scalar(select(User).where(User.google_subject == identity.subject))
        if linked is not None:
            return require_regular_user(linked)
        raise ConflictError("An account already exists. Sign in using its original method.") from None
    return user


def rotate_refresh_token(db: Session, refresh_token: str) -> TokenPair:
    payload = decode_token(refresh_token, "refresh")
    digest = token_digest(refresh_token)
    stored = db.scalar(select(RefreshToken).where(RefreshToken.token_hash == digest))
    if stored is None:
        raise AuthError("Refresh token is not recognised")
    user = db.get(User, stored.user_id)
    if user is not None and payload.get("role") != user.role:
        raise AuthError("Account role has changed. Sign in again.")
    if stored.revoked_at is not None:
        if user is not None and user.is_active and _is_rotation_race(stored, payload, user):
            # A refresh token rotated moments ago and presented again is almost
            # always a concurrent request (two tabs, or several API calls after
            # the access token expired), not a stolen token. Issuing another
            # pair keeps the racing caller signed in; revoking the whole family
            # here would log the user out of every browser. The original
            # revoked_at is left untouched so the grace window cannot be
            # extended by replaying the token again.
            return _issue_rotated_tokens(db, user)

        # Reuse of a rotated token is suspicious: revoke every active session
        # for this account so a stolen token cannot keep refreshing.
        now = utcnow()
        if user is not None:
            user.token_version = int(user.token_version or 0) + 1
        active = db.scalars(
            select(RefreshToken).where(
                RefreshToken.user_id == stored.user_id,
                RefreshToken.revoked_at.is_(None),
            )
        ).all()
        for token in active:
            token.revoked_at = now
        db.commit()
        raise AuthError("Refresh token has been revoked")
    if ensure_aware(stored.expires_at) < utcnow():
        raise AuthError("Refresh token has expired")

    if user is None or not user.is_active:
        raise AuthError("Account is disabled")

    return _issue_rotated_tokens(db, user, stored)


def _is_rotation_race(stored: RefreshToken, payload: dict, user: User) -> bool:
    """Whether this revoked token is a recent, legitimate rotation loser."""
    if stored.replaced_by is None:
        # Revoked by logout rather than rotation; never revive it.
        return False
    if int(payload.get("ver", 0)) != int(user.token_version or 0):
        return False
    grace = timedelta(seconds=get_settings().refresh_race_grace_seconds)
    return utcnow() - ensure_aware(stored.revoked_at) <= grace


def _issue_rotated_tokens(
    db: Session, user: User, rotated: RefreshToken | None = None
) -> TokenPair:
    """Mint a new token pair, optionally retiring the token that was used."""
    version = int(user.token_version or 0)
    access = create_access_token(str(user.id), user.role, version)
    new_refresh = create_refresh_token(str(user.id), user.role, version)
    new_jti = decode_token(new_refresh, "refresh").get("jti")
    if rotated is not None:
        rotated.revoked_at = utcnow()
        rotated.replaced_by = new_jti
    _store_refresh(db, user, new_refresh)
    db.commit()
    return TokenPair(access_token=access, refresh_token=new_refresh)


def logout_session(db: Session, refresh_token: str) -> None:
    """End every session for the account that owns this refresh token.

    Access tokens are stateless, so clearing cookies is not enough; bumping the
    user's token version invalidates every access token already issued, and all
    stored refresh tokens are revoked as well.
    """
    try:
        decode_token(refresh_token, "refresh")
    except AuthError:
        return
    digest = token_digest(refresh_token)
    stored = db.scalar(select(RefreshToken).where(RefreshToken.token_hash == digest))
    if stored is None:
        return
    user = db.get(User, stored.user_id)
    if user is None:
        return
    now = utcnow()
    user.token_version = int(user.token_version or 0) + 1
    active = db.scalars(
        select(RefreshToken).where(
            RefreshToken.user_id == user.id, RefreshToken.revoked_at.is_(None)
        )
    ).all()
    for token in active:
        token.revoked_at = now
    db.commit()


def get_user(db: Session, user_id: uuid.UUID) -> User:
    user = db.get(User, user_id)
    if user is None:
        raise NotFoundError("User not found")
    return user


def get_user_by_email(db: Session, email: str) -> User | None:
    return db.scalar(select(User).where(func.lower(User.email) == email.strip().lower()))


def _password_user(
    db: Session,
    *,
    name: str,
    email: str,
    password: str,
    role: str,
    allow_google_email_link: bool,
) -> User:
    settings = get_settings()
    email = email.strip().lower()
    if len(password) < settings.password_min_length:
        raise ValidationError(
            f"Password must be at least {settings.password_min_length} characters"
        )
    if get_user_by_email(db, email) is not None:
        raise ConflictError("A user with this email already exists")
    return User(
        name=name.strip() or email[:120],
        email=email,
        allow_google_email_link=allow_google_email_link,
        password_hash=hash_password(password),
        role=role,
        is_active=True,
    )


def register_password_user(db: Session, *, name: str, email: str, password: str) -> User:
    _check_registration_email(email)
    if not name.strip():
        raise ValidationError("Name is required")
    user = _password_user(
        db, name=name, email=email, password=password, role=Role.USER.value,
        allow_google_email_link=False,
    )
    db.add(user)
    db.flush()
    return user


def create_user(
    db: Session,
    *,
    name: str,
    email: str,
    password: str,
    role: Role | str = Role.USER,
) -> User:
    role_value = role.value if isinstance(role, Role) else str(role)
    if role_value not in {Role.ADMIN.value, Role.USER.value}:
        raise ValidationError("Role must be ADMIN or USER")
    user = _password_user(
        db, name=name, email=email, password=password, role=role_value,
        allow_google_email_link=True,
    )
    db.add(user)
    db.commit()
    db.refresh(user)
    return user


def ensure_bootstrap_admin(db: Session) -> User | None:
    settings = get_settings()
    if not settings.bootstrap_admin_email or not settings.bootstrap_admin_password:
        return None
    existing = get_user_by_email(db, settings.bootstrap_admin_email)
    if existing is not None:
        return existing
    return create_user(
        db,
        name=settings.bootstrap_admin_name,
        email=settings.bootstrap_admin_email,
        password=settings.bootstrap_admin_password,
        role=Role.ADMIN,
    )


def list_users(db: Session, offset: int, limit: int) -> tuple[list[User], int]:
    total = db.scalar(select(func.count(User.id))) or 0
    users = db.scalars(select(User).order_by(User.created_at.desc()).offset(offset).limit(limit)).all()
    return list(users), int(total)


def update_user(
    db: Session,
    user_id: uuid.UUID,
    *,
    name: str | None = None,
    role: str | None = None,
    is_active: bool | None = None,
    password: str | None = None,
) -> User:
    user = get_user(db, user_id)
    removing_admin = user.role == Role.ADMIN.value and (
        (role is not None and role != Role.ADMIN.value) or is_active is False
    )
    if removing_admin:
        active_admins = db.scalar(
            select(func.count(User.id)).where(
                User.role == Role.ADMIN.value, User.is_active.is_(True)
            )
        ) or 0
        if active_admins <= 1:
            raise ConflictError("At least one active administrator must remain")
    if name is not None:
        user.name = name.strip() or user.name
    if role is not None:
        if role not in {Role.ADMIN.value, Role.USER.value}:
            raise ValidationError("Role must be ADMIN or USER")
        user.role = role
    if is_active is not None:
        user.is_active = is_active
    if password:
        settings = get_settings()
        if len(password) < settings.password_min_length:
            raise ValidationError(
                f"Password must be at least {settings.password_min_length} characters"
            )
        user.password_hash = hash_password(password)
        # A password reset must end every existing session.
        user.token_version = int(user.token_version or 0) + 1
        now = utcnow()
        active = db.scalars(
            select(RefreshToken).where(
                RefreshToken.user_id == user.id,
                RefreshToken.revoked_at.is_(None),
            )
        ).all()
        for token in active:
            token.revoked_at = now
    db.commit()
    db.refresh(user)
    return user
