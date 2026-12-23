// La prueba de aceptación del piloto, contra un sistema de verdad: un día de tres visitas hecho en
// modo avión, enviado al volver la señal y enviado dos veces. Usa las mismas piezas que la app
// (acciones, base local, cola y envío); solo la red, el GPS y las carpetas son de la prueba.
//
// No corre en la suite normal. Hace falta un sistema con datos FICTICIOS y un técnico con tres
// visitas por hacer hoy: la primera con firma y foto final, la segunda con nombre, la tercera sin hora.
//
//   flutter test test/live_server_test.dart --dart-define=LIVE_API_URL=http://localhost:8000 \
//     --dart-define=LIVE_EMAIL=… --dart-define=LIVE_PASSWORD=…
import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:telyser_app/application/sync_service.dart';
import 'package:telyser_app/data/api/api_client.dart';
import 'package:telyser_app/data/local/app_database.dart';
import 'package:telyser_app/data/local/media/media_repository.dart';
import 'package:telyser_app/data/location_service.dart';
import 'package:telyser_app/data/network_info.dart';
import 'package:telyser_app/data/session_store.dart';
import 'package:telyser_app/domain/models/app_config.dart';
import 'package:telyser_app/domain/models/closing_models.dart';
import 'package:telyser_app/domain/models/event_models.dart';
import 'package:telyser_app/domain/models/extra_models.dart';
import 'package:telyser_app/domain/models/media_item.dart';
import 'package:telyser_app/domain/models/enums.dart';
import 'package:telyser_app/domain/models/models.dart';
import 'package:telyser_app/providers/actions_provider.dart';
import 'package:telyser_app/providers/infra_providers.dart';
import 'package:telyser_app/providers/notifications_providers.dart';
import 'package:telyser_app/providers/route_providers.dart';
import 'package:telyser_app/providers/session_provider.dart';
import 'package:telyser_app/providers/settings_provider.dart';
import 'package:telyser_app/providers/storage_providers.dart';
import 'package:telyser_app/providers/sync_providers.dart';

const _url = String.fromEnvironment('LIVE_API_URL');
const _email = String.fromEnvironment('LIVE_EMAIL');
const _password = String.fromEnvironment('LIVE_PASSWORD');

/// La red del teléfono: con modo avión, y con respuestas que se pierden después de que el servidor
/// ya guardó (lo que obliga a la app a mandar todo otra vez).
class _Phone extends http.BaseClient {
  final _client = http.Client();
  var airplane = false;
  var loseReplies = false;
  final sent = <String>[]; // lo que llegó al servidor

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (airplane) throw const SocketException('Modo avión');
    final response = await _client.send(request);
    sent.add('${request.method} ${request.url.pathSegments.last} ${response.statusCode}');
    if (!loseReplies || request.method != 'POST') return response;
    await response.stream.drain<void>();
    throw const SocketException('Se cortó la señal');
  }
}

class _Gps implements LocationService {
  GeoPoint? here;
  @override
  Future<GeoPoint?> currentPosition() async => here;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Wifi implements NetworkInfo {
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  Future<bool> onWifi() async => true;
}

void main() {
  test('un día de tres visitas sin señal llega completo y una sola vez', () async {
    final folder = await Directory.systemTemp.createTemp('telyser_live');
    final phone = _Phone();
    final gps = _Gps();
    final config = AppConfig.parse(_url);
    final container = ProviderContainer(overrides: [
      appConfigProvider.overrideWithValue(config),
      sessionStoreProvider.overrideWithValue(SessionStore(MemoryVault())),
      databaseFactoryProvider.overrideWithValue((_) => AppDatabase.forTesting(NativeDatabase.memory())),
      mediaRepositoryProvider.overrideWith((ref) => MediaRepository(ref.watch(databaseProvider), baseDir: () async => folder)),
      locationServiceProvider.overrideWithValue(gps),
      networkInfoProvider.overrideWithValue(_Wifi()),
      apiClientProvider.overrideWith((ref) => ApiClient(
            config,
            token: () => ref.read(sessionProvider)?.token,
            onUnauthorized: (token) => ref.read(sessionProvider.notifier).expireToken(token),
            client: phone,
          )),
    ]);
    addTearDown(() async {
      container.dispose();
      await folder.delete(recursive: true);
    });
    Future<String> photo(String name) async => (await File('assets/mock/foto_prueba_1.png').copy('${folder.path}/$name.png')).path;
    Visit visit(int id) => container.read(myDayProvider).requireValue.visits.firstWhere((v) => v.id == id);
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 200));

    // 1. Con señal: entra y baja su día.
    await container.read(sessionProvider.notifier).login(_email, _password);
    container.listen(visitEventsProvider, (_, __) {});
    final day = await container.read(myDayBaseProvider.future);
    await container.read(settingsProvider.future);
    await container.read(notificationsProvider.future);
    final todo = [for (final v in day.visits) if (v.responsible && v.status == VisitStatus.pending) v];
    expect(todo.length, greaterThanOrEqualTo(3), reason: 'El técnico necesita tres visitas por hacer hoy');
    final [first, second, third, ...] = todo;
    expect(third.scheduledAt, isNull);

    // 2. En modo avión hace las tres.
    phone.airplane = true;
    final actions = container.read(visitActionsProvider);
    final media = container.read(mediaRepositoryProvider);
    gps.here = GeoPoint(first.place.lat ?? 20.65, first.place.lng ?? -105.22);

    await actions.departure.confirmDeparture(visits: todo, missing: {});
    await actions.arrival.arrive(visitId: first.id);
    final material = first.checklist.materials.firstOrNull;
    await actions.extras.addExtra(
      visit: first,
      draft: ExtraDraft(
        name: 'Soporte de prueba',
        quantity: 2,
        source: ExtraSource.boughtOnRoute,
        reason: ExtraReason.clientAsked,
        requestedByAuthorized: true,
      ),
    );
    await media.addPhoto(visitId: first.id, sourcePath: await photo('final'), kind: MediaKind.finalPhoto);
    await actions.closing.finish(
      visitId: first.id,
      receivedBy: 'Laura Ficticia',
      receivedRole: 'Gerente',
      signaturePng: await File('assets/mock/croquis_hotel.png').readAsBytes(),
      materials: [
        if (material != null)
          MaterialUsed(id: material.id, text: material.text, planned: material.quantity ?? 1, used: material.quantity ?? 1, productId: material.productId),
      ],
    );

    await actions.departure.goTo(second);
    await actions.arrival.arrive(visitId: second.id);
    final request = await media.addPhoto(visitId: second.id, sourcePath: await photo('pedido'), kind: MediaKind.request);
    await actions.extras.addRequest(visitId: second.id, description: 'Otra cámara en la cochera', requestedBy: 'El vigilante', photoIds: [request]);
    await actions.closing.finish(visitId: second.id, receivedBy: 'Pedro Ficticio');

    await actions.departure.goTo(third);
    await actions.arrival.arrive(visitId: third.id);
    await actions.noAnswer.reportNoAnswer(visitId: third.id);
    await actions.noAnswer.registerClientContact(visitId: third.id, channel: ContactChannel.call);
    await actions.noAnswer.registerOfficeCall(visitId: third.id);
    await actions.noAnswer.confirmNoAnswer(visitId: third.id);
    await settle();

    final before = {for (final v in [first, second, third]) v.id: visit(v.id)};
    expect(before.values.map((v) => v.status), everyElement(VisitStatus.done));

    // 3. Sin señal no se pierde nada. Se espera a que ya no se pueda deshacer.
    await Future<void>.delayed(const Duration(seconds: 11));
    final sync = container.read(syncServiceProvider);
    expect((await sync.run()).stop, SyncStop.offline);

    // 4. Vuelve la señal, pero se corta antes de recibir la respuesta: el servidor ya guardó.
    phone
      ..airplane = false
      ..loseReplies = true;
    expect((await sync.run()).stop, SyncStop.offline);
    expect(phone.sent.last, 'POST events 200');

    // 5. Se manda todo otra vez. Cada archivo también se corta una vez.
    phone.loseReplies = false;
    expect((await sync.run()).stop, SyncStop.done);
    expect(phone.sent.where((r) => r.startsWith('POST events')), hasLength(2));
    expect(phone.sent.where((r) => r == 'POST media 201'), hasLength(3));
    expect(container.read(syncSummaryProvider).rejected, isEmpty);

    // 6. El servidor cuenta lo mismo que el teléfono.
    container.invalidate(myDayBaseProvider);
    final after = await container.read(myDayBaseProvider.future);
    for (final local in before.values) {
      final server = after.visits.firstWhere((v) => v.id == local.id);
      expect(server.status, VisitStatus.done);
      expect(server.result, local.result);
      expect(server.arrivedAt!.difference(local.arrivedAt!).inSeconds.abs(), lessThanOrEqualTo(1));
    }
  },
      skip: _url.isEmpty ? 'Solo corre con --dart-define=LIVE_API_URL' : false,
      timeout: const Timeout(Duration(minutes: 2)));
}
