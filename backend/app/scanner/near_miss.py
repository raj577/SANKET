"""Read-only experimental watchlist for OI scans."""
from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Literal

import numpy as np
import pandas as pd

from app.models.enums import Direction
from app.scanner.engine import LONG_COLUMNS, SHORT_COLUMNS, _long_checks, _prepare, _short_checks
from app.scanner.scoring import DEFAULT_CONFIG, ScannerConfig


@dataclass(frozen=True)
class NearMiss:
    symbol: str
    direction: Direction
    target_option_type: Literal["CE", "PE"]
    target_strike: float | None


def _strongest_written_strikes(rows: pd.DataFrame, prefix: str, suffix: str) -> pd.Series:
    depth_pattern = re.compile(rf"{prefix}_ITM([1-9][0-9]*)_{suffix}")
    depths = sorted(
        int(match[1]) for column in rows.columns if (match := depth_pattern.fullmatch(column))
    )
    strongest = pd.Series(0.0, index=rows.index)
    strikes = pd.Series(np.nan, index=rows.index)
    for depth in depths:
        change = pd.to_numeric(rows[f"{prefix}_ITM{depth}_{suffix}"], errors="coerce")
        better = np.isfinite(change) & change.gt(strongest)
        strike_column = f"{prefix}_ITM{depth}_Strike"
        if strike_column in rows:
            strike = pd.to_numeric(rows[strike_column], errors="coerce")
            strikes.loc[better] = strike.where(np.isfinite(strike) & strike.gt(0))
        else:
            strikes.loc[better] = np.nan
        strongest.loc[better] = change
    return strikes


def scan_near_misses(
    frame: pd.DataFrame,
    config: ScannerConfig = DEFAULT_CONFIG,
    *,
    candidate_symbols: set[str] | None = None,
) -> list[NearMiss]:
    if "Symbol" not in frame:
        return []

    # Multi-day uploads concatenate each day's rows in order.
    rows = frame.assign(Symbol=frame["Symbol"].astype(str).str.strip())
    rows = rows.drop_duplicates(subset="Symbol", keep="last").reset_index(drop=True)
    if candidate_symbols:
        rows = rows.loc[~rows["Symbol"].str.slice(0, 32).isin(candidate_symbols)]

    results: list[NearMiss] = []
    for direction in Direction:
        if direction == Direction.LONG:
            if not config.long_enabled:
                continue
            columns, check, relaxed = LONG_COLUMNS, _long_checks, "CE_OTM1_CallOI"
            prefix, suffix, option_type = "PE", "PutOI", "CE"
        else:
            if not config.short_enabled:
                continue
            columns, check, relaxed = SHORT_COLUMNS, _short_checks, "ATM_PutOI"
            prefix, suffix, option_type = "CE", "CallOI", "PE"

        data, _ = _prepare(rows, columns, direction.value)
        if data is None or data.empty:
            continue
        required, confirmations = check(data)
        matches = data.loc[
            ~required[relaxed]
            & required.drop(columns=relaxed).all(axis=1)
            & confirmations.ge(config.confirmation_minimum)
        ].sort_values("Symbol")
        targets = _strongest_written_strikes(rows.loc[matches.index], prefix, suffix)
        for row in matches.itertuples():
            strike = targets.at[row.Index]
            results.append(
                NearMiss(
                    symbol=row.Symbol,
                    direction=direction,
                    target_option_type=option_type,
                    target_strike=float(strike) if pd.notna(strike) else None,
                )
            )
    return results
