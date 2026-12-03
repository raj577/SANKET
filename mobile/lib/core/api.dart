import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

typedef Json = Map<String, dynamic>;

Json object(Object? value) => value is Json ? value : <String, dynamic>{};
List<Json> records(Object? value) =>
    value is List ? value.whereType<Json>().toList() : <Json>[];
num? number(Object? value) =>
    value is num ? value : num.tryParse(value?.toString() ?? '');
String text(Object? value, [String fallback = '—']) =>
    value == null || value == '' ? fallback : value.toString();

class ApiException implements Exception {
  const ApiException(this.message, {this.status});
  final String message;
  final int? status;

  @override
  String toString() => message;
}

abstract class SessionStorage {
  Future<Json> read();
  Future<void> write(Json data);
}

class SecureSessionStorage implements SessionStorage {
  static const _key = 'sanket.session.v1';
  final _storage = const FlutterSecureStorage();

  @override
  Future<Json> read() async {
    final raw = await _storage.read(key: _key);
    return raw == null ? {} : object(jsonDecode(raw));
  }

  @override
  Future<void> write(Json data) =>
      _storage.write(key: _key, value: jsonEncode(data));
}

class _Tokens {
  _Tokens(Json value)
    : access = text(value['access_token'], ''),
      refresh = text(value['refresh_token'], '') {
    if (access.isEmpty || refresh.isEmpty) {
      throw const ApiException('The server did not return a valid session.');
    }
  }

  final String access;
  final String refresh;
}

class ApiClient extends ChangeNotifier {
  ApiClient({
    http.Client? httpClient,
    SessionStorage? storage,
    Future<String?> Function()? googleIdToken,
    String? serverUrl,
  }) : _http = httpClient ?? http.Client(),
       _storage = storage ?? SecureSessionStorage(),
       _googleIdToken = googleIdToken,
       server = _normalizeServer(serverUrl ?? _defaultServer);

  final http.Client _http;
  final SessionStorage _storage;
  final Future<String?> Function()? _googleIdToken;
  static const _timeout = Duration(seconds: 35);
  static const _defaultServer = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://sankt.duckdns.org',
  );

  final String server;
  Json? account;
  bool restoring = true;
  String? sessionError;
  _Tokens? _tokens;
  Future<void>? _refreshing;
  Future<void> _storageWrites = Future<void>.value();
  int _session = 0;
  bool _disposed = false;

  bool get isAdmin => account?['role'] == 'ADMIN';

  static String _normalizeServer(String input) {
    final value = input.trim();
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !['http', 'https'].contains(uri.scheme)) {
      throw const ApiException(
        'This build has an invalid server configuration.',
      );
    }
    if (uri.scheme != 'https' && !kDebugMode) {
      throw const ApiException('This app requires an HTTPS backend URL.');
    }
    return value.replaceFirst(RegExp(r'/+(?:api/v1/*)?$'), '');
  }

  Future<void> _store() {
    final tokens = _tokens;
    final contents = <String, dynamic>{
      'server': server,
      if (tokens != null) ...{
        'access_token': tokens.access,
        'refresh_token': tokens.refresh,
      },
    };
    final write = _storageWrites.then((_) => _storage.write(contents));
    _storageWrites = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  Future<void> restore() async {
    try {
      final saved = await _storage.read();
      if (saved['refresh_token'] != null &&
          Uri.parse(_normalizeServer(text(saved['server'], server))) ==
              Uri.parse(server)) {
        _tokens = _Tokens(saved);
        account = await _profile();
      }
    } catch (error) {
      sessionError = error is ApiException
          ? error.message
          : 'Could not restore your session. Sign in again.';
    } finally {
      restoring = false;
      _notify();
    }
  }

  Future<void> signIn(String email, String password) => _authenticate(
    '/auth/login',
    {'email': email.trim(), 'password': password},
  );

  Future<void> signUp(String name, String email, String password) =>
      _authenticate('/auth/user/signup', {
        'name': name.trim(),
        'email': email.trim(),
        'password': password,
      }, userOnly: true);

  Future<void> continueWithGoogle({required bool signup}) async {
    if (Uri.parse(server).scheme != 'https') {
      throw const ApiException(
        'Use the HTTPS backend configured in this build for Google sign-in.',
      );
    }
    final requestToken = _googleIdToken;
    if (requestToken == null) {
      throw const ApiException('Google sign-in is unavailable in this build.');
    }
    final session = _session;
    final token = await requestToken();
    if (token == null) return;
    _checkSession(session);
    await _authenticate('/auth/user/google/mobile', {
      'id_token': token,
      'signup': signup,
    }, userOnly: true);
  }

  Future<void> _authenticate(
    String path,
    Json body, {
    bool userOnly = false,
  }) async {
    final session = ++_session;
    _tokens = null;
    _refreshing = null;
    sessionError = null;
    try {
      final result = await _send('POST', path, body: body);
      _checkSession(session);
      _tokens = _Tokens(object(_decode(result)));
      final profile = await _profile();
      _checkSession(session);
      if (userOnly && profile['role'] != 'USER') {
        throw const ApiException(
          'An active user account is required.',
          status: 403,
        );
      }
      await _store();
      _checkSession(session);
      account = profile;
      _notify();
    } catch (_) {
      if (_session == session) {
        _tokens = null;
        await _store();
      }
      rethrow;
    }
  }

  Future<void> signOut() async {
    final refresh = _tokens?.refresh;
    final url = server;
    ++_session;
    _tokens = null;
    _refreshing = null;
    account = null;
    sessionError = null;
    _notify();
    await _store();
    if (refresh != null) {
      try {
        await _send(
          'POST',
          '/auth/logout',
          base: url,
          body: {'refresh_token': refresh},
        );
      } on ApiException {
        // Credentials have already been cleared on this device.
      }
    }
  }

  Future<Object?> get(String path, [Json? query]) async =>
      _decode(await _request('GET', path, query: query));

  Future<Json> _profile() async {
    final profile = await getObject('/auth/me');
    if (!['ADMIN', 'USER'].contains(profile['role']) ||
        profile['is_active'] != true) {
      throw const ApiException(
        'The server did not return an active Sanket account.',
      );
    }
    return profile;
  }

  Future<Json> getObject(String path, [Json? query]) async =>
      object(await get(path, query));

  Future<Json> write(
    String method,
    String path, {
    Json? body,
    Json? query,
  }) async =>
      object(_decode(await _request(method, path, body: body, query: query)));

  Future<Uint8List> download(String path) async =>
      (await _request('GET', path)).bodyBytes;

  Future<http.Response> _request(
    String method,
    String path, {
    Json? query,
    Json? body,
  }) async {
    final session = _session;
    final token = _tokens?.access;
    if (token == null) {
      throw const ApiException('Sign in to continue.', status: 401);
    }
    try {
      final response = await _send(
        method,
        path,
        query: query,
        body: body,
        token: token,
      );
      _checkSession(session);
      return response;
    } on ApiException catch (error) {
      if (error.status != 401) rethrow;
      _checkSession(session);
      if (_tokens?.access == token) {
        final flight = _refreshing ??= _refresh(session);
        try {
          await flight;
        } finally {
          if (identical(_refreshing, flight)) _refreshing = null;
        }
      }
      _checkSession(session);
      try {
        final response = await _send(
          method,
          path,
          query: query,
          body: body,
          token: _tokens?.access,
        );
        _checkSession(session);
        return response;
      } on ApiException catch (error) {
        if (error.status == 401) await _expire(session);
        rethrow;
      }
    }
  }

  Future<void> _refresh(int session) async {
    try {
      final refresh = _tokens?.refresh;
      final response = await _send(
        'POST',
        '/auth/refresh',
        body: {'refresh_token': refresh},
      );
      _checkSession(session);
      _tokens = _Tokens(object(_decode(response)));
      await _store();
    } on ApiException catch (error) {
      if (error.status == 401) await _expire(session);
      rethrow;
    }
  }

  Future<void> _expire(int session) async {
    if (session != _session) return;
    ++_session;
    _tokens = null;
    account = null;
    sessionError = 'Your session expired. Sign in again.';
    _notify();
    await _store();
  }

  Future<http.Response> _send(
    String method,
    String path, {
    String? base,
    String? token,
    Json? query,
    Json? body,
  }) async {
    final queryParameters = <String, String>{
      for (final entry in (query ?? const <String, dynamic>{}).entries)
        if (entry.value != null && entry.value != '')
          entry.key: '${entry.value}',
    };
    final uri = Uri.parse('${base ?? server}/api/v1$path').replace(
      queryParameters: queryParameters.isEmpty ? null : queryParameters,
    );
    final request = http.Request(method, uri)..followRedirects = false;
    request.headers['Accept'] = 'application/json, text/csv';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    try {
      final response = await _http
          .send(request)
          .then(http.Response.fromStream)
          .timeout(_timeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response;
      }
      Object? detail;
      try {
        detail = object(_decode(response))['detail'];
      } on ApiException {
        // A reverse proxy can return a non-JSON error document.
      }
      final message = detail is List
          ? detail
                .map((entry) => text(object(entry)['msg'], 'Invalid value'))
                .join('\n')
          : text(detail, 'Request failed (${response.statusCode}).');
      throw ApiException(message, status: response.statusCode);
    } on TimeoutException {
      throw const ApiException('The server took too long to respond.');
    } on http.ClientException {
      throw const ApiException('Could not connect to the backend.');
    }
  }

  Object? _decode(http.Response response) {
    if (response.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const ApiException(
        'The server returned an unexpected response. Check the backend URL.',
      );
    }
  }

  void _checkSession(int session) {
    if (session != _session || _disposed) {
      throw const ApiException(
        'The session changed. Sign in again.',
        status: 401,
      );
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _http.close();
    super.dispose();
  }
}
