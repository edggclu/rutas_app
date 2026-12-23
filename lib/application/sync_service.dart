import 'dart:convert';
import 'dart:io';

import '../data/local/media/media_repository.dart';
import '../data/local/outbox_repository.dart';
import '../data/repositories.dart';
import '../domain/api_errors.dart';
import '../domain/models/media_item.dart';
import '../domain/models/outgoing.dart';
import '../domain/session_errors.dart';

/// Por qué terminó un envío.
enum SyncStop {
  done, // ya no queda nada que se pueda mandar ahora
  offline, // sin señal: se intenta otra vez cuando vuelva
  retry, // el servidor falló: se espera un poco más
  expired, // la sesión venció: hay que entrar otra vez
}

class SyncOutcome {
  const SyncOutcome(this.stop, {this.changed = false});

  final SyncStop stop;
  final bool changed; // el servidor registró o rechazó algo: hay que volver a pedir Mi día
}

/// Manda al servidor lo que se hizo en el teléfono: primero las acciones, en el orden en que
/// pasaron, y después las fotos, los videos y la firma. Se puede llamar cuantas veces sea: lo que ya
/// se envió no se repite, y si una respuesta se pierde el servidor reconoce el `uuid`.
class SyncService {
  SyncService({
    required OutboxRepository outbox,
    required MediaRepository media,
    required SyncRepository remote,
    required Future<bool> Function() onWifi,
    required Future<String?> Function(String path) shrinkPhoto,
    DateTime Function()? now,
    this.wifiTimeout = const Duration(seconds: 3),
  })  : _outbox = outbox,
        _media = media,
        _remote = remote,
        _onWifi = onWifi,
        _shrinkPhoto = shrinkPhoto,
        _now = now ?? (() => DateTime.now().toUtc());

  final OutboxRepository _outbox;
  final MediaRepository _media;
  final SyncRepository _remote;
  final Future<bool> Function() _onWifi;
  final Future<String?> Function(String path) _shrinkPhoto;
  final DateTime Function() _now;
  final Duration wifiTimeout; // cuánto se espera a que el teléfono diga qué red usa

  /// Cuánto se guarda en el teléfono lo que ya se envió (el resumen de una visita sale de ahí).
  static const keepSent = Duration(days: 7);

  Future<SyncOutcome>? _running;

  /// Manda todo lo que se pueda. Si ya hay un envío en curso, espera a ese.
  /// [videosWithMobileData]: el técnico decidió no esperar Wi-Fi para los videos.
  Future<SyncOutcome> run({bool videosWithMobileData = false}) =>
      _running ??= _run(videosWithMobileData).whenComplete(() => _running = null);

  Future<SyncOutcome> _run(bool videosWithMobileData) async {
    var changed = false;
    try {
      await _outbox.recoverSending();
      while (await _sendBatch()) {
        changed = true;
      }
      await _uploadAll(includeVideos: videosWithMobileData || await _hasWifi());
      final limit = _now().subtract(keepSent);
      await _outbox.purge(limit);
      await _media.purge(limit);
      return SyncOutcome(SyncStop.done, changed: changed);
    } on NoConnectionException {
      return SyncOutcome(SyncStop.offline, changed: changed);
    } on SessionExpiredException {
      return SyncOutcome(SyncStop.expired, changed: changed);
    } on ApiException {
      return SyncOutcome(SyncStop.retry, changed: changed);
    }
  }

  /// Si el teléfono no contesta, los videos esperan y lo demás se manda igual.
  Future<bool> _hasWifi() => Future.sync(_onWifi).timeout(wifiTimeout, onTimeout: () => false).catchError((Object _) => false);

  /// Un lote de acciones. false = no había nada que mandar.
  Future<bool> _sendBatch() async {
    await _outbox.releaseExpired();
    final batch = await _outbox.nextBatch();
    if (batch.isEmpty) return false;
    final uuids = {for (final e in batch) e.uuid};
    await _outbox.markSending(uuids);
    try {
      final reply = await _remote.sendEvents([
        for (final e in batch)
          OutgoingEvent(
            uuid: e.uuid,
            type: e.type,
            visitId: e.visitId,
            occurredAt: e.occurredAtUtc.toUtc(),
            payload: jsonDecode(e.payloadJson) as Map<String, dynamic>,
          ),
      ]);
      await _outbox.markSent(uuids.intersection(reply.received));
      for (final r in reply.rejected) {
        await _outbox.markRejected(r.uuid, r.message);
      }
      final missing = uuids.difference({...reply.received, for (final r in reply.rejected) r.uuid});
      if (missing.isNotEmpty) throw const ApiException(500, message: 'El servidor no confirmó todas las acciones.');
      return true;
    } on Exception catch (e) {
      await _outbox.markFailed(await _stillSending(uuids), '$e'); // se quedan para el siguiente intento
      rethrow;
    }
  }

  Future<Set<String>> _stillSending(Set<String> uuids) async => {
        for (final e in await _outbox.withState('sending'))
          if (uuids.contains(e.uuid)) e.uuid,
      };

  Future<void> _uploadAll({required bool includeVideos}) async {
    for (final item in await _media.nextUploads(includeWifiOnly: includeVideos)) {
      if (!await File(item.path).exists()) {
        await _media.markRejected(item.uuid, 'El archivo ya no está en el teléfono.');
        continue;
      }
      try {
        await _upload(item);
        await _media.markSent(item.uuid);
      } on ApiException catch (e) {
        if (e.isTemporary) {
          await _media.markFailed(item.uuid, e.message);
          rethrow;
        }
        await _media.markRejected(item.uuid, e.message); // no lo va a aceptar: se sigue con los demás
      } on NoConnectionException {
        await _media.markFailed(item.uuid, 'Sin señal');
        rethrow;
      }
    }
  }

  /// Sube un archivo. Si el servidor dice que pesa demasiado (413) y es una foto, la reduce y prueba
  /// una vez más.
  Future<void> _upload(OutgoingMedia item) async {
    try {
      await _remote.uploadMedia(item);
    } on ApiException catch (e) {
      final isPhoto = !(MediaKind.tryFromCode(item.kind)?.isVideo ?? false) && item.kind != MediaKind.signature.code;
      if (e.status != 413 || !isPhoto) rethrow;
      final smaller = await _shrinkPhoto(item.path);
      if (smaller == null) rethrow;
      await _media.replaceFile(item.uuid, smaller);
      await _remote.uploadMedia(item.withPath(smaller));
    }
  }
}
