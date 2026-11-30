import 'package:flutter/material.dart';

import '../data/repository.dart';
import '../widgets/server_dialog.dart';

/// Sign-in for the scanning app (scanner or admin account).
///
/// [again]: the sign-in expired while the app was in use. Opened on top of the current screen and
/// closes itself after signing in, so the scanner goes back to where they were.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.repo, this.again = false});

  final Repository repo;
  final bool again;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final _username = TextEditingController(text: widget.again ? widget.repo.session.user?.username : null);
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _showPassword = false;
  bool _busy = false;
  String? _error;

  Repository get repo => widget.repo;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (_username.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Enter the username and password');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await repo.login(_username.text, _password.text);
      if (mounted && widget.again) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
      _password.clear();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeServer() async {
    if (await editServerAddress(context, repo) && mounted) setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pending = repo.saves.pending;
    final notice = widget.again
        ? '${repo.session.message ?? 'Your sign-in has expired.'} '
            '${pending > 0 ? '$pending ${pending == 1 ? 'save is' : 'saves are'} kept on this phone and will be sent after you sign in.' : ''}'
        : null;

    return Scaffold(
      appBar: widget.again ? AppBar(title: const Text('Sign in again')) : null,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!widget.again) ...[
                      Icon(Icons.health_and_safety_outlined, size: 56, color: theme.colorScheme.primary),
                      const SizedBox(height: 12),
                      Text('Medical Screening', style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
                      Text('Umoor Sehhat · Scanning app', style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
                      const SizedBox(height: 24),
                    ],
                    if (notice != null) ...[
                      Card(
                        color: theme.colorScheme.tertiaryContainer,
                        child: Padding(padding: const EdgeInsets.all(12), child: Text(notice.trim())),
                      ),
                      const SizedBox(height: 16),
                    ],
                    TextField(
                      controller: _username,
                      enabled: !_busy,
                      autocorrect: false,
                      enableSuggestions: false,
                      textCapitalization: TextCapitalization.none,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.username],
                      decoration: const InputDecoration(
                        labelText: 'Username',
                        prefixIcon: Icon(Icons.person_outline),
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _passwordFocus.requestFocus(),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _password,
                      focusNode: _passwordFocus,
                      enabled: !_busy,
                      obscureText: !_showPassword,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.password],
                      decoration: InputDecoration(
                        labelText: 'Password',
                        prefixIcon: const Icon(Icons.lock_outline),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: _showPassword ? 'Hide password' : 'Show password',
                          icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
                          onPressed: () => setState(() => _showPassword = !_showPassword),
                        ),
                      ),
                      onSubmitted: (_) => _signIn(),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _busy ? null : _signIn,
                      style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                      child: _busy
                          ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('Sign in'),
                    ),
                    const SizedBox(height: 24),
                    Row(
                      children: [
                        const Icon(Icons.dns_outlined, size: 18),
                        const SizedBox(width: 8),
                        Expanded(child: Text('Server: ${repo.serverUrl}', style: theme.textTheme.bodySmall)),
                        TextButton(onPressed: _busy ? null : _changeServer, child: const Text('Change')),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
