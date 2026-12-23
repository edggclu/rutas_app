import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:telyser_app/data/api/api_client.dart';
import 'package:telyser_app/data/api/api_repositories.dart';
import 'package:telyser_app/domain/api_errors.dart';
import 'package:telyser_app/domain/models/app_config.dart';
import 'package:telyser_app/domain/models/outgoing.dart';
import 'package:telyser_app/domain/session_errors.dart';

/// Responde siempre lo mismo y recuerda lo que se pidió.
class _Server {
  _Server(this.status, [this.body = const {}]);
  int status;
  Object body;
  final requests = <http.Request>[];

  http.Client get client => MockClient((r) async {
        requests.add(r);
        return http.Response(status == 204 ? '' : jsonEncode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});
      });
}

ApiClient _api(http.Client client, {String? token = 'T', void Function(String?)? onUnauthorized}) => ApiClient(
      AppConfig.parse('https://crm.example.test'),
      token: () => token,
      onUnauthorized: onUnauthorized ?? (_) {},
      client: client,
    );

void main() {
  group('lo que viaja en cada petición', () {
    test('lleva el token y pide JSON', () async {
      final s = _Server(200, {'ok': true});
      await _api(s.client).get('my-day', query: {'date': '2026-12-23'});
      final r = s.requests.single;
      expect(r.url.toString(), 'https://crm.example.test/api/v1/my-day?date=2026-12-23');
      expect(r.headers['authorization'], 'Bearer T');
      expect(r.headers['accept'], 'application/json');
    });

    test('una respuesta sin contenido (204) se entiende', () async {
      expect(await _api(_Server(204).client).post('password', {'a': 1}), isEmpty);
    });
  });

  group('errores', () {
    Future<Object> error(Future<Object?> f) async {
      try {
        await f;
      } catch (e) {
        return e;
      }
      return 'sin error';
    }

    test('401 cierra la sesión del token que se usó', () async {
      String? closed;
      final e = await error(_api(_Server(401).client, onUnauthorized: (t) => closed = t).get('my-day'));
      expect(e, isA<SessionExpiredException>());
      expect(closed, 'T');
    });

    test('422 trae el código y el mensaje del servidor', () async {
      final e = await error(_api(_Server(422, {'message': 'Muy corta', 'code': 'weak_password'}).client).post('password', {}));
      expect(e, isA<ApiException>());
      expect((e as ApiException).status, 422);
      expect(e.code, 'weak_password');
      expect(e.message, 'Muy corta');
      expect(e.isTemporary, isFalse);
    });

    test('429 y 5xx son pasajeros', () async {
      for (final status in [429, 500, 503]) {
        final e = await error(_api(_Server(status).client).get('my-day'));
        expect((e as ApiException).isTemporary, isTrue, reason: '$status');
      }
    });

    test('sin señal o sin respuesta se distingue de un error del servidor', () async {
      final down = MockClient((_) async => throw const SocketException('sin red'));
      expect(await error(_api(down).get('my-day')), isA<NoConnectionException>());
      final broken = MockClient((_) async => throw http.ClientException('cortada'));
      expect(await error(_api(broken).get('my-day')), isA<NoConnectionException>());
    });

    test('una página que no es JSON (portal del Wi-Fi) no se toma como respuesta', () async {
      final portal = MockClient((_) async => http.Response('<html>Acepta las condiciones</html>', 200));
      expect(await error(_api(portal).get('my-day')), isA<NoConnectionException>());
    });
  });

  group('entrar', () {
    test('manda correo, contraseña y teléfono; regresa la sesión', () async {
      final s = _Server(201, {
        'token': '1|abc',
        'user': {'id': 9, 'name': 'Pedro', 'email': 'p@example.test', 'role': {'name': 'tecnico', 'label': 'Técnico'}, 'permissions': <String>[]},
      });
      final session = await ApiAuthRepository(_api(s.client, token: null), deviceName: 'Android').login(' p@example.test ', 'secreta');
      expect(session.token, '1|abc');
      expect(jsonDecode(s.requests.single.body), {'email': 'p@example.test', 'password': 'secreta', 'device_name': 'Android'});
      expect(s.requests.single.headers.containsKey('authorization'), isFalse);
    });

    test('datos incorrectos: muestra el mensaje del servidor', () async {
      final s = _Server(422, {
        'message': 'Estas credenciales no coinciden.',
        'errors': {'email': ['Estas credenciales no coinciden.']},
      });
      await expectLater(
        ApiAuthRepository(_api(s.client, token: null), deviceName: 'x').login('a@b.c', 'x'),
        throwsA(isA<InvalidLoginException>().having((e) => e.message, 'message', 'Estas credenciales no coinciden.')),
      );
    });

    test('si la cuenta pide un código, lo dice; con código se manda', () async {
      final s = _Server(422, {
        'message': 'Escribe el código de tu aplicación.',
        'errors': {'code': ['Escribe el código de tu aplicación.']},
      });
      final auth = ApiAuthRepository(_api(s.client, token: null), deviceName: 'x');
      await expectLater(auth.login('a@b.c', 'x'), throwsA(isA<LoginCodeRequiredException>()));
      await expectLater(auth.login('a@b.c', 'x', code: '123456'), throwsA(isA<LoginCodeRequiredException>()));
      expect((jsonDecode(s.requests.last.body) as Map)['code'], '123456');
    });

    test('salir sin señal también sale', () async {
      final down = MockClient((_) async => throw const SocketException('sin red'));
      await ApiAuthRepository(_api(down), deviceName: 'x').logout();
    });

    test('cambiar la contraseña distingue la actual equivocada y la débil', () async {
      ApiAuthRepository auth(String code) =>
          ApiAuthRepository(_api(_Server(422, {'message': 'Usa números y letras.', 'code': code}).client), deviceName: 'x');
      await expectLater(auth('wrong_password').changePassword('a', 'b'), throwsA(isA<WrongPasswordException>()));
      await expectLater(auth('weak_password').changePassword('a', 'b'),
          throwsA(isA<WeakPasswordException>().having((e) => e.message, 'message', 'Usa números y letras.')));
    });
  });

  group('lo demás', () {
    test('los productos llegan sin precio', () async {
      final s = _Server(200, {
        'products': [
          {'id': 301, 'name': 'Cámara IP', 'unit': 'piece', 'is_equipment': true},
        ],
      });
      final found = await ApiProductRepository(_api(s.client)).search('cam');
      expect(found.single.name, 'Cámara IP');
      expect(s.requests.single.url.queryParameters['q'], 'cam');
    });

    test('las acciones se mandan en lote y la respuesta dice qué pasó con cada una', () async {
      final s = _Server(200, {
        'accepted': ['a'],
        'duplicates': ['b'],
        'rejected': [
          {'uuid': 'c', 'code': 'not_your_visit', 'message': 'Esta visita ya no es tuya.'},
        ],
      });
      final reply = await ApiSyncRepository(_api(s.client)).sendEvents([
        OutgoingEvent(uuid: 'a', type: 'arrived', visitId: 7, occurredAt: DateTime.utc(2026, 12, 23, 14, 5, 3), payload: const {'mode': 'manual'}),
      ]);
      expect(jsonDecode(s.requests.single.body), {
        'events': [
          {'uuid': 'a', 'type': 'arrived', 'visit_id': 7, 'occurred_at': '2026-12-23T14:05:03.000Z', 'payload': {'mode': 'manual'}},
        ],
      });
      expect(reply.received, {'a', 'b'});
      expect(reply.rejected.single.message, 'Esta visita ya no es tuya.');
    });

    test('un archivo se manda con su id, su tipo y la acción a la que pertenece', () async {
      final dir = await Directory.systemTemp.createTemp('telyser');
      addTearDown(() => dir.delete(recursive: true));
      final file = await File('${dir.path}/foto.jpg').writeAsBytes([1, 2, 3]);
      http.BaseRequest? seen;
      String body = '';
      final client = MockClient.streaming((r, stream) async {
        seen = r;
        body = latin1.decode(await stream.toBytes());
        return http.StreamedResponse(Stream.value(utf8.encode('{"data":{"id":1}}')), 201);
      });
      await ApiSyncRepository(_api(client)).uploadMedia(OutgoingMedia(
        uuid: 'm1',
        visitId: 7,
        kind: 'damage',
        path: file.path,
        takenAt: DateTime.utc(2026, 12, 23, 15),
        eventUuid: 'e1',
      ));
      expect(seen!.url.path, '/api/v1/visits/7/media');
      expect(seen!.headers['authorization'], 'Bearer T');
      for (final part in ['name="uuid"\r\n\r\nm1', 'name="kind"\r\n\r\ndamage', 'name="event_uuid"\r\n\r\ne1', 'name="taken_at"\r\n\r\n2026-12-23T15:00:00.000Z', 'filename="foto.jpg"']) {
        expect(body, contains(part));
      }
    });
  });
}
