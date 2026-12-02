"use client";

import { useState } from "react";

import { ExperimentalWatchlist } from "@/components/experimental-watchlist";
import { MarketReference } from "@/components/market-reference";
import { Badge, Card, Empty, ErrorText, Field, Modal, Pagination, Spinner } from "@/components/ui";
import { api, buildQuery } from "@/lib/api";
import { formatDateTime, num, toneForStatus } from "@/lib/format";
import { useApiData } from "@/lib/use-api-data";
import type { Candidate, CandidateHistory, CandidateStockContext, Page, Scan, Signal } from "@/lib/types";

const PAGE_SIZE = 25;

type StockContextRequest = {
  candidate: Candidate;
  request: Promise<CandidateStockContext>;
  data?: CandidateStockContext;
  error?: string;
};

const SECTOR_STATUS = {
  classified: "Unavailable",
  unlisted: "No classification in the available reference data",
  unavailable: "Classification feed unavailable",
  index: "Index without a company sector"
};

const REPEAT_CHOICES: { value: string; label: string; title: string; note: string }[] = [
  { value: "", label: "Any history", title: "No repeat filter", note: "" },
  {
    value: "last_2_scans",
    label: "In last 2 scans",
    title: "The stock also passed the scan run right before this row's scan",
    note: "Showing stocks that also passed the scan immediately before their own. Two scans on the same day count; the previous scan is the closest earlier scan run."
  },
  {
    value: "last_2_days",
    label: "In last 2 scan days",
    title: "The stock also passed a scan on either of the two previous scan days",
    note: "Showing symbols that also appeared on either of the two previous strategy dates."
  },
  {
    value: "short_to_long",
    label: "SHORT → LONG",
    title: "Was SHORT on the previous scan days and is LONG now",
    note: "Showing LONG rows whose latest direction on the two previous scan days was SHORT."
  }
];

const REPEAT_NOTES = Object.fromEntries(
  REPEAT_CHOICES.filter((choice) => choice.note).map((choice) => [choice.value, choice.note])
);

function HistoryCell({ history }: { history?: CandidateHistory | null }) {
  if (!history) return <span className="muted small">—</span>;
  const parts: string[] = [];
  if (history.short_to_long) parts.push("was SHORT on the previous scan days");
  if (history.in_previous_scan) parts.push("also in the previous scan");
  if (history.in_last_2_days) parts.push("also on one of the 2 previous scan days");
  if (!parts.length) return <span className="muted small">—</span>;
  const seen = history.previous_seen_at
    ? ` Last seen ${formatDateTime(history.previous_seen_at)}.`
    : "";
  return (
    <div className="flex" title={`${parts.join("; ")}.${seen}`.trim()}>
      {history.short_to_long ? <Badge tone="amber">SHORT → LONG</Badge> : null}
      {history.in_previous_scan ? <Badge tone="blue">2 scans</Badge> : null}
      {history.in_last_2_days ? <Badge tone="blue">2 days</Badge> : null}
    </div>
  );
}

export default function CandidatesPage() {
  const [scanId, setScanId] = useState("");
  const [direction, setDirection] = useState("");
  const [status, setStatus] = useState("PENDING");
  const [symbol, setSymbol] = useState("");
  const [repeat, setRepeat] = useState("");
  const [page, setPage] = useState(1);

  const [actionError, setActionError] = useState<string | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [stockContext, setStockContext] = useState<StockContextRequest | null>(null);

  const [publishCandidate, setPublishCandidate] = useState<Candidate | null>(null);
  const [entry, setEntry] = useState("");
  const [target, setTarget] = useState("");
  const [stopLoss, setStopLoss] = useState("");
  const [publishError, setPublishError] = useState<string | null>(null);
  const [publishing, setPublishing] = useState(false);

  const [rejectCandidate, setRejectCandidate] = useState<Candidate | null>(null);
  const [rejectReason, setRejectReason] = useState("");
  const [rejectError, setRejectError] = useState<string | null>(null);

  const scans = useApiData<Page<Scan>>("/admin/scans?page=1&page_size=100");
  const path = `/admin/candidates${buildQuery({
    page,
    page_size: PAGE_SIZE,
    scan_id: scanId,
    direction,
    status,
    symbol,
    repeat
  })}`;
  const { data, loading, error, reload } = useApiData<Page<Candidate>>(path);

  function resetPage() {
    setPage(1);
  }

  function openStockContext(candidate: Candidate) {
    const request = api.post<CandidateStockContext>(`/admin/candidates/${candidate.id}/context`);
    setStockContext({ candidate, request });
    void request.then(
      (data) => setStockContext((current) => current?.request === request ? { ...current, data } : current),
      (error: unknown) => setStockContext((current) => current?.request === request
        ? { ...current, error: error instanceof Error && error.message ? error.message : "Could not load stock context." }
        : current)
    );
  }

  async function approve(candidate: Candidate) {
    setBusyId(candidate.id);
    setActionError(null);
    setMessage(null);
    try {
      await api.post(`/admin/candidates/${candidate.id}/approve`);
      setMessage(`${candidate.symbol} ${candidate.direction} approved. It is now available under the APPROVED filter for publishing.`);
      setStatus("APPROVED");
      setPage(1);
      reload();
    } catch (err) {
      setActionError(err instanceof Error ? err.message : "Approval failed");
    } finally {
      setBusyId(null);
    }
  }

  function openPublish(candidate: Candidate) {
    const ltp = Number(candidate.scan_ltp);
    const isLong = candidate.direction === "LONG";
    setPublishCandidate(candidate);
    setEntry(String(ltp));
    setTarget((ltp * (isLong ? 1.05 : 0.95)).toFixed(2));
    setStopLoss((ltp * (isLong ? 0.98 : 1.02)).toFixed(2));
    setPublishError(null);
  }

  async function submitPublish(event: React.FormEvent) {
    event.preventDefault();
    if (!publishCandidate) return;
    setPublishing(true);
    setPublishError(null);
    try {
      const signal = await api.post<Signal>(`/admin/candidates/${publishCandidate.id}/publish`, {
        entry_price: entry,
        target_price: target,
        stop_loss: stopLoss.trim() === "" ? null : stopLoss
      });
      setMessage(
        `${signal.symbol} ${signal.direction} published as ACTIVE. Signal ${signal.id.slice(0, 8)}.`
      );
      setPublishCandidate(null);
      reload();
    } catch (err) {
      setPublishError(err instanceof Error ? err.message : "Publish failed");
    } finally {
      setPublishing(false);
    }
  }

  async function submitReject(event: React.FormEvent) {
    event.preventDefault();
    if (!rejectCandidate) return;
    setRejectError(null);
    try {
      await api.post(`/admin/candidates/${rejectCandidate.id}/reject`, {
        reason: rejectReason.trim() || null
      });
      setMessage(`${rejectCandidate.symbol} ${rejectCandidate.direction} rejected.`);
      setRejectCandidate(null);
      setRejectReason("");
      reload();
    } catch (err) {
      setRejectError(err instanceof Error ? err.message : "Rejection failed");
    }
  }

  return (
    <div className="operations-grid">
      {message ? <div className="success-text" style={{ gridColumn: "1 / -1" }}>{message}</div> : null}
      <Card
        title="Candidates"
        actions={
          <button className="btn ghost small" onClick={reload}>
            Refresh
          </button>
        }
      >
        <div className="filters" style={{ marginBottom: 14 }}>
          <Field label="Scan">
            <select value={scanId} onChange={(event) => { setScanId(event.target.value); resetPage(); }}>
              <option value="">All scans</option>
              {scans.data?.items.map((scan) => (
                <option key={scan.id} value={scan.id}>
                  {formatDateTime(scan.started_at)} · {scan.status}
                </option>
              ))}
            </select>
          </Field>
          <Field label="Direction">
            <select value={direction} onChange={(event) => { setDirection(event.target.value); resetPage(); }}>
              <option value="">Both</option>
              <option value="LONG">LONG</option>
              <option value="SHORT">SHORT</option>
            </select>
          </Field>
          <Field label="Status">
            <select value={status} onChange={(event) => { setStatus(event.target.value); resetPage(); }}>
              <option value="">All</option>
              {["PENDING", "APPROVED", "REJECTED", "PUBLISHED", "EXPIRED"].map((option) => (
                <option key={option} value={option}>{option}</option>
              ))}
            </select>
          </Field>
          <Field label="Symbol" hint="Contains">
            <input value={symbol} onChange={(event) => { setSymbol(event.target.value.toUpperCase()); resetPage(); }} placeholder="WIPRO" />
          </Field>
          <Field label="Repeats" hint="Across scans">
            <select
              value={repeat}
              onChange={(event) => { setRepeat(event.target.value); resetPage(); }}
              title={REPEAT_CHOICES.find((choice) => choice.value === repeat)?.title}
            >
              {REPEAT_CHOICES.map((choice) => (
                <option key={choice.value || "any"} value={choice.value}>{choice.label}</option>
              ))}
            </select>
          </Field>
        </div>

        {REPEAT_NOTES[repeat] ? (
          <p className="muted small" style={{ margin: "-4px 0 12px" }}>{REPEAT_NOTES[repeat]}</p>
        ) : null}

        <ErrorText error={error || actionError} />

        {loading && !data ? (
          <Spinner label="Loading candidates" />
        ) : data && data.items.length > 0 ? (
          <>
            <div className="table-wrap">
              <table>
                <thead>
                  <tr>
                    <th>Symbol</th>
                    <th>Direction</th>
                    <th>History</th>
                    <th className="right">Reference price</th>
                    <th>Status</th>
                    <th />
                  </tr>
                </thead>
                <tbody>
                  {data.items.map((candidate) => (
                    <tr key={candidate.id}>
                      <td className="nowrap">
                        <strong>{candidate.symbol}</strong>
                        <button
                          type="button"
                          className="stock-context-trigger"
                          aria-label={`Stock context for ${candidate.symbol}`}
                          onClick={() => openStockContext(candidate)}
                        >
                          Stock context
                        </button>
                      </td>
                      <td>
                        <Badge tone={candidate.direction === "LONG" ? "green" : "red"}>
                          {candidate.direction}
                        </Badge>
                      </td>
                      <td><HistoryCell history={candidate.history} /></td>
                      <td className="right">{num(candidate.scan_ltp)}</td>
                      <td><Badge tone={toneForStatus(candidate.status)}>{candidate.status}</Badge></td>
                      <td className="nowrap">
                        <div className="flex">
                          {candidate.status !== "PUBLISHED" && candidate.status !== "EXPIRED" ? (
                            <>
                              <button
                                className="btn ghost small"
                                disabled={busyId === candidate.id || candidate.status === "APPROVED"}
                                onClick={() => approve(candidate)}
                                title={candidate.status === "APPROVED" ? "Already approved" : "Approve"}
                              >
                                Approve
                              </button>
                              <button
                                className="btn danger small"
                                onClick={() => { setRejectCandidate(candidate); setRejectReason(""); setRejectError(null); }}
                              >
                                Reject
                              </button>
                              {candidate.status === "APPROVED" ? (
                                <button className="btn small" onClick={() => openPublish(candidate)}>
                                  Publish
                                </button>
                              ) : null}
                            </>
                          ) : (
                            <span className="muted small">Published</span>
                          )}
                        </div>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <Pagination page={page} pageSize={PAGE_SIZE} total={data.total} onChange={setPage} />
          </>
        ) : (
          <Empty message="No candidates match these filters." />
        )}
      </Card>
      <ExperimentalWatchlist key={scanId} scanId={scanId} direction={direction} symbol={symbol} />

      <Modal
        open={Boolean(stockContext)}
        title={stockContext ? `${stockContext.candidate.symbol} stock context` : "Stock context"}
        onClose={() => setStockContext(null)}
      >
        {stockContext?.error ? (
          <>
            <ErrorText error={stockContext.error} />
            <button type="button" className="btn ghost small stock-context-retry" onClick={() => openStockContext(stockContext.candidate)}>
              Retry
            </button>
          </>
        ) : stockContext?.data ? (
          <StockContextDetails context={stockContext.data} />
        ) : (
          <div role="status"><Spinner label="Loading stock context" /></div>
        )}
      </Modal>

      <Modal
        open={Boolean(publishCandidate)}
        title={publishCandidate ? `Publish ${publishCandidate.symbol} ${publishCandidate.direction}` : "Publish"}
        onClose={() => setPublishCandidate(null)}
      >
        {publishCandidate ? (
          <form onSubmit={submitPublish}>
            <div className="muted small" style={{ marginBottom: 12 }}>
              Reference price {num(publishCandidate.scan_ltp)}
            </div>
            <div className="form-grid">
              <Field label="Entry price">
                <input type="number" step="0.0001" min="0.0001" value={entry} onChange={(event) => setEntry(event.target.value)} required />
              </Field>
              <Field
                label="Target"
                hint={publishCandidate.direction === "LONG" ? "Must be above entry" : "Must be below entry"}
              >
                <input type="number" step="0.0001" min="0.0001" value={target} onChange={(event) => setTarget(event.target.value)} required />
              </Field>
              <Field
                label="Stop-loss"
                hint={publishCandidate.direction === "LONG" ? "Below entry" : "Above entry"}
              >
                <input type="number" step="0.0001" min="0.0001" value={stopLoss} onChange={(event) => setStopLoss(event.target.value)} />
              </Field>
            </div>
            <ErrorText error={publishError} />
            <div className="muted small" style={{ marginTop: 10 }}>
              Publishing activates FYERS price tracking. No current price is shown until a live quote is observed.
            </div>
            <div className="modal-foot" style={{ padding: "14px 0 0", border: "none" }}>
              <button type="button" className="btn ghost" onClick={() => setPublishCandidate(null)}>Cancel</button>
              <button type="submit" className="btn" disabled={publishing}>
                {publishing ? "Publishing…" : "Publish signal"}
              </button>
            </div>
          </form>
        ) : null}
      </Modal>

      <Modal
        open={Boolean(rejectCandidate)}
        title={rejectCandidate ? `Reject ${rejectCandidate.symbol} ${rejectCandidate.direction}` : "Reject"}
        onClose={() => setRejectCandidate(null)}
      >
        {rejectCandidate ? (
          <form onSubmit={submitReject}>
            <Field label="Reason (optional)">
              <textarea value={rejectReason} onChange={(event) => setRejectReason(event.target.value)} placeholder="Why is this candidate rejected?" />
            </Field>
            <ErrorText error={rejectError} />
            <div className="modal-foot" style={{ padding: "14px 0 0", border: "none" }}>
              <button type="button" className="btn ghost" onClick={() => setRejectCandidate(null)}>Cancel</button>
              <button type="submit" className="btn danger">Reject candidate</button>
            </div>
          </form>
        ) : null}
      </Modal>
    </div>
  );
}

function StockContextDetails({ context }: { context: CandidateStockContext }) {
  return (
    <div className="stock-context-details">
      <dl className="stock-context-sector">
        {context.company_name ? (
          <div>
            <dt>Company</dt>
            <dd>{context.company_name}</dd>
          </div>
        ) : null}
        <div>
          <dt>Sector</dt>
          <dd>{context.sector ?? SECTOR_STATUS[context.sector_status]}</dd>
          {context.sector ? (
            <dd className="muted small">
              {context.sector_source === "configured_csv" ? "Configured classification file" : (
                <a href="https://www.niftyindices.com/indices/equity/broad-based-indices/nifty-total-market" target="_blank" rel="noreferrer">
                  {context.sector_source === "nifty_snapshot" ? "Nifty Total Market snapshot" : "Nifty Indices classification"}
                </a>
              )}
            </dd>
          ) : null}
        </div>
      </dl>
      <MarketReference reference={context.market_reference} />
      <section aria-labelledby="stock-history-heading">
        <h3 id="stock-history-heading">{context.ai_status === "ready" ? "Strategy history · Groq highlights" : "Strategy history"}</h3>
        <ul>
          {context.highlights.map((highlight) => <li key={highlight}>{highlight}</li>)}
        </ul>
        {context.previous_seen_at ? (
          <p className="muted small">
            Earlier appearance <time dateTime={context.previous_seen_at}>{formatDateTime(context.previous_seen_at)} IST</time>
          </p>
        ) : null}
      </section>
      {context.ai_status === "not_configured" ? (
        <p className="muted small">Set GROQ_API_KEY on the backend to enable Groq highlights.</p>
      ) : context.ai_status === "unavailable" ? (
        <p className="muted small">Groq is temporarily unavailable. Showing recorded scan facts.</p>
      ) : null}
    </div>
  );
}
