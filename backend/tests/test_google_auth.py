"""Google OAuth and regular-user account linking."""
from __future__ import annotations

from types import SimpleNamespace

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa

from app.core.config import get_settings
from app.core.timeutils import utcnow
from app.services import google_auth, user_service

from .conftest import ADMIN_EMAIL, API

CLIENT_ID = "portal-client.apps.googleusercontent.com"
MOBILE_CLIENT_ID = "mobile-client.apps.googleusercontent.com"
REDIRECT_URI = "http://localhost:3001/api/auth/google/callback"
NONCE = "N" * 43
EXCHANGE = {"code": "authorization-code", "code_verifier": "V" * 43, "nonce": NONCE}
LOGIN = f"{API}/auth/user/google"
SIGNUP = f"{LOGIN}/signup"


@pytest.fixture
def google_signer(monkeypatch):
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    monkeypatch.setattr(
        google_auth.GOOGLE_KEYS,
        "get_signing_key_from_jwt",
        lambda token: SimpleNamespace(key=key.public_key()),
    )

    def sign(claims):
        return jwt.encode(claims, key, algorithm="RS256", headers={"kid": "test-key"})

    return sign


@pytest.fixture
def google_claims(client, monkeypatch, google_signer):
    monkeypatch.setenv("GOOGLE_CLIENT_ID", CLIENT_ID)
    monkeypatch.setenv("GOOGLE_MOBILE_CLIENT_ID", MOBILE_CLIENT_ID)
    monkeypatch.setenv("GOOGLE_CLIENT_SECRET", "test-client-secret")
    monkeypatch.setenv("GOOGLE_REDIRECT_URI", REDIRECT_URI)
    get_settings.cache_clear()

    claims = {
        "iss": "https://accounts.google.com",
        "aud": CLIENT_ID,
        "iat": int(utcnow().timestamp()),
        "exp": int(utcnow().timestamp()) + 60,
        "sub": "google-account-id",
        "nonce": NONCE,
        "email": "reader@gmail.com",
        "email_verified": True,
    }

    def exchange(url, *, data, timeout):
        assert url == google_auth.TOKEN_ENDPOINT
        assert data["code"] == EXCHANGE["code"]
        assert data["code_verifier"] == EXCHANGE["code_verifier"]
        assert data["client_id"] == CLIENT_ID
        assert data["client_secret"] == "test-client-secret"
        assert data["redirect_uri"] == REDIRECT_URI
        token = google_signer(claims)
        return httpx.Response(200, json={"id_token": token}, request=httpx.Request("POST", url))

    monkeypatch.setattr(google_auth.httpx, "post", exchange)
    yield claims
    get_settings.cache_clear()


def test_google_links_an_existing_user_and_keeps_the_password(client, db_session, google_claims):
    user = user_service.create_user(
        db_session, name="Reader", email="reader@gmail.com", password="readerpass123"
    )
    response = client.post(LOGIN, json=EXCHANGE)
    assert response.status_code == 200
    pair = response.json()
    headers = {"Authorization": f"Bearer {pair['access_token']}"}
    assert client.get(f"{API}/auth/me", headers=headers).json()["id"] == str(user.id)
    assert client.get(f"{API}/admin/overview", headers=headers).status_code == 403
    db_session.refresh(user)
    assert user.google_subject == google_claims["sub"]

    google_claims["sub"] = "another-google-account"
    assert client.post(LOGIN, json=EXCHANGE).status_code == 403
    google_claims.update(sub=user.google_subject, email="renamed@gmail.com")
    assert client.post(LOGIN, json=EXCHANGE).status_code == 200
    assert client.post(
        f"{API}/auth/user/login", json={"email": user.email, "password": "readerpass123"}
    ).status_code == 200

    user_service.update_user(db_session, user.id, role="ADMIN")
    assert client.post(LOGIN, json=EXCHANGE).status_code == 403
    assert client.get(f"{API}/admin/overview", headers=headers).status_code == 401
    assert client.post(
        f"{API}/auth/refresh", json={"refresh_token": pair["refresh_token"]}
    ).status_code == 401


def test_google_requires_an_active_regular_account_with_a_google_hosted_email(
    client, db_session, google_claims
):
    assert client.post(LOGIN, json=EXCHANGE).status_code == 403

    google_claims.update(email=ADMIN_EMAIL, hd=ADMIN_EMAIL.split("@")[1])
    assert client.post(LOGIN, json=EXCHANGE).status_code == 403

    user = user_service.create_user(
        db_session, name="Reader", email="reader@gmail.com", password="readerpass123"
    )
    user_service.update_user(db_session, user.id, is_active=False)
    google_claims.update(email=user.email)
    assert client.post(LOGIN, json=EXCHANGE).status_code == 403

    external_user = user_service.create_user(
        db_session, name="External", email="reader@example.org", password="readerpass123"
    )
    google_claims["email"] = external_user.email
    del google_claims["hd"]
    assert client.post(LOGIN, json=EXCHANGE).status_code == 403

    google_claims["hd"] = "example.org"
    assert client.post(LOGIN, json=EXCHANGE).status_code == 200


@pytest.mark.parametrize(
    ("claim", "value"),
    [("nonce", "wrong"), ("aud", "other-client"), ("iss", "https://example.org"),
     ("exp", 1), ("email_verified", False)],
)
def test_google_rejects_invalid_identity_claims(client, google_claims, claim, value):
    google_claims[claim] = value
    assert client.post(LOGIN, json=EXCHANGE).status_code == 401
    assert client.post(SIGNUP, json=EXCHANGE).status_code == 401


def test_google_signup_creates_one_regular_user_and_supports_later_sign_in(
    client, db_session, google_claims
):
    google_claims["name"] = "Google Reader"
    assert client.post(LOGIN, json=EXCHANGE).status_code == 403
    created = client.post(SIGNUP, json=EXCHANGE)
    assert created.status_code == 200
    headers = {"Authorization": f"Bearer {created.json()['access_token']}"}
    profile = client.get(f"{API}/auth/me", headers=headers).json()
    assert profile["name"] == "Google Reader"
    assert profile["role"] == "USER"
    assert client.get(f"{API}/admin/overview", headers=headers).status_code == 403
    assert client.post(
        f"{API}/auth/user/signup",
        json={"name": "Duplicate", "email": profile["email"], "password": "anotherpass123"},
    ).status_code == 409

    for endpoint in (SIGNUP, LOGIN):
        signed_in = client.post(endpoint, json=EXCHANGE)
        assert signed_in.status_code == 200
        continued = {"Authorization": f"Bearer {signed_in.json()['access_token']}"}
        assert client.get(f"{API}/auth/me", headers=continued).json()["id"] == profile["id"]

    user = user_service.get_user_by_email(db_session, profile["email"])
    user_service.update_user(db_session, user.id, is_active=False)
    assert client.post(SIGNUP, json=EXCHANGE).status_code == 403


def test_google_signup_blocks_unverified_linking_and_admin_accounts(client, db_session, google_claims):
    google_claims.update(email=ADMIN_EMAIL, hd=ADMIN_EMAIL.split("@")[1])
    assert client.post(SIGNUP, json=EXCHANGE).status_code == 403

    google_claims["email"] = "external@example.org"
    del google_claims["hd"]
    assert client.post(SIGNUP, json=EXCHANGE).status_code == 403
    assert user_service.get_user_by_email(db_session, google_claims["email"]) is None

    google_claims["email"] = "reader@gmail.com"
    created = client.post(
        f"{API}/auth/user/signup",
        json={"name": "Password Reader", "email": google_claims["email"], "password": "readerpass123"},
    )
    assert created.status_code == 201
    assert client.post(SIGNUP, json=EXCHANGE).status_code == 409
    assert client.post(LOGIN, json=EXCHANGE).status_code == 409
    assert user_service.get_user_by_email(db_session, google_claims["email"]).google_subject is None


def test_google_mobile_requires_its_own_audience_and_shares_web_accounts(
    client, google_claims, google_signer
):
    endpoint = f"{LOGIN}/mobile"
    assert client.post(
        endpoint, json={"id_token": google_signer(google_claims), "signup": True}
    ).status_code == 401

    mobile_claims = {**google_claims, "aud": MOBILE_CLIENT_ID, "azp": "native-app-client"}
    del mobile_claims["nonce"]
    token = google_signer(mobile_claims)
    assert client.post(endpoint, json={"id_token": token}).status_code == 403
    assert client.post(
        endpoint, json={"id_token": google_signer({**mobile_claims, "email_verified": False})}
    ).status_code == 401
    admin_token = google_signer({**mobile_claims, "email": ADMIN_EMAIL, "hd": "sensibullplatform.com"})
    assert client.post(endpoint, json={"id_token": admin_token, "signup": True}).status_code == 403

    registered = client.post(endpoint, json={"id_token": token, "signup": True})
    assert registered.status_code == 200
    mobile_login = client.post(endpoint, json={"id_token": token})
    assert mobile_login.status_code == 200
    web_login = client.post(LOGIN, json=EXCHANGE)
    assert web_login.status_code == 200
    profiles = [
        client.get(
            f"{API}/auth/me", headers={"Authorization": f"Bearer {login.json()['access_token']}"}
        ).json()
        for login in (registered, mobile_login, web_login)
    ]
    assert profiles[0] == profiles[1] == profiles[2]
    assert profiles[0]["role"] == "USER"


def test_shared_client_keeps_nonce_bound_tokens_on_the_web_flow(
    client, google_claims, google_signer, monkeypatch
):
    monkeypatch.setenv("GOOGLE_MOBILE_CLIENT_ID", CLIENT_ID)
    get_settings.cache_clear()

    endpoint = f"{LOGIN}/mobile"
    browser_token = google_signer(google_claims)
    assert client.post(endpoint, json={"id_token": browser_token, "signup": True}).status_code == 401

    native_claims = google_claims.copy()
    del native_claims["nonce"]
    mobile = client.post(endpoint, json={"id_token": google_signer(native_claims), "signup": True})
    assert mobile.status_code == 200

    browser = client.post(LOGIN, json=EXCHANGE)
    assert browser.status_code == 200
    for login in (mobile, browser):
        result = client.get(
            f"{API}/auth/me", headers={"Authorization": f"Bearer {login.json()['access_token']}"}
        )
        assert result.json()["role"] == "USER"
