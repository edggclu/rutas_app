import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:telyser_app/application/sync_service.dart';
import 'package:telyser_app/data/local/app_database.dart';
import 'package:telyser_app/data/local/media/media_repository.dart';
import 'package:telyser_app/data/local/media/photo_shrinker.dart';
import 'package:telyser_app/data/local/outbox_repository.dart';
import 'package:telyser_app/data/repositories.dart';
import 'package:telyser_app/domain/api_errors.dart';
import 'package:telyser_app/domain/models/media_item.dart';
import 'package:telyser_app/domain/models/outgoing.dart';
import 'package:telyser_app/domain/session_errors.dart';

/// Un servidor que recuerda lo que ya recibió, como el de verdad.
class _Server implements SyncRepository {
  final events = <String>[]; // uuids registrados, en orden
  final batches = <List<OutgoingEvent>>[];
  final uploads = <OutgoingMedia>[];
  final reject = <String, String>{}; // tipo de acción -> mensaje de rechazo
  Object? eventsError; // si no es null, el envío falla con esto
  Object? Function(OutgoingMedia)? mediaError;
  bool loseReply = false; // registra las acciones pero la respuesta se pierde

  @override
  Future<EventsReply> sendEvents(List<OutgoingEvent> batch) async {
    batches.add(batch);
    if (eventsError != null) throw eventsError!;
    final received = <String>{};
    final rejected = <RejectedEvent>[];
    for (final e in batch) {
      final message = reject[e.type];
      if (message != null) {
        rejected.add((uuid: e.uuid, code: 'not_your_visit', message: message));
        continue;
      }
      if (!events.contains(e.uuid)) events.add(e.uuid);
      received.add(e.uuid);
    }
    if (loseReply) throw const NoConnectionException();
    return EventsReply(received: received, rejected: rejected);
  }

  @override
  Future<void> uploadMedia(OutgoingMedia media) async {
    final error = mediaError?.call(media);
    if (error != null) throw error;
    uploads.add(media);
  }
}

void main() {
  late AppDatabase db;
  late Directory tmp;
  late DateTime now;
  late OutboxRepository outbox;
  late MediaRepository media;
  late _Server server;
  late bool wifi;
  late SyncService sync;

  setUp(() async {
    now = DateTime.utc(2026, 12, 23, 15);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    tmp = await Directory.systemTemp.createTemp('telyser_sync_');
    outbox = OutboxRepository(db, now: () => now);
    media = MediaRepository(db, baseDir: () async => tmp, now: () => now);
    server = _Server();
    wifi = true;
    sync = SyncService(outbox: outbox, media: media, remote: server, onWifi: () async => wifi, shrinkPhoto: shrinkPhoto, now: () => now);
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<String> act(String type, {int grace = 0, int visit = 7}) => outbox.enqueue(type: type, graceSeconds: grace, visitId: visit);
  Future<Map<String, String>> states() async => {for (final e in await db.select(db.outboxEvents).get()) e.type: e.state};
  Future<File> photoFile([String name = 'c.jpg']) async => File('${tmp.path}/$name').writeAsBytes([1, 2, 3]);
  Future<MediaQueueData> mediaRow(String id) => (db.select(db.mediaQueue)..where((m) => m.uuid.equals(id))).getSingle();

  group('acciones', () {
    test('se mandan juntas, en orden y con la hora en que pasaron', () async {
      final a = await act('departure_confirmed');
      now = now.add(const Duration(minutes: 20));
      final b = await act('arrived');
      now = now.add(const Duration(hours: 3)); // volvió la señal mucho después
      final r = await sync.run();
      expect(server.events, [a, b]);
      expect(server.batches.single.first.occurredAt, DateTime.utc(2026, 12, 23, 15));
      expect(r.stop, SyncStop.done);
      expect(r.changed, isTrue);
      expect(await states(), {'departure_confirmed': 'sent', 'arrived': 'sent'});
    });

    test('lo que todavía se puede deshacer no se manda, ni nada después de eso', () async {
      final a = await act('departure_confirmed');
      await act('arrived', grace: 10);
      await sync.run();
      expect(server.events, [a]);
      now = now.add(const Duration(seconds: 11));
      await sync.run();
      expect(server.events, hasLength(2));
    });

    test('lo ya enviado no se vuelve a mandar', () async {
      await act('arrived');
      await sync.run();
      final r = await sync.run();
      expect(server.batches, hasLength(1));
      expect(r.changed, isFalse);
    });

    test('sin señal se quedan en el teléfono y se mandan después', () async {
      await act('arrived');
      server.eventsError = const NoConnectionException();
      expect((await sync.run()).stop, SyncStop.offline);
      expect((await states())['arrived'], 'failed');
      server.eventsError = null;
      expect((await sync.run()).stop, SyncStop.done);
      expect(server.events, hasLength(1));
    });

    test('si la respuesta se pierde, se repite y el servidor no la duplica', () async {
      final a = await act('finished');
      server.loseReply = true;
      await sync.run();
      server.loseReply = false;
      await sync.run();
      expect(server.batches, hasLength(2));
      expect(server.events, [a]);
      expect((await states())['finished'], 'sent');
    });

    test('una rechazada se guarda con su motivo y no detiene a las demás', () async {
      server.reject['arrived'] = 'Esta visita ya no es tuya.';
      await act('arrived');
      final b = await act('note_added');
      final r = await sync.run();
      expect(r.stop, SyncStop.done);
      expect(r.changed, isTrue); // hay que volver a pedir Mi día
      expect(server.events, [b]);
      final row = (await db.select(db.outboxEvents).get()).first;
      expect(row.state, 'rejected');
      expect(row.lastError, 'Esta visita ya no es tuya.');
      await sync.run();
      expect(server.batches, hasLength(1)); // no se reintenta
    });

    test('si la app se cerró a medio envío, se recupera', () async {
      final a = await act('arrived');
      await outbox.markSending([a]);
      await sync.run();
      expect(server.events, [a]);
    });

    test('una falla pasajera del servidor se reintenta; la sesión vencida se detiene', () async {
      await act('arrived');
      server.eventsError = const ApiException(503);
      expect((await sync.run()).stop, SyncStop.retry);
      server.eventsError = const SessionExpiredException();
      expect((await sync.run()).stop, SyncStop.expired);
      expect((await states())['arrived'], 'failed'); // no se pierde
    });

    test('si el servidor no menciona una acción, no se da por enviada', () async {
      await act('arrived');
      final silent = SyncService(
          outbox: outbox, media: media, remote: _Silent(), onWifi: () async => true, shrinkPhoto: (_) async => null, now: () => now);
      expect((await silent.run()).stop, SyncStop.retry);
      expect((await states())['arrived'], 'failed');
    });

    test('muchas acciones se mandan por partes', () async {
      for (var i = 0; i < 130; i++) {
        await act('note_added');
      }
      await sync.run();
      expect([for (final b in server.batches) b.length], [100, 30]);
      expect(server.events, hasLength(130));
    });
  });

  group('fotos, videos y firma', () {
    test('si el teléfono no dice qué red usa, lo demás se manda igual y el video espera', () async {
      for (final broken in <Future<bool> Function()>[() => Completer<bool>().future, () => Future.error(StateError('sin permiso'))]) {
        final stuck = SyncService(
            outbox: outbox, media: media, remote: server, onWifi: broken, shrinkPhoto: shrinkPhoto, now: () => now, wifiTimeout: const Duration(milliseconds: 20));
        await act('arrived');
        await media.addVideo(visitId: 7, sourcePath: (await photoFile('v.mp4')).path, kind: MediaKind.cablingVideo);
        await media.addPhoto(visitId: 7, sourcePath: (await photoFile()).path);
        final r = await stuck.run().timeout(const Duration(seconds: 2));
        expect(r.stop, SyncStop.done);
      }
      expect(server.events, hasLength(2));
      expect(server.uploads.map((u) => u.kind), ['progress', 'progress']);
    });

    test('se suben después de las acciones, con la hora en que se tomaron', () async {
      final id = await media.addPhoto(visitId: 7, sourcePath: (await photoFile()).path);
      now = now.add(const Duration(hours: 1));
      await sync.run();
      expect(server.uploads.single.uuid, id);
      expect(server.uploads.single.takenAt, DateTime.utc(2026, 12, 23, 15));
      expect((await mediaRow(id)).state, 'sent');
    });

    test('el video espera Wi-Fi, salvo que el técnico decida', () async {
      final id = await media.addVideo(visitId: 7, sourcePath: (await photoFile('v.mp4')).path);
      wifi = false;
      await sync.run();
      expect(server.uploads, isEmpty);
      await sync.run(videosWithMobileData: true);
      expect(server.uploads.single.uuid, id);
    });

    test('la foto de una solicitud espera a que se guarde la solicitud', () async {
      final id = await media.addPhoto(visitId: 7, sourcePath: (await photoFile()).path, kind: MediaKind.request);
      await sync.run();
      expect(server.uploads, isEmpty);
      await media.linkToEvent([id], 'evento-1');
      await sync.run();
      expect(server.uploads.single.eventUuid, 'evento-1');
    });

    test('si nunca se guardó la solicitud, la foto se sube sola después de una hora', () async {
      await media.addPhoto(visitId: 7, sourcePath: (await photoFile()).path, kind: MediaKind.damage);
      now = now.add(const Duration(minutes: 61));
      await sync.run();
      expect(server.uploads, hasLength(1));
    });

    test('una foto que pesa demasiado se reduce y se vuelve a mandar', () async {
      final big = File('${tmp.path}/big.jpg')..writeAsBytesSync(img.encodeJpg(img.Image(width: 2400, height: 1800), quality: 100));
      final id = await media.addPhoto(visitId: 7, sourcePath: big.path);
      final original = (await mediaRow(id)).localPath;
      final size = File(original).lengthSync();
      server.mediaError = (m) => File(m.path).lengthSync() >= size ? const ApiException(413, code: 'file_too_large', message: 'Pesa demasiado') : null;
      await sync.run();
      expect(server.uploads.single.uuid, id);
      expect((await mediaRow(id)).state, 'sent');
      final decoded = img.decodeJpg(File((await mediaRow(id)).localPath).readAsBytesSync())!;
      expect(decoded.width, 1280);
    });

    test('un archivo que el servidor no acepta queda con su motivo y no detiene a los demás', () async {
      final bad = await media.addPhoto(visitId: 7, sourcePath: (await photoFile()).path);
      final good = await media.addPhoto(visitId: 8, sourcePath: (await photoFile()).path);
      server.mediaError = (m) => m.visitId == 7 ? const ApiException(403, code: 'not_your_visit', message: 'Esta visita ya no es tuya.') : null;
      expect((await sync.run()).stop, SyncStop.done);
      expect((await mediaRow(bad)).state, 'rejected');
      expect((await mediaRow(bad)).lastError, 'Esta visita ya no es tuya.');
      expect((await mediaRow(good)).state, 'sent');
    });

    test('si el archivo ya no está en el teléfono, se dice', () async {
      final id = await media.addPhoto(visitId: 7, sourcePath: (await photoFile()).path);
      File((await mediaRow(id)).localPath).deleteSync();
      await sync.run();
      expect((await mediaRow(id)).state, 'rejected');
    });

    test('si se va la señal a la mitad, las que faltan se quedan', () async {
      final id = await media.addPhoto(visitId: 7, sourcePath: (await photoFile()).path);
      server.mediaError = (_) => const NoConnectionException();
      expect((await sync.run()).stop, SyncStop.offline);
      expect((await mediaRow(id)).state, 'pending');
    });
  });

  group('limpieza', () {
    test('lo enviado se borra a los 7 días; lo pendiente y lo rechazado sin ver, no', () async {
      server.reject['arrived'] = 'No';
      await act('note_added');
      await act('arrived');
      final id = await media.addPhoto(visitId: 7, sourcePath: (await photoFile()).path);
      await sync.run();
      final path = (await mediaRow(id)).localPath;
      now = now.add(const Duration(days: 8));
      await act('finished', grace: 10);
      await sync.run();
      expect((await states()).keys, {'arrived', 'finished'});
      expect(File(path).existsSync(), isFalse);
      await outbox.markRejectedSeen();
      await sync.run();
      expect((await states()).keys, {'finished'});
    });
  });

  test('dos envíos a la vez se convierten en uno', () async {
    await act('arrived');
    await Future.wait([sync.run(), sync.run()]);
    expect(server.batches, hasLength(1));
  });
}

class _Silent implements SyncRepository {
  @override
  Future<EventsReply> sendEvents(List<OutgoingEvent> events) async => const EventsReply(received: {}, rejected: []);
  @override
  Future<void> uploadMedia(OutgoingMedia media) async {}
}
