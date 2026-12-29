import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/auth.dart';
import '../api/models.dart';
import '../api/providers.dart';
import '../config.dart';
import '../data/export_file.dart';
import '../state/local_mode.dart';
import '../state/toast.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/sign_in_buttons.dart';
import 'forgot_password_screen.dart';

/// The web's `/login`, opened from the welcome screen; signing in swaps it for the app.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.registering = false});

  final bool registering;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late bool _registering = widget.registering;
  final _name = TextEditingController();
  String? _nameError;
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _emailError;
  String? _passwordError;
  String? _failure;
  bool _loading = false;
  bool _showPassword = false;
  List<String> _providers = const [];
  String? _busyProvider;

  bool get _busy => _loading || _busyProvider != null;
  bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;
  bool get _mobile => _ios || defaultTargetPlatform == TargetPlatform.android;
  bool get _google => _mobile && _providers.contains('google') && googleWebClientId.isNotEmpty && (!_ios || googleIosClientId.isNotEmpty);
  // Apple's native sheet only exists on iOS.
  bool get _apple => _ios && _providers.contains('apple');

  @override
  void initState() {
    super.initState();
    signInProviders().then((value) {
      if (mounted) setState(() => _providers = value);
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<ImportStrategy?> _chooseImport(Future<Json> Function() exportAccount) async {
    if (!mounted) return null;
    final choice = await showSheet<ImportStrategy>(
      context,
      title: 'Essa conta já tem dados',
      description: 'Ao combinar, reunimos os lançamentos de cada mês. Para o mesmo registro, vale a versão da conta.',
      body: (context) => Column(children: [
        for (final option in ImportStrategy.values)
          ListTile(
            title: Text(switch (option) {
              ImportStrategy.merge => 'Combinar os dados',
              ImportStrategy.local => 'Substituir os dados da conta pelos deste aparelho',
              ImportStrategy.account => 'Substituir os dados deste aparelho pelos da conta',
            }),
            onTap: () => Navigator.pop(context, option),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      ]),
    );
    if (!mounted || choice == null) return null;
    if (choice == ImportStrategy.merge) return choice;
    final remote = choice == ImportStrategy.local;
    final save = await showSheet<bool>(
      context,
      title: remote ? 'Guardar uma cópia da conta?' : 'Guardar uma cópia deste aparelho?',
      description: 'Você pode exportar os dados que serão substituídos antes de continuar.',
      body: (context) => Column(children: [
        ListTile(title: const Text('Exportar dados'), onTap: () => Navigator.pop(context, true)),
        ListTile(title: const Text('Continuar sem exportar'), onTap: () => Navigator.pop(context, false)),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      ]),
    );
    if (save == null) return null;
    if (save) {
      try {
        final data = await (remote ? exportAccount() : LocalMode.instance.repository.export());
        if (!await shareExport(data)) return null;
      } catch (_) {
        toast('Não foi possível exportar. Nenhum dado foi substituído.', tone: ToastTone.error);
        return null;
      }
    }
    if (!mounted) return null;
    final confirmed = await showConfirmSheet(
      context,
      title: remote ? 'Substituir os dados da conta?' : 'Substituir os dados deste aparelho?',
      message: remote ? 'Só ficarão os dados deste aparelho. Não dá para desfazer.' : 'Só ficarão os dados da conta. Não dá para desfazer.',
      confirmLabel: 'Substituir',
      danger: true,
    );
    return confirmed ? choice : null;
  }

  Future<void> _submit() async {
    if (_busy) return;
    final name = _name.text.trim();
    final email = _email.text.trim();
    final password = _password.text;
    setState(() {
      _nameError = _registering && name.isEmpty ? 'Informe seu nome' : null;
      _emailError = RegExp(r'^\S+@\S+\.\S+$').hasMatch(email) ? null : 'Informe um e-mail válido';
      _passwordError = password.isEmpty ? 'Informe a senha' : null;
      if (_registering && (password.length < 8 || password.length > 128)) _passwordError = 'Use de 8 a 128 caracteres';
      _failure = null;
    });
    if (_nameError != null || _emailError != null || _passwordError != null) return;
    FocusScope.of(context).unfocus();
    setState(() => _loading = true);
    final failure = await signInEmail(email, password, name: _registering ? name : null, choose: _chooseImport);
    // On success the app replaces this screen, so there is nothing left to update.
    if (mounted) {
      setState(() {
        _loading = false;
        _failure = failure;
      });
    }
  }

  Future<void> _social(String provider, Future<ProviderToken?> Function() ask) async {
    setState(() {
      _busyProvider = provider;
      _failure = null;
    });
    String? failure;
    try {
      final credential = await ask();
      // Null: the person closed the provider's sheet.
      if (credential != null) failure = await signInSocial(provider, token: credential.token, nonce: credential.nonce, choose: _chooseImport);
    } catch (_) {
      failure = 'Não foi possível entrar com essa conta.';
    }
    if (mounted) {
      setState(() {
        _busyProvider = null;
        _failure = failure;
      });
    }
  }

  Future<void> _passkey() async {
    setState(() {
      _busyProvider = 'passkey';
      _failure = null;
    });
    final failure = await signInPasskey(choose: _chooseImport);
    if (mounted) {
      setState(() {
        _busyProvider = null;
        _failure = failure;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return PopScope(
      canPop: !_busy,
      child: AbsorbPointer(
        absorbing: _busy,
        child: Scaffold(
          appBar: Navigator.of(context).canPop() ? AppBar() : null,
          body: SafeArea(child: _form(palette)),
        ),
      ),
    );
  }

  Widget _form(Palette palette) {
    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'maimoni',
                  style: GoogleFonts.inter(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -1, color: palette.highlighted),
                ),
                const SizedBox(height: 6),
                Text(_registering ? 'Crie sua conta.' : 'Entre com seu e-mail e senha.', style: TextStyle(fontSize: 16, color: palette.muted)),
                if (LocalMode.instance.active) ...[
                  const SizedBox(height: 8),
                  const Text('Vamos levar os dados deste aparelho para a conta. Se ela já tiver dados, você escolhe o que manter.'),
                ],
                const SizedBox(height: 32),
                if (_failure != null) ...[
                  Callout(icon: LucideIcons.circleAlert, title: _failure!, tone: Tone.error),
                  const SizedBox(height: 16),
                ],
                if (_registering) ...[
                  const FieldLabel('Nome'),
                  TextField(
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    autofillHints: const [AutofillHints.name],
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(errorText: _nameError),
                  ),
                  const SizedBox(height: 16),
                ],
                const FieldLabel('E-mail'),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  enableSuggestions: false,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(errorText: _emailError),
                ),
                const SizedBox(height: 16),
                const FieldLabel('Senha'),
                TextField(
                  controller: _password,
                  obscureText: !_showPassword,
                  autofillHints: [_registering ? AutofillHints.newPassword : AutofillHints.password],
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    errorText: _passwordError,
                    suffixIcon: IconButton(
                      tooltip: _showPassword ? 'Esconder a senha' : 'Mostrar a senha',
                      icon: Icon(_showPassword ? LucideIcons.eyeOff : LucideIcons.eye, size: 20),
                      onPressed: () => setState(() => _showPassword = !_showPassword),
                    ),
                  ),
                ),
                if (!_registering) Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ForgotPasswordScreen(email: _email.text.trim()))),
                    child: const Text('Esqueceu a senha?'),
                  ),
                ),
                const SizedBox(height: 8),
                ActionButton(label: _registering ? 'Criar conta' : 'Entrar', loading: _loading, onPressed: _submit),
                TextButton(
                  onPressed: () => setState(() {
                    _registering = !_registering;
                    _failure = _nameError = _emailError = _passwordError = null;
                    _password.clear();
                    _showPassword = false;
                  }),
                  child: Text(_registering ? 'Já tenho uma conta' : 'Criar conta'),
                ),
                if (_mobile && (!_registering || _apple || _google)) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(child: Divider()),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text('ou', style: TextStyle(fontSize: 12, color: palette.muted)),
                      ),
                      const Expanded(child: Divider()),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // Apple's button only shows on iOS, where it comes first.
                  if (_apple) ...[
                    AppleSignInButton(
                      loading: _busyProvider == 'apple',
                      onPressed: _busy ? null : () => _social('apple', appleIdToken),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (_google) ...[
                    GoogleSignInButton(
                      loading: _busyProvider == 'google',
                      onPressed: _busy ? null : () => _social('google', googleIdToken),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (!_registering) SizedBox(
                    height: signInButtonHeight,
                    child: ActionButton(
                      label: 'Entrar com passkey',
                      icon: LucideIcons.keyRound,
                      style: ActionStyle.outline,
                      loading: _busyProvider == 'passkey',
                      onPressed: _busy ? null : _passkey,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
