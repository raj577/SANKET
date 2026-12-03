import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/platform.dart';
import '../core/widgets.dart';
import 'fyers_login.dart';
import 'scans.dart' show symbolsFrom;

export 'performance.dart' show PerformanceScreen;

class ArchivesScreen extends StatelessWidget {
  const ArchivesScreen({super.key, required this.api});
  final ApiClient api;

  @override
  Widget build(BuildContext context) => RecordsView(
    api: api,
    path: '/admin/archives',
    empty: 'No CSV archives.',
    rowBuilder: (context, data, refresh) => Panel(
      title: text(data['csv_filename'], 'Scan CSV'),
      children: [
        Readout('Scan date', marketTime(data['started_at'])),
        Readout('Archived', marketTime(data['csv_saved_at'])),
        Readout('Status', human(data['status'])),
        if (number(data['csv_size_bytes']) case final size?)
          Readout('Size', '$size bytes'),
        if (data['csv_checksum_sha256'] != null)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Checksum'),
            children: [SelectableText(text(data['csv_checksum_sha256']))],
          ),
        FilledButton.tonalIcon(
          onPressed: () => runAction(
            context,
            () => shareArchive(
              context,
              api,
              text(data['scan_id']),
              data['csv_filename'],
            ),
          ),
          icon: const Icon(Icons.download_outlined),
          label: const Text('Export CSV'),
        ),
      ],
    ),
  );
}

const _roleChoices = {'USER': 'User', 'ADMIN': 'Administrator'};
const _switchChoices = {'true': 'Enabled', 'false': 'Disabled'};

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key, required this.api});
  final ApiClient api;

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  int _revision = 0;

  Future<void> _edit([Json? account]) async {
    final adding = account == null;
    final result = await formDialog(
      context,
      title: adding ? 'Create user' : 'Edit ${text(account['name'])}',
      submit: adding ? 'Create' : 'Save',
      initial: account ?? const {'role': 'USER'},
      fields: [
        const InputSpec('name', 'Name', required: true),
        if (adding) const InputSpec('email', 'Email', required: true),
        const InputSpec('role', 'Role', options: _roleChoices),
        if (!adding)
          const InputSpec('is_active', 'Account', options: _switchChoices),
        InputSpec(
          'password',
          adding ? 'Password' : 'New password (optional)',
          kind: InputKind.password,
          required: adding,
          hint: 'At least 8 characters',
        ),
      ],
      action: (values) {
        final password = text(values['password'], '');
        if (password.isNotEmpty && password.length < 8) {
          throw const ApiException(
            'Password must contain at least 8 characters.',
          );
        }
        return widget.api.write(
          adding ? 'POST' : 'PATCH',
          adding ? '/admin/users' : '/admin/users/${account['id']}',
          body: {
            'name': values['name'],
            'role': values['role'],
            if (adding) 'email': values['email'],
            if (!adding) 'is_active': values['is_active'] == 'true',
            if (password.isNotEmpty) 'password': password,
          },
        );
      },
    );
    if (mounted && result != null) setState(() => _revision++);
  }

  @override
  Widget build(BuildContext context) => RecordsView(
    key: ValueKey(_revision),
    api: widget.api,
    path: '/admin/users',
    actions: [
      FilledButton.icon(
        onPressed: _edit,
        icon: const Icon(Icons.person_add_outlined),
        label: const Text('Create user'),
      ),
    ],
    empty: 'No user accounts.',
    rowBuilder: (context, row, refresh) => Card(
      child: ListTile(
        title: Text(text(row['name'])),
        subtitle: Text(
          '${text(row['email'])}\n${_roleChoices[row['role']] ?? human(row['role'])} · ${row['is_active'] == true ? 'Active' : 'Inactive'}',
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.edit_outlined),
        onTap: () => _edit(row),
      ),
    ),
  );
}

class AuditScreen extends StatelessWidget {
  const AuditScreen({super.key, required this.api});
  final ApiClient api;

  @override
  Widget build(BuildContext context) => RecordsView(
    api: api,
    path: '/admin/audit',
    filters: [
      InputSpec(
        'action',
        'Action',
        options: {
          '': 'All actions',
          for (final action in const [
            'CANDIDATE_APPROVED',
            'CANDIDATE_REJECTED',
            'SIGNAL_PUBLISHED',
            'SIGNAL_ENTRY_CHANGED',
            'SIGNAL_TARGET_CHANGED',
            'SIGNAL_STOPLOSS_CHANGED',
            'SIGNAL_CANCELLED',
            'SIGNAL_CLOSED',
            'USER_CREATED',
            'USER_UPDATED',
            'SETTINGS_UPDATED',
            'FYERS_TOKEN_UPDATED',
            'SCAN_STARTED',
            'PERFORMANCE_BACKFILL_STARTED',
          ])
            action: human(action),
        },
      ),
      const InputSpec(
        'entity_type',
        'Entity type',
        hint: 'e.g. published_signal',
      ),
    ],
    empty: 'No audit events match these filters.',
    rowBuilder: (context, row, refresh) => Card(
      child: ExpansionTile(
        title: Text(human(row['action'])),
        subtitle: Text(
          '${text(row['user_email'], 'System')} · ${marketTime(row['created_at'])}',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          Readout('Entity', text(row['entity_type'])),
          Readout('Entity ID', text(row['entity_id'])),
          if (row['details'] != null)
            Align(
              alignment: Alignment.centerLeft,
              child: SelectableText(
                const JsonEncoder.withIndent('  ').convert(row['details']),
              ),
            ),
        ],
      ),
    ),
  );
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.api});
  final ApiClient api;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _openingFyers = false;

  Future<Json> _load() async {
    final results = await Future.wait([
      widget.api.getObject('/admin/settings'),
      widget.api.getObject('/market/status'),
      widget.api.getObject('/market/fyers/status'),
    ]);
    return {
      'settings': results[0]['settings'],
      'market': results[1],
      'fyers': results[2],
    };
  }

  Future<void> _edit(
    BuildContext context,
    String key,
    String title,
    Json current,
    List<InputSpec> fields,
    Future<void> Function() refresh,
  ) async {
    final result = await formDialog(
      context,
      title: title,
      submit: 'Save',
      initial: {
        ...current,
        if (key == 'watchlist')
          'symbols': (current['symbols'] as List? ?? []).join(', '),
      },
      fields: fields,
      action: (values) {
        final updated = <String, dynamic>{...current};
        for (final field in fields) {
          final value = values[field.key];
          if (key == 'watchlist' && field.key == 'symbols') {
            updated[field.key] = symbolsFrom(value);
          } else if (identical(field.options, _switchChoices)) {
            updated[field.key] = value == 'true';
          } else if (field.kind == InputKind.integer) {
            updated[field.key] = int.parse(text(value));
          } else {
            updated[field.key] = value;
          }
        }
        return widget.api.write(
          'PUT',
          '/admin/settings',
          body: {
            'settings': {key: updated},
          },
        );
      },
    );
    if (result != null) await refresh();
  }

  Future<void> _exchange(
    BuildContext context,
    Future<void> Function() refresh,
  ) async {
    final result = await formDialog(
      context,
      title: 'Exchange FYERS code',
      submit: 'Exchange',
      fields: const [
        InputSpec(
          'code',
          'Authorization code',
          kind: InputKind.password,
          required: true,
        ),
      ],
      action: (values) => widget.api.write(
        'POST',
        '/market/fyers/exchange',
        query: {'code': text(values['code']).trim()},
      ),
    );
    if (result != null) await refresh();
  }

  Future<void> _connect(Future<void> Function() refresh) async {
    if (_openingFyers) return;
    setState(() => _openingFyers = true);
    try {
      final connected = await openFyersLogin(context, widget.api);
      if (!mounted) return;
      await refresh();
      if (mounted && connected == true) notify(context, 'FYERS connected.');
    } catch (error) {
      if (mounted) notify(context, error.toString());
    } finally {
      if (mounted) setState(() => _openingFyers = false);
    }
  }

  @override
  Widget build(BuildContext context) => DataView<Json>(
    load: _load,
    content: (context, data, refresh) {
      final settings = object(data['settings']);
      final market = object(data['market']);
      final provider = text(market['provider'], 'FYERS');
      final fyers = object(data['fyers']);
      final groups = <(String, String, List<InputSpec>)>[
        (
          'scanner',
          'Scanner',
          const [
            InputSpec('enabled', 'Scanner', options: _switchChoices),
            InputSpec(
              'long_enabled',
              'LONG candidates',
              options: _switchChoices,
            ),
            InputSpec(
              'short_enabled',
              'SHORT candidates',
              options: _switchChoices,
            ),
            InputSpec(
              'min_grade',
              'Minimum grade',
              options: {'A+': 'A+', 'A': 'A', 'B+': 'B+', 'B': 'B', 'C': 'C'},
            ),
          ],
        ),
        (
          'signal_policy',
          'Signal policy',
          const [
            InputSpec(
              'allow_publish_without_stop_loss',
              'Publish without stop-loss',
              options: _switchChoices,
            ),
          ],
        ),
        (
          'market_data',
          'Live tracking',
          const [
            InputSpec(
              'tracking_enabled',
              'Track active signals',
              options: _switchChoices,
            ),
            InputSpec(
              'persist_interval_seconds',
              'Store price every (seconds)',
              kind: InputKind.integer,
              required: true,
              minimum: 10,
            ),
            InputSpec(
              'stale_after_seconds',
              'Mark price stale after (seconds)',
              kind: InputKind.integer,
              required: true,
              minimum: 30,
            ),
          ],
        ),
        (
          'watchlist',
          'Scan watchlist',
          const [
            InputSpec(
              'symbols',
              'Symbols',
              kind: InputKind.multiline,
              hint: 'Separate symbols with a comma',
            ),
          ],
        ),
        (
          'performance',
          'Performance report',
          const [
            InputSpec(
              'export_enabled',
              'Allow CSV export',
              options: _switchChoices,
            ),
          ],
        ),
      ];
      return [
        Panel(
          title: '$provider connection',
          children: [
            Readout('Configured', market['configured'] == true ? 'Yes' : 'No'),
            Readout('Transport', human(market['transport'])),
            Readout(
              'Streaming session',
              market['stream_ready'] == true ? 'Ready' : 'Not ready',
            ),
            Readout(
              'Tracking',
              market['tracking_enabled'] == true ? 'Enabled' : 'Disabled',
            ),
            Readout(
              'Poll interval',
              '${text(market['poll_interval_seconds'])} s',
            ),
            Readout('Active signals', text(market['active_signals'])),
            Readout(
              'Last price update',
              marketTime(market['last_price_update']),
            ),
          ],
        ),
        Panel(
          title: 'FYERS authorization',
          children: [
            Readout(
              'Status',
              fyers['token_valid'] == true
                  ? (fyers['expires_soon'] == true
                        ? 'Expires soon'
                        : 'Connected')
                  : fyers['token_present'] == true
                  ? 'Re-login required'
                  : 'Not connected',
            ),
            Readout(
              'Credentials',
              fyers['credentials_configured'] == true
                  ? 'Configured'
                  : 'Missing on backend',
            ),
            Readout(
              'Encryption',
              fyers['encryption_configured'] == true
                  ? 'Configured'
                  : 'Missing on backend',
            ),
            Readout('Expires', marketTime(fyers['expires_at'])),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: fyers['login_available'] == false || _openingFyers
                      ? null
                      : () => _connect(refresh),
                  child: Text(
                    _openingFyers ? 'Opening FYERS…' : 'Connect FYERS',
                  ),
                ),
                OutlinedButton(
                  onPressed: () => _exchange(context, refresh),
                  child: const Text('Enter authorization code'),
                ),
              ],
            ),
          ],
        ),
        for (final (key, title, fields) in groups)
          Panel(
            title: title,
            children: [
              for (final field in fields)
                Readout(
                  field.label,
                  key == 'watchlist'
                      ? (object(settings[key])[field.key] as List? ?? []).join(
                          ', ',
                        )
                      : field.options?[text(
                              object(settings[key])[field.key],
                            )] ??
                            text(object(settings[key])[field.key]),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: () => _edit(
                    context,
                    key,
                    title,
                    object(settings[key]),
                    fields,
                    refresh,
                  ),
                  child: const Text('Edit'),
                ),
              ),
            ],
          ),
      ];
    },
  );
}
