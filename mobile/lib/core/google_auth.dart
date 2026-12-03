import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'api.dart';

const _serverClientId = String.fromEnvironment('GOOGLE_MOBILE_CLIENT_ID');
Future<void>? _initialization;

Future<String?> requestGoogleIdToken() async {
  if (_serverClientId.isEmpty ||
      kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) {
    throw const ApiException('Google sign-in is unavailable in this build.');
  }

  final google = GoogleSignIn.instance;
  try {
    await (_initialization ??= google.initialize(
      serverClientId: _serverClientId,
    ));
    await google.signOut();
    final account = await google.authenticate();
    final token = account.authentication.idToken;
    if (token == null || token.isEmpty) {
      throw const ApiException('Google did not return a valid sign-in token.');
    }
    return token;
  } on GoogleSignInException catch (error) {
    if (error.code == GoogleSignInExceptionCode.canceled) return null;
    throw const ApiException(
      'Google sign-in could not be completed. Try again or continue with email.',
    );
  }
}
