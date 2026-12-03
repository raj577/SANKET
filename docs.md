# SANKET — Application Documentation

SANKET is an end-to-end options-flow research and signal platform. It collects
option-chain snapshots from Sensibull through a Chrome extension, archives every
snapshot, filters it with a versioned server-side scanner, lets an administrator
review and publish signals, tracks those signals against live prices, and shows
the result in two separate web apps (admin and user).

This document describes what the app does, how the pieces fit together, how to
run it, and where the important settings live. It is an operator/developer guide,
not a tutorial — see `learn.md` for the beginner path and `docs/` for deep dives
on individual features.

---

## 1. What the app is for

A trader watches option-chain behaviour (put writing, call writing, unwinding,
migration of support/resistance) across a universe of NSE stocks. SANKET turns
that manual process into a pipeline:

1. **Capture** — a browser extension reads option-chain numbers from Sensibull
   and produces one CSV row per symbol.
2. **Filter** — the backend scores every row and keeps only the rows that show a
   coherent bullish (LONG) or bearish (SHORT) options structure.
3. **Review** — an admin approves or rejects each candidate and, for approved
   ones, sets entry, target and stop-loss to publish a signal.
4. **Track** — a background worker polls the market, updates the live price, and
   automatically marks signals that hit their target or stop-loss.
5. **Report** — users see active/historical signals; admins see day-wise
   performance, archives, audit history and provider health.

The filtering formulas are proprietary and are **not** documented here. The
weights live in `backend/app/scanner/scoring.py`; every scan persists the exact
configuration fingerprint it ran with, so results stay reproducible.

---

## 2. Architecture

```text
┌──────────────────────────┐        ┌──────────────────────────────┐
│ Chrome extension (MV3)   │        │ Sensibull web app            │
│ popup / content script   │◄──────►│ https://web.sensibull.com    │
│ background service worker│        │ https://oxide.sensibull.com  │
└────────────┬─────────────┘        └──────────────────────────────┘
             │  X-Collector-Token
             ▼
┌─────────────────────────────────────────────────────────────────┐
│ FastAPI backend  (127.0.0.1:8000, prefix /api/v1)               │
│  auth · collector · scans · candidates · signals · market data  │
│  performance · archives · users · settings · audit · WebSockets │
│  scanner engine · AVWAP detector · price tracker worker         │
└────────────┬───────────────────────────┬────────────────────────┘
             │ SQLAlchemy / psycopg      │ HTTPS
             ▼                           ▼
┌──────────────────────────┐   ┌──────────────────────────────────┐
│ PostgreSQL (Neon)        │   │ Market data providers            │
│ 13 tables, Alembic head  │   │ FYERS v3 (REST + OAuth)          │
│ b7d3e9c14a20             │   │ Kotak Neo (REST + SFeed WS)      │
└──────────────────────────┘   └──────────────────────────────────┘
             ▲
             │ server-side BFF (HttpOnly cookies)
   ┌─────────┴──────────┐   ┌────────────────────┐
   │ Admin app :3000    │   │ User app :3001     │
   │ Next.js 16 / React │   │ Next.js 16 / React │
   └────────────────────┘   └────────────────────┘
```

**Key rule:** the browser apps never talk to the database. They call their own
Next.js route handlers (`/api/backend/...`), which attach the access token from
an HttpOnly cookie and forward the request to FastAPI. This keeps tokens out of
client JavaScript and avoids cross-origin/CORS problems.

---

## 3. Components

### 3.1 Chrome extension (`manifest.json` + root `.js` files)

Manifest V3, version 3.3. It is loaded unpacked from this repository (or from
`dist/sanket-extension.zip`).

**Capture**
- Content script runs on `https://web.sensibull.com/*` and calls Sensibull's
  option-chain endpoint on `https://oxide.sensibull.com` for each symbol.
- 213 default symbols are embedded in `content.js`; custom watchlists can be
  created in the popup and selected per scan.
- Scan options: **mode** (intraday/interday), **expiry**, **date range**,
  **strike depth** (3/5/7/10 ITM+OTM), **delay between symbols**, **retries**.
- Each row captures spot, PCR, ATM strike/OI change, ITM/OTM call and put OI
  changes at the chosen depth, ITM/OTM totals, and support/resistance migration.
- Failed symbols are retried; progress is reported to the popup.

**Output**
- CSV is built by `csv-utils.js` and downloaded through Chrome.
- Filename pattern: `sensibull_oi_scan_<HHMMSS>.csv`.

**Automation**
- Three default scheduled scans in IST: **09:20**, **12:30**, **15:20**.
  Schedules are stored in `chrome.storage.local` and driven by `chrome.alarms`.
- Optional **Telegram** alerts (bot token + chat id).
- Optional **Google Sheets** export (sheet id + tab name).
- Local **scan history** in extension storage.

**Backend upload**
- Popup → *Backend Upload*: enable, set **Backend URL** and **Collector Token**.
- Flow: `POST /collector/scans` → progress updates → multipart CSV upload →
  `POST /collector/scans/{id}/complete`.
- If upload fails, the CSV is still downloaded locally and the popup shows the
  error. "Test Connection" calls `/health` and `/collector/status`.

**Install / reload**

```text
chrome://extensions → Developer mode → Load unpacked → select this repo root
```

If the extension was already loaded, press **Reload** after replacing files.
Tabs opened before the extension was installed are handled by re-injecting the
content script automatically.

**Local backend values**

```text
Backend URL      http://127.0.0.1:8000
Collector Token  the active token in backend/.env or the default baked into
                 popup.js/background.js (rotate it with the CLI before sharing)
```

`manifest.json` only permits `localhost`, `127.0.0.1`, `sankt.duckdns.org`, and
the Sensibull/Telegram/Google hosts. To upload from another machine, add that
origin to `host_permissions`.

---

### 3.2 Backend (FastAPI)

Entry point: `backend/app/main.py`. All routes are under `/api/v1`.

**Authentication** (`/auth`)
- Email + password login, JWT access token (60 min) and refresh token (14 days).
- The user portal uses `POST /auth/user/login` for email and password and
  `POST /auth/user/google` for Google sign-in. Both require an active `USER` account.
- `/signup` offers self-service registration. `POST /auth/user/signup` creates a
  regular user with a name, email, and password. `POST /auth/user/google/signup`
  creates a regular user with a verified Gmail or Google Workspace account.
  Both paths start a session. Email signup uses a self-reported address.
- Refresh tokens are stored hashed and rotated; a 60-second grace window treats
  two concurrent refreshes as a race, not token theft.
- `GET /auth/me` returns the current user; roles are `ADMIN` and `USER`.
- Passwords are hashed with passlib; login is rate-limited (10/min by default,
  120/min for general API calls).

**Google sign-in setup for the user portal**

1. Create a [Google OAuth Web application](https://developers.google.com/identity/openid-connect/openid-connect)
   and register `http://localhost:3001/api/auth/google/callback` for local use.
   For production, register the same path on the user portal's HTTPS origin.
2. Set `GOOGLE_CLIENT_ID` on the user portal and backend. Set `GOOGLE_CLIENT_SECRET`
   and `GOOGLE_REDIRECT_URI` on the backend. Set the user portal's `APP_ORIGIN` to
   the exact origin in the registered redirect URI.
3. Run `python -m alembic upgrade head` from `backend`, then restart both services.
4. Open `/signup` in the user portal. Users with admin-provisioned accounts can
   use Google with the matching Gmail or Google Workspace address. For accounts
   created through email signup, use the original email and password to sign in.

**Collector ingestion** (`/collector`) — used by the extension
- Auth via `X-Collector-Token`. Tokens are SHA-256 hashed at rest, revocable,
  and track `last_seen_at`. A bootstrap token from the environment is also
  accepted for development.
- `POST /scans` creates a scan run.
- `POST /scans/{id}/progress` records the current symbol/counters.
- `POST /scans/{id}/csv` accepts the CSV, archives it, and runs the scanner.
- `POST /scans/{id}/complete` finalises counts/status.
- `GET /scans/{id}` and `GET /status` for polling and health.

**Scans** (`/admin/scans`)
- List scan runs with type/status/date filters and per-scan detail.
- `POST /scans/oi` runs an option-chain scan server-side using the configured
  provider (FYERS or Kotak), so the extension is optional.
- `POST /scans/kotak` runs the same pipeline through Kotak.
- `POST /scans/pattern` runs the independent AVWAP pattern scanner on NSE
  futures (timeframes `5`, `15`, `60`, `D`).
- Every scan stores `scanner_version`, the full scanner config JSON, row counts,
  candidate counts, archive metadata, trigger, and error text.

**Candidates** (`/admin/candidates`)
- Paged list with status/direction/symbol filters and repeat-history flags
  (`in_previous_scan`, `in_last_2_days`, `short_to_long`).
- `approve` / `reject` / `publish`. Publishing creates a `published_signals` row
  with entry, target and optional stop-loss.
- `POST /candidates/{id}/context` returns the review context: company/sector
  (from a bundled Nifty snapshot or a configured CSV), the latest NSE
  stock-futures and cash-delivery reference, repeat highlights, and an optional
  Groq-generated summary of those verified facts. When `GROQ_API_KEY` is unset,
  the facts are still returned and `ai_status` is `not_configured`.
- AVWAP detections use a separate list (`/admin/pattern-candidates`) so the OI
  review workflow stays untouched.

**Signals** (`/admin/signals`, `/signals`)
- Admin: list, detail, edit entry/target/stop-loss, cancel, manual close, and
  full price history.
- Users: list, summary, active signals, detail, and price history.
- Statuses: `ACTIVE`, `TARGET_HIT`, `STOPLOSS_HIT`, `EXPIRED`, `CANCELLED`.
- Each signal exposes direction-aware movement from scan price to live price,
  progress toward target, and price freshness.

**Market data** (`/market`)
- `GET /status` — provider, configured/stream state, tracking enabled, active
  signals, last price update.
- `GET /prices/{symbol}` — latest tracked price.
- FYERS OAuth: `GET /fyers/login-url`, `GET /fyers/status`,
  `POST /fyers/exchange`, plus the callback. Tokens are encrypted on disk with a
  Fernet key and never returned in API responses.
- Kotak Neo: REST quotes plus an SFeed WebSocket for live LTPs, authenticated
  with consumer key + mobile/UCC/MPIN/TOTP.

**Performance** (`/admin/performance`)
- Day-wise report: for every scan day and symbol, forward closes and returns at
  D+1 … D+n, best long/short exit inside the window, per-offset averages and win
  rates, coverage state (`COMPLETE`/`PARTIAL`/`PENDING`/`NO_DATA`), benchmark
  comparison, and missing symbols.
- Stock-set switch: all candidates / approved only / not approved.
- Daily candles are cached in `instrument_candles`; a paced backfill job fills
  gaps so reading the report never calls the provider.
- The admin page can export the per-symbol detail as CSV when the
  `performance.export_enabled` setting is on.

**Archives** (`/admin/archives`)
- Every uploaded CSV is stored (local disk or S3/R2), with size, timestamp and
  SHA-256 checksum, and can be downloaded again.

**Users, settings, audit**
- `/admin/users` — create users, change role, activate/deactivate.
- `/admin/settings` — read/write the settings JSON (see §6).
- `/admin/audit` — filterable audit trail of candidate, signal, user, settings,
  token and backfill actions.

**WebSockets**
- `/api/v1/ws/signals?token=…` and `/api/v1/ws/market?token=…`.
- Access token required; supports `ping`/`pong`; broadcasts are throttled.

**Other**
- `GET /health` → `{"status":"ok","database":"ok",…}`.
- In development, an unreachable database no longer aborts startup: the API
  stays up and retries schema/defaults/bootstrap every
  `STARTUP_DB_RETRY_SECONDS`. The price tracker starts only after the first
  successful connection. Production fails fast.

---

### 3.3 Admin console (`admin/`, port 3000)

| Page | What it does |
|---|---|
| **Overview** | Today's scan/candidate/signal counters, pending approvals, target/stop-loss hits, archive count, today's and yesterday's signals |
| **Scans** | Scan-run history, detail, and two manual triggers: OI scan (uses `SCANNER_DATA_PROVIDER`) and AVWAP pattern scan (with live per-symbol progress). A Kotak-specific OI endpoint exists in the API but is not exposed as a separate button. |
| **Candidates** | Review queue with status/direction/symbol filters, repeat badges, market-reference drawer (sector, futures OI, delivery), approve/reject/publish with entry, target, stop-loss |
| **Signals** | Published-signal table, detail drawer, edit entry/target/SL, cancel, close with outcome, price history |
| **Trading Coach** | Animated chat for hedge trade-offs, risk management, and trading education |
| **Performance** | Day-wise forward-return report, coverage, missing symbols, candle backfill, optional CSV download |
| **CSV Archives** | Original uploaded files with size/checksum and download |
| **Users** | Create users, change roles, activate/deactivate |
| **Settings** | Scanner, signal policy, market-data tracking, scan schedule, watchlist, CSV retention, performance export |
| **Audit Log** | Filterable action history with actor, entity and timestamp |

All times are displayed in IST; the API stores UTC.

---

### 3.4 User portal (`user/`, port 3001)

| Page | What it does |
|---|---|
| **Active Signals** | Default landing page after sign-in with direction, symbol, and publish-date filters and progress toward target |
| **History** | All past signals with status/date filters |
| **Signal detail** | Entry, target, stop-loss, live price, movement, freshness, price history |
| **Trading Coach** | Animated chat with suggested questions and follow-up context |

Users have read access to published signals. Signal changes require `ADMIN`.
Both portals send Coach messages through the authenticated `POST /api/v1/coach/chat`
endpoint. Set `GROQ_API_KEY` on FastAPI for live replies.

---

## 4. End-to-end data flow

```text
Extension scan
  → POST /collector/scans                       (PENDING)
  → progress updates                            (RUNNING)
  → POST /collector/scans/{id}/csv
       ├─ archive CSV + SHA-256
       ├─ run versioned scanner
       └─ insert scan_candidates                (PARTIAL/COMPLETED)
  → POST /collector/scans/{id}/complete

Admin review
  → approve / reject candidate
  → publish candidate → published_signals       (ACTIVE)
       └─ initial price history row

Tracker worker
  → poll provider every TRACKING_POLL_SECONDS
  → update current_ltp + price_updated_at
  → persist a snapshot every PRICE_PERSIST_INTERVAL_SECONDS
  → evaluate target/stop-loss
       ├─ hit → status TARGET_HIT / STOPLOSS_HIT + timestamp
       └─ broadcast over WebSocket

Reporting
  → /signals/*            user + admin views
  → /admin/performance    forward returns from cached daily candles
  → /admin/archives       original CSVs
```

### Status vocabulary

| Entity | Values |
|---|---|
| Scan run | `PENDING`, `RUNNING`, `COMPLETED`, `PARTIAL`, `FAILED` |
| Candidate | `PENDING`, `APPROVED`, `REJECTED`, `PUBLISHED`, `EXPIRED` |
| Signal | `ACTIVE`, `TARGET_HIT`, `STOPLOSS_HIT`, `EXPIRED`, `CANCELLED` |
| Price freshness | `LIVE`, `DELAYED`, `STALE`, `UNKNOWN` |
| Performance coverage | `COMPLETE`, `PARTIAL`, `PENDING`, `NO_DATA` |

Freshness is derived from the age of the last price update: `LIVE` within
`max(2 × tracking_poll, 30s)`, `DELAYED` up to `price_stale_after_seconds`, then
`STALE`; no price at all is `UNKNOWN`.

---

## 5. Data model

PostgreSQL, managed by Alembic. Current head: `b7d3e9c14a20`.

| Table | Purpose |
|---|---|
| `users` | Accounts, roles, password hashes, active flag |
| `refresh_tokens` | Hashed refresh tokens with rotation/revocation |
| `collector_tokens` | Hashed extension tokens, active flag, `last_seen_at` |
| `app_settings` | One JSON row per settings section |
| `admin_audit_logs` | Actor, action, entity, before/after payload |
| `scan_runs` | One row per scan, archive metadata, counts, scanner config |
| `scan_candidates` | Filtered OI rows: symbol, direction, score, grade, reason, status |
| `pattern_candidates` | AVWAP detections (separate review queue) |
| `published_signals` | Entry/target/SL, live price, status, timestamps |
| `signal_price_history` | Time series of observed prices and lifecycle events |
| `instrument_candles` | Cached daily/forward candles for performance |
| `candle_backfill_runs` | Progress/state of candle backfills |

Design choices worth knowing:

- Raw option-chain data is **never** stored in Postgres — only the archived CSV
  and the filtered candidates.
- Candidates are unique per `(scan_id, symbol, direction)`.
- Deleting a scan cascades to its candidates; a published signal restricts
  deletion of its candidate.
- Timestamps are UTC (`timestamptz`); business-day windows are computed in IST.

---

## 6. Configuration

### 6.1 Environment (`backend/.env`)

Copy `backend/.env.example` and fill in values. The important ones:

| Variable | Purpose |
|---|---|
| `ENVIRONMENT` | `development` / `production` (production enables fail-fast and stricter validation) |
| `DATABASE_URL` | SQLAlchemy URL, e.g. `postgresql+psycopg://user:pass@host/db?sslmode=require` |
| `STARTUP_DB_RETRY_SECONDS` | Dev-only startup retry interval |
| `JWT_SECRET` | ≥32 chars in production; changing it invalidates all sessions |
| `BOOTSTRAP_ADMIN_*` | Admin created on first startup if missing |
| `COLLECTOR_BOOTSTRAP_TOKEN` | Development collector token |
| `CORS_ORIGINS` | Comma-separated allowed browser origins |
| `STORAGE_BACKEND` | `local` or `s3` |
| `STORAGE_LOCAL_PATH` | Archive root for local storage |
| `STORAGE_MAX_CSV_BYTES` | Upload limit (default 25 MB) |
| `FYERS_*` | App id/secret, redirect URI, encrypted token file/key |
| `KOTAK_*` | Consumer key, mobile, UCC, MPIN, TOTP secret, environment |
| `MARKET_DATA_PROVIDER` | `fyers` or `kotak` for live tracking |
| `GROQ_API_KEY` / `GROQ_MODEL` | Optional LLM summary for the candidate context panel |
| `STOCK_SECTOR_CSV_PATH` | Optional sector CSV (`Symbol` + `Sector`/`Industry`); bundled snapshot is the default |
| `PICK_FUTURES_BHAVCOPY_PATH` / `PICK_DELIVERY_REPORT_PATH` | Optional NSE daily reports for the market-reference cards |
| `SCANNER_DATA_PROVIDER` | `fyers` or `kotak` for server-side OI scans |
| `TRACKING_POLL_SECONDS` | Live-price poll interval |
| `PRICE_PERSIST_INTERVAL_SECONDS` | How often a price snapshot is written |
| `PRICE_STALE_AFTER_SECONDS` | Freshness threshold |
| `PERFORMANCE_*` | Forward days, lookback, pacing, benchmark, symbol cap |
| `PATTERN_*` | AVWAP timeframes, lookback, pacing, instrument master |

### 6.2 Runtime settings (admin → Settings, stored in `app_settings`)

| Section | Keys | Effect |
|---|---|---|
| `scanner` | `enabled`, `long_enabled`, `short_enabled`, `min_grade` | Enable/disable sides and the minimum grade kept |
| `signal_policy` | `allow_publish_without_stop_loss` | Permit publishing with no SL |
| `market_data` | `tracking_enabled`, `persist_interval_seconds`, `stale_after_seconds` | Live tracking on/off and cadence |
| `scan_schedule` | `enabled`, `times`, `timezone` | Default scan times (extension schedules are separate) |
| `watchlist` | `symbols` | Default symbol set for server-side scans |
| `csv_storage` | `retention_enabled`, `retention_days` | Archive retention policy |
| `performance` | `export_enabled` | Show the CSV export button on the Performance tab |

### 6.3 CLI (`backend/`)

```powershell
python -m app.cli create-admin --email you@example.com --password "…"
python -m app.cli create-collector-token --name chrome-extension
python -m app.cli list-collector-tokens
python -m app.cli revoke-collector-token --name chrome-extension
python -m app.cli seed-settings
python -m app.cli show-settings
python -m app.cli generate-fyers-key
python -m app.cli fyers-status
```

Collector tokens are printed **once** at creation; only the hash is stored.

---

## 7. Running locally (Windows)

### 7.1 Database

Two supported options:

- **Neon (current setup)** — put the **direct/unpooled** host in `DATABASE_URL`:

  ```text
  postgresql+psycopg://USER:PASSWORD@ep-xxxx.c-9.us-east-2.aws.neon.tech/neondb?sslmode=require
  ```

  Do **not** use the `-pooler` host unmodified: it sets `search_path=''`, so
  unqualified tables are invisible. Either use the direct host or schema-qualify
  every query. Neon also rejects `options=-csearch_path=public` on the pooler.

- **Local Docker Postgres** — `docker compose up -d db`, then
  `postgresql+psycopg://sensibull:sensibull@127.0.0.1:5432/sensibull`.
  Use `127.0.0.1`, not `localhost` (IPv6 can stall on Windows).

Apply migrations:

```powershell
cd backend
..\.venv\Scripts\python.exe -m alembic upgrade head
```

### 7.2 Backend

```powershell
cd backend
..\.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8000
```

Check `http://127.0.0.1:8000/health`. Interactive API docs are at `/docs`.

### 7.3 Frontends

```powershell
cd admin
npm install
npm run dev          # http://localhost:3000

cd ..\user
npm install
npm run dev -- --port 3001   # http://localhost:3001
```

Both apps read `API_BASE_URL` (default `http://127.0.0.1:8000`). In production,
set `APP_ORIGIN` for the same-origin check and run `npm run build` +
`npm start`.

### 7.4 Extension

Load the repo root unpacked in Chrome (see §3.1), set the backend URL, and press
**Test Connection**.

---

## 8. Security model

- Two roles: `ADMIN` (full control) and `USER` (read published signals).
- Access tokens are short-lived JWTs; refresh tokens are hashed at rest, rotated
  on use, and revocable.
- The web apps store tokens in **HttpOnly, SameSite=Lax** cookies and expose
  only a same-origin BFF. Client JavaScript never sees a token.
- Collector tokens are hashed, revocable, and scoped to ingestion endpoints.
- FYERS access tokens are encrypted at rest with a Fernet key; no plaintext
  fallback. API responses never include the token.
- Login and general API requests are rate-limited per client.
- Production startup refuses placeholder `JWT_SECRET`, short secrets, and `*`
  in `CORS_ORIGINS`.
- Uploaded CSVs are size-capped, checksummed, and stored outside the database.

---

## 9. Testing

```powershell
# Backend: 243 tests (auth, ingestion, scan lifecycle, signals, performance,
# patterns, providers, workers, settings)
cd backend
$env:PYTHONPATH="."
..\.venv\Scripts\python.exe -m pytest tests -q

# Frontend type checks
cd admin; npm run typecheck
cd ..\user; npm run typecheck

# Extension unit + integration helpers
node extension-tests/csv-utils.test.js
$env:API_BASE="http://127.0.0.1:8000"
$env:COLLECTOR_TOKEN="col_…"
node extension-tests/backend-e2e.js
```

The e2e script uploads the sample 213-symbol CSV and creates a real scan row;
run it only against a development database.

---

## 10. Operational notes and limitations

- **One backend worker.** Kotak's SFeed session and the in-process rate limiter
  assume a single process. Running multiple workers/instances opens competing
  provider sessions.
- **Provider sessions are daily.** FYERS OAuth tokens and Kotak TOTP/MPIN
  sessions expire; the admin Settings page shows connection state and lets an
  admin paste a fresh `auth_code`.
- **Market holidays are not errors.** Closed sessions can produce identical or
  zero-change snapshots, so "no candidates" is a valid result.
- **Stale `PENDING` scans** can remain after an interrupted extension run; they
  are harmless but inflate `active_scans`.
- **Timezone discipline.** Store UTC, display IST. Date filters use half-open
  IST day windows.
- **Archive storage is not the database.** Back up the storage volume (or S3
  bucket) alongside Postgres; the database only holds paths and checksums.
- **Candidate context is advisory.** Sector, futures OI and delivery figures come
  from local snapshots/reports; the Groq summary only rephrases verified facts
  and is skipped when no key is configured. None of it changes scanner results.
- **Secrets stay out of git.** `.env`, dumps, local DB files and logs are
  gitignored. Rotate any token that has been pasted into a chat or issue.

---

## 11. Where to read more

| Document | Topic |
|---|---|
| `learn.md` | Beginner walkthrough of the codebase |
| `details.md` | Project summary, stack, challenges |
| `docs/PERFORMANCE_ANALYSIS.md` | Day-wise forward-return methodology |
| `docs/AVWAP_PATTERN_SCANNER.md` | Pattern scanner design and rules |
| `docs/CANDIDATE_HISTORY.md` | Repeat detection and SHORT→LONG flips |
| `docs/LOCAL_WINDOWS_SETUP.md` | Windows + FYERS OAuth setup |
| `sensibull-extension-learning-plan.md` | Extension internals, step by step |
