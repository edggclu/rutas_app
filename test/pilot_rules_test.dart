import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telyser_app/application/visit_actions.dart';
import 'package:telyser_app/data/local/app_database.dart';
import 'package:telyser_app/data/local/media/media_repository.dart';
import 'package:telyser_app/data/local/outbox_repository.dart';
import 'package:telyser_app/data/local/route_store.dart';
import 'package:telyser_app/data/location_service.dart';
import 'package:telyser_app/domain/arrival_rules.dart';
import 'package:telyser_app/domain/events/event_data.dart';
import 'package:telyser_app/domain/models/app_settings.dart';
import 'package:telyser_app/domain/models/enums.dart';
import 'package:telyser_app/domain/models/media_item.dart';
import 'package:telyser_app/domain/models/models.dart';
import 'package:telyser_app/domain/models/sync_models.dart';
import 'package:telyser_app/domain/rules/closing.dart';
import 'package:telyser_app/domain/rules/no_answer.dart';
import 'package:telyser_app/domain/rules/route_planner.dart';
import 'package:telyser_app/domain/rules/visit_state.dart';

import 'api_contract_test.dart' show serverVisit;

/// Una visita en una línea norte-sur ([km] desde la oficina), a cierta hora UTC del mismo día.
Visit _visit(int id, {double km = 0, int? hour, String status = 'pending', bool responsible = true}) => Visit.fromJson({
      ...serverVisit(responsible: responsible, scheduledAt: hour == null ? null : DateTime.utc(2026, 12, 23, hour).toIso8601String()),
      'id': id,
      'status': status,
      'place': {'id': id, 'name': 'Lugar $id', 'address': '', 'lat': 20.0 + km * 0.009, 'lng': -105.0},
    });

const _office = GeoPoint(20, -105);
List<int> _ids(Iterable<Visit> vs) => [for (final v in vs) v.id];

class _NoLocation implements LocationService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<GeoPoint?>.value();
}

const _settings = AppSettings(
  arrivalRadiusM: 150,
  arrivalDwellS: 60,
  waitBaseMin: 10,
  waitPerKmMin: 1,
  minClientContacts: 1,
  minOfficeCalls: 1,
  undoSeconds: 10,
  creditAuthorizationWaitMin: 10,
  photoTargetKb: 300,
  videoMaxS: 60,
  officePhone: '',
  passwordMinLength: 8,
);

void main() {
  group('el orden del día', () {
    test('primero las que tienen hora, en orden; después las de «durante el día», de cercana en cercana', () {
      final plan = planRoute([
        _visit(1, km: 1, hour: 20),
        _visit(2, km: 9, hour: 14),
        _visit(3, km: 8),
        _visit(4, km: 2),
      ], office: _office);
      expect(_ids(plan.ordered), [2, 1, 4, 3]);
      expect(plan.suggestedFirstId, 2);
    });

    test('si el técnico elige con cuál empezar, va primero y las demás conservan su orden', () {
      final visits = [_visit(1, km: 1, hour: 20), _visit(2, km: 9, hour: 14), _visit(3, km: 8), _visit(4, km: 2)];
      final plan = planRoute(visits, office: _office, firstId: 3);
      expect(_ids(plan.ordered), [3, 2, 1, 4]);
      expect(plan.isCustom, isTrue);
    });
  });

  group('acompañante', () {
    final companion = _visit(1, km: 1, hour: 14, responsible: false);
    final own = _visit(2, km: 5, hour: 16);

    test('ve la visita en su día, pero la siguiente que le toca marcar es la suya', () {
      final plan = planRoute([companion, own], office: _office);
      expect(_ids(plan.all), [1, 2]);
      expect(plan.next!.id, 2);
      expect(planRoute([companion], office: _office).next, isNull);
    });

    test('que el responsable esté en sitio no le impide salir a la suya', () {
      final onSite = _visit(1, km: 1, hour: 14, responsible: false, status: 'on_site');
      final plan = planRoute([onSite, own], office: _office);
      expect(plan.active, isEmpty);
      expect(visitInProgress([onSite, own]), isNull);
    });

    test('«Me retiro» cierra la visita solo para quien acompaña', () {
      final day = DayRoute(date: DateTime(2026, 12, 23), visits: [companion, own]);
      final events = [
        VisitEvent.of(const LeftSiteEvent(), visitId: 1, occurredAt: DateTime.utc(2026, 12, 23, 15)),
        VisitEvent.of(const LeftSiteEvent(), visitId: 2, occurredAt: DateTime.utc(2026, 12, 23, 15)),
      ];
      final after = applyEvents(day, events).visits;
      expect([for (final v in after) v.status], [VisitStatus.done, VisitStatus.pending]);
    });
  });

  group('no me abren', () {
    test('no se exige lo imposible: sin teléfono del contacto o de la oficina, ese intento no cuenta', () {
      final v = _visit(1).copyWith(status: VisitStatus.onSite, arrivedAt: DateTime.utc(2026, 12, 23, 14));
      final s = computeNoAnswerStatus(visit: v, events: const [], settings: _settings, now: DateTime.utc(2026, 12, 23, 16));
      expect(s.clientContactsNeeded, 0);
      expect(s.officeCallsNeeded, 0);
      expect(s.canLeave, isTrue);
    });
  });

  group('qué se pide al terminar', () {
    FinishForm form({
      Conformity conformity = Conformity.name,
      bool photo = false,
      bool extras = false,
      int photos = 0,
      String receivedBy = '',
      bool signed = false,
      bool nobody = false,
      String extrasBy = '',
    }) =>
        FinishForm(
          conformity: conformity,
          requiresFinalPhoto: photo,
          hasExtras: extras,
          finalPhotos: photos,
          receivedBy: receivedBy,
          signed: signed,
          nobodyReceives: nobody,
          extrasConfirmedBy: extrasBy,
        );

    test('con nombre basta el nombre; con firma, los dos', () {
      expect(form().missing, FinishMissing.receiver);
      expect(form(receivedBy: 'Laura').missing, isNull);
      expect(form(conformity: Conformity.signature, receivedBy: 'Laura').missing, FinishMissing.signature);
      expect(form(conformity: Conformity.signature, receivedBy: 'Laura', signed: true).missing, isNull);
      expect(form(conformity: Conformity.none).missing, isNull);
    });

    test('la foto de cómo quedó, si el servicio la pide', () {
      expect(form(conformity: Conformity.none, photo: true).missing, FinishMissing.finalPhoto);
      expect(form(conformity: Conformity.none, photo: true, photos: 1).missing, isNull);
    });

    test('los extras los confirma alguien', () {
      expect(form(conformity: Conformity.none, extras: true).missing, FinishMissing.extrasConfirmation);
      expect(form(conformity: Conformity.none, extras: true, extrasBy: 'Laura').missing, isNull);
    });

    test('si no hay quien reciba, no se atora: ni nombre, ni firma, ni confirmación', () {
      expect(form(conformity: Conformity.signature, extras: true, nobody: true).missing, isNull);
      expect(form(conformity: Conformity.signature, photo: true, nobody: true).missing, FinishMissing.finalPhoto);
    });

    test('si no hay nada que pedir, se cierra directo', () {
      expect(finishNeedsForm(conformity: Conformity.none, requiresFinalPhoto: false, hasExtras: false, hasMaterials: false), isFalse);
      expect(finishNeedsForm(conformity: Conformity.none, requiresFinalPhoto: false, hasExtras: false, hasMaterials: true), isTrue);
      expect(finishNeedsForm(conformity: Conformity.name, requiresFinalPhoto: false, hasExtras: false, hasMaterials: false), isTrue);
    });
  });

  group('acciones con archivos', () {
    late AppDatabase db;
    late Directory tmp;
    late MediaRepository media;
    late VisitActions actions;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      tmp = await Directory.systemTemp.createTemp('telyser_rules_');
      media = MediaRepository(db, baseDir: () async => tmp);
      actions = VisitActions(OutboxRepository(db), () async => 10, _NoLocation(), media: media);
    });
    tearDown(() async {
      await db.close();
      await tmp.delete(recursive: true);
    });

    Future<String> photo(MediaKind kind) async =>
        media.addPhoto(visitId: 7, sourcePath: (await File('${tmp.path}/c.jpg').writeAsBytes([1])).path, kind: kind);
    Future<List<MediaQueueData>> files() => db.select(db.mediaQueue).get();

    test('terminar con firma guarda la imagen y la liga con el cierre', () async {
      final receipt = await actions.closing.finish(visitId: 7, receivedBy: 'Laura', receivedRole: 'Gerente', signaturePng: [9, 9]);
      final row = (await files()).single;
      expect(row.kind, 'signature');
      expect(row.eventUuid, receipt.uuids.single);
      expect(File(row.localPath).readAsBytesSync(), [9, 9]);
      final event = (await db.select(db.outboxEvents).get()).single;
      final data = EventData.parse(event.type, {'signature_uuid': row.uuid});
      expect(event.payloadJson, contains(row.uuid));
      expect(data, isA<FinishedEvent>());
    });

    test('mientras se puede deshacer, la firma no se sube; al deshacer, se borra', () async {
      final receipt = await actions.closing.finish(visitId: 7, receivedBy: 'Laura', signaturePng: [9]);
      expect(await media.nextUploads(includeWifiOnly: true), isEmpty);
      await actions.undo(receipt);
      expect(await files(), isEmpty);
    });

    test('las fotos de una solicitud se ligan con ella', () async {
      final id = await photo(MediaKind.request);
      final receipt = await actions.extras.addRequest(visitId: 7, description: 'Cámaras en la alberca', photoIds: [id]);
      expect((await files()).single.eventUuid, receipt.uuids.single);
    });

    test('deshacer «No pude seguir» conserva las fotos del daño para volver a usarlas', () async {
      final id = await photo(MediaKind.damage);
      final receipt = await actions.closing.blockVisit(
          visitId: 7, reason: BlockReason.incident, incidentKind: IncidentKind.propertyDamage, note: 'x', photoIds: [id]);
      await actions.undo(receipt);
      final row = (await files()).single;
      expect(row.uuid, id);
      expect(row.eventUuid, isNull);
    });

    test('«Me retiro» se puede deshacer', () async {
      final receipt = await actions.closing.leaveSite(visitId: 7);
      expect((await db.select(db.outboxEvents).get()).single.type, 'left_site');
      await actions.undo(receipt);
      expect(await db.select(db.outboxEvents).get(), isEmpty);
    });

    test('la salida nunca es de una visita que solo acompaña', () async {
      await actions.departure.confirmDeparture(
          visits: [_visit(1, responsible: false), _visit(2)], missing: const {});
      expect((await db.select(db.outboxEvents).get()).single.visitId, 2);
    });
  });

  test('un día sin visitas también se guarda: sin señal no parece un error', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final store = RouteStore(db);
    await store.saveDay({'date': '2026-12-23', 'visits': <Map<String, dynamic>>[]});
    expect((await store.loadDay('2026-12-23'))!.visits, isEmpty);
    expect(await store.loadDay('2026-12-24'), isNull);
  });

  test('lo pendiente se lee en una frase', () {
    final e = SyncEntry(label: 'x', at: DateTime.utc(2026));
    expect(SyncSummary(actions: [e, e], photos: [e], videos: [e]).pendingLabel, '2 acciones, 1 foto y 1 video');
    expect(SyncSummary(photos: [e, e]).pendingLabel, '2 fotos');
    expect(SyncSummary.empty.pendingLabel, '');
  });
}
