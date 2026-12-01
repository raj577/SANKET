"use client";

import Link from "next/link";

import { Badge, Card, Empty, ErrorText, Spinner, StatCard } from "@/components/ui";
import { formatDate, formatDateTime, istDateString, num, relativeTime, signedPercent, toneForStatus } from "@/lib/format";
import { useApiData } from "@/lib/use-api-data";
import type { DashboardOverview, Page, Scan, Signal } from "@/lib/types";

export default function OverviewPage() {
  const today = istDateString();
  const yesterday = istDateString(1);
  const overview = useApiData<DashboardOverview>("/admin/overview");
  const scans = useApiData<Page<Scan>>("/admin/scans?page=1&page_size=6");
  const latestPublications = useApiData<Page<Signal>>(
    `/admin/signals?page=1&page_size=10&date_from=${today}&date_to=${today}`
  );
  const previousPublications = useApiData<Page<Signal>>(
    `/admin/signals?page=1&page_size=10&date_from=${yesterday}&date_to=${yesterday}`
  );

  const metrics = overview.data;
  const pending = metrics?.pending_approvals;
  const transport = metrics?.stream_transport === "websocket"
    ? "SFeed WebSocket"
    : metrics?.stream_transport === "rest" ? "REST quotes" : null;

  return (
    <>
      <ErrorText error={overview.error || scans.error || latestPublications.error || previousPublications.error} />

      <section className="review-banner" aria-labelledby="review-heading" aria-busy={overview.loading}>
        <div>
          <h2 id="review-heading">Candidate review</h2>
          <div className="review-count">
            {pending === undefined ? (
              <span>{overview.loading ? "Loading queue…" : "Queue status unavailable"}</span>
            ) : (
              <>
                <strong>{num(pending, 0)}</strong>
                <span>awaiting approval</span>
              </>
            )}
          </div>
        </div>
        <Link className="btn review-action" href="/candidates">Review candidates <span aria-hidden="true">↗</span></Link>
      </section>

      <section className="overview-metrics" aria-label="Operations summary" aria-busy={overview.loading}>
        <StatCard
          label="Strategy runs today"
          value={num(metrics?.today_scans, 0)}
          hint={metrics ? `${num(metrics.successful_scans, 0)} completed · ${num(metrics.failed_scans, 0)} failed` : undefined}
        />
        <StatCard label="Successful symbol reads" value={num(metrics?.total_scanned_stocks, 0)} hint="Today’s strategy runs" />
        <StatCard
          label="Candidates today"
          value={num(metrics ? metrics.long_candidates + metrics.short_candidates : null, 0)}
          hint={metrics ? `${num(metrics.long_candidates, 0)} long · ${num(metrics.short_candidates, 0)} short` : undefined}
        />
        <StatCard
          label="Active picks"
          value={num(metrics?.active_signals, 0)}
          hint={metrics ? `${num(metrics.published_signals, 0)} published overall` : undefined}
        />
      </section>

      <div className="operations-grid">
        <LatestScans scans={scans} />
        <div className="operations-side">
          <Card
            title="System status"
            actions={<Link className="btn ghost small" href="/settings">Settings <span aria-hidden="true">↗</span></Link>}
          >
            {overview.loading && !metrics ? (
              <Spinner label="Loading system status" />
            ) : metrics ? (
              <dl className="system-status">
                <div>
                  <dt>Collector authentication</dt>
                  <dd>
                    <ConfigurationBadge status={metrics.collector_status} />
                    <span>The extension uses a collector token.</span>
                  </dd>
                </div>
                <div>
                  <dt>Market data</dt>
                  <dd>
                    <ConfigurationBadge status={metrics.market_data_status} />
                    <span>{[metrics.market_data_provider, transport].filter(Boolean).join(" · ")}</span>
                  </dd>
                </div>
                <div>
                  <dt>Quote freshness</dt>
                  <dd>Measured against the configured polling windows after the first observed price.</dd>
                </div>
              </dl>
            ) : (
              <Empty message="System status is unavailable." />
            )}
          </Card>

          <Card title="Picks and archives">
            <dl className="overview-counts">
              <div><dt>Target hits</dt><dd className="pnl-pos">{num(metrics?.target_hits, 0)}</dd></div>
              <div><dt>Stop-loss hits</dt><dd className="pnl-neg">{num(metrics?.stoploss_hits, 0)}</dd></div>
              <div><dt><Link href="/archives">CSV archives <span aria-hidden="true">↗</span></Link></dt><dd>{num(metrics?.csv_archive_count, 0)}</dd></div>
            </dl>
          </Card>
        </div>
      </div>

      <section className="publication-section" aria-labelledby="publications-heading">
        <header className="publication-header">
          <h2 id="publications-heading">Recent publications</h2>
          <Link className="btn ghost small" href="/signals">View picks <span aria-hidden="true">↗</span></Link>
        </header>
        <div className="split">
          <AdminSignalDayCard title="Today" date={today} signals={latestPublications} />
          <AdminSignalDayCard title="Yesterday" date={yesterday} signals={previousPublications} />
        </div>
      </section>
    </>
  );
}

function ConfigurationBadge({ status }: { status: string }) {
  if (status === "CONFIGURED") return <Badge tone="green">Configured</Badge>;
  if (status === "NOT_CONFIGURED") return <Badge tone="amber">Not configured</Badge>;
  return <Badge>Unknown</Badge>;
}

function LatestScans({ scans }: { scans: ReturnType<typeof useApiData<Page<Scan>>> }) {
  return (
    <Card
      title="Latest runs"
      actions={<Link className="btn ghost small" href="/scans">View runs <span aria-hidden="true">↗</span></Link>}
    >
      {scans.loading && !scans.data ? (
        <Spinner label="Loading scans" />
      ) : scans.data?.items.length ? (
        <div className="table-wrap overview-table-wrap" role="region" aria-label="Recent strategy runs" tabIndex={0}>
          <table aria-label="Latest runs" className="overview-table">
            <thead>
              <tr>
                <th scope="col">Scan</th>
                <th scope="col">Status</th>
                <th scope="col" className="right">Symbols read</th>
                <th scope="col" className="right">LONG</th>
                <th scope="col" className="right">SHORT</th>
              </tr>
            </thead>
            <tbody>
              {scans.data.items.map((scan) => (
                <tr key={scan.id}>
                  <td>
                    <strong>{scan.scan_type === "AVWAP_PATTERN" ? "AVWAP pattern" : "Private strategy"}</strong>
                    <time dateTime={scan.started_at} className="muted small" title={relativeTime(scan.started_at)}>{formatDateTime(scan.started_at)}</time>
                  </td>
                  <td><Badge tone={toneForStatus(scan.status)}>{scan.status.replaceAll("_", " ")}</Badge></td>
                  <td className="right nowrap">{num(scan.successful_symbols, 0)} / {num(scan.total_symbols, 0)}</td>
                  <td className="right">{scan.scan_type === "OI" ? num(scan.long_candidates_count, 0) : "—"}</td>
                  <td className="right">{scan.scan_type === "OI" ? num(scan.short_candidates_count, 0) : "—"}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      ) : (
        <Empty message={scans.error ? "Recent scans are unavailable." : "No scan runs yet."} />
      )}
    </Card>
  );
}

function AdminSignalDayCard({
  title,
  date,
  signals
}: {
  title: string;
  date: string;
  signals: ReturnType<typeof useApiData<Page<Signal>>>;
}) {
  return (
    <Card title={title} actions={<time dateTime={date} className="muted small">{formatDate(date)}</time>}>
      {signals.loading && !signals.data ? (
        <Spinner label={`Loading ${title.toLowerCase()}’s signals`} />
      ) : signals.data?.items.length ? (
        <ul className="publication-list">
          {signals.data.items.map((signal) => (
            <li key={signal.id}>
              <div className="publication-row">
                <div className="flex wrap">
                  <strong>{signal.symbol}</strong>
                  <Badge tone={signal.direction === "LONG" ? "green" : "red"}>{signal.direction}</Badge>
                  {signal.target_reached && signal.status !== "TARGET_HIT" ? <Badge tone="green">Target reached</Badge> : null}
                </div>
                <Badge tone={toneForStatus(signal.status)}>{signal.status.replaceAll("_", " ")}</Badge>
              </div>
              <div className="publication-meta muted small">
                <span>Reference {num(signal.scan_ltp)} → {num(signal.current_ltp)}</span>
                <span>Move {signedPercent(signal.signal_move_percent)}</span>
                <time dateTime={signal.published_at}>{formatDateTime(signal.published_at)}</time>
              </div>
            </li>
          ))}
        </ul>
      ) : (
        <Empty message={signals.error ? "Published picks are unavailable." : `No picks published ${title.toLowerCase()}.`} />
      )}
    </Card>
  );
}
