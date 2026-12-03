"""Application configuration loaded from environment variables."""
from __future__ import annotations

import secrets
from functools import lru_cache
from pathlib import Path

from pydantic import Field, SecretStr, field_validator, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env", env_file_encoding="utf-8", extra="ignore", case_sensitive=False
    )

    # --- Core -------------------------------------------------------------
    app_name: str = "OI Intelligence Platform"
    environment: str = "development"
    debug: bool = False
    api_v1_prefix: str = "/api/v1"
    log_level: str = "INFO"
    timezone: str = "Asia/Kolkata"

    # --- Database ---------------------------------------------------------
    database_url: str = (
        "postgresql+psycopg://sensibull:sensibull@localhost:5432/sensibull"
    )
    database_echo: bool = False
    # Development only: if the database is unreachable at startup, keep the app
    # running and retry the startup work (schema/defaults/bootstrap admin) at
    # this interval instead of failing to boot. Production always fails fast.
    startup_db_retry_seconds: int = 30

    # --- Auth -------------------------------------------------------------
    jwt_secret: str = Field(
        default_factory=lambda: secrets.token_urlsafe(48),
        description="Override in production. A random value invalidates tokens on restart.",
    )
    jwt_algorithm: str = "HS256"
    access_token_minutes: int = 60
    refresh_token_days: int = 14
    # Concurrent requests can legitimately present the same refresh token (two
    # tabs, parallel API calls after the access token expires). A token rotated
    # within this window is treated as a benign race instead of token theft.
    refresh_race_grace_seconds: int = 60
    password_min_length: int = 8
    google_client_id: str = ""
    google_client_secret: SecretStr | None = None
    google_redirect_uri: str = ""
    google_mobile_client_id: str = ""

    bootstrap_admin_email: str | None = None
    bootstrap_admin_password: str | None = None
    bootstrap_admin_name: str = "Administrator"

    # Collector authentication. Either a bootstrap shared secret (development)
    # or revocable database-backed tokens created via the CLI.
    collector_bootstrap_token: str | None = None

    # --- CORS -------------------------------------------------------------
    cors_origins: str = "http://localhost:3000,http://localhost:3001"

    # --- CSV storage ------------------------------------------------------
    storage_backend: str = "local"
    storage_local_path: str = "storage/sensibull"
    storage_max_csv_bytes: int = 25 * 1024 * 1024
    storage_retention_enabled: bool = False
    storage_retention_days: int = 3650

    # S3 / R2 compatible storage (optional)
    s3_endpoint_url: str | None = None
    s3_bucket: str | None = None
    s3_access_key_id: str | None = None
    s3_secret_access_key: str | None = None
    s3_region: str = "auto"
    s3_prefix: str = "sensibull"

    # --- Scanner ----------------------------------------------------------
    scanner_min_grade: str = "C"
    scanner_allow_publish_without_stop_loss: bool = False

    # --- Candidate stock context ------------------------------------------
    groq_api_key: SecretStr | None = None
    groq_model: str = "openai/gpt-oss-20b"
    stock_sector_csv_path: str | None = None
    pick_futures_bhavcopy_path: str | None = None
    pick_delivery_report_path: str | None = None

    # --- FYERS ------------------------------------------------------------
    fyers_app_id: str | None = None
    fyers_secret_key: str | None = None
    fyers_redirect_uri: str = "http://localhost:8000/api/v1/market/fyers/callback"
    # Development override only. The normal path is the OAuth callback below,
    # which stores the token encrypted on disk.
    fyers_access_token: str | None = None
    fyers_token_file: str = "storage/fyers_token.bin"
    # Fernet key (urlsafe base64, 32 bytes). Required to store the token; there
    # is deliberately no plaintext fallback.
    fyers_token_encryption_key: str | None = None
    # Lifetime of the signed OAuth state that protects the callback.
    fyers_oauth_state_ttl_seconds: int = 300
    # Used only when FYERS does not report an expiry (no ``expires_in`` and the
    # access token is not a JWT with ``exp``). FYERS tokens are daily tokens.
    fyers_token_assumed_ttl_seconds: int = 12 * 3600
    fyers_api_base: str = "https://api-t1.fyers.in/api/v3"
    fyers_data_base: str = "https://api-t1.fyers.in/data"
    price_persist_interval_seconds: int = 60
    price_stale_after_seconds: int = 300
    tracking_poll_seconds: int = 15

    # --- AVWAP pattern scanner -------------------------------------------
    # Independent from the OI scanner. Timeframes are the FYERS resolutions
    # accepted by the detector's completed-candle logic.
    pattern_default_timeframe: str = "60"
    pattern_timeframes: str = "5,15,60,D"
    pattern_lookback_days: int = 120
    pattern_history_chunk_days: int = 60
    # FYERS Standard plan allows 50 history requests/minute, so space them out.
    pattern_history_pause_seconds: float = 1.3
    pattern_max_symbols: int = 25
    pattern_instrument_master_url: str = "https://public.fyers.in/sym_details/NSE_FO.csv"
    pattern_instrument_cache_ttl_seconds: int = 3600

    # --- Day-wise performance analysis -----------------------------------
    # Daily spot candles are cached in ``instrument_candles`` so reading the
    # report never calls FYERS. Backfills are paced for the Standard plan's
    # 50 history requests/minute limit, exactly like the pattern scanner.
    performance_forward_days: int = 5
    performance_max_forward_days: int = 10
    performance_default_lookback_days: int = 30
    performance_history_pause_seconds: float = 1.3
    performance_history_chunk_days: int = 120
    performance_rate_limit_backoff_seconds: float = 60.0
    performance_max_symbols_per_run: int = 400
    performance_benchmark_symbol: str = "NSE:NIFTY50-INDEX"
    performance_stale_run_minutes: int = 30

    # --- Market data provider --------------------------------------------
    market_data_provider: str = "fyers"  # "fyers" | "kotak"
    market_data_transport: str = "websocket"  # "websocket" | "rest"
    market_data_tick_throttle_seconds: float = 2.0
    # Option-chain provider used by the admin OI scan (independent of LTP tracking).
    scanner_data_provider: str = "fyers"  # "fyers" | "kotak"

    # --- Kotak Neo --------------------------------------------------------
    # REST quotes and the scrip master only need the consumer key. The SFeed
    # websocket additionally needs a TOTP/MPIN session (mobile, UCC, MPIN and
    # the registered TOTP secret).
    kotak_consumer_key: str | None = None
    kotak_mobile_number: str | None = None
    kotak_ucc: str | None = None
    kotak_mpin: str | None = None
    kotak_totp_secret: str | None = None
    kotak_environment: str = "prod"
    kotak_scrip_cache_path: str = "storage/kotak_scrip_nse_cm.csv"
    kotak_quote_type: str = "ltp"
    kotak_stream_refresh_seconds: int = 60

    # --- Rate limiting (single-process, best effort) ----------------------
    rate_limit_enabled: bool = True
    rate_limit_per_minute: int = 120
    login_rate_limit_per_minute: int = 10

    # --- WebSocket --------------------------------------------------------
    ws_publish_interval_seconds: int = 5

    # --- Mobile push ------------------------------------------------------
    # Empty disables push delivery. Firebase uses Application Default Credentials.
    firebase_project_id: str | None = None
    firebase_credentials_file: str | None = None

    @field_validator("storage_backend")
    @classmethod
    def _known_backend(cls, value: str) -> str:
        value = value.lower().strip()
        if value not in {"local", "s3"}:
            raise ValueError("storage_backend must be 'local' or 's3'")
        return value

    @field_validator("market_data_provider")
    @classmethod
    def _known_provider(cls, value: str) -> str:
        value = value.lower().strip()
        if value not in {"fyers", "kotak"}:
            raise ValueError("market_data_provider must be 'fyers' or 'kotak'")
        return value

    @field_validator("scanner_data_provider")
    @classmethod
    def _known_scanner_provider(cls, value: str) -> str:
        value = value.lower().strip()
        if value not in {"fyers", "kotak"}:
            raise ValueError("scanner_data_provider must be 'fyers' or 'kotak'")
        return value

    @field_validator("market_data_transport")
    @classmethod
    def _known_transport(cls, value: str) -> str:
        value = value.lower().strip()
        if value not in {"websocket", "rest"}:
            raise ValueError("market_data_transport must be 'websocket' or 'rest'")
        return value

    @model_validator(mode="after")
    def _production_safety(self) -> "Settings":
        if self.is_production:
            if len(self.jwt_secret) < 32:
                raise ValueError("JWT_SECRET must be at least 32 characters in production")
            if "change-me" in self.jwt_secret.lower():
                raise ValueError("JWT_SECRET still contains a placeholder value")
            if any(origin.strip() == "*" for origin in self.cors_origins_list):
                raise ValueError("CORS_ORIGINS must not contain '*' in production")
        return self

    @property
    def pattern_timeframes_list(self) -> list[str]:
        values = [item.strip().upper() for item in self.pattern_timeframes.split(",")]
        return [item for item in values if item]

    @property
    def cors_origins_list(self) -> list[str]:
        return [item.strip() for item in self.cors_origins.split(",") if item.strip()]

    @property
    def is_production(self) -> bool:
        return self.environment.lower() == "production"

    def resolve_local_path(self) -> Path:
        return Path(self.storage_local_path).expanduser().resolve()


@lru_cache
def get_settings() -> Settings:
    return Settings()
