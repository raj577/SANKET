import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'api.dart';

class PushNotice {
  const PushNotice._(this.event, this.id, this.title, this.body);

  final String event;
  final String id;
  final String title;
  final String body;

  bool get isScan => event.startsWith('scan_');

  static PushNotice? fromMessage(RemoteMessage message) {
    final event = message.data['event'];
    if (![
      'scan_completed',
      'scan_failed',
      'target_hit',
      'signal_published',
    ].contains(event)) {
      return null;
    }
    final kind = event as String;
    final id = message.data[kind.startsWith('scan_') ? 'scan_id' : 'signal_id'];
    if (id is! String ||
        !RegExp(
          r'^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$',
        ).hasMatch(id)) {
      return null;
    }
    final title =
        message.notification?.title ??
        switch (kind) {
          'scan_completed' => 'Scan completed',
          'scan_failed' => 'Scan failed',
          'target_hit' => 'Target hit',
          _ => 'New stock pick',
        };
    return PushNotice._(
      kind,
      id,
      title,
      message.notification?.body ?? text(message.data['symbol'], ''),
    );
  }
}

class PushNotifications with WidgetsBindingObserver {
  PushNotifications({
    required this.api,
    required this.onForeground,
    required this.onOpen,
    required this.onAvailability,
  });

  final ApiClient api;
  final ValueChanged<PushNotice> onForeground;
  final ValueChanged<PushNotice> onOpen;
  final VoidCallback onAvailability;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  FirebaseMessaging? _messaging;
  Future<bool>? _registration;
  String? _accountId;
  String? _registered;
  int _generation = 0;
  bool _signingOut = false;
  bool _disposed = false;

  bool get available => _messaging != null;

  Future<void> start() async {
    if (kIsWeb ||
        ![
          TargetPlatform.android,
          TargetPlatform.iOS,
        ].contains(defaultTargetPlatform)) {
      return;
    }
    try {
      await Firebase.initializeApp();
    } catch (_) {
      // Builds can be used without push when native Firebase files are absent.
      return;
    }
    if (_disposed) return;

    final messaging = _messaging = FirebaseMessaging.instance;
    WidgetsBinding.instance.addObserver(this);
    api.addListener(_accountChanged);
    _subscriptions.addAll([
      messaging.onTokenRefresh.listen((_) => _syncSilently()),
      FirebaseMessaging.onMessage.listen((message) {
        final notice = PushNotice.fromMessage(message);
        if (_accountId != null && !_signingOut && notice != null) {
          onForeground(notice);
        }
      }),
      FirebaseMessaging.onMessageOpenedApp.listen(_open),
    ]);
    _accountChanged();
    onAvailability();
    try {
      final initial = await messaging.getInitialMessage();
      if (!_disposed && initial != null) _open(initial);
    } catch (_) {
      // A failure to recover an old notification does not block sign-in.
    }
  }

  void _open(RemoteMessage message) {
    if (_signingOut || (_accountId == null && !api.restoring)) return;
    if (PushNotice.fromMessage(message) case final notice?) onOpen(notice);
  }

  void _accountChanged() {
    final next = api.account?['id'] as String?;
    if (next == _accountId) return;
    final previous = _accountId;
    _accountId = next;
    _generation++;
    _registered = null;
    _registration = null;
    if (next != null) {
      _signingOut = false;
      unawaited(_syncSilently(prompt: true));
    } else if (previous != null && !_signingOut) {
      unawaited(_clearDevice());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_syncSilently());
  }

  Future<void> _syncSilently({bool prompt = false}) async {
    try {
      await enable(prompt: prompt);
    } catch (_) {
      // Retry on resume, token rotation, or the Notifications action.
    }
  }

  Future<bool> enable({bool prompt = true}) async {
    final messaging = _messaging;
    if (_disposed || messaging == null || _accountId == null || _signingOut) {
      return false;
    }
    final pending = _registration;
    if (pending != null) return pending;
    final task = _register(messaging, _generation, prompt);
    _registration = task;
    try {
      return await task;
    } finally {
      if (identical(_registration, task)) _registration = null;
    }
  }

  bool _isCurrent(int generation) =>
      !_disposed &&
      !_signingOut &&
      _accountId != null &&
      generation == _generation;

  Future<bool> _register(
    FirebaseMessaging messaging,
    int generation,
    bool prompt,
  ) async {
    final permission = prompt
        ? await messaging.requestPermission()
        : await messaging.getNotificationSettings();
    if (![
          AuthorizationStatus.authorized,
          AuthorizationStatus.provisional,
        ].contains(permission.authorizationStatus) ||
        !_isCurrent(generation)) {
      return false;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS &&
        await messaging.getAPNSToken() == null) {
      return false;
    }
    final token = await messaging.getToken();
    if (token == null || !_isCurrent(generation)) return false;
    final previous = _registered;
    if (previous == token) return true;
    await api.write(
      'PUT',
      '/notifications/device',
      body: {'token': token, 'previous_token': ?previous},
    );
    if (!_isCurrent(generation)) return false;
    _registered = token;
    return true;
  }

  Future<void> beforeSignOut() async {
    _signingOut = true;
    _generation++;
    final registered = _registered;
    _registered = null;
    try {
      final token =
          registered ??
          await _messaging?.getToken().timeout(const Duration(seconds: 2));
      if (token != null) {
        await api
            .write(
              'POST',
              '/notifications/device/remove',
              body: {'token': token},
            )
            .timeout(const Duration(seconds: 3));
      }
    } catch (_) {
      // Invalidating the Firebase token still stops delivery on this device.
    } finally {
      await _clearDevice();
    }
  }

  Future<void> _clearDevice() async {
    try {
      await _messaging?.deleteToken().timeout(const Duration(seconds: 2));
    } catch (_) {
      // Sign-out remains available when Firebase or the network is unavailable.
    }
  }

  void dispose() {
    _disposed = true;
    api.removeListener(_accountChanged);
    if (_messaging != null) WidgetsBinding.instance.removeObserver(this);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
  }
}
