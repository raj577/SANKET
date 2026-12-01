"use client";

import Link from "next/link";

import { Badge, Card, Empty, ErrorText, Spinner, StatCard } from "@/components/ui";
import { formatDate, formatDateTime, istDateString, num, relativeTime, signedPercent, toneForFreshness, toneForStatus } from "@/lib/format";
import { useApiData } from "@/lib/use-api-data";
import type { Page, Signal, SignalSummary } from "@/lib/types";

const OUTCOMES = [
  { key: "target_hit", label: "Target hit", tone: "green" },
  { key: "stoploss_hit", label: "Stop-loss hit", tone: "red" },
  { key: "expired", label: "Expired", tone: "amber" },
  { key: "cancelled", label: "Cancelled", tone: "gray" }
] as const;

function percentTone(value: number | null) {
  if (value === null || value === 0) return "";
  return value > 0 ? "pnl-pos" : "pnl-neg";
}

export default function OverviewPage() {
  const today = istDateString();
  const yesterday = istDateString(1);
  const summary = useApiData<SignalSummary>("/signals/summary");
  const active = useApiData<Page<Signal>>("/signals/active?page=1&page_size=5");
  const todaysSignals = useApiData<Page<Signal>>(
    `/signals?page=1&page_size=10&date_from=${today}&date_to=${today}`
  );
  const yesterdaysSignals = useApiData<Page<Signal>>(
    `/signals?page=1&page_size=10&date_from=${yesterday}&date_to=${yesterday}`
  );

  const lastQuote = summary.data?.last_price_update;

  return (
    <>
      <ErrorText error={summary.error || active.error || todaysSignals.error || yesterdaysSignals.error} />

      <section className="overview-summary" aria-label="Signal summary" aria-busy={summary.loading}>
        <StatCard label="Active picks" value={summary.data?.active ?? "—"} hint="Currently tracked" />
        <StatCard
          label="Published today"
          value={summary.data?.today_published ?? "—"}
          hint={summary.data ? `Target hits today · ${summary.data.target_hits_today}` : undefined}
        />
        <StatCard
          label="Published yesterday"
          value={summary.data?.yesterday_published ?? "—"}
          hint={summary.data ? `Target hits yesterday · ${summary.data.target_hits_yesterday}` : undefined}
        />
        <StatCard label="Total published" value={summary.data?.total ?? "—"} hint="All time" />
      </section>

      <div className="overview-grid">
        <Card
          className="active-overview"
          title="Latest active picks"
          actions={<Link className="btn ghost small" href="/active">View all <span aria-hidden="true">↗</span></Link>}
        >
          {active.loading && !active.data ? (
            <Spinner label="Loading signals" />
          ) : active.data?.items.length ? (
            <ActiveSignalTable signals={active.data.items} />
          ) : (
            <Empty message={active.error ? "Active picks are unavailable." : "No active picks right now."} />
          )}
        </Card>

        <Card title="Signal outcomes" className="outcome-card">
          {summary.loading && !summary.data ? (
            <Spinner label="Loading outcomes" />
          ) : summary.data ? (
            <SignalOutcomes summary={summary.data} />
          ) : (
            <Empty message="Signal outcomes are unavailable." />
          )}
          <div className="quote-status">
            <span>Latest active-pick quote</span>
            {lastQuote ? (
              <time dateTime={lastQuote} title={relativeTime(lastQuote)}>{formatDateTime(lastQuote)} IST</time>
            ) : (
              <strong>{summary.loading ? "Loading…" : summary.data ? "No quote observed" : "Unavailable"}</strong>
            )}
          </div>
        </Card>
      </div>

      <div className="activity-section">
        <header className="activity-header">
          <h2>Recent publications</h2>
          <Link className="btn ghost small" href="/history">View history <span aria-hidden="true">↗</span></Link>
        </header>
        <div className="split">
          <SignalDayCard title="Today" date={today} signals={todaysSignals} />
          <SignalDayCard title="Yesterday" date={yesterday} signals={yesterdaysSignals} />
        </div>
      </div>
    </>
  );
}

function ActiveSignalTable({ signals }: { signals: Signal[] }) {
  return (
    <div className="table-wrap overview-table-wrap picks-reveal">
      <table role="table" aria-label="Latest active picks" className="overview-table">
        <thead role="rowgroup">
          <tr role="row">
            <th role="columnheader" scope="col">Symbol</th>
            <th role="columnheader" scope="col">Side</th>
            <th role="columnheader" scope="col" className="right">Reference price</th>
            <th role="columnheader" scope="col" className="right">Latest LTP</th>
            <th role="columnheader" scope="col" className="right">Move</th>
            <th role="columnheader" scope="col" className="right">P&amp;L</th>
            <th role="columnheader" scope="col">Quote</th>
          </tr>
        </thead>
        <tbody role="rowgroup">
          {signals.map((signal) => (
            <tr role="row" key={signal.id}>
              <th role="rowheader" scope="row">
                <Link href={`/signals/${signal.id}`} className="symbol-link">{signal.symbol} <span aria-hidden="true">↗</span></Link>
              </th>
              <td role="cell" className="overview-side">
                <Badge tone={signal.direction === "LONG" ? "green" : "red"}>{signal.direction}</Badge>
              </td>
              <td role="cell" className="right">
                <span className="mobile-cell-label" aria-hidden="true">Reference price</span>{num(signal.scan_ltp)}
              </td>
              <td role="cell" className="right">
                <span className="mobile-cell-label" aria-hidden="true">Latest LTP</span>{num(signal.current_ltp)}
              </td>
              <td role="cell" className={`right ${percentTone(signal.signal_move_percent)}`}>
                <span className="mobile-cell-label" aria-hidden="true">Move</span>{signedPercent(signal.signal_move_percent)}
              </td>
              <td role="cell" className={`right ${percentTone(signal.pnl_percent)}`}>
                <span className="mobile-cell-label" aria-hidden="true">P&amp;L</span>{signedPercent(signal.pnl_percent)}
              </td>
              <td role="cell" className="overview-quote">
                <Badge tone={toneForFreshness(signal.price_freshness)}>{signal.price_freshness}</Badge>
                <span className="muted small">{signal.price_updated_at ? relativeTime(signal.price_updated_at) : "No quote"}</span>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function SignalOutcomes({ summary }: { summary: SignalSummary }) {
  return (
    <div className="outcome-body">
      <div className="outcome-track" aria-hidden="true">
        {OUTCOMES.filter(({ key }) => summary[key] > 0).map(({ key, tone }) => (
          <span key={key} className={`outcome-${tone}`} style={{ flexGrow: summary[key] }} />
        ))}
      </div>
      <dl className="outcome-list">
        {OUTCOMES.map(({ key, label, tone }) => (
          <div key={key}>
            <dt><span className={`outcome-${tone}`} aria-hidden="true" />{label}</dt>
            <dd>{num(summary[key], 0)}</dd>
          </div>
        ))}
      </dl>
    </div>
  );
}

function SignalDayCard({
  title,
  date,
  signals
}: {
  title: string;
  date: string;
  signals: ReturnType<typeof useApiData<Page<Signal>>>;
}) {
  return (
    <Card title={title} className="publication-card" actions={<time dateTime={date} className="muted small">{formatDate(date)}</time>}>
      {signals.loading && !signals.data ? (
        <Spinner label={`Loading ${title.toLowerCase()}'s signals`} />
      ) : signals.data?.items.length ? (
        <ul className="publication-list">
          {signals.data.items.map((signal) => (
            <li key={signal.id}>
              <Link href={`/signals/${signal.id}`} className="publication-item">
                <div className="publication-item-head">
                  <div className="flex wrap">
                    <strong>{signal.symbol}</strong>
                    <Badge tone={signal.direction === "LONG" ? "green" : "red"}>{signal.direction}</Badge>
                    {signal.target_reached && signal.status !== "TARGET_HIT" ? <Badge tone="green">Target reached</Badge> : null}
                  </div>
                  <Badge tone={toneForStatus(signal.status)}>{signal.status.replaceAll("_", " ")}</Badge>
                </div>
                <div className="publication-item-meta muted small">
                  <span>Reference {num(signal.scan_ltp)} → {num(signal.current_ltp)}</span>
                  <span className={percentTone(signal.signal_move_percent)}>Move {signedPercent(signal.signal_move_percent)}</span>
                  <time dateTime={signal.published_at}>{formatDateTime(signal.published_at)}</time>
                </div>
              </Link>
            </li>
          ))}
        </ul>
      ) : (
        <Empty message={signals.error ? "Published picks are unavailable." : `No picks published ${title.toLowerCase()}.`} />
      )}
    </Card>
  );
}
