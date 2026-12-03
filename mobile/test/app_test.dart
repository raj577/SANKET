import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sanket_mobile/core/api.dart';
import 'package:sanket_mobile/main.dart';
import 'package:sanket_mobile/screens/performance.dart';
import 'package:sanket_mobile/screens/splash.dart';

class _MemorySession implements SessionStorage {
  _MemorySession([this.data = const {}]);
  Json data;

  @override
  Future<Json> read() async => data;

  @override
  Future<void> write(Json data) async => this.data = Map.of(data);
}

http.Response _json(Object? data, [int status = 200]) => http.Response(
  jsonEncode(data),
  status,
  headers: {'content-type': 'application/json'},
);

Json _profile(String role) => {
  'id': 'account-${role.toLowerCase()}',
  'name': 'Test account',
  'email': 'person@example.com',
  'role': role,
  'is_active': true,
};

const _session = {
  'server': 'https://api.example.com',
  'access_token': 'original-access-token',
  'refresh_token': 'original-refresh-token',
};

const _page = {'items': [], 'total': 0};

void main() {
  test(
    'one refresh rotates the token for concurrent authorized requests',
    () async {
      final storage = _MemorySession(_session);
      final bothInitialRequests = Completer<void>();
      var initial = 0;
      var refresh = 0;
      var retried = 0;
      final api = ApiClient(
        storage: storage,
        serverUrl: _session['server'],
        httpClient: MockClient((request) async {
          final path = request.url.path;
          if (path == '/api/v1/auth/me') return _json(_profile('USER'));
          if (path == '/api/v1/auth/refresh') {
            refresh++;
            expect(jsonDecode(request.body), {
              'refresh_token': 'original-refresh-token',
            });
            await bothInitialRequests.future;
            return _json({
              'access_token': 'new-access-token',
              'refresh_token': 'new-refresh-token',
            });
          }
          if (request.headers['Authorization'] ==
              'Bearer original-access-token') {
            initial++;
            if (initial == 2) bothInitialRequests.complete();
            return _json({'detail': 'Expired'}, 401);
          }
          expect(request.headers['Authorization'], 'Bearer new-access-token');
          retried++;
          return _json(_page);
        }),
      );
      addTearDown(api.dispose);
      await api.restore();
      await Future.wait([api.get('/signals'), api.get('/signals/active')]);
      expect(refresh, 1);
      expect(retried, 2);
      expect(storage.data['refresh_token'], 'new-refresh-token');
    },
  );

  testWidgets('chart splash leads to sign-in and the active signals home', (
    tester,
  ) async {
    final storage = _MemorySession();
    final paths = <String>[];
    final api = ApiClient(
      storage: storage,
      httpClient: MockClient((request) async {
        paths.add(request.url.path);
        return switch (request.url.path) {
          '/api/v1/auth/login' => _json(_session),
          '/api/v1/auth/me' => _json(_profile('USER')),
          '/api/v1/signals/summary' => _json({'active': 0, 'total': 0}),
          _ => _json(_page),
        };
      }),
    );
    addTearDown(api.dispose);
    await tester.pumpWidget(SanketApp(client: api));
    expect(find.byType(ChartSplash), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('Backend URL'), findsNothing);
    expect(find.byType(TextFormField), findsNWidgets(2));
    await tester.enterText(
      find.byKey(const ValueKey('account-email')),
      'person@example.com',
    );
    await tester.enterText(
      find.byKey(const ValueKey('account-password')),
      'test-password',
    );
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(paths, contains('/api/v1/auth/login'));
    expect(find.text('Scans'), findsNothing);
    expect(find.text('Candidates'), findsNothing);
    expect(storage.data['server'], api.server);
    expect(paths, contains('/api/v1/signals/active'));
    expect(paths, isNot(contains('/api/v1/signals/summary')));
    expect(find.text('Overview'), findsNothing);
    expect(find.text('Active signals'), findsOneWidget);
    expect(find.text('No signals match these filters.'), findsOneWidget);
  });

  testWidgets(
    'email signup creates a regular workspace and stores its session',
    (tester) async {
      final storage = _MemorySession();
      Json? signup;
      final api = ApiClient(
        storage: storage,
        httpClient: MockClient((request) async {
          switch (request.url.path) {
            case '/api/v1/auth/user/signup':
              signup = object(jsonDecode(request.body));
              return _json(_session, 201);
            case '/api/v1/auth/me':
              return _json(_profile('USER'));
            default:
              return _json(_page);
          }
        }),
      );
      addTearDown(api.dispose);
      await tester.pumpWidget(SanketApp(client: api));
      await tester.pumpAndSettle();
      final create = find.text('Create an account');
      await tester.ensureVisible(create);
      await tester.tap(create);
      await tester.pumpAndSettle();

      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(3));
      expect(find.text('Backend URL'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('account-name')),
        ' Test Reader ',
      );
      await tester.enterText(
        find.byKey(const ValueKey('account-email')),
        'person@example.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey('account-password')),
        'short',
      );
      final submit = find.text('Sign up with email');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('Use at least 8 characters'), findsOneWidget);
      expect(signup, isNull);

      await tester.enterText(
        find.byKey(const ValueKey('account-password')),
        'test-password',
      );
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(signup, {
        'name': 'Test Reader',
        'email': 'person@example.com',
        'password': 'test-password',
      });
      expect(storage.data['refresh_token'], _session['refresh_token']);
      expect(find.text('Active'), findsWidgets);
      expect(find.text('Scans'), findsNothing);
    },
  );

  testWidgets('Google signup starts a regular user session', (tester) async {
    Json? credentials;
    final api = ApiClient(
      googleIdToken: () async => 'google-id-token',
      storage: _MemorySession(),
      httpClient: MockClient((request) async {
        switch (request.url.path) {
          case '/api/v1/auth/user/google/mobile':
            credentials = object(jsonDecode(request.body));
            return _json(_session);
          case '/api/v1/auth/me':
            return _json(_profile('USER'));
          default:
            return _json(_page);
        }
      }),
    );
    addTearDown(api.dispose);
    await tester.pumpWidget(SanketApp(client: api));
    await tester.pumpAndSettle();
    expect(find.text('Continue with Google'), findsOneWidget);
    final create = find.text('Create an account');
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    final googleSignup = find.text('Sign up with Google');
    await tester.ensureVisible(googleSignup);
    await tester.tap(googleSignup);
    await tester.pumpAndSettle();
    expect(credentials, {'id_token': 'google-id-token', 'signup': true});
    expect(api.account?['role'], 'USER');
  });

  test(
    'Google uses the configured HTTPS backend and handles cancellation',
    () async {
      var pickerCalls = 0;
      final api = ApiClient(
        googleIdToken: () async {
          pickerCalls++;
          return null;
        },
        storage: _MemorySession(),
        httpClient: MockClient(
          (request) => throw StateError('Unexpected request'),
        ),
      );
      addTearDown(api.dispose);

      final insecure = ApiClient(
        serverUrl: 'http://localhost:8000',
        storage: _MemorySession(),
        googleIdToken: () async =>
            throw StateError('Opening the picker over HTTP'),
      );
      addTearDown(insecure.dispose);
      await expectLater(
        insecure.continueWithGoogle(signup: false),
        throwsA(isA<ApiException>()),
      );
      await api.continueWithGoogle(signup: false);
      expect(pickerCalls, 1);
      expect(api.account, isNull);
    },
  );

  test(
    'Google session rejects an admin profile returned by the backend',
    () async {
      final storage = _MemorySession();
      final api = ApiClient(
        googleIdToken: () async => 'google-id-token',
        storage: storage,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/auth/me') {
            return _json(_profile('ADMIN'));
          }
          expect(request.url.path, '/api/v1/auth/user/google/mobile');
          expect(object(jsonDecode(request.body))['signup'], isFalse);
          return _json(_session);
        }),
      );
      addTearDown(api.dispose);
      await expectLater(
        api.continueWithGoogle(signup: false),
        throwsA(
          isA<ApiException>().having((error) => error.status, 'status', 403),
        ),
      );
      expect(api.account, isNull);
      expect(storage.data['refresh_token'], isNull);
    },
  );

  testWidgets(
    'admin can use the experimental watchlist, admin tools, and Coach',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const coachReply =
          'A hedge can limit some losses while leaving other risks.';
      final api = ApiClient(
        storage: _MemorySession(_session),
        serverUrl: _session['server'],
        httpClient: MockClient((request) async {
          return switch (request.url.path) {
            '/api/v1/auth/me' => _json(_profile('ADMIN')),
            '/api/v1/admin/overview' => _json({'today_scans': 2}),
            '/api/v1/coach/chat' => _json({'reply': coachReply}),
            '/api/v1/admin/experimental-watchlist' => _json({
              'available': true,
              'scan_id': 'scan-1',
              'started_at': '2026-12-01T08:30:00Z',
              'items': [
                {
                  'symbol': 'DIVISLAB',
                  'direction': 'LONG',
                  'target_strike': 12200,
                  'target_option_type': 'CE',
                },
              ],
            }),
            _ => _json(_page),
          };
        }),
      );
      addTearDown(api.dispose);
      await tester.pumpWidget(SanketApp(client: api));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Candidates'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Experimental'));
      await tester.pumpAndSettle();
      expect(find.text('DIVISLAB'), findsOneWidget);
      expect(find.text('12200 CE'), findsOneWidget);
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Published signals'), findsOneWidget);
      expect(find.text('Performance'), findsOneWidget);
      expect(find.text('CSV archives'), findsOneWidget);
      await tester.tap(find.text('Coach'));
      await tester.pumpAndSettle();
      expect(find.text('Trading Coach'), findsOneWidget);
      await tester.tap(find.text('Protective put vs collar'));
      await tester.pumpAndSettle();
      expect(find.text(coachReply), findsOneWidget);
    },
  );

  test(
    'a stored session for another server is never sent to the configured server',
    () async {
      final api = ApiClient(
        serverUrl: 'https://other.example.com',
        storage: _MemorySession(_session),
        httpClient: MockClient(
          (request) async => throw StateError('Unexpected request'),
        ),
      );
      addTearDown(api.dispose);
      await api.restore();
      expect(api.account, isNull);
      expect(api.sessionError, isNull);
      expect(api.server, 'https://other.example.com');
    },
  );

  testWidgets(
    'Coach shows an animated pending state and keeps follow-up context',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final pending = Completer<http.Response>();
      final exchanges = <Json>[];
      final api = ApiClient(
        storage: _MemorySession(_session),
        serverUrl: _session['server'],
        httpClient: MockClient((request) async {
          switch (request.url.path) {
            case '/api/v1/auth/me':
              return _json(_profile('USER'));
            case '/api/v1/coach/chat':
              exchanges.add(object(jsonDecode(request.body)));
              return exchanges.length == 1
                  ? _json({
                      'reply':
                          'A collar can cap upside to offset the cost of protection.',
                    })
                  : pending.future;
            default:
              return _json(_page);
          }
        }),
      );
      addTearDown(api.dispose);
      await tester.pumpWidget(SanketApp(client: api));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coach'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Protective put vs collar'));
      await tester.pumpAndSettle();
      const reply = 'A collar can cap upside to offset the cost of protection.';
      expect(find.text(reply), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'What about the premium?');
      await tester.tap(find.byTooltip('Send message'));
      await tester.pump();
      expect(
        find.bySemanticsLabel('Trading Coach is preparing a reply'),
        findsOneWidget,
      );
      expect(exchanges.last['question'], 'What about the premium?');
      expect(exchanges.last['history'], [
        {'question': exchanges.first['question'], 'reply': reply},
      ]);
      pending.complete(
        _json({'reply': 'The premium is part of the cost of protection.'}),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('The premium is part of the cost of protection.'),
        findsOneWidget,
      );
    },
  );

  test('performance export aligns empty forward sessions and extremes', () {
    final rows = performanceRows({
      'forward_days': 2,
      'days': [
        {
          'day': '2026-12-01',
          'offsets': [
            {'trade_date': '2026-12-02'},
          ],
          'symbols': [
            {
              'symbol': 'LTM',
              'direction': 'SHORT',
              'closes': [4200],
              'returns_pct': [3.5],
              'coverage': 'PARTIAL',
              'high_low': {
                'lowest': {
                  'offset': 1,
                  'trade_date': '2026-12-02',
                  'price': 4150,
                },
                'favourable_role': 'short',
                'favourable': true,
              },
            },
          ],
        },
      ],
    });
    expect(rows.last.length, rows.first.length);
    expect(rows.last[rows.first.indexOf('D+2_close')], isNull);
    expect(rows.last[rows.first.indexOf('signal_fit_day')], 'D+1');
  });
}
