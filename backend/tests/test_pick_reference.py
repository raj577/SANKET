"""Market reference cards publish dated source values, with no inferred values."""

from datetime import date
from zipfile import ZipFile

from app.core.config import get_settings
from app.market_data.pick_reference import reference_for


def test_pick_reference_reads_nse_stock_futures_and_equity_delivery(tmp_path, monkeypatch):
    futures = tmp_path / "futures.csv.zip"
    with ZipFile(futures, "w") as archive:
        archive.writestr(
            "futures.csv",
            "TradDt,TckrSymb,FinInstrmTp,OpnIntrst\n"
            "2026-11-27,WIPRO,STF,1000\n"
            "2026-11-30,WIPRO,STF,1200\n"
            "2026-11-30,WIPRO,STF,350\n"
            "2026-11-30,WIPRO,STO,30000\n"
            "2026-11-30,NIFTY,IDF,34000\n",
        )
    delivery = tmp_path / "delivery.csv"
    delivery.write_text(
        " SYMBOL , SERIES , DATE1 , DELIV_PER \n"
        "WIPRO,EQ,28-NOV-2026,35.99\n"
        "WIPRO,EQ,30-NOV-2026,46.25\n"
        "WIPRO,BE,30-NOV-2026,80\n"
        "WIPRO,EQ,01-DEC-2026,NaN\n"
        "SBIN,EQ,30-NOV-2026,0\n",
        encoding="utf-8",
    )
    settings = get_settings()
    monkeypatch.setattr(settings, "pick_futures_bhavcopy_path", str(futures))
    monkeypatch.setattr(settings, "pick_delivery_report_path", str(delivery))

    reference = reference_for("NSE:WIPRO-EQ")
    assert reference.futures_open_interest == 1550
    assert reference.delivery_percent == 46.25
    assert reference.futures_session == reference.delivery_session == date(2026, 11, 30)
    assert reference_for("SBIN").delivery_percent == 0
    assert reference_for("SBIN").futures_open_interest is None
    assert reference_for("NIFTY").futures_open_interest is None


def test_missing_or_malformed_reports_leave_reference_values_unavailable(tmp_path, monkeypatch):
    delivery = tmp_path / "delivery.csv"
    delivery.write_text("unrecognized,columns\nWIPRO,45\n", encoding="utf-8")
    settings = get_settings()
    monkeypatch.setattr(settings, "pick_futures_bhavcopy_path", str(tmp_path / "missing.zip"))
    monkeypatch.setattr(settings, "pick_delivery_report_path", str(delivery))
    assert all(value is None for value in reference_for("WIPRO").model_dump().values())
