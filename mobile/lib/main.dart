import 'package:flutter/material.dart';

import 'core/api.dart';
import 'core/google_auth.dart';
import 'core/push_notifications.dart';
import 'screens/auth.dart';
import 'screens/scans.dart';
import 'screens/signals.dart';
import 'screens/splash.dart';
import 'screens/workspace.dart';

void main() => runApp(const SanketApp(enablePush: true));

class SanketApp extends StatefulWidget {
  const SanketApp({super.key, this.client, this.enablePush = false});
  final ApiClient? client;
  final bool enablePush;

  @override
  State<SanketApp> createState() => _SanketAppState();
}

class _SanketAppState extends State<SanketApp> {
  late final ApiClient _api =
      widget.client ?? ApiClient(googleIdToken: requestGoogleIdToken);
  var _navigator = GlobalKey<NavigatorState>();
  var _messenger = GlobalKey<ScaffoldMessengerState>();
  Object? _routeOwner;
  PushNotifications? _push;
  PushNotice? _pendingNotice;
  bool _splashFinished = false;

  @override
  void initState() {
    super.initState();
    _api.addListener(_onSessionChanged);
    if (widget.enablePush) {
      _push = PushNotifications(
        api: _api,
        onForeground: _showNotification,
        onOpen: _openNotification,
        onAvailability: () {
          if (mounted) setState(() {});
        },
      )..start();
    }
    _api.restore();
  }

  bool _canOpen(PushNotice notice) =>
      _api.account != null && (!notice.isScan || _api.isAdmin);

  void _onSessionChanged() {
    if (_api.restoring || !_splashFinished) return;
    final owner = _api.account?['id'];
    if (owner != _routeOwner) {
      _messenger.currentState?.clearSnackBars();
      _navigator = GlobalKey<NavigatorState>();
      _messenger = GlobalKey<ScaffoldMessengerState>();
      _routeOwner = owner;
    }
    final notice = _pendingNotice;
    _pendingNotice = null;
    if (owner != null && notice != null) {
      _openNotification(notice);
    }
  }

  void _finishSplash() {
    if (!mounted || _splashFinished) return;
    setState(() {
      _splashFinished = true;
      _onSessionChanged();
    });
  }

  void _openNotification(PushNotice notice) {
    if (_api.restoring || !_splashFinished) {
      _pendingNotice = notice;
      return;
    }
    final accountId = _api.account?['id'];
    if (!_canOpen(notice)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_canOpen(notice) || _api.account?['id'] != accountId) {
        return;
      }
      final navigator = _navigator.currentState;
      if (navigator == null) return;
      navigator.push(
        MaterialPageRoute<void>(
          builder: (context) => Scaffold(
            appBar: AppBar(
              title: Text(notice.isScan ? 'Scan details' : 'Signal details'),
            ),
            body: SafeArea(
              child: notice.isScan
                  ? ScanDetail(api: _api, id: notice.id)
                  : SignalDetail(api: _api, id: notice.id, admin: _api.isAdmin),
            ),
          ),
        ),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _showNotification(PushNotice notice) {
    if (!_canOpen(notice)) return;
    _messenger.currentState?.showSnackBar(
      SnackBar(
        content: Text(
          notice.body.isEmpty
              ? notice.title
              : '${notice.title}\n${notice.body}',
        ),
        action: SnackBarAction(
          label: 'View',
          onPressed: () => _openNotification(notice),
        ),
      ),
    );
  }

  Future<void> _signOut() async {
    await _push?.beforeSignOut();
    await _api.signOut();
  }

  @override
  void dispose() {
    _push?.dispose();
    _api.removeListener(_onSessionChanged);
    if (widget.client == null) _api.dispose();
    super.dispose();
  }

  ThemeData _theme(Brightness brightness) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xff166956),
      brightness: brightness,
    );
    return ThemeData(
      colorScheme: colors,
      useMaterial3: true,
      scaffoldBackgroundColor: brightness == Brightness.light
          ? const Color(0xfff3f6f4)
          : colors.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        surfaceTintColor: colors.surface,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: colors.surface,
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 10),
        shape: RoundedRectangleBorder(
          side: BorderSide(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
        isDense: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _api,
    builder: (context, child) => MaterialApp(
      key: ValueKey(_splashFinished ? _routeOwner : null),
      navigatorKey: _navigator,
      scaffoldMessengerKey: _messenger,
      debugShowCheckedModeBanner: false,
      title: 'Sanket',
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: _api.restoring || !_splashFinished
          ? ChartSplash(onFinished: _finishSplash)
          : _api.account == null
          ? SignInScreen(api: _api)
          : WorkspaceScreen(
              api: _api,
              enableNotifications: _push?.available == true
                  ? _push!.enable
                  : null,
              signOut: _signOut,
            ),
    ),
  );
}
