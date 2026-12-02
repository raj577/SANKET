import { Badge, Card, Empty, ErrorText, Spinner } from "@/components/ui";
import { buildQuery } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { useApiData } from "@/lib/use-api-data";

interface ExperimentalWatchlistResponse {
  scan_id: string | null;
  started_at: string | null;
  available: boolean;
  items: {
    symbol: string;
    direction: "LONG" | "SHORT";
    target_option_type: "CE" | "PE";
    target_strike: number | null;
  }[];
}

const strikeFormat = new Intl.NumberFormat("en-IN", { maximumFractionDigits: 4 });

export function ExperimentalWatchlist({
  scanId,
  direction,
  symbol
}: {
  scanId: string;
  direction: string;
  symbol: string;
}) {
  const path = `/admin/experimental-watchlist${buildQuery({ scan_id: scanId })}`;
  const { data, error, loading, reload } = useApiData<ExperimentalWatchlistResponse>(path);
  const search = symbol.trim().toUpperCase();
  const items = data?.items.filter((row) =>
    (!direction || row.direction === direction) && (!search || row.symbol.includes(search))
  ) ?? [];

  return (
    <Card
      title="Experimental watchlist"
      actions={<button type="button" className="btn ghost small" onClick={reload}>Refresh</button>}
    >
      {error ? (
        <ErrorText error={error} />
      ) : loading && !data ? (
        <Spinner label="Loading experimental watchlist" />
      ) : !data?.scan_id ? (
        <Empty message={scanId ? "No processed OI results for this scan." : "No processed OI scans available."} />
      ) : (
        <div>
          <div className="muted small">
            {scanId ? "Selected scan" : "Latest processed OI scan"} · <time dateTime={data.started_at ?? undefined}>{formatDateTime(data.started_at)} IST</time>
          </div>
          {data.available === false ? (
            <Empty message="This scan has no saved watchlist and its original CSV is unavailable." />
          ) : items.length > 0 ? (
            <div className="table-wrap">
              <table aria-label="Experimental near-miss option strikes">
                <thead>
                  <tr>
                    <th scope="col">Symbol</th>
                    <th scope="col">Direction</th>
                    <th scope="col" className="right">Option to buy</th>
                  </tr>
                </thead>
                <tbody>
                  {items.map((item) => (
                    <tr key={item.symbol}>
                      <td><strong>{item.symbol}</strong></td>
                      <td><Badge tone={item.direction === "LONG" ? "green" : "red"}>{item.direction}</Badge></td>
                      <td className="right nowrap">
                        {item.target_strike === null
                          ? <span className="muted">Unavailable</span>
                          : `${strikeFormat.format(item.target_strike)} ${item.target_option_type}`}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          ) : (
            <Empty message="No experimental matches in this scan for these filters." />
          )}
        </div>
      )}
    </Card>
  );
}
