import 'package:flutter_test/flutter_test.dart';
import 'package:telyser_app/domain/events/event_data.dart';
import 'package:telyser_app/domain/events/event_types.dart';
import 'package:telyser_app/domain/models/closing_models.dart';
import 'package:telyser_app/domain/models/enums.dart';
import 'package:telyser_app/domain/models/media_item.dart';
import 'package:telyser_app/domain/models/models.dart';
import 'package:telyser_app/domain/models/notification_models.dart';

/// Una visita tal como la manda el servidor (contrato del piloto): sin `checklist`, sin ingeniero y
/// con la lista de salida dentro del plan.
Map<String, dynamic> serverVisit({
  Object? scheduledAt = '2026-12-23T14:00:00Z',
  bool responsible = true,
  List<Map<String, dynamic>>? items,
  String conformity = 'signature',
  bool requiresFinalPhoto = true,
}) =>
    {
      'id': 7,
      'order': 1,
      'status': 'pending',
      'result': null,
      'day_number': 1,
      'scheduled_at': scheduledAt,
      'responsible': responsible,
      'companions': <Map<String, dynamic>>[],
      'arrived_at': null,
      'left_at': null,
      'km_from_previous': null,
      'client': {'id': 1, 'name': 'Hotel Prueba', 'overdue': false, 'tier': 'A'},
      'place': {
        'id': 3,
        'name': 'Torre 2',
        'address': 'Calle Falsa 123',
        'lat': 20.7,
        'lng': -105.29,
        'estimated_km_from_office': null,
        'access_notes': null,
        'contact': null,
      },
      'job': {
        'id': 14,
        'folio': 'OT-0014',
        'type': 'installation',
        'priority': 'normal',
        'coverage': 'paid',
        'status': 'scheduled',
        'description': 'Instalar cámaras',
        'conformity': conformity,
        'requires_final_photo': requiresFinalPhoto,
        'plan_summary': null,
        'plan': {
          'notes': null,
          'sketch': null,
          'items': items ??
              [
                {'id': 20, 'kind': 'material', 'text': 'Cámara IP', 'quantity': 8, 'product_id': 301},
                {'id': 31, 'kind': 'tool', 'text': 'Escalera', 'quantity': 1, 'product_id': null},
              ],
        },
        'engineer': null,
        'close_mode': 'on_site',
        'warranty_guide': null,
        'block': null,
      },
    };

void main() {
  group('Mi día del servidor', () {
    test('la lista de salida sale del plan cuando no viene `checklist`', () {
      final v = Visit.fromJson(serverVisit());
      expect(v.checklist.source, ChecklistSource.quote);
      expect(v.checklist.materials.single.productId, 301);
      expect(v.checklist.tools.single.text, 'Escalera');
    });

    test('sin renglones, no hay lista', () {
      expect(Visit.fromJson(serverVisit(items: [])).checklist.source, ChecklistSource.none);
    });

    test('dice qué se pide al terminar', () {
      final job = Visit.fromJson(serverVisit()).job;
      expect(job.conformity, Conformity.signature);
      expect(job.requiresFinalPhoto, isTrue);
      expect(Visit.fromJson(serverVisit(conformity: 'none')).job.conformity, Conformity.none);
      expect(Conformity.parse(null), Conformity.name);
    });

    test('sin hora es una visita «durante el día»', () {
      expect(Visit.fromJson(serverVisit(scheduledAt: null)).scheduledAt, isNull);
    });
  });

  group('la cuenta', () {
    test('el rol llega como {name, label}', () {
      final s = Session.fromJson({
        'token': '1|abc',
        'user': {
          'id': 9,
          'name': 'Pedro',
          'email': 'pedro@example.test',
          'role': {'name': 'tecnico', 'label': 'Técnico'},
          'permissions': ['view-work-orders'],
        },
      });
      expect(s.user.role, 'tecnico');
      expect(s.user.isEngineer, isFalse);
    });

    test('la sesión se puede guardar y volver a leer', () {
      const user = AppUser(id: 9, name: 'Pedro', phone: '', role: 'tecnico', permissions: ['a']);
      final copy = Session.fromJson(const Session(token: '1|abc', user: user).toJson());
      expect(copy.token, '1|abc');
      expect(copy.user.id, 9);
      expect(copy.user.permissions, ['a']);
    });
  });

  test('los avisos llevan un id de texto', () {
    final n = AppNotification.fromJson({
      'id': '9d1f7a52-aaaa-bbbb-cccc-000000000001',
      'type': 'route_changed',
      'title': 'Te asignaron una visita',
      'body': 'OT-0014',
      'created_at': '2026-12-23T14:00:00Z',
      'read': false,
      'visit_id': 7,
    });
    expect(n.id, '9d1f7a52-aaaa-bbbb-cccc-000000000001');
  });

  group('lo que se manda al cerrar', () {
    test('«Terminé» lleva quién recibió, la firma y el material usado', () {
      const e = FinishedEvent(
        receivedBy: 'Laura',
        receivedRole: 'Gerente',
        signatureUuid: 'abc',
        materials: [MaterialUsed(id: 20, text: 'Cámara IP', planned: 8, used: 7, productId: 301)],
      );
      expect(e.toPayload(), {
        'received_by_name': 'Laura',
        'received_by_role': 'Gerente',
        'signature_uuid': 'abc',
        'materials_used': [
          {'id': 20, 'text': 'Cámara IP', 'product_id': 301, 'quantity': 7},
        ],
      });
      final back = EventData.parse(EventTypes.finished, e.toPayload()) as FinishedEvent;
      expect(back.receivedBy, 'Laura');
      expect(back.materials.single.used, 7);
      expect(back.materials.single.productId, 301);
    });

    test('«Sigo otro día» lleva el producto de cada renglón', () {
      const m = MaterialUsed(id: 20, text: 'Cámara IP', planned: 8, used: 3, productId: 301);
      expect(m.toJson(), {'id': 20, 'text': 'Cámara IP', 'product_id': 301, 'planned': 8, 'used': 3});
    });

    test('«Me retiro» del acompañante es `left_site` y no lleva datos', () {
      const e = LeftSiteEvent();
      expect(e.type, 'left_site');
      expect(e.toPayload(), isEmpty);
      expect(EventData.parse('left_site', const {}), isA<LeftSiteEvent>());
    });

    test('tipos de archivo nuevos: así quedó y firma', () {
      expect(MediaKind.finalPhoto.code, 'final');
      expect(MediaKind.signature.code, 'signature');
    });

    test('a quién se avisa no lleva nombres de personas', () {
      for (final r in BlockReason.values) {
        expect(r.notifies, isNot(matches(RegExp('Axel|jefe|ingeniero'))), reason: r.name);
      }
    });
  });
}
