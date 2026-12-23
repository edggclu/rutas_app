import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telyser_app/application/sync_scheduler.dart';
import 'package:telyser_app/application/sync_service.dart';

void main() {
  late List<SyncStatus> seen;
  late int runs;
  late int refreshes;
  late SyncOutcome Function() outcome;
  DateTime? graceEnd;

  SyncScheduler build() => SyncScheduler(
        run: () async {
          runs++;
          return outcome();
        },
        nextGraceEnd: () async => graceEnd,
        onStatus: (s) => seen.add(s),
        onChanged: () => refreshes++,
      );

  setUp(() {
    seen = [];
    runs = 0;
    refreshes = 0;
    outcome = () => const SyncOutcome(SyncStop.done);
    graceEnd = null;
  });

  test('envía de inmediato y avisa cuando el servidor registró algo', () => fakeAsync((t) {
        outcome = () => const SyncOutcome(SyncStop.done, changed: true);
        build().poke();
        t.flushMicrotasks();
        expect(runs, 1);
        expect(refreshes, 1);
        expect(seen, [SyncStatus.sending, SyncStatus.idle]);
      }));

  test('un error inesperado no lo deja atorado: espera y lo intenta otra vez', () => fakeAsync((t) {
        outcome = () => runs == 1 ? throw StateError('la base estaba ocupada') : const SyncOutcome(SyncStop.done);
        build().poke();
        t.flushMicrotasks();
        expect(seen, [SyncStatus.sending, SyncStatus.waiting]);
        t.elapse(const Duration(seconds: 6));
        expect(runs, 2);
        expect(seen.last, SyncStatus.idle);
      }));

  test('cuando termina el tiempo para deshacer, envía solo', () => fakeAsync((t) {
        final s = SyncScheduler(
          run: () async {
            runs++;
            return const SyncOutcome(SyncStop.done);
          },
          nextGraceEnd: () async => runs == 1 ? t.getClock(DateTime(2026)).now().add(const Duration(seconds: 10)) : null,
          onStatus: seen.add,
          onChanged: () {},
          now: () => t.getClock(DateTime(2026)).now(),
        );
        s.poke();
        t.elapse(const Duration(seconds: 9));
        expect(runs, 1);
        t.elapse(const Duration(seconds: 2));
        expect(runs, 2);
        t.elapse(const Duration(hours: 1));
        expect(runs, 2); // ya no hay nada: no se queda insistiendo
      }));

  test('sin señal espera cada vez más entre intentos', () => fakeAsync((t) {
        outcome = () => const SyncOutcome(SyncStop.offline);
        build().poke();
        t.flushMicrotasks();
        expect(seen.last, SyncStatus.offline);
        final at = <int>[];
        for (var second = 1; second <= 500; second++) {
          final before = runs;
          t.elapse(const Duration(seconds: 1));
          if (runs > before) at.add(second);
        }
        expect(at, [5, 20, 80, 380]); // 5 s, 15 s, 1 min, 5 min
      }));

  test('al volver la señal intenta ya y empieza a contar de nuevo', () => fakeAsync((t) {
        outcome = () => const SyncOutcome(SyncStop.offline);
        final s = build()..poke();
        t.elapse(const Duration(minutes: 3));
        final before = runs;
        s.wake();
        t.flushMicrotasks();
        expect(runs, before + 1);
        t.elapse(const Duration(seconds: 5));
        expect(runs, before + 2);
      }));

  test('si algo nuevo llega mientras envía, lo manda al terminar', () => fakeAsync((t) {
        final gate = Completer<void>();
        final s = SyncScheduler(
          run: () async {
            runs++;
            if (runs == 1) await gate.future;
            return const SyncOutcome(SyncStop.done);
          },
          nextGraceEnd: () async => null,
          onStatus: seen.add,
          onChanged: () {},
        );
        s.poke();
        t.flushMicrotasks();
        s.poke();
        s.poke();
        t.flushMicrotasks();
        expect(runs, 1);
        gate.complete();
        t.flushMicrotasks();
        expect(runs, 2);
      }));

  test('con la sesión vencida no insiste, y al cerrarse no deja relojes', () => fakeAsync((t) {
        outcome = () => const SyncOutcome(SyncStop.expired);
        final s = build()..poke();
        t.elapse(const Duration(hours: 1));
        expect(runs, 1);
        outcome = () => const SyncOutcome(SyncStop.offline);
        s.wake();
        t.flushMicrotasks();
        s.dispose();
        t.elapse(const Duration(hours: 1));
        expect(runs, 2);
        expect(t.pendingTimers, isEmpty);
      }));
}
