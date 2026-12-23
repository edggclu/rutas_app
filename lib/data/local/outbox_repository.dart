import 'package:telyser_app/data/local/app_database.dart';
import 'package:uuid/uuid.dart';
import 'dart:convert';

import 'package:drift/drift.dart';


/// La cola de acciones. La app nunca envía directo al servidor: guarda aquí
/// y otro proceso envía cuando hay señal.
///
/// Estados: ver `OutboxEvents`.
class OutboxRepository {
  OutboxRepository(this._db, {DateTime Function()? now, Uuid? uuid})
    : _now = now ?? (() => DateTime.now().toUtc()),
      _uuid = uuid ?? const Uuid();

      final AppDatabase _db;
      final DateTime Function() _now; // se inyecta para poder probar el tiempo
      final Uuid _uuid;

  /// Guarda una acción en estado `grace`. Los segundos de gracia vienen de
  /// los parámetros del servidor (`undo_seconds`), nunca fijos en el código.
  Future<String> enqueue ({
    required String type,
    required int graceSeconds,
    int? visitId,
    Map<String, dynamic> payload = const {},

  }) async {
    final id = _uuid.v4();
    final now = _now();
    await _db.into(_db.outboxEvents).insert(
      OutboxEventsCompanion.insert(
        uuid: id, 
        type: type, 
        occurredAtUtc: now, // la hora del evento
        visitId: Value(visitId),
        payloadJson: Value(jsonEncode(payload)),
        state: const Value('grace'),
        graceUntilUtc: Value(now.add(Duration(seconds: graceSeconds)))
        ),
    );
    return id;
  }

  /// Deshacer = borrar la fila. Solo funciona si sigue en gracia.
  Future<bool> undo(String uuid) async {
    final n = await (_db.delete(_db.outboxEvents)
    ..where((e) =>
    e.uuid.equals(uuid) &
    e.state.equals('grace') &
    e.graceUntilUtc.isBiggerThanValue(_now())))
    .go();
    return n >0;
  }

  /// Pasa a `pending` las acciones cuyos segundos de gracia ya terminaron.
  Future<int> releaseExpired(){
    return (_db.update(_db.outboxEvents)
    ..where((e) =>
    e.state.equals('grace') &
    e.graceUntilUtc.isSmallerOrEqualValue(_now())))
    .write(const OutboxEventsCompanion(state: Value('pending')));
  }

  /// Lo que se puede enviar ahora, en orden. Se detiene en la primera acción
  /// que todavía está en gracia (o en vuelo) para no enviar nada "adelantado".
  /// Las que ya se enviaron o se rechazaron no estorban.
  Future<List<OutboxEvent>> nextBatch({int limit = 100}) async {
    final open = await (_db.select(_db.outboxEvents)
          ..where((e) => e.state.isNotIn(_closed))
          ..orderBy([(e) => OrderingTerm.asc(e.seq)]))
        .get();
    return open.takeWhile((e) => e.state == 'pending' || e.state == 'failed').take(limit).toList();
  }

  static const _closed = ['sent', 'rejected', 'rejected_seen'];

  /// Si la app se cerró a medio envío, no se sabe si llegó: se manda otra vez (el servidor no duplica).
  Future<void> recoverSending() => _setState(_db.outboxEvents.state.equals('sending'), 'pending');

  Future<List<OutboxEvent>> withState(String state) => (_db.select(_db.outboxEvents)..where((e) => e.state.equals(state))).get();

  Future<void> markSending(Iterable<String> uuids) => _setState(_db.outboxEvents.uuid.isIn(uuids), 'sending');

  Future<void> markSent(Iterable<String> uuids) => _setState(_db.outboxEvents.uuid.isIn(uuids), 'sent');

  /// No se pudo enviar: se queda en la cola para el siguiente intento.
  Future<void> markFailed(Iterable<String> uuids, String error) => (_db.update(_db.outboxEvents)..where((e) => e.uuid.isIn(uuids)))
      .write(OutboxEventsCompanion.custom(
          state: const Constant('failed'), attempts: _db.outboxEvents.attempts + const Constant(1), lastError: Constant(error)));

  /// El servidor no la aceptó: no se reintenta ni se borra; la pantalla muestra [message].
  Future<void> markRejected(String uuid, String message) => (_db.update(_db.outboxEvents)..where((e) => e.uuid.equals(uuid)))
      .write(OutboxEventsCompanion(state: const Value('rejected'), lastError: Value(message)));

  /// El técnico ya vio las rechazadas: dejan de avisar.
  Future<void> markRejectedSeen() => _setState(_db.outboxEvents.state.equals('rejected'), 'rejected_seen');

  Future<void> _setState(Expression<bool> which, String state) =>
      (_db.update(_db.outboxEvents)..where((_) => which)).write(OutboxEventsCompanion(state: Value(state)));

  /// Quita lo que ya no hace falta: lo enviado y lo rechazado que ya se vio, de antes de [before].
  Future<void> purge(DateTime before) => (_db.delete(_db.outboxEvents)
        ..where((e) => e.state.isIn(['sent', 'rejected_seen']) & e.occurredAtUtc.isSmallerThanValue(before)))
      .go();

  /// Cuándo termina el tiempo para deshacer de la siguiente acción (null = no hay ninguna en gracia).
  Future<DateTime?> nextGraceEnd() async {
    final row = await (_db.select(_db.outboxEvents)
          ..where((e) => e.state.equals('grace'))
          ..orderBy([(e) => OrderingTerm.asc(e.graceUntilUtc)])
          ..limit(1))
        .getSingleOrNull();
    return row?.graceUntilUtc?.toUtc();
  }

  /// Todas las acciones en orden. Se vuelve a emitir cada vez que la cola
  /// cambia (encolar, deshacer, liberar), y así la pantalla se actualiza sola.
  Stream<List<OutboxEvent>> watchAll() => (_db.select(_db.outboxEvents)
    ..orderBy([(e) => OrderingTerm.asc(e.seq)]))
    .watch();

  /// exists() revisa si ya existe una accion para no duplicar avisos y regresa valor booleano
  Future<bool> exists({required String type, required int visitId}) async {
    final row = await (_db.select(_db.outboxEvents) // consulta la tabla de la cola
          ..where((e) => e.type.equals(type) & e.visitId.equals(visitId)) // mismo tipo y misma visita
          ..limit(1)) // con una fila basta para saber que existe
        .getSingleOrNull(); // devuelve la fila o null si no hay ninguna
    return row != null;
  }

  /// Borra toda la cola. Solo para reiniciar la demo.
  Future<void> clearAll() async { // no devuelve nada
    await _db.delete(_db.outboxEvents).go(); // borra todas las filas de la cola
  }
}

