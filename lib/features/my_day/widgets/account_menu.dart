import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:telyser_app/features/account/change_password_screen.dart';
import 'package:telyser_app/providers/actions_provider.dart';
import 'package:telyser_app/providers/infra_providers.dart';
import 'package:telyser_app/providers/session_provider.dart';
import 'package:telyser_app/providers/sync_providers.dart';

import '../../../core/theme/app_colors.dart';

enum _MenuAction { changePassword, logout, resetDemo, expireSession } // las opciones del menú

/// Menú de tres puntos del encabezado de Mi día: contraseña y cerrar sesión. En la demostración,
/// también reiniciar los datos.
class AccountMenu extends ConsumerWidget { // widget que puede leer providers
  const AccountMenu({super.key}); // sin datos

  /// Pide confirmación y borra lo guardado en el teléfono.
  Future<void> _resetDemo(BuildContext context, WidgetRef ref) async { // se ejecuta al elegir "Reiniciar"
    final ok = await showDialog<bool>( // ventana de confirmación (evita borrar sin querer en plena presentación)
      context: context, // sobre esta pantalla
      builder: (ctx) => AlertDialog( // la ventana
        title: const Text('Reiniciar datos de demo'), // título
        content: const Text( // explicación
          'Se borran las acciones y fotos guardadas en este teléfono. Las visitas vuelven a su estado inicial.',
        ),
        actions: [ // botones
          TextButton( // cancelar
            onPressed: () => Navigator.of(ctx).pop(false), // cierra devolviendo false
            child: const Text('Cancelar'), // texto
          ),
          FilledButton( // confirmar
            onPressed: () => Navigator.of(ctx).pop(true), // cierra devolviendo true
            child: const Text('Reiniciar'), // texto
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return; // si canceló, o la pantalla ya no existe, no hace nada
    await ref.read(demoResetProvider)(); // borra la cola y las fotos
  }

  /// Cierra la sesión. Si falta algo por enviar, antes avisa que se queda en el teléfono.
  Future<void> _logout(BuildContext context, WidgetRef ref) async {
    final session = ref.read(sessionProvider.notifier); // se guarda antes del await
    final summary = ref.read(syncSummaryProvider);
    if (summary.pending > 0) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Hay cosas sin enviar'),
          content: Text(
            'Falta enviar ${summary.pendingLabel}. Se queda guardado en este teléfono y se manda cuando '
            'vuelvas a entrar con tu cuenta.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Cerrar sesión')),
          ],
        ),
      );
      if (leave != true) return;
    }
    await session.logout();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) { // dibuja el menú
    final demo = ref.watch(isDemoProvider);
    return PopupMenuButton<_MenuAction>( // botón que abre un menú
      icon: const Icon(Icons.more_vert, color: AppColors.gris200), // tres puntos
      onSelected: (action) { // al elegir una opción
        switch (action) { // según cuál
          case _MenuAction.changePassword: // cambiar la contraseña
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ChangePasswordScreen()));
          case _MenuAction.logout: // cerrar sesión
            _logout(context, ref); // borra la sesión: la app vuelve al login
          case _MenuAction.resetDemo: // reiniciar la demo
            _resetDemo(context, ref); // confirma y borra
          case _MenuAction.expireSession: // simula un 401 del servidor
            ref.read(sessionProvider.notifier).expire(); // vuelve al login con el aviso de sesión expirada
        }
      },
      itemBuilder: (_) => [ // las opciones
        const PopupMenuItem(value: _MenuAction.changePassword, child: Text('Cambiar contraseña')),
        const PopupMenuItem(value: _MenuAction.logout, child: Text('Cerrar sesión')),
        if (demo) ...const [ // solo para presentar la app
          PopupMenuItem(value: _MenuAction.resetDemo, child: Text('Reiniciar datos de demo')),
          PopupMenuItem(value: _MenuAction.expireSession, child: Text('Simular sesión expirada')),
        ],
      ],
    );
  }
}
