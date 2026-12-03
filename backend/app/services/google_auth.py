"""Exchange Google authorization codes and verify the returned identity."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any

import httpx
import jwt

from app.core.config import get_settings
from app.core.exceptions import AuthError
from app.core.logging import get_logger
from app.core.security import constant_time_equals
from app.schemas.auth import GoogleLoginRequest

logger = get_logger(__name__)

TOKEN_ENDPOINT = "https://oauth2.googleapis.com/token"
GOOGLE_KEYS = jwt.PyJWKClient("https://www.googleapis.com/oauth2/v3/certs", timeout=5)
GOOGLE_ISSUERS = ("https://accounts.google.com", "accounts.google.com")


@dataclass(frozen=True)
class GoogleIdentity:
    subject: str
    email: str
    authoritative_email: bool
    name: str = ""


def exchange_code(payload: GoogleLoginRequest) -> GoogleIdentity:
    settings = get_settings()
    secret = settings.google_client_secret.get_secret_value() if settings.google_client_secret else ""
    if not (settings.google_client_id and secret and settings.google_redirect_uri):
        raise AuthError("Google sign-in is unavailable", status_code=503)

    try:
        response = httpx.post(
            TOKEN_ENDPOINT,
            data={
                "grant_type": "authorization_code",
                "client_id": settings.google_client_id,
                "client_secret": secret,
                "redirect_uri": settings.google_redirect_uri,
                "code": payload.code,
                "code_verifier": payload.code_verifier,
            },
            timeout=5,
        )
        response.raise_for_status()
        id_token = response.json()["id_token"]
    except httpx.RequestError as exc:
        raise AuthError("Google sign-in is temporarily unavailable", status_code=503) from exc
    except httpx.HTTPStatusError as exc:
        logger.warning(
            "google_token_exchange_rejected",
            extra={
                "status_code": exc.response.status_code,
                "google_error": _google_error_code(exc.response),
            },
        )
        raise AuthError("Google sign-in failed") from exc
    except (KeyError, TypeError, ValueError) as exc:
        logger.warning("google_token_response_invalid", extra={"error": type(exc).__name__})
        raise AuthError("Google sign-in failed") from exc

    claims = _verify_id_token(id_token, settings.google_client_id)
    nonce = claims.get("nonce")
    if not isinstance(nonce, str) or not constant_time_equals(nonce, payload.nonce):
        logger.warning("google_nonce_mismatch", extra={"nonce_present": isinstance(nonce, str)})
        raise AuthError("Google sign-in failed")
    if claims.get("azp", settings.google_client_id) != settings.google_client_id:
        logger.warning("google_authorized_party_mismatch")
        raise AuthError("Google sign-in failed")
    return _identity(claims)


def _google_error_code(response: httpx.Response) -> str:
    try:
        body = response.json()
    except ValueError:
        return "unparseable"
    if not isinstance(body, dict):
        return "unparseable"
    error = body.get("error")
    description = body.get("error_description")
    if isinstance(description, str) and description:
        return f"{error}: {description}"[:200] if error else description[:200]
    return str(error)[:200] if error else "unknown"


def verify_mobile_token(id_token: str) -> GoogleIdentity:
    settings = get_settings()
    audience = settings.google_mobile_client_id
    if not audience:
        raise AuthError("Google sign-in is unavailable on mobile", status_code=503)
    claims = _verify_id_token(id_token, audience)
    # The browser flow always supplies a nonce. When the OAuth client is
    # shared, its browser tokens must go through the nonce-bound exchange.
    if audience == settings.google_client_id and "nonce" in claims:
        raise AuthError("Google sign-in failed")
    return _identity(claims)


def _verify_id_token(id_token: str, audience: str) -> dict[str, Any]:
    try:
        return jwt.decode(
            id_token,
            GOOGLE_KEYS.get_signing_key_from_jwt(id_token).key,
            algorithms=["RS256"],
            audience=audience,
            issuer=GOOGLE_ISSUERS,
            options={"require": ["exp", "iat", "iss", "aud", "sub"], "strict_aud": True},
        )
    except jwt.PyJWKClientConnectionError as exc:
        raise AuthError("Google sign-in is temporarily unavailable", status_code=503) from exc
    except (jwt.PyJWTError, TypeError, ValueError) as exc:
        logger.warning("google_id_token_invalid", extra={"error": str(exc)[:200]})
        raise AuthError("Google sign-in failed") from exc


def _identity(claims: dict[str, Any]) -> GoogleIdentity:
    email = claims.get("email")
    subject = claims["sub"]
    if (
        not isinstance(subject, str)
        or not 1 <= len(subject) <= 255
        or not isinstance(email, str)
        or not email
        or claims.get("email_verified") is not True
    ):
        logger.warning(
            "google_identity_incomplete",
            extra={
                "subject_present": isinstance(subject, str),
                "email_present": isinstance(email, str) and bool(email),
                "email_verified": claims.get("email_verified"),
            },
        )
        raise AuthError("Google sign-in failed")

    email = email.strip().lower()
    hosted_domain = claims.get("hd")
    name = claims.get("name")
    return GoogleIdentity(
        subject=subject,
        email=email,
        authoritative_email=email.endswith("@gmail.com")
        or (isinstance(hosted_domain, str) and bool(hosted_domain)),
        name=name.strip()[:120] if isinstance(name, str) else "",
    )
