import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/widgets.dart';
import 'signals.dart';

const repeatFilters = {
  '': 'Any history',
  'last_2_scans': 'In last two scans',
  'last_2_days': 'In last two scan days',
  'short_to_long': 'SHORT → LONG',
};

class CandidatesScreen extends StatefulWidget {
  const CandidatesScreen({
    super.key,
    required this.api,
    this.initialScanId = '',
  });
  final ApiClient api;
  final String initialScanId;

  @override
  State<CandidatesScreen> createState() => _CandidatesScreenState();
}

class _CandidatesScreenState extends State<CandidatesScreen> {
  bool _experimental = false;
  late Json _filters = {'scan_id': widget.initialScanId, 'status': 'PENDING'};

  Future<void> _filter() async {
    await runAction(context, () async {
      final data = await widget.api.getObject('/admin/scans', {
        'page_size': 100,
      });
      if (!mounted) return;
      final scans = {
        '': 'All scans',
        for (final scan in records(data['items']))
          text(scan['id']):
              '${marketTime(scan['started_at'])} · ${human(scan['status'])}',
      };
      final current = text(_filters['scan_id'], '');
      if (current.isNotEmpty && !scans.containsKey(current)) {
        scans[current] = 'Selected scan';
      }
      final result = await formDialog(
        context,
        title: 'Candidate filters',
        submit: 'Apply',
        initial: _filters,
        fields: [
          InputSpec('scan_id', 'Scan', options: scans),
          const InputSpec('direction', 'Direction', options: directions),
          const InputSpec('symbol', 'Symbol', hint: 'e.g. RELIANCE'),
          if (!_experimental) ...[
            const InputSpec('status', 'Status', options: reviewStatuses),
            const InputSpec('repeat', 'Repeats', options: repeatFilters),
          ],
        ],
      );
      if (mounted && result != null) {
        setState(() => _filters = {..._filters, ...result});
      }
    });
  }

  List<Widget> _watchlist(Json data) {
    final direction = text(_filters['direction'], '');
    final symbol = text(_filters['symbol'], '').toUpperCase();
    final rows = records(data['items'])
        .where(
          (row) =>
              (direction.isEmpty || row['direction'] == direction) &&
              text(row['symbol'], '').toUpperCase().contains(symbol),
        )
        .toList();
    return [
      if (data['scan_id'] != null)
        Panel(
          children: [
            Readout(
              text(_filters['scan_id'], '').isEmpty
                  ? 'Latest processed OI scan'
                  : 'Selected OI scan',
              marketTime(data['started_at']),
            ),
          ],
        ),
      if (data['scan_id'] == null)
        const Panel(children: [Text('No processed OI scan is available.')])
      else if (data['available'] == false)
        const Panel(
          children: [
            Text(
              'This scan has no saved watchlist and its original CSV is unavailable.',
            ),
          ],
        )
      else if (rows.isEmpty)
        const Panel(
          children: [Text('No experimental matches for these filters.')],
        ),
      for (final row in rows)
        Panel(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    text(row['symbol']),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                StatusLabel(row['direction']),
              ],
            ),
            Readout(
              'Option to buy',
              row['target_strike'] == null
                  ? 'Unavailable'
                  : '${text(row['target_strike'])} ${text(row['target_option_type'])}',
            ),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Review')),
                  ButtonSegment(value: true, label: Text('Experimental')),
                ],
                selected: {_experimental},
                onSelectionChanged: (values) =>
                    setState(() => _experimental = values.first),
                showSelectedIcon: false,
              ),
            ),
            IconButton(
              onPressed: _filter,
              tooltip: 'Filters',
              icon: const Icon(Icons.tune),
            ),
          ],
        ),
      ),
      Expanded(
        child: _experimental
            ? DataView<Json>(
                key: ValueKey(_filters),
                load: () => widget.api.getObject(
                  '/admin/experimental-watchlist',
                  {'scan_id': _filters['scan_id']},
                ),
                content: (context, data, refresh) => _watchlist(data),
              )
            : RecordsView(
                key: ValueKey(_filters),
                api: widget.api,
                path: '/admin/candidates',
                initialFilters: _filters,
                rowBuilder: (context, row, refresh) => Card(
                  child: ListTile(
                    title: Text(text(row['symbol'])),
                    subtitle: Text(
                      '${money(row['scan_ltp'])}  ·  ${marketTime(row['scanned_at'])}',
                    ),
                    trailing: StatusLabel(row['direction']),
                    onTap: () async {
                      await openPage(
                        context,
                        text(row['symbol']),
                        _Candidate(api: widget.api, id: text(row['id'])),
                      );
                      await refresh();
                    },
                  ),
                ),
              ),
      ),
    ],
  );
}

class _Candidate extends StatelessWidget {
  const _Candidate({required this.api, required this.id});
  final ApiClient api;
  final String id;
  String get _path => '/admin/candidates/$id';

  Future<void> _review(
    BuildContext context,
    Json row,
    String operation,
    Future<void> Function() refresh,
  ) async {
    final symbol = text(row['symbol']);
    final long = row['direction'] == 'LONG';
    final spot = number(row['scan_ltp']) ?? 0;
    final publish = operation == 'publish';
    final reject = operation == 'reject';
    final name = human(operation);
    final result = await formDialog(
      context,
      title: '$name $symbol',
      submit: name,
      fields: publish
          ? priceFields
          : [
              if (reject)
                const InputSpec(
                  'reason',
                  'Reason (optional)',
                  kind: InputKind.multiline,
                ),
            ],
      initial: publish
          ? {
              'entry_price': spot,
              'target_price': (spot * (long ? 1.05 : .95)).toStringAsFixed(2),
              'stop_loss': (spot * (long ? .98 : 1.02)).toStringAsFixed(2),
            }
          : const {},
      message: publish
          ? 'Publish this signal for users and start tracking it.'
          : null,
      action: (values) => api.write(
        'POST',
        '$_path/$operation',
        body: publish
            ? pricePayload(values, long: long)
            : reject
            ? {
                'reason': text(values['reason'], '').isEmpty
                    ? null
                    : values['reason'],
              }
            : null,
      ),
    );
    if (result == null || !context.mounted) return;
    if (publish) await showSignal(context, api, result, admin: true);
    await refresh();
  }

  @override
  Widget build(BuildContext context) => DataView<Json>(
    load: () => api.getObject(_path),
    content: (context, row, refresh) {
      final status = row['status'];
      final history = object(row['history']);
      return [
        Panel(
          title: 'Candidate',
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [StatusLabel(row['direction']), StatusLabel(status)],
            ),
            const SizedBox(height: 8),
            Readout('Reference price', money(row['scan_ltp'])),
            Readout('Scanned', marketTime(row['scanned_at'])),
            if (history['short_to_long'] == true)
              const Readout('History', 'SHORT → LONG'),
            if (history['in_previous_scan'] == true)
              const Readout('History', 'Also in previous scan'),
            if (history['in_last_2_days'] == true)
              const Readout('History', 'Seen in the previous two scan days'),
            if (history['previous_seen_at'] != null)
              Readout('Last seen', marketTime(history['previous_seen_at'])),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton(
                  onPressed: () => openPage(
                    context,
                    'Stock context',
                    _StockContext(api: api, path: '$_path/context'),
                  ),
                  child: const Text('Stock context'),
                ),
                if (status != 'PUBLISHED' && status != 'EXPIRED') ...[
                  if (status != 'APPROVED')
                    FilledButton(
                      onPressed: () =>
                          _review(context, row, 'approve', refresh),
                      child: const Text('Approve'),
                    ),
                  OutlinedButton(
                    onPressed: () => _review(context, row, 'reject', refresh),
                    child: const Text('Reject'),
                  ),
                  if (status == 'APPROVED')
                    FilledButton(
                      onPressed: () =>
                          _review(context, row, 'publish', refresh),
                      child: const Text('Publish'),
                    ),
                ],
                if (row['signal_id'] != null)
                  TextButton(
                    onPressed: () => showSignal(context, api, {
                      'id': row['signal_id'],
                      'symbol': row['symbol'],
                    }, admin: true),
                    child: const Text('Published signal'),
                  ),
              ],
            ),
          ],
        ),
      ];
    },
  );
}

class _StockContext extends StatelessWidget {
  const _StockContext({required this.api, required this.path});
  final ApiClient api;
  final String path;

  @override
  Widget build(BuildContext context) => DataView<Json>(
    load: () => api.write('POST', path),
    content: (context, data, refresh) => [
      Panel(
        title: 'Company',
        children: [
          Readout('Name', text(data['company_name'])),
          Readout('Sector', text(data['sector'], human(data['sector_status']))),
        ],
      ),
      MarketReference(object(data['market_reference'])),
      Panel(
        title: 'Strategy history',
        children: [
          for (final item in (data['highlights'] as List? ?? const []))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(text(item)),
            ),
          if (data['previous_seen_at'] != null)
            Readout('Previously scanned', marketTime(data['previous_seen_at'])),
        ],
      ),
    ],
  );
}
