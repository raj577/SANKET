import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/widgets.dart';
import 'candidates.dart';
import 'operations.dart';
import 'scans.dart';
import 'signals.dart';
import 'trading_coach.dart';

class WorkspaceScreen extends StatefulWidget {
  const WorkspaceScreen({
    super.key,
    required this.api,
    required this.signOut,
    this.enableNotifications,
  });
  final ApiClient api;
  final Future<void> Function() signOut;
  final Future<bool> Function()? enableNotifications;

  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  int _index = 0;
  final _visited = {0};

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    const coachDestination = NavigationDestination(
      icon: Icon(Icons.auto_awesome_outlined),
      label: 'Coach',
    );
    final coach = TradingCoachScreen(api: api);
    final destinations = api.isAdmin
        ? const [
            NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              label: 'Overview',
            ),
            NavigationDestination(
              icon: Icon(Icons.radar_outlined),
              label: 'Scans',
            ),
            NavigationDestination(
              icon: Icon(Icons.fact_check_outlined),
              label: 'Candidates',
            ),
            coachDestination,
            NavigationDestination(icon: Icon(Icons.menu), label: 'More'),
          ]
        : const [
            NavigationDestination(
              icon: Icon(Icons.stacked_line_chart_rounded),
              label: 'Active',
            ),
            NavigationDestination(icon: Icon(Icons.history), label: 'History'),
            coachDestination,
          ];
    final views = api.isAdmin
        ? <Widget>[
            _AdminOverview(api: api),
            ScansScreen(api: api),
            CandidatesScreen(api: api),
            coach,
            _AdminMenu(api: api),
          ]
        : <Widget>[
            SignalsScreen(api: api, mode: SignalsMode.active),
            SignalsScreen(api: api, mode: SignalsMode.history),
            coach,
          ];
    final titles = api.isAdmin
        ? ['Overview', 'Scans', 'Candidates', 'Trading Coach', 'More']
        : ['Active signals', 'Signal history', 'Trading Coach'];
    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_index]),
        actions: [
          if (widget.enableNotifications != null)
            IconButton(
              tooltip: 'Notifications',
              icon: const Icon(Icons.notifications_outlined),
              onPressed: () => runAction(context, () async {
                final enabled = await widget.enableNotifications!();
                if (context.mounted) {
                  notify(
                    context,
                    enabled
                        ? 'Notifications are enabled.'
                        : 'Allow notifications in device settings. On iOS, try again after permission is granted.',
                  );
                }
              }),
            ),
          IconButton(
            tooltip: 'Account',
            icon: const Icon(Icons.account_circle_outlined),
            onPressed: () async {
              final signOut = await formDialog(
                context,
                title: text(api.account?['name'], 'Account'),
                submit: 'Sign out',
                message:
                    '${text(api.account?['email'])}\n${api.isAdmin ? 'Administrator' : 'User'}',
              );
              if (signOut != null && context.mounted) {
                await runAction(context, widget.signOut);
              }
            },
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _index,
          children: [
            for (var i = 0; i < views.length; i++)
              if (_visited.contains(i))
                TickerMode(enabled: i == _index, child: views[i])
              else
                const SizedBox.shrink(),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (index) => setState(() {
          _index = index;
          _visited.add(index);
        }),
        destinations: destinations,
      ),
    );
  }
}

class _AdminMenu extends StatelessWidget {
  const _AdminMenu({required this.api});
  final ApiClient api;

  @override
  Widget build(BuildContext context) {
    final destinations = [
      (
        title: 'Published signals',
        icon: Icons.show_chart,
        view: SignalsScreen(api: api, mode: SignalsMode.admin),
      ),
      (
        title: 'Performance',
        icon: Icons.insights_outlined,
        view: PerformanceScreen(api: api),
      ),
      (
        title: 'CSV archives',
        icon: Icons.inventory_2_outlined,
        view: ArchivesScreen(api: api),
      ),
      (title: 'Users', icon: Icons.group_outlined, view: UsersScreen(api: api)),
      (
        title: 'Settings',
        icon: Icons.settings_outlined,
        view: SettingsScreen(api: api),
      ),
      (
        title: 'Audit log',
        icon: Icons.receipt_long_outlined,
        view: AuditScreen(api: api),
      ),
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final item in destinations)
          Card(
            child: ListTile(
              leading: Icon(item.icon),
              title: Text(item.title),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openPage(context, item.title, item.view),
            ),
          ),
      ],
    );
  }
}

class _AdminOverview extends StatelessWidget {
  const _AdminOverview({required this.api});
  final ApiClient api;

  Future<Json> _load() async {
    final today = marketToday();
    final yesterday = dateKey(today.subtract(const Duration(days: 1)));
    final results = await Future.wait([
      api.getObject('/admin/overview'),
      api.getObject('/admin/scans', {'page_size': 5}),
      api.getObject('/admin/signals', {
        'page_size': 5,
        'date_from': dateKey(today),
        'date_to': dateKey(today),
      }),
      api.getObject('/admin/signals', {
        'page_size': 5,
        'date_from': yesterday,
        'date_to': yesterday,
      }),
    ]);
    return {
      'summary': results[0],
      'latest': results[1],
      'today': results[2],
      'yesterday': results[3],
    };
  }

  @override
  Widget build(BuildContext context) => DataView<Json>(
    load: _load,
    poll: const Duration(seconds: 30),
    content: (context, data, refresh) {
      final summary = object(data['summary']);
      const metrics = <String, String>{
        'today_scans': 'Scans today',
        'pending_approvals': 'Pending review',
        'active_signals': 'Active signals',
        'target_hits': 'Targets hit',
        'total_scanned_stocks': 'Symbols scanned',
        'successful_scans': 'Successful scans',
        'failed_scans': 'Failed scans',
        'long_candidates': 'Long candidates',
        'short_candidates': 'Short candidates',
        'published_signals': 'Published',
        'stoploss_hits': 'Stop-loss hits',
        'csv_archive_count': 'CSV archives',
      };
      return [
        Panel(
          title: 'Market overview',
          children: [
            LayoutBuilder(
              builder: (context, constraints) => Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final metric in metrics.entries)
                    SizedBox(
                      width: (constraints.maxWidth - 8) / 2,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              text(summary[metric.key]),
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                            Text(
                              metric.value,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(),
            Readout('Provider', text(summary['market_data_provider'])),
            Readout('Provider status', human(summary['market_data_status'])),
            Readout('Collector', human(summary['collector_status'])),
          ],
        ),
        Panel(
          title: 'Recent scans',
          children: [
            for (final row in records(object(data['latest'])['items']))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(marketTime(row['started_at'])),
                trailing: StatusLabel(row['status']),
                onTap: () => showScan(context, api, row),
              ),
            if (records(object(data['latest'])['items']).isEmpty)
              const Text('No scans yet.'),
          ],
        ),
        _signals(context, data, 'today', 'Published today'),
        _signals(context, data, 'yesterday', 'Published yesterday'),
      ];
    },
  );

  Widget _signals(BuildContext context, Json data, String key, String title) {
    final rows = records(object(data[key])['items']);
    return Panel(
      title: title,
      children: [
        if (rows.isEmpty) const Text('No signals.'),
        for (final row in rows)
          SignalTile(
            signal: row,
            onTap: () => showSignal(context, api, row, admin: true),
          ),
      ],
    );
  }
}
