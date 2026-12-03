import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/widgets.dart';

const dateFilters = [
  InputSpec('date_from', 'From date', kind: InputKind.date),
  InputSpec('date_to', 'To date', kind: InputKind.date),
];

const priceFields = [
  InputSpec(
    'entry_price',
    'Entry price',
    kind: InputKind.decimal,
    required: true,
    minimum: .0001,
  ),
  InputSpec(
    'target_price',
    'Target price',
    kind: InputKind.decimal,
    required: true,
    minimum: .0001,
  ),
  InputSpec('stop_loss', 'Stop-loss', kind: InputKind.decimal, minimum: .0001),
];

Json pricePayload(Json values, {required bool long}) {
  final entry = number(values['entry_price'])!;
  final target = number(values['target_price'])!;
  final stop = number(values['stop_loss']);
  if (long ? target <= entry : target >= entry) {
    throw ApiException('Target must be ${long ? 'above' : 'below'} entry.');
  }
  if (stop != null && (long ? stop >= entry : stop <= entry)) {
    throw ApiException('Stop-loss must be ${long ? 'below' : 'above'} entry.');
  }
  return {...values, 'stop_loss': stop == null ? null : values['stop_loss']};
}

enum SignalsMode { active, history, admin }

class SignalsScreen extends StatelessWidget {
  const SignalsScreen({super.key, required this.api, required this.mode});
  final ApiClient api;
  final SignalsMode mode;

  @override
  Widget build(BuildContext context) => RecordsView(
    api: api,
    path: switch (mode) {
      SignalsMode.admin => '/admin/signals',
      SignalsMode.active => '/signals/active',
      SignalsMode.history => '/signals',
    },
    filters: [
      if (mode != SignalsMode.active)
        const InputSpec('status', 'Status', options: signalStatuses),
      const InputSpec('direction', 'Direction', options: directions),
      const InputSpec('symbol', 'Symbol', hint: 'e.g. RELIANCE'),
      ...dateFilters,
    ],
    poll: mode == SignalsMode.history ? null : const Duration(seconds: 15),
    empty: 'No signals match these filters.',
    rowBuilder: (context, signal, refresh) => SignalTile(
      signal: signal,
      onTap: () async {
        await showSignal(
          context,
          api,
          signal,
          admin: mode == SignalsMode.admin,
        );
        await refresh();
      },
    ),
  );
}

Future<void> showSignal(
  BuildContext context,
  ApiClient api,
  Json signal, {
  bool admin = false,
}) => openPage(
  context,
  text(signal['symbol'], 'Signal'),
  SignalDetail(api: api, id: text(signal['id']), admin: admin),
);

class SignalTile extends StatelessWidget {
  const SignalTile({super.key, required this.signal, required this.onTap});
  final Json signal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final progress = number(signal['target_progress_percent']);
    final theme = Theme.of(context);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      text(signal['symbol']),
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  StatusLabel(signal['direction']),
                  const SizedBox(width: 8),
                  const Icon(Icons.chevron_right),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  StatusLabel(signal['status']),
                  if (signal['status'] == 'ACTIVE')
                    StatusLabel(signal['price_freshness']),
                  if (signal['target_reached'] == true)
                    const StatusLabel('TARGET_HIT'),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _Price('Reference', money(signal['scan_ltp'])),
                  ),
                  Expanded(
                    child: _Price('Last price', money(signal['current_ltp'])),
                  ),
                  Expanded(
                    child: _Price(
                      'Movement',
                      percent(signal['signal_move_percent']),
                    ),
                  ),
                ],
              ),
              if (progress != null && signal['status'] == 'ACTIVE') ...[
                const SizedBox(height: 14),
                LinearProgressIndicator(
                  value: (progress / 100).clamp(0, 1).toDouble(),
                  semanticsLabel: 'Progress to target',
                  semanticsValue: '${progress.round()}%',
                ),
                const SizedBox(height: 5),
                Text(
                  '${progress.round()}% to target',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 8),
              Text(
                marketTime(signal['published_at']),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Price extends StatelessWidget {
  const _Price(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
    ],
  );
}

class MarketReference extends StatelessWidget {
  const MarketReference(this.reference, {super.key});
  final Json reference;

  @override
  Widget build(BuildContext context) => Panel(
    title: 'Market reference',
    children: [
      Readout(
        'Futures open interest',
        text(reference['futures_open_interest']),
      ),
      Readout('Futures session', text(reference['futures_session'])),
      Readout(
        'Delivery',
        percent(reference['delivery_percent']).replaceFirst('+', ''),
      ),
      Readout('Delivery session', text(reference['delivery_session'])),
    ],
  );
}

class SignalDetail extends StatelessWidget {
  const SignalDetail({
    super.key,
    required this.api,
    required this.id,
    required this.admin,
  });
  final ApiClient api;
  final String id;
  final bool admin;

  String get _path => admin ? '/admin/signals/$id' : '/signals/$id';

  Future<void> _edit(
    BuildContext context,
    Json data,
    Future<void> Function() refresh,
  ) async {
    final result = await formDialog(
      context,
      title: 'Edit signal',
      submit: 'Save',
      fields: priceFields,
      initial: data,
      action: (values) => api.write(
        'PATCH',
        _path,
        body: pricePayload(values, long: data['direction'] == 'LONG'),
      ),
    );
    if (result != null) await refresh();
  }

  Future<void> _finish(
    BuildContext context,
    bool close,
    Future<void> Function() refresh,
  ) async {
    final result = await formDialog(
      context,
      title: close ? 'Close signal' : 'Cancel signal',
      submit: close ? 'Close signal' : 'Cancel signal',
      message: close
          ? 'Set the outcome for this published signal.'
          : 'Remove this signal from active tracking.',
      fields: [
        if (close)
          const InputSpec(
            'outcome',
            'Outcome',
            options: {
              'EXPIRED': 'Expired',
              'TARGET_HIT': 'Target hit',
              'STOPLOSS_HIT': 'Stop-loss hit',
            },
          ),
        const InputSpec(
          'reason',
          'Reason (optional)',
          kind: InputKind.multiline,
        ),
      ],
      action: (values) => api.write(
        'POST',
        '$_path/${close ? 'close' : 'cancel'}',
        body: {
          ...values,
          'reason': text(values['reason'], '').isEmpty
              ? null
              : values['reason'],
        },
      ),
    );
    if (result != null) await refresh();
  }

  @override
  Widget build(BuildContext context) => DataView<Json>(
    load: () => api.getObject(_path),
    poll: const Duration(seconds: 15),
    shouldPoll: (data) => data['status'] == 'ACTIVE',
    content: (context, data, refresh) => [
      Panel(
        title: '${text(data['symbol'])} signal',
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              StatusLabel(data['direction']),
              StatusLabel(data['status']),
              StatusLabel(data['price_freshness']),
            ],
          ),
          const SizedBox(height: 10),
          Readout('Reference price', money(data['scan_ltp'])),
          Readout('Entry', money(data['entry_price'])),
          Readout('Target', money(data['target_price'])),
          Readout('Stop-loss', money(data['stop_loss'])),
          Readout('Last price', money(data['current_ltp'])),
          Readout('Signal movement', percent(data['signal_move_percent'])),
          Readout('Return from entry', percent(data['pnl_percent'])),
          Readout('Scanned', marketTime(data['scan_timestamp'])),
          Readout('Published', marketTime(data['published_at'])),
          Readout('Last quote', marketTime(data['price_updated_at'])),
          if (data['target_hit_at'] != null)
            Readout('Target reached', marketTime(data['target_hit_at'])),
          if (data['stoploss_hit_at'] != null)
            Readout('Stop-loss hit', marketTime(data['stoploss_hit_at'])),
          if (data['closed_at'] != null)
            Readout('Closed', marketTime(data['closed_at'])),
          if (admin && data['status'] == 'ACTIVE')
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => _edit(context, data, refresh),
                  child: const Text('Edit'),
                ),
                OutlinedButton(
                  onPressed: () => _finish(context, true, refresh),
                  child: const Text('Close'),
                ),
                TextButton(
                  onPressed: () => _finish(context, false, refresh),
                  child: const Text('Cancel signal'),
                ),
              ],
            ),
        ],
      ),
      MarketReference(object(data['market_reference'])),
      PriceHistory(records(data['price_history'])),
    ],
  );
}

class PriceHistory extends StatefulWidget {
  const PriceHistory(this.history, {super.key});
  final List<Json> history;

  @override
  State<PriceHistory> createState() => _PriceHistoryState();
}

class _PriceHistoryState extends State<PriceHistory> {
  int? _selected;

  @override
  Widget build(BuildContext context) {
    final points = [
      for (final item in widget.history)
        if (number(item['ltp']) case final price?)
          (
            price: price.toDouble(),
            time: text(item['captured_at'], ''),
            event: text(item['event_type']),
          ),
    ]..sort((a, b) => a.time.compareTo(b.time));
    if (points.isEmpty) {
      return const Panel(
        title: 'Price history',
        children: [Text('Price observations will appear here.')],
      );
    }
    final selected = (_selected ?? points.length - 1).clamp(
      0,
      points.length - 1,
    );
    final current = points[selected];
    final prices = points.map((point) => point.price).toList();
    final times = points
        .map(
          (point) => DateTime.tryParse(point.time)?.millisecondsSinceEpoch ?? 0,
        )
        .toList();
    final colors = Theme.of(context).colorScheme;
    return Panel(
      title: 'Price history',
      children: [
        Semantics(
          label: 'Price history chart, ${points.length} observations',
          child: SizedBox(
            height: 140,
            child: CustomPaint(
              painter: _PriceChart(
                prices,
                times,
                selected,
                colors.primary,
                colors.outlineVariant,
              ),
            ),
          ),
        ),
        if (points.length > 1)
          Slider(
            value: selected.toDouble(),
            onChanged: (value) => setState(() => _selected = value.round()),
            max: (points.length - 1).toDouble(),
            divisions: points.length - 1,
            semanticFormatterCallback: (value) =>
                money(points[value.round()].price),
          ),
        Readout(marketTime(current.time), money(current.price)),
        Readout('Event', human(current.event)),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Latest observations'),
          children: [
            for (final point in points.reversed.take(10))
              Readout(
                marketTime(point.time),
                '${money(point.price)} · ${human(point.event)}',
              ),
          ],
        ),
      ],
    );
  }
}

class _PriceChart extends CustomPainter {
  _PriceChart(this.values, this.times, this.selected, this.accent, this.grid);
  final List<double> values;
  final List<int> times;
  final int selected;
  final Color accent, grid;

  @override
  void paint(Canvas canvas, Size size) {
    const margin = 8.0;
    final width = math.max(1.0, size.width - margin * 2);
    final height = math.max(1.0, size.height - margin * 2);
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    final start = times.reduce(math.min);
    final end = times.reduce(math.max);
    final line = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final step in [0.0, .5, 1.0]) {
      final y = margin + step * height;
      canvas.drawLine(Offset(margin, y), Offset(margin + width, y), line);
    }
    Offset point(int index) {
      final x = end > start
          ? (times[index] - start) / (end - start)
          : index / math.max(1, values.length - 1);
      final y = high > low ? (high - values[index]) / (high - low) : .5;
      return Offset(margin + width * x, margin + y * height);
    }

    final path = Path();
    for (var index = 0; index < values.length; index++) {
      final p = point(index);
      if (index == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = accent
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
    final chosen = point(selected);
    canvas.drawLine(
      Offset(chosen.dx, margin),
      Offset(chosen.dx, margin + height),
      line,
    );
    canvas.drawCircle(chosen, 4.5, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_PriceChart oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.times != times ||
      oldDelegate.selected != selected ||
      oldDelegate.accent != accent ||
      oldDelegate.grid != grid;
}
