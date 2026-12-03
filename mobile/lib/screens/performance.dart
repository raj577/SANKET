import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/platform.dart';
import '../core/widgets.dart';

const _statusOptions = {
  'all': 'All filtered stocks',
  'approved': 'Approved or published',
  'not_approved': 'Not approved',
};

Object? _at(Object? value, int index) =>
    value is List && index < value.length ? value[index] : null;

class PerformanceScreen extends StatefulWidget {
  const PerformanceScreen({super.key, required this.api});
  final ApiClient api;

  @override
  State<PerformanceScreen> createState() => _PerformanceScreenState();
}

class _PerformanceScreenState extends State<PerformanceScreen> {
  int _revision = 0;
  late Json _filters = {
    'date_from': dateKey(marketToday().subtract(const Duration(days: 30))),
    'date_to': dateKey(marketToday()),
    'forward_days': 5,
    'status': 'all',
  };

  Future<void> _filter() async {
    final chosen = await formDialog(
      context,
      title: 'Performance window',
      submit: 'Apply',
      initial: _filters,
      fields: const [
        InputSpec(
          'date_from',
          'Scan date from',
          kind: InputKind.date,
          required: true,
        ),
        InputSpec(
          'date_to',
          'Scan date to',
          kind: InputKind.date,
          required: true,
        ),
        InputSpec(
          'forward_days',
          'Forward sessions',
          kind: InputKind.integer,
          required: true,
          minimum: 1,
          maximum: 30,
        ),
        InputSpec('status', 'Stocks', options: _statusOptions),
      ],
      action: (values) async {
        if (text(values['date_from']).compareTo(text(values['date_to'])) > 0) {
          throw const ApiException(
            'The first date must be on or before the last date.',
          );
        }
        return {
          ...values,
          'forward_days': int.parse(text(values['forward_days'])),
        };
      },
    );
    if (mounted && chosen != null) setState(() => _filters = chosen);
  }

  Future<Json> _load() async {
    final values = await Future.wait([
      widget.api.getObject('/admin/performance', _filters),
      widget.api.getObject('/admin/settings'),
    ]);
    final settings = object(values[1]['settings']);
    return {
      ...values.first,
      'export_enabled':
          object(settings['performance'])['export_enabled'] != false,
    };
  }

  @override
  Widget build(BuildContext context) => DataView<Json>(
    key: ValueKey((_filters, _revision)),
    load: _load,
    header: [
      OutlinedButton.icon(
        icon: const Icon(Icons.tune),
        onPressed: _filter,
        label: Text('${_filters['date_from']} to ${_filters['date_to']}'),
      ),
      _CandleJob(
        api: widget.api,
        filters: _filters,
        onFinished: () {
          if (mounted) setState(() => _revision++);
        },
      ),
    ],
    content: (context, report, refresh) {
      final totals = object(report['totals']);
      final offsets = records(totals['offsets']);
      final cache = object(report['cache']);
      final days = records(report['days']);
      final missing = report['missing_symbols'] as List? ?? const [];
      return [
        Panel(
          title: 'Forward returns',
          children: [
            Text(
              _statusOptions[text(report['status_filter'], 'all')] ??
                  'Filtered stocks',
            ),
            Readout('Filtered stocks', text(totals['filtered'])),
            Readout('Scan days', text(totals['scan_days'])),
            Readout('Pending days', text(report['pending_days'])),
            Readout('Benchmark', text(report['benchmark_symbol'])),
            for (final offset in offsets) _OffsetRow(offset),
            if (report['export_enabled'] == true && days.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () => runAction(
                  context,
                  () => shareCsv(
                    context,
                    'performance_${report['date_from']}_${report['date_to']}.csv',
                    csvBytes(performanceRows(report)),
                  ),
                ),
                icon: const Icon(Icons.download_outlined),
                label: const Text('Export performance CSV'),
              ),
          ],
        ),
        Panel(
          title: 'Candle coverage',
          children: [
            Readout(
              'Cached range',
              '${text(cache['data_from'])} to ${text(cache['data_to'])}',
            ),
            Readout('Candles', text(cache['candles'])),
            Readout('Symbols', text(cache['symbols'])),
            Readout('Updated', marketTime(cache['last_fetched_at'])),
            if (missing.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('Missing symbols (${missing.length})'),
                children: [SelectableText(missing.join(', '))],
              ),
          ],
        ),
        if (days.isEmpty)
          const Panel(children: [Text('No performance data in this window.')]),
        for (final day in days.reversed)
          Card(
            child: ExpansionTile(
              title: Text(text(day['day'])),
              subtitle: Text(
                '${text(day['filtered'], '0')} picks · ${text(day['long_count'], '0')} LONG · ${text(day['short_count'], '0')} SHORT',
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              children: [
                if (day['pending'] == true)
                  const Text('Waiting for the next completed trading session.'),
                for (final offset in records(day['offsets']))
                  _OffsetRow(offset),
                for (final row in records(day['symbols']))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(text(row['symbol'])),
                    subtitle: Text(
                      '${human(row['candidate_status'])} · ${human(row['coverage'])}',
                    ),
                    trailing: StatusLabel(row['direction']),
                    onTap: () => openPage(
                      context,
                      text(row['symbol']),
                      _PerformanceDetail(row, day),
                    ),
                  ),
              ],
            ),
          ),
      ];
    },
  );
}

class _OffsetRow extends StatelessWidget {
  const _OffsetRow(this.offset);
  final Json offset;

  @override
  Widget build(BuildContext context) => Readout(
    'D+${text(offset['offset'])}${offset['trade_date'] == null ? '' : ' · ${offset['trade_date']}'}',
    '${percent(offset['avg_return_pct'])} avg · ${text(offset['n'], '0')} samples'
        '${offset['win_rate_pct'] == null ? '' : ' · ${text(offset['win_rate_pct'])}% wins'}',
  );
}

class _PerformanceDetail extends StatelessWidget {
  const _PerformanceDetail(this.row, this.day);
  final Json row, day;

  @override
  Widget build(BuildContext context) {
    final offsets = records(day['offsets']);
    final extremes = object(row['high_low']);
    final highest = object(extremes['highest']);
    final lowest = object(extremes['lowest']);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Panel(
          title: 'Scan observation',
          children: [
            Readout('Direction', text(row['direction'])),
            Readout('Reference price', money(row['scan_ltp'])),
            Readout('Scanned', marketTime(row['scanned_at'])),
            Readout('Coverage', human(row['coverage'])),
            if (extremes['favourable'] != null)
              Readout(
                'Favourable extreme',
                extremes['favourable'] == true ? 'Yes' : 'No',
              ),
          ],
        ),
        if (extremes.isNotEmpty)
          Panel(
            title: 'Trading-session extremes',
            children: [
              Readout(
                'Highest · ${text(highest['trade_date'])}',
                money(highest['price']),
              ),
              Readout(
                'Best LONG return',
                percent(extremes['best_long_return_pct']),
              ),
              Readout(
                'Lowest · ${text(lowest['trade_date'])}',
                money(lowest['price']),
              ),
              Readout(
                'Best SHORT return',
                percent(extremes['best_short_return_pct']),
              ),
            ],
          ),
        for (var index = 0; index < offsets.length; index++)
          Panel(
            title:
                'D+${text(offsets[index]['offset'])} · ${text(offsets[index]['trade_date'])}',
            children: [
              Readout('Close', money(_at(row['closes'], index))),
              Readout('High', money(_at(row['highs'], index))),
              Readout('Low', money(_at(row['lows'], index))),
              Readout('Return', percent(_at(row['returns_pct'], index))),
            ],
          ),
      ],
    );
  }
}

class _CandleJob extends StatefulWidget {
  const _CandleJob({
    required this.api,
    required this.filters,
    required this.onFinished,
  });
  final ApiClient api;
  final Json filters;
  final VoidCallback onFinished;

  @override
  State<_CandleJob> createState() => _CandleJobState();
}

class _CandleJobState extends State<_CandleJob> {
  Json _job = {};
  String? _error;
  bool _loading = false;
  Timer? _timer;

  bool get _working => ['queued', 'running'].contains(_job['state']);

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_working && ModalRoute.of(context)?.isCurrent != false) _load();
    });
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    final wasWorking = _working;
    try {
      final id = _job['run_id'];
      final next = await widget.api.getObject(
        '/admin/performance/backfill/${wasWorking && id != null ? id : 'latest'}',
      );
      if (!mounted) return;
      setState(() {
        _job = next;
        _error = null;
      });
      if (wasWorking && !_working) widget.onFinished();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      _loading = false;
    }
  }

  Future<void> _start() async {
    final result = await formDialog(
      context,
      title: 'Refresh candles',
      submit: 'Start refresh',
      message: 'Fetch daily candles for the selected report window.',
      action: (_) => widget.api.write(
        'POST',
        '/admin/performance/backfill',
        body: {
          'date_from': widget.filters['date_from'],
          'date_to': widget.filters['date_to'],
          'forward_days': widget.filters['forward_days'],
        },
      ),
    );
    if (mounted && result != null) {
      setState(() {
        _job = result;
        _error = null;
      });
      if (!_working) widget.onFinished();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Panel(
    title: 'Candle refresh',
    children: [
      if (_error case final message?) ErrorState(message, retry: _load),
      if (_job.isNotEmpty) ...[
        Readout('Status', human(_job['status'])),
        Readout(
          'Processed',
          '${text(_job['processed_symbols'])} of ${text(_job['total_symbols'])}',
        ),
        Readout('Candles stored', text(_job['candles_written'])),
        if (_working)
          LinearProgressIndicator(
            value: ((number(_job['percent']) ?? 0) / 100)
                .clamp(0, 1)
                .toDouble(),
          ),
        if (_job['error_message'] != null) Text(text(_job['error_message'])),
        if (records(_job['symbols']).isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Symbol progress'),
            children: [
              for (final stock in records(_job['symbols']))
                Readout(
                  text(stock['symbol']),
                  '${human(stock['state'])} · ${text(stock['candles'], '0')} candles'
                  '${stock['message'] == null ? '' : ' · ${stock['message']}'}',
                ),
            ],
          ),
      ],
      OutlinedButton(
        onPressed: _working ? null : _start,
        child: const Text('Refresh candles'),
      ),
    ],
  );
}

List<List<Object?>> performanceRows(Json report) {
  final n = (number(report['forward_days']) ?? 0).toInt();
  final rows = <List<Object?>>[
    [
      'scan_date',
      'symbol',
      'scanned_at',
      'direction',
      'scan_ltp',
      for (var i = 1; i <= n; i++) ...[
        'D+${i}_date',
        'D+${i}_close',
        'D+${i}_return_pct',
      ],
      'high_long_date',
      'high_long_price',
      'high_long_return_pct',
      'low_short_date',
      'low_short_price',
      'low_short_return_pct',
      'signal_fit',
      'signal_fit_day',
      'coverage',
    ],
  ];
  for (final day in records(report['days'])) {
    final offsets = records(day['offsets']);
    for (final row in records(day['symbols'])) {
      final extremes = object(row['high_low']);
      final high = object(extremes['highest']);
      final low = object(extremes['lowest']);
      final fit = extremes['favourable'];
      final offset = (extremes['favourable_role'] == 'long'
          ? high
          : low)['offset'];
      rows.add([
        day['day'],
        row['symbol'],
        row['scanned_at'],
        row['direction'],
        row['scan_ltp'],
        for (var i = 0; i < n; i++) ...[
          i < offsets.length ? offsets[i]['trade_date'] : null,
          _at(row['closes'], i),
          _at(row['returns_pct'], i),
        ],
        high['trade_date'],
        high['price'],
        extremes['best_long_return_pct'],
        low['trade_date'],
        low['price'],
        extremes['best_short_return_pct'],
        fit is bool ? (fit ? 'YES' : 'NO') : null,
        offset == null ? null : 'D+$offset',
        row['coverage'],
      ]);
    }
  }
  return rows;
}
