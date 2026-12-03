import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/platform.dart';
import '../core/widgets.dart';
import 'candidates.dart';

List<String> symbolsFrom(Object? raw) => text(raw, '')
    .toUpperCase()
    .split(RegExp(r'[\s,]+'))
    .where((symbol) => symbol.isNotEmpty)
    .toSet()
    .toList();

const scanStatuses = {
  '': 'Any status',
  'PENDING': 'Pending',
  'RUNNING': 'Running',
  'COMPLETED': 'Completed',
  'PARTIAL': 'Partial',
  'FAILED': 'Failed',
};

bool scanRunning(Json row) =>
    row['status'] == 'PENDING' || row['status'] == 'RUNNING';

Future<void> showScan(BuildContext context, ApiClient api, Json row) =>
    openPage(
      context,
      row['scan_type'] == 'AVWAP_PATTERN' ? 'Pattern scan' : 'OI scan',
      ScanDetail(api: api, id: text(row['id'])),
    );

class ScansScreen extends StatefulWidget {
  const ScansScreen({super.key, required this.api});
  final ApiClient api;

  @override
  State<ScansScreen> createState() => _ScansScreenState();
}

class _ScansScreenState extends State<ScansScreen> {
  bool _pattern = false;
  int _refresh = 0;

  Future<void> _start() async {
    final pattern = _pattern;
    final values = await formDialog(
      context,
      title: pattern ? 'Start pattern scan' : 'Generate strategy picks',
      submit: 'Start scan',
      initial: pattern ? {'timeframe': '60'} : {'depth': 5},
      fields: [
        InputSpec(
          'symbols',
          'Symbols',
          kind: InputKind.multiline,
          hint: pattern
              ? 'Blank uses the futures universe'
              : 'Blank uses the saved watchlist',
        ),
        if (pattern)
          const InputSpec(
            'timeframe',
            'Timeframe',
            options: {
              '5': '5 minutes',
              '15': '15 minutes',
              '30': '30 minutes',
              '60': '60 minutes',
              'D': 'Daily',
            },
          )
        else ...[
          const InputSpec(
            'depth',
            'Strike depth',
            kind: InputKind.integer,
            required: true,
            minimum: 3,
            maximum: 10,
          ),
          const InputSpec('expiry', 'Expiry (optional)', kind: InputKind.date),
        ],
      ],
      action: (values) {
        final symbols = symbolsFrom(values['symbols']);
        return widget.api.write(
          'POST',
          pattern ? '/admin/scans/pattern' : '/admin/scans/oi',
          body: {
            'symbols': symbols.isEmpty ? null : symbols,
            if (pattern) 'timeframe': values['timeframe'],
            if (!pattern) ...{
              'depth': int.parse(values['depth'] as String),
              'expiry': text(values['expiry'], '').isEmpty
                  ? null
                  : values['expiry'],
            },
          },
        );
      },
    );
    if (!mounted || values == null) return;
    setState(() => _refresh++);
    await showScan(context, widget.api, values);
    if (mounted) setState(() => _refresh++);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: SizedBox(
          width: double.infinity,
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Open interest')),
              ButtonSegment(value: true, label: Text('AVWAP patterns')),
            ],
            selected: {_pattern},
            onSelectionChanged: (values) =>
                setState(() => _pattern = values.first),
            showSelectedIcon: false,
          ),
        ),
      ),
      Expanded(
        child: RecordsView(
          key: ValueKey((_pattern, _refresh)),
          api: widget.api,
          path: '/admin/scans',
          initialFilters: {'scan_type': _pattern ? 'AVWAP_PATTERN' : 'OI'},
          filters: const [
            InputSpec('status', 'Status', options: scanStatuses),
            InputSpec('search', 'Archive filename'),
          ],
          actions: [
            FilledButton.icon(
              onPressed: _start,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Start scan'),
            ),
          ],
          poll: const Duration(seconds: 4),
          shouldPoll: (data) => records(data['items']).any(scanRunning),
          rowBuilder: (context, row, refresh) => Card(
            child: ListTile(
              title: Text(marketTime(row['started_at'])),
              subtitle: Text(
                row['scan_type'] == 'AVWAP_PATTERN'
                    ? 'Timeframe ${text(row['timeframe'])} · ${text(row['successful_symbols'], '0')} processed'
                    : '${text(row['long_candidates_count'], '0')} LONG · ${text(row['short_candidates_count'], '0')} SHORT',
              ),
              trailing: StatusLabel(row['status']),
              onTap: () async {
                await showScan(context, widget.api, row);
                await refresh();
              },
            ),
          ),
        ),
      ),
    ],
  );
}

class ScanDetail extends StatelessWidget {
  const ScanDetail({super.key, required this.api, required this.id});
  final ApiClient api;
  final String id;

  Future<void> _review(
    BuildContext context,
    Json match,
    bool approve,
    Future<void> Function() refresh,
  ) async {
    final action = approve ? 'approve' : 'reject';
    final reply = await formDialog(
      context,
      title: '${human(action)} ${text(match['symbol'])}',
      submit: human(action),
      fields: [
        if (!approve)
          const InputSpec(
            'reason',
            'Reason (optional)',
            kind: InputKind.multiline,
          ),
      ],
      action: (values) => api.write(
        'POST',
        '/admin/pattern-candidates/${match['id']}/$action',
        body: approve
            ? null
            : {
                'reason': text(values['reason'], '').isEmpty
                    ? null
                    : values['reason'],
              },
      ),
    );
    if (reply != null) await refresh();
  }

  @override
  Widget build(BuildContext context) => DataView<Json>(
    load: () => api.getObject('/admin/scans/$id'),
    poll: const Duration(seconds: 3),
    shouldPoll: scanRunning,
    content: (context, row, refresh) {
      final pattern = row['scan_type'] == 'AVWAP_PATTERN';
      final progress = object(row['pattern_progress']);
      final total = number(progress['total'] ?? row['total_symbols']) ?? 0;
      final processed =
          number(progress['processed']) ??
          (number(row['successful_symbols']) ?? 0) +
              (number(row['failed_symbols']) ?? 0);
      final matches = records(row['pattern_candidates']);
      final instruments = records(row['pattern_symbols']);
      return [
        Panel(
          title: 'Scan status',
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: StatusLabel(row['status']),
            ),
            const SizedBox(height: 8),
            Readout('Started', marketTime(row['started_at'])),
            Readout('Completed', marketTime(row['completed_at'])),
            Readout('Processed', '$processed of $total'),
            Readout('Successful', text(row['successful_symbols'])),
            Readout('Failed', text(row['failed_symbols'])),
            if (row['last_progress_symbol'] != null)
              Readout('Current symbol', text(row['last_progress_symbol'])),
            if (scanRunning(row))
              LinearProgressIndicator(
                value: total > 0
                    ? (processed / total).clamp(0, 1).toDouble()
                    : null,
              ),
            if (!pattern) ...[
              Readout('LONG candidates', text(row['long_candidates_count'])),
              Readout('SHORT candidates', text(row['short_candidates_count'])),
              Readout('Scanner version', text(row['scanner_version'])),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton(
                    onPressed: () => openPage(
                      context,
                      'Scan candidates',
                      CandidatesScreen(api: api, initialScanId: id),
                    ),
                    child: const Text('View candidates'),
                  ),
                  if (row['csv_storage_path'] != null)
                    OutlinedButton.icon(
                      onPressed: () => runAction(
                        context,
                        () =>
                            shareArchive(context, api, id, row['csv_filename']),
                      ),
                      icon: const Icon(Icons.download_outlined),
                      label: const Text('Export CSV'),
                    ),
                ],
              ),
            ] else
              Readout('Timeframe', text(row['timeframe'])),
            if (row['error_message'] != null)
              ErrorState(text(row['error_message'])),
          ],
        ),
        if (pattern) ...[
          Panel(
            title: 'Pattern matches',
            children: [
              Readout(
                'Matched',
                text(progress['matched'], '${matches.length}'),
              ),
              if (matches.isEmpty) const Text('No pattern matches yet.'),
            ],
          ),
          for (final match in matches)
            Panel(
              title: text(match['symbol']),
              children: [
                Text(text(match['pattern_type'])),
                Readout('Status', human(match['status'])),
                Readout('Last price', money(match['last_price'])),
                Readout('AVWAP', money(match['avwap'])),
                Readout('Distance', percent(match['distance_pct'])),
                Readout('Volume ratio', text(match['avg_body_ratio'])),
                Readout('Window range', percent(match['window_range_pct'])),
                Readout('Expiry', text(match['expiry'])),
                Readout('Anchor', marketTime(match['anchor_at'])),
                if (!['PUBLISHED', 'EXPIRED'].contains(match['status']))
                  Wrap(
                    spacing: 8,
                    children: [
                      if (match['status'] != 'APPROVED')
                        OutlinedButton(
                          onPressed: () =>
                              _review(context, match, true, refresh),
                          child: const Text('Approve'),
                        ),
                      if (match['status'] != 'REJECTED')
                        OutlinedButton(
                          onPressed: () =>
                              _review(context, match, false, refresh),
                          child: const Text('Reject'),
                        ),
                    ],
                  ),
              ],
            ),
          if (instruments.isNotEmpty)
            Panel(
              children: [
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text('Instrument progress (${instruments.length})'),
                  children: [
                    for (final instrument in instruments)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(text(instrument['symbol'])),
                        subtitle: Text(
                          text(
                            instrument['message'],
                            text(instrument['pattern_type'], ''),
                          ),
                        ),
                        trailing: StatusLabel(instrument['status']),
                      ),
                  ],
                ),
              ],
            ),
        ],
      ];
    },
  );
}
