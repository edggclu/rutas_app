import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:telyser_app/data/local/app_database.dart';
import 'package:uuid/uuid.dart';
import 'package:telyser_app/domain/models/media_item.dart';
import 'package:telyser_app/domain/models/outgoing.dart';

/// Fotos y videos de las visitas. Guarda el archivo en una carpeta propia de la
/// app y deja una fila en `media_queue` para subirlo cuando haya señal (`SyncService`).
class MediaRepository { // aquí vive todo lo relacionado con fotos y videos guardados
  MediaRepository( // constructor
    this._db, { // la base de datos local
    required Future<Directory> Function() baseDir, // función que da la carpeta donde guardar (se cambia en tests)
    DateTime Function()? now, // reloj opcional (se cambia en tests)
    Uuid? uuid, // generador de ids opcional
  })  : _baseDir = baseDir, // guarda la función de carpeta
        _now = now ?? (() => DateTime.now().toUtc()), // si no hay reloj, usa la hora real en UTC
        _uuid = uuid ?? const Uuid(); // si no hay generador, usa el normal

  final AppDatabase _db; // la base local
  final Future<Directory> Function() _baseDir; // cómo obtener la carpeta base
  final DateTime Function() _now; // cómo obtener la hora actual
  final Uuid _uuid; // el generador de ids

  /// Foto: se sube apenas haya señal.
  Future<String> addPhoto({ // devuelve el id de la foto
    required int visitId, // a qué visita pertenece
    required String sourcePath, // dónde dejó la foto la cámara (carpeta temporal)
    MediaKind kind = MediaKind.progress, // tipo de foto
  }) =>
      _addFile( // usa el método compartido
        visitId: visitId, // visita
        sourcePath: sourcePath, // archivo de la cámara
        kind: kind, // tipo
        wifiOnly: false, // las fotos pesan poco: no esperan Wi-Fi
        defaultExt: '.jpg', // extensión si el archivo no trae una
      );

  /// Video: pesa mucho, así que espera Wi-Fi (o a que el técnico decida).
  Future<String> addVideo({ // devuelve el id del video
    required int visitId, // a qué visita pertenece
    required String sourcePath, // dónde dejó el video la cámara
    MediaKind kind = MediaKind.cablingVideo, // tipo: video del cableado
  }) =>
      _addFile( // usa el método compartido
        visitId: visitId, // visita
        sourcePath: sourcePath, // archivo de la cámara
        kind: kind, // tipo
        wifiOnly: true, // espera Wi-Fi para subirse
        defaultExt: '.mp4', // extensión si el archivo no trae una
      );

  /// Firma de quien recibió: la imagen que se dibujó en la pantalla.
  Future<String> addSignature({required int visitId, required List<int> png}) async {
    final id = _uuid.v4();
    final target = await _targetPath(visitId, id, '.png');
    await File(target).writeAsBytes(png, flush: true);
    await _insert(id: id, visitId: visitId, kind: MediaKind.signature, path: target, wifiOnly: false);
    return id;
  }

  /// Copia el archivo a la carpeta de la app y lo deja pendiente de subir.
  Future<String> _addFile({ // lo que tienen en común fotos y videos
    required int visitId, // visita
    required String sourcePath, // archivo de origen
    required MediaKind kind, // tipo
    required bool wifiOnly, // ¿espera Wi-Fi?
    required String defaultExt, // extensión por defecto
  }) async {
    final id = _uuid.v4(); // id único de este archivo
    final ext = p.extension(sourcePath); // extensión del archivo original (ej. ".jpg")
    final target = await _targetPath(visitId, id, ext.isEmpty ? defaultExt : ext); // ruta final con el id como nombre
    await File(sourcePath).copy(target); // copia el archivo de la cámara a la ruta final
    await _insert(id: id, visitId: visitId, kind: kind, path: target, wifiOnly: wifiOnly);
    return id; // devuelve el id
  }

  /// Dónde va el archivo: una subcarpeta por visita (la crea si no existe).
  Future<String> _targetPath(int visitId, String id, String ext) async {
    final root = await _baseDir(); // carpeta base de la app
    final dir = await Directory(p.join(root.path, 'media', 'visit_$visitId')).create(recursive: true);
    return p.join(dir.path, '$id$ext');
  }

  Future<void> _insert({
    required String id,
    required int visitId,
    required MediaKind kind,
    required String path,
    required bool wifiOnly,
  }) =>
      _db.into(_db.mediaQueue).insert( // guarda la fila en la base
            MediaQueueCompanion.insert( // datos de la fila
              uuid: id, // id del archivo
              visitId: visitId, // visita
              kind: kind.code, // la base guarda el código de texto
              localPath: path, // dónde quedó guardado
              wifiOnly: Value(wifiOnly), // si espera Wi-Fi
              createdAtUtc: _now(), // hora en que se tomó (UTC)
            ),
          );

  /// Liga las fotos con la acción a la que pertenecen (la solicitud o el reporte de daño, que se
  /// guardan después de tomar las fotos).
  Future<void> linkToEvent(Iterable<String> ids, String eventUuid) =>
      (_db.update(_db.mediaQueue)..where((m) => m.uuid.isIn(ids))).write(MediaQueueCompanion(eventUuid: Value(eventUuid)));

  // ---- Envío al servidor ----

  /// Fotos que se toman antes de guardar la acción a la que pertenecen: esperan a que se ligue, y si
  /// nunca se guardó (la app se cerró a la mitad), se suben solas después de este tiempo.
  static const _waitForEvent = Duration(hours: 1);

  /// Se deshizo la acción a la que pertenecían: la firma y las fotos de una solicitud ya no sirven;
  /// las del daño se conservan, porque casi siempre se vuelve a mandar corregida.
  Future<void> releaseFrom(List<String> eventUuids) async {
    final rows = await (_db.select(_db.mediaQueue)..where((m) => m.eventUuid.isIn(eventUuids))).get();
    for (final r in rows) {
      if (r.kind == MediaKind.signature.code || r.kind == MediaKind.request.code) {
        await delete(r.uuid);
      } else {
        await _write(r.uuid, const MediaQueueCompanion(eventUuid: Value(null)));
      }
    }
  }

  /// Lo que se puede subir ahora, de lo más antiguo a lo más nuevo. No incluye lo que pertenece a
  /// una acción que todavía se puede deshacer.
  Future<List<OutgoingMedia>> nextUploads({required bool includeWifiOnly}) async {
    final undoable = _db.selectOnly(_db.outboxEvents)
      ..addColumns([_db.outboxEvents.uuid])
      ..where(_db.outboxEvents.state.equals('grace'));
    final rows = await (_db.select(_db.mediaQueue)
          ..where((m) => m.state.equals('pending') & (m.eventUuid.isNull() | m.eventUuid.isNotInQuery(undoable)))
          ..orderBy([(m) => OrderingTerm.asc(m.createdAtUtc)]))
        .get();
    final limit = _now().subtract(_waitForEvent);
    final linked = [for (final k in [MediaKind.request, MediaKind.damage, MediaKind.signature]) k.code];
    return [
      for (final r in rows)
        if ((includeWifiOnly || !r.wifiOnly) &&
            !(linked.contains(r.kind) && r.eventUuid == null && r.createdAtUtc.toUtc().isAfter(limit)))
          OutgoingMedia(
            uuid: r.uuid,
            visitId: r.visitId,
            kind: r.kind,
            path: r.localPath,
            takenAt: r.createdAtUtc.toUtc(),
            eventUuid: r.eventUuid,
            wifiOnly: r.wifiOnly,
          ),
    ];
  }

  Future<void> markSent(String id) => _write(id, const MediaQueueCompanion(state: Value('sent'), lastError: Value(null)));

  /// El servidor no lo aceptó: no se reintenta; la pantalla muestra [message].
  Future<void> markRejected(String id, String message) =>
      _write(id, MediaQueueCompanion(state: const Value('rejected'), lastError: Value(message)));

  /// El técnico ya vio los que no se aceptaron: dejan de avisar.
  Future<void> markRejectedSeen() => (_db.update(_db.mediaQueue)..where((m) => m.state.equals('rejected')))
      .write(const MediaQueueCompanion(state: Value('rejected_seen')));

  /// No se pudo subir: se queda para el siguiente intento.
  Future<void> markFailed(String id, String error) => (_db.update(_db.mediaQueue)..where((m) => m.uuid.equals(id))).write(
      MediaQueueCompanion.custom(attempts: _db.mediaQueue.attempts + const Constant(1), lastError: Constant(error)));

  /// La foto se redujo: ahora se usa este archivo y el anterior se borra.
  Future<void> replaceFile(String id, String path) async {
    final row = await (_db.select(_db.mediaQueue)..where((m) => m.uuid.equals(id))).getSingleOrNull();
    if (row == null || row.localPath == path) return;
    await _write(id, MediaQueueCompanion(localPath: Value(path)));
    await _deleteFile(row.localPath);
  }

  Future<void> _write(String id, MediaQueueCompanion values) =>
      (_db.update(_db.mediaQueue)..where((m) => m.uuid.equals(id))).write(values);

  /// Quita del teléfono lo que se subió antes de [before] (la fila y el archivo).
  Future<void> purge(DateTime before) async {
    final rows = await (_db.select(_db.mediaQueue)
          ..where((m) => m.state.isIn(['sent', 'rejected_seen']) & m.createdAtUtc.isSmallerThanValue(before)))
        .get();
    for (final r in rows) {
      await delete(r.uuid);
    }
  }

  /// Todo lo que sigue sin subirse o no se aceptó, para la pantalla de pendientes.
  Stream<List<MediaQueueData>> watchOpen() => (_db.select(_db.mediaQueue)
        ..where((m) => m.state.equals('sent').not())
        ..orderBy([(m) => OrderingTerm.asc(m.createdAtUtc)]))
      .watch();

  /// Archivos de una visita, en el orden en que se tomaron. Se vuelve a emitir
  /// cada vez que cambia la tabla. Devuelve `MediaItem`: las filas de Drift no salen de `data/`.
  Stream<List<MediaItem>> watchForVisit(int visitId) => // flujo de listas
      (_db.select(_db.mediaQueue) // consulta la tabla
            ..where((m) => m.visitId.equals(visitId)) // solo los de esta visita
            ..orderBy([(m) => OrderingTerm.asc(m.createdAtUtc)])) // de más antiguo a más nuevo
          .watch() // escucha cambios en vez de leer una sola vez
          .map((rows) { // convierte cada lista de filas en MediaItem
        final items = <MediaItem>[]; // aquí se juntan
        for (final r in rows) { // por cada fila
          final kind = MediaKind.tryFromCode(r.kind); // el tipo guardado
          if (kind == null) continue; // si el código no se reconoce, se omite (no ensucia los contadores)
          items.add(MediaItem( // arma el modelo de dominio
            id: r.uuid, // id
            kind: kind, // tipo
            localPath: r.localPath, // ruta
            sent: r.state == 'sent', // ¿ya se subió?
            error: r.state.startsWith('rejected') ? r.lastError : null, // por qué no se aceptó
          ));
        }
        return items; // la lista convertida
  });
  
  /// Borra una foto o video: la fila y el archivo. Si el archivo ya no existe, igual quita la fila.
  Future<void> delete(String id) async {
    final row = await (_db.select(_db.mediaQueue)..where((m) => m.uuid.equals(id))).getSingleOrNull();
    if (row == null) return; // ya no existe
    await (_db.delete(_db.mediaQueue)..where((m) => m.uuid.equals(id))).go(); // primero la fila: la lista se actualiza
    await _deleteFile(row.localPath); // si el archivo no se puede borrar, la fila ya no lo apunta
  }

  static Future<void> _deleteFile(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } on FileSystemException {
      return;
    }
  }

    /// Borra todas las fotos y videos guardados (filas y archivos). Solo para reiniciar la demo.
  Future<void> clearAll() async { // no devuelve nada
    final rows = await _db.select(_db.mediaQueue).get(); // primero se leen, para saber qué archivos borrar
    await _db.delete(_db.mediaQueue).go(); // borra todas las filas
    for (final r in rows) { // por cada archivo que había
      try { // si uno falla, se sigue con el siguiente
        final f = File(r.localPath); // el archivo en el teléfono
        if (await f.exists()) await f.delete(); // lo borra si existe
      } catch (_) {} // se ignora el error
    }
  }
}