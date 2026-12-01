"""Join imported NSE stock-futures and cash delivery reports by symbol."""

from __future__ import annotations

import csv
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import date, datetime
from decimal import Decimal, InvalidOperation
from functools import lru_cache
from io import TextIOWrapper
from pathlib import Path
from zipfile import BadZipFile, ZipFile

from app.core.config import get_settings
from app.core.logging import get_logger
from app.market_data.symbols import INDEX_SYMBOLS, identity_symbol
from app.schemas.market_reference import PickMarketReference

_MAX_REPORT_BYTES = 64 * 1024 * 1024
logger = get_logger(__name__)


@contextmanager
def _report_text(path: Path):
    if path.suffix.lower() != ".zip":
        with path.open(encoding="utf-8-sig", newline="") as stream:
            yield stream
        return

    with ZipFile(path) as archive:
        reports = [
            member for member in archive.infolist()
            if not member.is_dir() and member.filename.lower().endswith(".csv")
        ]
        if len(reports) != 1 or reports[0].file_size > _MAX_REPORT_BYTES:
            raise ValueError("Expected one bounded CSV in the report archive")
        with archive.open(reports[0]) as raw, TextIOWrapper(raw, encoding="utf-8-sig", newline="") as stream:
            yield stream


def _rows(stream, required: set[str]) -> Iterator[dict[str, str]]:
    reader = csv.DictReader(stream)
    columns = {field.strip().casefold(): field for field in reader.fieldnames or []}
    if not required <= columns.keys():
        raise ValueError("Missing columns in the market report")
    for row in reader:
        yield {name: (row.get(columns[name]) or "").strip() for name in required}


def _session(value: str) -> date:
    try:
        return date.fromisoformat(value)
    except ValueError:
        return datetime.strptime(value, "%d-%b-%Y").date()


@lru_cache(maxsize=8)
def _read_report(
    path: Path, revision: tuple[int, int, int], kind: str,
) -> dict[str, tuple[date, int | float]]:
    del revision  # Changes to the file invalidate the cached parse.
    result: dict[str, tuple[date, int | float]] = {}
    is_futures = kind == "futures"
    fields = (
        {"traddt", "tckrsymb", "fininstrmtp", "opnintrst"}
        if is_futures
        else {"date1", "symbol", "series", "deliv_per"}
    )
    try:
        with _report_text(path) as stream:
            for row in _rows(stream, fields):
                if is_futures and row["fininstrmtp"].upper() != "STF":
                    continue
                if not is_futures and row["series"].upper() != "EQ":
                    continue
                symbol = identity_symbol(row["tckrsymb" if is_futures else "symbol"])
                try:
                    session = _session(row["traddt" if is_futures else "date1"])
                    raw = row["opnintrst" if is_futures else "deliv_per"]
                    value = Decimal(raw.rstrip("%"))
                    if not value.is_finite() or value < 0:
                        continue
                    if is_futures and value != value.to_integral_value():
                        continue
                    if not is_futures and value > 100:
                        continue
                    measurement = int(value) if is_futures else float(value)
                except (InvalidOperation, ValueError):
                    continue
                if not symbol:
                    continue
                previous = result.get(symbol)
                if previous and session < previous[0]:
                    continue
                if is_futures and previous and session == previous[0]:
                    measurement = int(previous[1]) + int(measurement)
                result[symbol] = session, measurement
    except (BadZipFile, OSError, ValueError, csv.Error):
        logger.warning("pick_market_reference_invalid", extra={"report_kind": kind})
        return {}
    return result


def _lookup(configured_path: str | None, kind: str, symbol: str) -> tuple[date, int | float] | None:
    if not configured_path:
        return None
    path = Path(configured_path)
    try:
        stat = path.stat()
    except OSError:
        return None
    if stat.st_size > _MAX_REPORT_BYTES or not path.is_file():
        return None
    revision = stat.st_mtime_ns, stat.st_ctime_ns, stat.st_size
    return _read_report(path, revision, kind).get(symbol)


def reference_for(symbol: str) -> PickMarketReference:
    name = identity_symbol(symbol).removeprefix("NSE:").removesuffix("-EQ")
    if name in INDEX_SYMBOLS or name.endswith("-INDEX"):
        return PickMarketReference()

    settings = get_settings()
    futures = _lookup(settings.pick_futures_bhavcopy_path, "futures", name)
    delivery = _lookup(settings.pick_delivery_report_path, "delivery", name)
    return PickMarketReference(
        futures_session=futures[0] if futures else None,
        futures_open_interest=int(futures[1]) if futures else None,
        delivery_session=delivery[0] if delivery else None,
        delivery_percent=float(delivery[1]) if delivery else None,
    )
