import 'package:flutter_test/flutter_test.dart';
import 'package:sanket_mobile/core/api.dart';
import 'package:sanket_mobile/screens/fyers_login.dart';

const _callback = 'https://sanket.example/api/v1/market/fyers/callback';

Json _response({
  String host = 'api-t1.fyers.in',
  String callback = _callback,
  String state = 'signed-state',
}) => {
  'state': 'signed-state',
  'url': Uri.https(host, '/api/v3/generate-authcode', {
    'redirect_uri': callback,
    'state': state,
  }).toString(),
};

void main() {
  test('FYERS hosts and the configured callback can use the main frame', () {
    final login = FyersLoginRequest.fromResponse(_response());
    expect(login.allows(login.authorization, isMainFrame: true), isTrue);
    expect(
      login.allows(
        Uri.parse('https://trade.fyers.in/login'),
        isMainFrame: true,
      ),
      isTrue,
    );
    final redirect = Uri.parse(
      '$_callback?state=signed-state&auth_code=one-time',
    );
    expect(login.isCallback(redirect), isTrue);
    expect(login.allows(redirect, isMainFrame: true), isTrue);
  });

  test('unrelated main-frame URLs and callback lookalikes are blocked', () {
    final login = FyersLoginRequest.fromResponse(_response());
    for (final url in [
      'https://fyers.in.example.com/login',
      'https://sanket.example.evil.com/api/v1/market/fyers/callback',
      'https://sanket.example:8443/api/v1/market/fyers/callback',
      'https://sanket.example/api/v1/market/fyers/callback/other',
      'https://user@sanket.example/api/v1/market/fyers/callback',
      'https://user@api-t1.fyers.in/generate-authcode',
      'http://api-t1.fyers.in/redirect',
      'intent://open-provider',
    ]) {
      expect(
        login.allows(Uri.parse(url), isMainFrame: true),
        isFalse,
        reason: url,
      );
    }
    expect(
      login.allows(
        Uri.parse('https://example.com/captcha'),
        isMainFrame: false,
      ),
      isTrue,
    );
  });

  test('unrecognized FYERS links and mismatched OAuth state are rejected', () {
    for (final response in [
      _response(host: 'fyers.in.example.com'),
      _response(callback: 'https://sanket.example/elsewhere'),
      _response(state: 'wrong-state'),
    ]) {
      expect(
        () => FyersLoginRequest.fromResponse(response),
        throwsA(isA<ApiException>()),
      );
    }
  });

  test('HTTP callback is confined to an explicitly selected debug backend', () {
    final callback = Uri.parse(
      'http://10.0.2.2:8000/api/v1/market/fyers/callback',
    );
    final response = _response(callback: callback.toString());
    expect(
      () => FyersLoginRequest.fromResponse(response),
      throwsA(isA<ApiException>()),
    );
    expect(
      () => FyersLoginRequest.fromResponse(
        response,
        debugBackend: Uri.parse('http://10.0.2.2:8080'),
      ),
      throwsA(isA<ApiException>()),
    );
    final login = FyersLoginRequest.fromResponse(
      response,
      debugBackend: Uri.parse('http://10.0.2.2:8000'),
    );
    expect(login.isCallback(callback), isTrue);
  });
}
