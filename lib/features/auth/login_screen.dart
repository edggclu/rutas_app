import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:telyser_app/providers/session_provider.dart';

import '../../core/contact_launcher.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/toast.dart';
import '../../domain/api_errors.dart';
import '../../domain/session_errors.dart';
import '../../providers/infra_providers.dart';
import 'forgot_password_screen.dart';

/// A1 · Login (tema oscuro navy).
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _code = TextEditingController(); // verificación en dos pasos
  bool _askCode = false; // la cuenta la tiene activada
  bool _obscure = true;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _code.dispose();
    super.dispose();
  }

  bool get _canSubmit => _user.text.trim().isNotEmpty && _pass.text.isNotEmpty; // sin usuario o contraseña no se envía

  Future<void> _submit() async {
    if (!_canSubmit) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final code = _code.text.trim();
      await ref.read(sessionProvider.notifier).login(_user.text.trim(), _pass.text, code: _askCode && code.isNotEmpty ? code : null);
    } on WrongAccountException catch (e) { // la sesión expiró y entró otra persona
      if (mounted) setState(() => _error = 'Entra con la cuenta de ${e.expectedName}: tiene acciones sin enviar.');
    } on LoginCodeRequiredException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _askCode = true;
        });
      }
    } on InvalidLoginException catch (e) { // datos incorrectos o cuenta sin acceso: lo explica el sistema
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e, fallback: 'No se pudo entrar. Intenta de nuevo.'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // A2 · Recuperar la contraseña: en la página del sistema (la demostración usa su propia pantalla).
  Future<void> _forgotPassword() async {
    final page = ref.read(appConfigProvider).web('forgot-password');
    if (page != null) {
      final messenger = ScaffoldMessenger.of(context);
      if (!await openWebPage(page)) messenger.toast('No se pudo abrir la página.');
      return;
    }
    final login = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => ForgotPasswordScreen(initialLogin: _user.text)),
    );
    if (login != null && mounted) setState(() => _user.text = login);
  }

  @override
  Widget build(BuildContext context) {
    final expiredUser = ref.watch(expiredUserProvider); // no es null si la sesión expiró
    final demo = ref.watch(isDemoProvider);
    return Scaffold(
      backgroundColor: AppColors.navy900,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 76,
                      height: 76,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.rojo,
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: const Text(
                        'T',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 44,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'TELYSER',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'App de campo',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.gris400, fontSize: 14),
                  ),
                  if (expiredUser != null) ...[ // A3 · la sesión expiró: se avisa y se explica qué pasa con lo guardado
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.alertaSuave,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Tu sesión expiró',
                              style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.alerta)),
                          const SizedBox(height: 4),
                          Text(
                            '${expiredUser.name}, vuelve a entrar para continuar. '
                            'Lo que guardaste sin enviar no se pierde.',
                            style: const TextStyle(color: AppColors.gris900, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 32),
                  _FieldLabel(demo ? 'Usuario o teléfono' : 'Correo'),
                  TextField(
                    controller: _user,
                    onChanged: (_) => setState(() {}), // revisa si ya se puede enviar
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                  ),
                  const SizedBox(height: 14),
                  const _FieldLabel('Contraseña'),
                  TextField(
                    controller: _pass,
                    onChanged: (_) => setState(() {}), // revisa si ya se puede enviar
                    obscureText: _obscure,
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscure ? Icons.visibility_off : Icons.visibility,
                          color: AppColors.gris400,
                        ),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  if (_askCode) ...[
                    const SizedBox(height: 14),
                    const _FieldLabel('Código de verificación'),
                    TextField(
                      controller: _code,
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      autocorrect: false,
                      onSubmitted: (_) => _submit(),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: const TextStyle(color: AppColors.rojoSuave),
                    ),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _loading || !_canSubmit ? null : _submit,
                    style: FilledButton.styleFrom( // el estado desactivado debe verse sobre el fondo navy
                      disabledBackgroundColor: AppColors.rojo.withValues(alpha: 0.35),
                      disabledForegroundColor: Colors.white70,
                    ),
                    child: _loading
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Iniciar sesión'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _forgotPassword,
                    child: const Text(
                      '¿Olvidaste tu contraseña?',
                      style: TextStyle(color: AppColors.gris200),
                    ),
                  ),
                  const SizedBox(height: 28),
                  const Text(
                    'Versión 0.1.0 · Android',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.gris400, fontSize: 12),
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

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          text,
          style: const TextStyle(
            color: AppColors.gris200,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
}
