import 'dart:async';

import 'sync_service.dart';

/// Cómo va el envío, para la línea de estado de Mi día.
enum SyncStatus {
  off, // demostración o sin sesión
  idle, // al día, o esperando a que termine el tiempo para deshacer
  sending,
  offline, // sin señal: se intenta solo
  waiting, // el servidor falló: se intenta solo
}

/// Decide cuándo enviar: en cuanto se hace algo, al terminar el tiempo para deshacer, y cada vez con
/// más espera si no hay señal. Solo funciona con la app abierta.
class SyncScheduler {
  SyncScheduler({
    required Future<SyncOutcome> Function() run,
    required Future<DateTime?> Function() nextGraceEnd,
    required void Function(SyncStatus status) onStatus,
    required void Function() onChanged,
    DateTime Function()? now,
  })  : _run = run,
        _nextGraceEnd = nextGraceEnd,
        _onStatus = onStatus,
        _onChanged = onChanged,
        _now = now ?? DateTime.now;

  final Future<SyncOutcome> Function() _run;
  final Future<DateTime?> Function() _nextGraceEnd;
  final void Function(SyncStatus) _onStatus;
  final void Function() _onChanged; // el servidor registró algo: hay que volver a pedir Mi día
  final DateTime Function() _now;

  static const backoff = [Duration(seconds: 5), Duration(seconds: 15), Duration(minutes: 1), Duration(minutes: 5)];

  Timer? _timer;
  int _failures = 0;
  bool _busy = false;
  bool _again = false; // llegó algo nuevo mientras se enviaba
  bool _disposed = false;

  /// Hay algo nuevo en la cola.
  void poke() => unawaited(_tick());

  /// Volvió la señal, o la app volvió a primer plano: se intenta ya, sin esperar el siguiente turno.
  void wake() {
    _failures = 0;
    poke();
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }

  Future<void> _tick() async {
    if (_disposed) return;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    _timer?.cancel();
    _onStatus(SyncStatus.sending);
    try {
      do {
        _again = false;
        final outcome = await _runSafely();
        if (_disposed) return;
        if (outcome.changed) _onChanged();
        await _plan(outcome.stop);
        if (_disposed) return;
      } while (_again);
    } finally {
      _busy = false;
    }
  }

  /// Un error que nadie esperaba (la base ocupada, un archivo dañado) cuenta como falla: se intenta después.
  Future<SyncOutcome> _runSafely() async {
    try {
      return await _run();
    } catch (_) {
      return const SyncOutcome(SyncStop.retry);
    }
  }

  Future<void> _plan(SyncStop stop) async {
    _timer?.cancel();
    switch (stop) {
      case SyncStop.done:
        _failures = 0;
        final end = await _nextGraceEnd();
        if (_disposed) return;
        if (end != null) {
          final left = end.difference(_now());
          _timer = Timer((left.isNegative ? Duration.zero : left) + const Duration(milliseconds: 200), poke);
        }
        _onStatus(SyncStatus.idle);
      case SyncStop.offline || SyncStop.retry:
        _timer = Timer(backoff[_failures.clamp(0, backoff.length - 1)], poke);
        _failures++;
        _onStatus(stop == SyncStop.offline ? SyncStatus.offline : SyncStatus.waiting);
      case SyncStop.expired: // hay que entrar otra vez: la sesión nueva empieza de cero
        _onStatus(SyncStatus.idle);
    }
  }
}
