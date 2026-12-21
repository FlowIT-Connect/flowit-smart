import 'package:flutter/material.dart';

import '../core/l10n.dart';
import '../data/app_state.dart';
import 'common.dart';

enum _Mode { signIn, signUp, reset }

/// Connexion avec le compte Solea (le même compte sert pour Solea et Solea Door).
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  _Mode _mode = _Mode.signIn;
  bool _busy = false;
  bool _obscure = true;
  String? _info;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final b = AppScope.read(context).backend;
    setState(() {
      _busy = true;
      _info = null;
    });
    try {
      switch (_mode) {
        case _Mode.signIn:
          await b.signIn(_email.text, _password.text);
        case _Mode.signUp:
          await b.signUp(_email.text, _password.text, _name.text);
          if (b.userId == null && mounted) _info = context.tr('auth.checkEmail');
        case _Mode.reset:
          await b.resetPassword(_email.text);
          if (mounted) _info = context.tr('auth.resetSent');
      }
    } catch (e) {
      if (mounted) showMessage(context, errorText(context, e), error: true);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(actions: const [LanguageButton()]),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Icon(Icons.door_front_door_rounded, size: 72, color: theme.colorScheme.primary),
                  const SizedBox(height: 12),
                  Text('Solea Door', textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text(context.tr('auth.subtitle'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 28),
                  if (_mode == _Mode.signUp) ...[
                    TextFormField(
                      controller: _name,
                      decoration: InputDecoration(labelText: context.tr('auth.name')),
                      validator: (v) => (v ?? '').trim().isEmpty ? context.tr('common.required') : null,
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: InputDecoration(labelText: context.tr('auth.email')),
                    validator: (v) => (v ?? '').contains('@') ? null : context.tr('auth.emailInvalid'),
                  ),
                  if (_mode != _Mode.reset) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _password,
                      obscureText: _obscure,
                      autofillHints: const [AutofillHints.password],
                      decoration: InputDecoration(
                        labelText: context.tr('auth.password'),
                        suffixIcon: IconButton(
                          icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                      validator: (v) => (v ?? '').length < 8 ? context.tr('auth.passwordShort') : null,
                    ),
                  ],
                  const SizedBox(height: 20),
                  if (_info != null) ...[
                    Text(_info!, textAlign: TextAlign.center, style: TextStyle(color: theme.colorScheme.primary)),
                    const SizedBox(height: 12),
                  ],
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                        : Text(context.tr('auth.${_mode.name}')),
                  ),
                  const SizedBox(height: 8),
                  if (_mode != _Mode.signIn)
                    TextButton(
                        onPressed: () => setState(() => _mode = _Mode.signIn),
                        child: Text(context.tr('auth.haveAccount'))),
                  if (_mode == _Mode.signIn) ...[
                    TextButton(
                        onPressed: () => setState(() => _mode = _Mode.signUp),
                        child: Text(context.tr('auth.noAccount'))),
                    TextButton(
                        onPressed: () => setState(() => _mode = _Mode.reset),
                        child: Text(context.tr('auth.forgot'))),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Choix de la langue (français, anglais, arabe).
class LanguageButton extends StatelessWidget {
  const LanguageButton({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return PopupMenuButton<String>(
      icon: const Icon(Icons.translate_rounded),
      initialValue: state.locale.languageCode,
      onSelected: (c) => state.setLocale(Locale(c)),
      itemBuilder: (_) => [
        for (final l in L10n.supported) PopupMenuItem(value: l.languageCode, child: Text(L10n.languageName(l.languageCode))),
      ],
    );
  }
}
