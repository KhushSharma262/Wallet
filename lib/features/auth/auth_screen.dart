import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _signingUp = false;
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _message = null;
    });

    String? message;
    try {
      final auth = Supabase.instance.client.auth;
      if (_signingUp) {
        final response = await auth.signUp(
          email: _email.text.trim(),
          password: _password.text,
          data: {'display_name': _name.text.trim()},
        );
        if (response.session == null) {
          message = 'Check your email to confirm your account, then sign in.';
        }
      } else {
        await auth.signInWithPassword(
          email: _email.text.trim(),
          password: _password.text,
        );
      }
    } on AuthException catch (error) {
      message = error.message;
    } catch (_) {
      message = 'Could not connect. Check your internet and try again.';
    }

    // The router leaves this screen on success.
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Form(
                key: _form,
                child: AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: [
                      Text(
                        'Couple Wallet',
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      if (_signingUp)
                        TextFormField(
                          key: const ValueKey('name'),
                          controller: _name,
                          decoration:
                              const InputDecoration(labelText: 'Your name'),
                          textCapitalization: TextCapitalization.words,
                          autofillHints: const [AutofillHints.name],
                          maxLength: 50,
                          validator: (value) => (value ?? '').trim().isEmpty
                              ? 'Enter your name'
                              : null,
                        ),
                      TextFormField(
                        key: const ValueKey('email'),
                        controller: _email,
                        decoration: const InputDecoration(labelText: 'Email'),
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        validator: (value) => (value ?? '').contains('@')
                            ? null
                            : 'Enter a valid email',
                      ),
                      TextFormField(
                        key: const ValueKey('password'),
                        controller: _password,
                        decoration:
                            const InputDecoration(labelText: 'Password'),
                        obscureText: true,
                        autofillHints: [
                          _signingUp
                              ? AutofillHints.newPassword
                              : AutofillHints.password,
                        ],
                        onFieldSubmitted: (_) => _submit(),
                        validator: (value) {
                          final length = (value ?? '').length;
                          if (length == 0) return 'Enter your password';
                          if (_signingUp && length < 8) {
                            return 'Use at least 8 characters';
                          }
                          return null;
                        },
                      ),
                      if (_message != null) Text(_message!),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: Text(_signingUp ? 'Create account' : 'Sign in'),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                  _signingUp = !_signingUp;
                                  _message = null;
                                }),
                        child: Text(
                          _signingUp
                              ? 'I already have an account'
                              : 'Create a new account',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
