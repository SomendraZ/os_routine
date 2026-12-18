import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import '../theme/app_icons.dart';
import '../theme/brand.dart';
import '../theme/routine_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum _AuthMode { login, register, reset }

String readableError(Object error) => switch (error) {
  AuthException() => error.message,
  PostgrestException() => error.message,
  FormatException() => error.message,
  StateError() => error.message,
  _ =>
    'The request could not be completed. Check your connection and try again.',
};

class AuthScreen extends StatefulWidget {
  const AuthScreen({
    super.key,
    required this.auth,
    required this.recovery,
    required this.onRecovered,
  });
  final GoTrueClient auth;
  final bool recovery;
  final VoidCallback onRecovered;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController(),
      _password = TextEditingController(),
      _name = TextEditingController();
  _AuthMode _mode = _AuthMode.login;
  bool _busy = false;
  String? _message;
  bool _failed = false;
  String get _redirect {
    const defined = String.fromEnvironment('SUPABASE_AUTH_REDIRECT');
    return defined.isNotEmpty
        ? defined
        : kIsWeb
        ? Uri.base.origin
        : 'com.example.routineos://auth';
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _message = null;
      _failed = false;
    });
    try {
      if (widget.recovery) {
        await widget.auth.updateUser(UserAttributes(password: _password.text));
        if (mounted) widget.onRecovered();
      } else {
        final email = _email.text.trim();
        switch (_mode) {
          case _AuthMode.login:
            await widget.auth.signInWithPassword(
              email: email,
              password: _password.text,
            );
          case _AuthMode.register:
            final response = await widget.auth.signUp(
              email: email,
              password: _password.text,
              emailRedirectTo: _redirect,
              data: {'full_name': _name.text.trim()},
            );
            if (mounted && response.session == null) {
              setState(
                () => _message =
                    'Check your inbox to confirm your email, then sign in.',
              );
            }
          case _AuthMode.reset:
            await widget.auth.resetPasswordForEmail(
              email,
              redirectTo: _redirect,
            );
            if (mounted) {
              setState(
                () =>
                    _message = 'Check your inbox for the password reset link.',
              );
            }
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _message = readableError(error);
          _failed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _select(_AuthMode mode) => setState(() {
    _mode = mode;
    _message = null;
  });

  @override
  Widget build(BuildContext context) {
    final recovery = widget.recovery;
    final title = recovery
        ? 'Choose a new password'
        : switch (_mode) {
            _AuthMode.login => 'Sign in',
            _AuthMode.register => 'Create your account',
            _AuthMode.reset => 'Reset your password',
          };
    return Scaffold(
      appBar: AppBar(actions: const [ThemeToggle()]),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.xl),
                  child: Form(
                    key: _form,
                    child: AutofillGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Row(
                            children: [
                              BrandMark(size: 42),
                              SizedBox(width: AppSpace.md),
                              Flexible(child: BrandWordmark()),
                            ],
                          ),
                          const SizedBox(height: AppSpace.xl),
                          Text(
                            title,
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                          if (_mode == _AuthMode.register && !recovery) ...[
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _name,
                              decoration: const InputDecoration(
                                prefixIcon: Icon(
                                  AppIcons.user,
                                  size: AppIconSize.action,
                                ),
                                labelText: 'Full name',
                                counterText: '',
                              ),
                              autofillHints: const [AutofillHints.name],
                              maxLength: 120,
                              validator: (value) => value!.trim().isEmpty
                                  ? 'Enter your name.'
                                  : null,
                            ),
                          ],
                          if (!recovery) ...[
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _email,
                              keyboardType: TextInputType.emailAddress,
                              autofillHints: const [AutofillHints.email],
                              decoration: const InputDecoration(
                                prefixIcon: Icon(
                                  AppIcons.mail,
                                  size: AppIconSize.action,
                                ),
                                labelText: 'Email',
                              ),
                              validator: (value) => value!.contains('@')
                                  ? null
                                  : 'Enter your email address.',
                            ),
                          ],
                          if (recovery || _mode != _AuthMode.reset) ...[
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _password,
                              obscureText: true,
                              autofillHints: [
                                recovery || _mode == _AuthMode.register
                                    ? AutofillHints.newPassword
                                    : AutofillHints.password,
                              ],
                              decoration: const InputDecoration(
                                prefixIcon: Icon(
                                  AppIcons.lockKeyhole,
                                  size: AppIconSize.action,
                                ),
                                labelText: 'Password',
                              ),
                              validator: (value) => value!.length >= 6
                                  ? null
                                  : 'Use at least six characters.',
                              onFieldSubmitted: (_) => _submit(),
                            ),
                          ],
                          if (_message != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 14),
                              child: Semantics(
                                liveRegion: true,
                                child: Text(
                                  _message!,
                                  style: TextStyle(
                                    color: _failed
                                        ? Theme.of(context).colorScheme.error
                                        : Theme.of(
                                            context,
                                          ).colorScheme.secondary,
                                  ),
                                ),
                              ),
                            ),
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: _busy ? null : _submit,
                            child: _busy
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      semanticsLabel: 'Submitting',
                                    ),
                                  )
                                : Text(title, textAlign: TextAlign.center),
                          ),
                          if (!recovery && _mode == _AuthMode.login) ...[
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _select(_AuthMode.reset),
                              child: const Text('Forgot password?'),
                            ),
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _select(_AuthMode.register),
                              child: const Text('Create an account'),
                            ),
                          ],
                          if (!recovery && _mode != _AuthMode.login)
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _select(_AuthMode.login),
                              child: const Text('Back to sign in'),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _name.dispose();
    super.dispose();
  }
}
