import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/api.dart';

/// Only the FYERS login flow and the callback configured on the backend are
/// allowed in the main frame. The callback exchanges the code on the server.
class FyersLoginRequest {
  FyersLoginRequest._(this.authorization, this.callback);

  factory FyersLoginRequest.fromResponse(Json response, {Uri? debugBackend}) {
    final authorization = Uri.tryParse(text(response['url'], ''));
    final state = text(response['state'], '');
    if (authorization == null ||
        !_isFyers(authorization) ||
        !authorization.path.endsWith('/generate-authcode') ||
        state.isEmpty ||
        authorization.queryParameters['state'] != state) {
      throw const ApiException('FYERS returned an invalid sign-in link.');
    }

    final callback = Uri.tryParse(
      authorization.queryParameters['redirect_uri'] ?? '',
    );
    if (callback == null ||
        !callback.hasAuthority ||
        callback.userInfo.isNotEmpty ||
        callback.hasFragment ||
        !callback.path.endsWith('/api/v1/market/fyers/callback')) {
      throw const ApiException(
        'The backend must use its FYERS callback as the redirect URL.',
      );
    }
    final debugHttp =
        debugBackend != null &&
        callback.scheme == 'http' &&
        _sameOrigin(callback, debugBackend);
    if (callback.scheme != 'https' && !debugHttp) {
      throw const ApiException('The FYERS callback must use HTTPS on mobile.');
    }
    return FyersLoginRequest._(authorization, callback);
  }

  final Uri authorization;
  final Uri callback;

  static bool _sameOrigin(Uri left, Uri right) =>
      left.scheme == right.scheme &&
      left.host == right.host &&
      left.port == right.port;

  static bool _isFyers(Uri uri) =>
      uri.scheme == 'https' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      (uri.host == 'fyers.in' || uri.host.endsWith('.fyers.in'));

  bool isCallback(Uri uri) =>
      _sameOrigin(uri, callback) &&
      uri.userInfo.isEmpty &&
      uri.path == callback.path;

  bool allows(Uri uri, {required bool isMainFrame}) {
    if (isCallback(uri) || _isFyers(uri)) return true;
    // Provider login pages can embed HTTPS services such as a CAPTCHA iframe.
    // Those pages cannot take over the main frame.
    return !isMainFrame &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }
}

Future<bool?> openFyersLogin(BuildContext context, ApiClient api) async {
  final response = await api.getObject('/market/fyers/login-url');
  final login = FyersLoginRequest.fromResponse(
    response,
    debugBackend: kDebugMode ? Uri.tryParse(api.server) : null,
  );
  if (!context.mounted) return null;
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => _FyersLoginPage(login: login)),
  );
}

class _FyersLoginPage extends StatefulWidget {
  const _FyersLoginPage({required this.login});

  final FyersLoginRequest login;

  @override
  State<_FyersLoginPage> createState() => _FyersLoginPageState();
}

class _FyersLoginPageState extends State<_FyersLoginPage> {
  late final WebViewController _controller;
  int _progress = 0;
  bool _callbackCompleted = false;
  bool _connected = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController(
      onPermissionRequest: (request) => unawaited(request.deny()),
    );
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _navigate,
          onProgress: (progress) {
            if (mounted) setState(() => _progress = progress);
          },
          onPageStarted: (_) {
            if (mounted) {
              setState(() {
                _callbackCompleted = false;
                _connected = false;
                _error = null;
              });
            }
          },
          onPageFinished: (url) => unawaited(_pageFinished(url)),
          onWebResourceError: (error) {
            if (error.isForMainFrame != false) {
              _showError('Unable to load the FYERS sign-in page.');
            }
          },
        ),
      );
      if (mounted) await _controller.loadRequest(widget.login.authorization);
    } catch (_) {
      _showError('Unable to open the FYERS sign-in page.');
    }
  }

  NavigationDecision _navigate(NavigationRequest navigation) {
    final uri = Uri.tryParse(navigation.url);
    if (uri != null &&
        widget.login.allows(uri, isMainFrame: navigation.isMainFrame)) {
      return NavigationDecision.navigate;
    }
    if (navigation.isMainFrame) {
      _showError('FYERS attempted to open an unrecognized sign-in page.');
    }
    return NavigationDecision.prevent;
  }

  Future<void> _pageFinished(String url) async {
    final uri = Uri.tryParse(url);
    if (!mounted || uri == null || !widget.login.isCallback(uri)) return;

    var connected = false;
    try {
      // Read the backend's result title only. Flutter does not extract or
      // exchange the authorization code from the callback URL.
      final title = await _controller.getTitle();
      final currentUrl = await _controller.currentUrl();
      final current = Uri.tryParse(currentUrl ?? '');
      connected =
          current != null &&
          widget.login.isCallback(current) &&
          title == 'FYERS connected';
    } catch (_) {
      // Some WebView implementations cannot read a title after a failed load.
    }
    if (!mounted) return;
    setState(() {
      _progress = 100;
      _callbackCompleted = true;
      _connected = connected;
    });
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() {
      _progress = 100;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Connect FYERS')),
    body: SafeArea(
      child: Column(
        children: [
          if (_progress < 100) LinearProgressIndicator(value: _progress / 100),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(error, textAlign: TextAlign.center),
            ),
          Expanded(child: WebViewWidget(controller: _controller)),
          if (_callbackCompleted || _error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(_connected),
                child: const Text('Return to settings'),
              ),
            ),
        ],
      ),
    ),
  );
}
