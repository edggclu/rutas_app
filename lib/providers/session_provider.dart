import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models/models.dart';
import '../domain/session_errors.dart';
import 'infra_providers.dart';

/// La sesión que se quedó guardada en el teléfono. `main()` la lee antes de abrir la primera pantalla.
final initialSessionProvider = Provider<Session?>((ref) => null);

/// Guarda la sesión actual (null = nadie ha iniciado sesión).
class SessionNotifier extends Notifier<Session?> { // un Notifier guarda un valor que cambia
  @override
  Session? build() => ref.read(initialSessionProvider); // al arrancar, la que se quedó abierta

  Future<void> login(String username, String password, {String? code}) async { // inicia sesión
    final session = // la sesión que devuelve el servidor
        await ref.read(authRepositoryProvider).login(username, password, code: code); // pide el login
    final expired = ref.read(expiredUserProvider); // ¿venía de una sesión expirada?
    if (expired != null && session.user.id != expired.id) { // otra cuenta: las acciones sin enviar no son suyas
      await ref.read(authRepositoryProvider).logout(); // se cierra la sesión que acaba de abrir
      throw WrongAccountException(expired.name);
    }
    ref.read(expiredUserProvider.notifier).set(null); // ya volvió a entrar
    state = session; // todas las pantallas que la observan se redibujan
    await ref.read(sessionStoreProvider).save(session); // y queda en el teléfono
  }

  Future<void> logout() async { // cierra sesión
    await ref.read(authRepositoryProvider).logout(); // avisa al servidor
    ref.read(expiredUserProvider.notifier).set(null); // salir a propósito no es expirar
    state = null; // se borra la sesión
    await ref.read(sessionStoreProvider).clear();
  }

  /// El servidor respondió 401. Se sale sin avisarle (el token ya no sirve) y sin tocar la cola
  /// local: lo guardado se manda cuando el mismo usuario vuelva a entrar.
  void expire() {
    final current = state;
    if (current == null) return; // ya no hay sesión
    ref.read(expiredUserProvider.notifier).set(current.user);
    state = null;
    unawaited(ref.read(sessionStoreProvider).clear());
  }

  /// Un 401 de la API: solo cuenta si la petición llevaba el acceso de la sesión actual (una
  /// respuesta atrasada de la sesión anterior no debe sacar a nadie).
  void expireToken(String? token) {
    if (token != null && token == state?.token) expire();
  }
}

final sessionProvider = // lo que las pantallas observan
    NotifierProvider<SessionNotifier, Session?>(SessionNotifier.new); // crea el Notifier

/// Quién tenía la sesión cuando expiró (null = no expiró). El login lo usa para mostrar el
/// aviso y para exigir la misma cuenta.
class ExpiredUserNotifier extends Notifier<AppUser?> {
  @override
  AppUser? build() => null;

  void set(AppUser? user) => state = user;
}

final expiredUserProvider = NotifierProvider<ExpiredUserNotifier, AppUser?>(ExpiredUserNotifier.new);
