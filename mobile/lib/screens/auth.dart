import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/widgets.dart';

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _hidePassword = true;
  bool _busy = false;
  bool _signup = false;
  late String? _error = widget.api.sessionError;

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    await _runAuth(
      () => _signup
          ? widget.api.signUp(_name.text, _email.text, _password.text)
          : widget.api.signIn(_email.text, _password.text),
    );
  }

  Future<void> _runAuth(Future<void> Function() action) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _switchMode() {
    _form.currentState?.reset();
    setState(() {
      _signup = !_signup;
      _password.clear();
      _hidePassword = true;
      _error = null;
    });
  }

  String? _validatePassword(String? value) {
    final password = value ?? '';
    if (password.isEmpty) return 'Enter your password';
    if (_signup && password.runes.length < 8) {
      return 'Use at least 8 characters';
    }
    return null;
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.stacked_line_chart_rounded,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Text('Sanket', style: theme.textTheme.titleMedium),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    _signup ? 'Create your account' : 'Welcome back',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Panel(
                    children: [
                      AutofillGroup(
                        child: Form(
                          key: _form,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_signup) ...[
                                TextFormField(
                                  key: const ValueKey('account-name'),
                                  controller: _name,
                                  enabled: !_busy,
                                  decoration: const InputDecoration(
                                    labelText: 'Name',
                                  ),
                                  autofillHints: const [AutofillHints.name],
                                  textInputAction: TextInputAction.next,
                                  textCapitalization: TextCapitalization.words,
                                  maxLength: 120,
                                  validator: (value) =>
                                      (value ?? '').trim().isEmpty
                                      ? 'Enter your name'
                                      : null,
                                ),
                                const SizedBox(height: 14),
                              ],
                              TextFormField(
                                key: const ValueKey('account-email'),
                                controller: _email,
                                enabled: !_busy,
                                decoration: const InputDecoration(
                                  labelText: 'Email',
                                ),
                                keyboardType: TextInputType.emailAddress,
                                textInputAction: TextInputAction.next,
                                autofillHints: _signup
                                    ? const [AutofillHints.email]
                                    : const [
                                        AutofillHints.username,
                                        AutofillHints.email,
                                      ],
                                autocorrect: false,
                                validator: (value) =>
                                    (value ?? '').contains('@')
                                    ? null
                                    : 'Enter your email',
                              ),
                              const SizedBox(height: 14),
                              TextFormField(
                                key: const ValueKey('account-password'),
                                controller: _password,
                                enabled: !_busy,
                                decoration: InputDecoration(
                                  labelText: 'Password',
                                  helperText: _signup
                                      ? 'At least 8 characters'
                                      : null,
                                  suffixIcon: IconButton(
                                    tooltip: _hidePassword
                                        ? 'Show password'
                                        : 'Hide password',
                                    onPressed: _busy
                                        ? null
                                        : () => setState(
                                            () =>
                                                _hidePassword = !_hidePassword,
                                          ),
                                    icon: Icon(
                                      _hidePassword
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                    ),
                                  ),
                                ),
                                obscureText: _hidePassword,
                                autofillHints: _signup
                                    ? const [AutofillHints.newPassword]
                                    : const [AutofillHints.password],
                                validator: _validatePassword,
                                onFieldSubmitted: (_) => _submit(),
                              ),
                              if (_error case final error?) ...[
                                const SizedBox(height: 12),
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    error,
                                    style: TextStyle(color: colors.error),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 18),
                              FilledButton(
                                onPressed: _busy ? null : _submit,
                                child: Text(
                                  _busy
                                      ? 'Please wait…'
                                      : _signup
                                      ? 'Sign up with email'
                                      : 'Sign in',
                                ),
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton(
                                onPressed: _busy
                                    ? null
                                    : () => _runAuth(
                                        () => widget.api.continueWithGoogle(
                                          signup: _signup,
                                        ),
                                      ),
                                child: Text(
                                  _signup
                                      ? 'Sign up with Google'
                                      : 'Continue with Google',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: _busy ? null : _switchMode,
                    child: Text(
                      _signup
                          ? 'Already have an account? Sign in'
                          : 'Create an account',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
