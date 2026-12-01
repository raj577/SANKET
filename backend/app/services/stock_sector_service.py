"""Resolve stock sectors from local and published Nifty classifications."""

from __future__ import annotations

import csv
from dataclasses import dataclass
from functools import lru_cache
from io import StringIO
from pathlib import Path
from threading import Lock
from time import monotonic
from typing import Literal

import httpx

from app.core.config import get_settings
from app.core.logging import get_logger
from app.market_data.symbols import INDEX_SYMBOLS, identity_symbol

NIFTY_TOTAL_MARKET_CSV = (
    "https://www.niftyindices.com/IndexConstituent/ind_niftytotalmarket_list.csv"
)
# NSE classifications mirrored by EkDost, pinned to the 2026-11-27 revision.
# https://github.com/SandeepMandhan/ekdost-nse-data/blob/c13ce200158ee7deeb3eba02259fc1fdaf4be477/meta/industry.csv
_BUNDLED_CSV = Path(__file__).resolve().parents[1] / "data" / "nifty_stock_sectors.csv"
_CACHE_SECONDS = 24 * 60 * 60
_RETRY_SECONDS = 60
_lock = Lock()
_constituents: dict[str, StockClassification] | None = None
_refresh_at = 0.0
logger = get_logger(__name__)

SectorSource = Literal["configured_csv", "nifty_snapshot", "nifty_reference"]


@dataclass(frozen=True)
class StockClassification:
    company_name: str | None
    sector: str
    source: SectorSource


def _load_constituents(
    path: str | Path | None, source: SectorSource,
) -> dict[str, StockClassification]:
    if path:
        content = Path(path).read_bytes()
    else:
        response = httpx.get(NIFTY_TOTAL_MARKET_CSV, timeout=6, follow_redirects=True)
        response.raise_for_status()
        content = response.content

    reader = csv.DictReader(StringIO(content.decode("utf-8-sig")))
    columns = {name.strip().casefold(): name for name in reader.fieldnames or []}
    symbol_col = columns.get("symbol")
    sector_col = columns.get("sector") or columns.get("industry")
    company_col = columns.get("company name")
    if not symbol_col or not sector_col:
        raise ValueError("Missing symbol or classification column")

    classifications: dict[str, StockClassification] = {}
    for row in reader:
        symbol = identity_symbol(row.get(symbol_col) or "")
        sector = (row.get(sector_col) or "").strip()
        company = (row.get(company_col) or "").strip() if company_col else ""
        if symbol and sector and sector != "-":
            classifications[symbol] = StockClassification(company or None, sector, source)
    if not classifications:
        raise ValueError("No stock classifications in the constituent CSV")
    return classifications


@lru_cache(maxsize=1)
def _bundled_constituents() -> dict[str, StockClassification] | None:
    try:
        return _load_constituents(_BUNDLED_CSV, "nifty_snapshot")
    except (OSError, ValueError, csv.Error):
        logger.error("bundled_stock_classifications_unavailable")
        return None


def _cached_reference(path: str | None) -> dict[str, StockClassification] | None:
    global _constituents, _refresh_at

    with _lock:
        if monotonic() >= _refresh_at:
            try:
                source = "configured_csv" if path else "nifty_reference"
                _constituents = _load_constituents(path, source)
            except (OSError, ValueError, csv.Error, httpx.HTTPError):
                logger.warning("stock_classification_source_unavailable", extra={"source": source})
                _constituents = None
                _refresh_at = monotonic() + _RETRY_SECONDS
            else:
                _refresh_at = monotonic() + _CACHE_SECONDS
        return _constituents


def lookup_sector(
    symbol: str,
) -> tuple[Literal["classified", "unlisted", "unavailable", "index"], StockClassification | None]:
    name = identity_symbol(symbol).removeprefix("NSE:")
    if name in INDEX_SYMBOLS or name.endswith("-INDEX"):
        return "index", None
    name = name.removesuffix("-EQ")

    path = get_settings().stock_sector_csv_path
    reference = _cached_reference(path) if path else None
    if reference and name in reference:
        return "classified", reference[name]

    bundled = _bundled_constituents()
    if bundled and name in bundled:
        return "classified", bundled[name]

    if not path:
        reference = _cached_reference(None)
        if reference and name in reference:
            return "classified", reference[name]

    return ("unlisted", None) if bundled or reference else ("unavailable", None)
