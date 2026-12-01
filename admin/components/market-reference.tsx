import { formatDate, num } from "@/lib/format";
import type { PickMarketReference } from "@/lib/types";

export function MarketReference({ reference }: { reference?: PickMarketReference }) {
  const futures = reference?.futures_open_interest;
  const delivery = reference?.delivery_percent;

  return (
    <section className="market-reference" aria-label="Market reference">
      <div className="market-reference-heading">
        <h3>Market reference</h3>
        <span className="muted small">NSE end-of-day reports</span>
      </div>
      <dl>
        <div>
          <dt>Futures open interest</dt>
          <dd>{futures == null ? "—" : num(futures, 0)}</dd>
          <dd className="muted small">
            {reference?.futures_session ? formatDate(reference.futures_session) : "Report value unavailable"}
          </dd>
        </div>
        <div>
          <dt>Delivery percentage</dt>
          <dd>{delivery == null ? "—" : `${num(delivery, 2)}%`}</dd>
          <dd className="muted small">
            {reference?.delivery_session ? formatDate(reference.delivery_session) : "Report value unavailable"}
          </dd>
        </div>
      </dl>
    </section>
  );
}
