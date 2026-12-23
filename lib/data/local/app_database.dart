import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;

import 'user_storage.dart';

part 'app_database.g.dart';

/// Parámetros descargados de /api/settings (clave, valor).
class SettingsKv extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  @override
  Set<Column> get primaryKey => {key};
}

/// Una fila por visita descargada; el detalle completo va como JSON.
class CachedVisits extends Table {
  IntColumn get id => integer()();
  TextColumn get date => text()(); // YYYY-MM-DD
  IntColumn get orderInRoute => integer()();
  TextColumn get status => text()(); // pending | en_route | on_site | done
  TextColumn get result => text().nullable()();
  TextColumn get json => text()();
  DateTimeColumn get arrivedAtUtc => dateTime().nullable()();
  RealColumn get arrivalLat => real().nullable()();
  RealColumn get arrivalLng => real().nullable()();
  @override
  Set<Column> get primaryKey => {id};
}

/// COLA de acciones (outbox).
/// Estados: grace (10 s para deshacer, no enviable) -> pending -> sending -> sent.
/// Si el envío falla: failed (se reintenta). Si el servidor no la acepta: rejected, y
/// rejected_seen cuando el técnico ya vio el motivo. `lastError` guarda ese motivo.
class OutboxEvents extends Table {
  TextColumn get uuid => text().unique()();
  IntColumn get seq => integer().autoIncrement()();
  TextColumn get type => text()();
  IntColumn get visitId => integer().nullable()();
  DateTimeColumn get occurredAtUtc => dateTime()();
  TextColumn get tz =>
      text().withDefault(const Constant('America/Mexico_City'))();
  TextColumn get payloadJson => text().withDefault(const Constant('{}'))();
  TextColumn get state => text().withDefault(const Constant('pending'))();
  DateTimeColumn get graceUntilUtc => dateTime().nullable()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
}

/// Fotos y videos pendientes de subir.
/// Estados: pending -> sent, o rejected / rejected_seen si el servidor no lo aceptó (`lastError` dice por qué).
class MediaQueue extends Table {
  TextColumn get uuid => text()();
  IntColumn get visitId => integer()();
  TextColumn get kind => text()();
  TextColumn get localPath => text()();
  BoolColumn get wifiOnly => boolean().withDefault(const Constant(false))();
  TextColumn get state => text().withDefault(const Constant('pending'))();
  DateTimeColumn get createdAtUtc => dateTime()();
  TextColumn get eventUuid => text().nullable()(); // la acción a la que pertenece (solicitud, daño...)
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  @override
  Set<Column> get primaryKey => {uuid};
}

@DriftDatabase(tables: [SettingsKv, CachedVisits, OutboxEvents, MediaQueue])
class AppDatabase extends _$AppDatabase {
  /// Base real de un usuario: un archivo SQLite en su carpeta dentro del teléfono.
  AppDatabase.forUser(int userId) : super(_openConnection(userId));

  /// Para tests: base en memoria, sin archivo.
  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) async {
          if (from < 2) { // envío al servidor
            await m.addColumn(mediaQueue, mediaQueue.eventUuid);
            await m.addColumn(mediaQueue, mediaQueue.attempts);
            await m.addColumn(mediaQueue, mediaQueue.lastError);
          }
        },
      );
}

LazyDatabase _openConnection(int userId) {
  return LazyDatabase(() async {
    final dir = await userDirectory(userId);
    return NativeDatabase.createInBackground(File(p.join(dir.path, databaseFileName)));
  });
}
