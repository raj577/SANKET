import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';

const directions = {'': 'Both directions', 'LONG': 'Long', 'SHORT': 'Short'};
const signalStatuses = {
  '': 'Any status',
  'ACTIVE': 'Active',
  'TARGET_HIT': 'Target hit',
  'STOPLOSS_HIT': 'Stop-loss hit',
  'EXPIRED': 'Expired',
  'CANCELLED': 'Cancelled',
};
const reviewStatuses = {
  '': 'Any status',
  'PENDING': 'Pending',
  'APPROVED': 'Approved',
  'REJECTED': 'Rejected',
  'PUBLISHED': 'Published',
  'EXPIRED': 'Expired',
};

String human(Object? value) {
  final words = text(value, '').replaceAll('_', ' ').trim();
  if (words.isEmpty) return '—';
  return words[0].toUpperCase() + words.substring(1).toLowerCase();
}

String money(Object? value) => switch (number(value)) {
  final n? => '₹${n.toStringAsFixed(2)}',
  null => '—',
};

String percent(Object? value) => switch (number(value)) {
  final n? => '${n > 0 ? '+' : ''}${n.toStringAsFixed(2)}%',
  null => '—',
};

DateTime marketToday() {
  final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  return DateTime(now.year, now.month, now.day);
}

String dateKey(DateTime day) => day.toIso8601String().substring(0, 10);

String marketTime(Object? value) {
  final raw = text(value, '');
  if (raw.isEmpty) return '—';
  if (raw.length == 10) return raw;
  final hasZone = RegExp(r'(?:Z|[+-]\d\d:\d\d)$').hasMatch(raw);
  final utc = DateTime.tryParse(hasZone ? raw : '${raw}Z')?.toUtc();
  if (utc == null) return raw;
  final ist = utc.add(const Duration(hours: 5, minutes: 30)).toIso8601String();
  return '${ist.substring(0, 10)} · ${ist.substring(11, 16)} IST';
}

Future<void> openPage(BuildContext context, String title, Widget child) async {
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(child: child),
      ),
    ),
  );
}

void notify(BuildContext context, String message) => ScaffoldMessenger.of(
  context,
).showSnackBar(SnackBar(content: Text(message)));

Future<void> runAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (error) {
    if (context.mounted) notify(context, error.toString());
  }
}

class Panel extends StatelessWidget {
  const Panel({super.key, this.title, required this.children});
  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[
            Text(title!, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
          ],
          ...children,
        ],
      ),
    ),
  );
}

class Readout extends StatelessWidget {
  const Readout(this.label, this.value, {super.key});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(value, textAlign: TextAlign.end)),
      ],
    ),
  );
}

class StatusLabel extends StatelessWidget {
  const StatusLabel(this.status, {super.key});
  final Object? status;

  @override
  Widget build(BuildContext context) {
    final value = text(status, '');
    final colors = Theme.of(context).colorScheme;
    final color = switch (value) {
      'LONG' ||
      'TARGET_HIT' ||
      'APPROVED' ||
      'COMPLETED' ||
      'ACTIVE' ||
      'CONNECTED' ||
      'LIVE' => colors.primary,
      'SHORT' || 'STOPLOSS_HIT' || 'FAILED' || 'REJECTED' => colors.error,
      _ => colors.onSurfaceVariant,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        child: Text(
          value == 'LONG' || value == 'SHORT' ? value : human(value),
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class ErrorState extends StatelessWidget {
  const ErrorState(this.message, {super.key, this.retry});
  final String message;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => Panel(
    children: [
      Text(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
      if (retry != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: retry, child: const Text('Retry')),
        ),
    ],
  );
}

typedef Loader<T> = Future<T> Function();
typedef Content<T> =
    List<Widget> Function(
      BuildContext context,
      T data,
      Future<void> Function() refresh,
    );

class DataView<T extends Object> extends StatefulWidget {
  const DataView({
    super.key,
    required this.load,
    required this.content,
    this.header = const [],
    this.poll,
    this.shouldPoll,
  });
  final Loader<T> load;
  final Content<T> content;
  final List<Widget> header;
  final Duration? poll;
  final bool Function(T data)? shouldPoll;

  @override
  State<DataView<T>> createState() => _DataViewState<T>();
}

class _DataViewState<T extends Object> extends State<DataView<T>> {
  T? _data;
  String? _error;
  Future<void>? _loading;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    refresh();
    if (widget.poll case final interval?) {
      _timer = Timer.periodic(interval, (_) {
        final lifecycle = WidgetsBinding.instance.lifecycleState;
        if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
        if (!TickerMode.valuesOf(context).enabled) return;
        if (ModalRoute.of(context)?.isCurrent == false) return;
        final data = _data;
        if (data == null || (widget.shouldPoll?.call(data) ?? true)) refresh();
      });
    }
  }

  Future<void> refresh() {
    final current = _loading;
    if (current != null) return current;
    final task = _load();
    _loading = task;
    return task;
  }

  Future<void> _load() async {
    try {
      final data = await Future<T>.sync(widget.load);
      if (mounted) {
        setState(() {
          _data = data;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      _loading = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          ...widget.header,
          if (_error case final message?) ErrorState(message, retry: refresh),
          if (data != null) ...widget.content(context, data, refresh),
          if (data == null && _error == null)
            const Padding(
              padding: EdgeInsets.all(30),
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    );
  }
}

enum InputKind { text, password, date, decimal, integer, multiline }

class InputSpec {
  const InputSpec(
    this.key,
    this.label, {
    this.options,
    this.kind = InputKind.text,
    this.required = false,
    this.minimum,
    this.maximum,
    this.hint,
  });
  final String key;
  final String label;
  final Map<String, String>? options;
  final InputKind kind;
  final bool required;
  final num? minimum;
  final num? maximum;
  final String? hint;
}

Future<Json?> formDialog(
  BuildContext context, {
  required String title,
  required String submit,
  List<InputSpec> fields = const [],
  Json initial = const {},
  String? message,
  Future<Json> Function(Json values)? action,
}) => showDialog<Json>(
  context: context,
  builder: (context) => _FormDialog(
    title: title,
    submit: submit,
    fields: fields,
    initial: initial,
    message: message,
    action: action,
  ),
);

class _FormDialog extends StatefulWidget {
  const _FormDialog({
    required this.title,
    required this.submit,
    required this.fields,
    required this.initial,
    this.message,
    this.action,
  });
  final String title, submit;
  final String? message;
  final List<InputSpec> fields;
  final Json initial;
  final Future<Json> Function(Json values)? action;

  @override
  State<_FormDialog> createState() => _FormDialogState();
}

class _FormDialogState extends State<_FormDialog> {
  final _form = GlobalKey<FormState>();
  final _inputs = <String, TextEditingController>{};
  final _choices = <String, String>{};
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final field in widget.fields) {
      final value = text(widget.initial[field.key], '');
      if (field.options case final options?) {
        _choices[field.key] = options.containsKey(value)
            ? value
            : options.keys.first;
      } else {
        _inputs[field.key] = TextEditingController(text: value);
      }
    }
  }

  @override
  void dispose() {
    for (final controller in _inputs.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final values = <String, dynamic>{
      ..._choices,
      for (final field in widget.fields)
        if (_inputs[field.key] case final controller?)
          field.key: field.kind == InputKind.password
              ? controller.text
              : controller.text.trim(),
    };
    try {
      final result =
          await (widget.action?.call(values) ?? Future.value(values));
      if (mounted) Navigator.of(context).pop(result);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _busy = false;
        });
      }
    }
  }

  String? _validate(InputSpec field, String? raw) {
    final value = (raw ?? '').trim();
    if (value.isEmpty) return field.required ? 'Required' : null;
    if (field.kind != InputKind.integer && field.kind != InputKind.decimal) {
      return null;
    }
    final parsed = field.kind == InputKind.integer
        ? int.tryParse(value)
        : num.tryParse(value);
    if (parsed == null || !parsed.isFinite) return 'Enter a valid number';
    if (field.minimum case final minimum? when parsed < minimum) {
      return 'Minimum $minimum';
    }
    if (field.maximum case final maximum? when parsed > maximum) {
      return 'Maximum $maximum';
    }
    return null;
  }

  Widget _field(InputSpec field) {
    final decoration = InputDecoration(
      labelText: field.label,
      hintText: field.hint,
    );
    if (field.options case final options?) {
      return DropdownButtonFormField<String>(
        initialValue: _choices[field.key],
        decoration: decoration,
        isExpanded: true,
        items: [
          for (final option in options.entries)
            DropdownMenuItem(value: option.key, child: Text(option.value)),
        ],
        onChanged: _busy
            ? null
            : (value) {
                if (value != null) _choices[field.key] = value;
              },
      );
    }
    final controller = _inputs[field.key]!;
    if (field.kind == InputKind.date) {
      return TextFormField(
        controller: controller,
        readOnly: true,
        enabled: !_busy,
        decoration: decoration.copyWith(
          suffixIcon: IconButton(
            icon: const Icon(Icons.clear),
            tooltip: 'Clear ${field.label}',
            onPressed: _busy ? null : controller.clear,
          ),
        ),
        validator: (value) => _validate(field, value),
        onTap: () async {
          final picked = await showDatePicker(
            context: context,
            initialDate: DateTime.tryParse(controller.text) ?? marketToday(),
            firstDate: DateTime(2000),
            lastDate: DateTime(2100),
          );
          if (mounted && picked != null) controller.text = dateKey(picked);
        },
      );
    }
    return TextFormField(
      controller: controller,
      enabled: !_busy,
      decoration: decoration,
      obscureText: field.kind == InputKind.password,
      minLines: field.kind == InputKind.multiline ? 2 : 1,
      maxLines: field.kind == InputKind.multiline ? 4 : 1,
      keyboardType: switch (field.kind) {
        InputKind.integer => TextInputType.number,
        InputKind.decimal => const TextInputType.numberWithOptions(
          decimal: true,
        ),
        _ => null,
      },
      validator: (value) => _validate(field, value),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.message case final message?) Text(message),
              for (final field in widget.fields)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: _field(field),
                ),
              if (_error case final message?) ErrorState(message),
              if (_busy) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(widget.submit),
        ),
      ],
    ),
  );
}

typedef RecordBuilder =
    Widget Function(
      BuildContext context,
      Json row,
      Future<void> Function() refresh,
    );

class RecordsView extends StatefulWidget {
  const RecordsView({
    super.key,
    required this.api,
    required this.path,
    required this.rowBuilder,
    this.filters = const [],
    this.initialFilters = const {},
    this.header = const [],
    this.actions = const [],
    this.poll,
    this.shouldPoll,
    this.empty = 'No matching results.',
  });
  final ApiClient api;
  final String path;
  final RecordBuilder rowBuilder;
  final List<InputSpec> filters;
  final Json initialFilters;
  final List<Widget> header;
  final List<Widget> actions;
  final Duration? poll;
  final bool Function(Json data)? shouldPoll;
  final String empty;

  @override
  State<RecordsView> createState() => _RecordsViewState();
}

class _RecordsViewState extends State<RecordsView> {
  static const _pageSize = 20;
  int _page = 1;
  late Json _filters = {...widget.initialFilters};

  Future<void> _changeFilters() async {
    final result = await formDialog(
      context,
      title: 'Filters',
      submit: 'Apply',
      fields: widget.filters,
      initial: _filters,
    );
    if (mounted && result != null) {
      setState(() {
        _filters = {..._filters, ...result};
        _page = 1;
      });
    }
  }

  @override
  Widget build(BuildContext context) => DataView<Json>(
    key: ValueKey((widget.path, _page, _filters)),
    load: () => widget.api.getObject(widget.path, {
      ..._filters,
      'page': _page,
      'page_size': _pageSize,
    }),
    poll: widget.poll,
    shouldPoll: widget.shouldPoll,
    header: [
      ...widget.header,
      if (widget.filters.isNotEmpty || widget.actions.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (widget.filters.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: _changeFilters,
                  icon: const Icon(Icons.tune, size: 18),
                  label: const Text('Filters'),
                ),
              ...widget.actions,
            ],
          ),
        ),
    ],
    content: (context, data, refresh) {
      final rows = records(data['items']);
      final total = number(data['total'])?.toInt() ?? rows.length;
      final pages = (total / _pageSize).ceil().clamp(1, 1 << 30);
      return [
        if (rows.isEmpty) Panel(children: [Text(widget.empty)]),
        for (final row in rows) widget.rowBuilder(context, row, refresh),
        if (pages > 1 || _page > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: 'Previous page',
                onPressed: _page > 1 ? () => setState(() => _page--) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text('Page $_page of $pages'),
              IconButton(
                tooltip: 'Next page',
                onPressed: _page < pages ? () => setState(() => _page++) : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ];
    },
  );
}
