import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telyser_app/data/local/app_database.dart';
import 'package:telyser_app/data/network_info.dart';
import 'package:telyser_app/data/repositories.dart';
import 'package:telyser_app/domain/api_errors.dart';
import 'package:telyser_app/domain/events/event_types.dart';
import 'package:telyser_app/domain/models/app_config.dart';
import 'package:telyser_app/domain/models/app_settings.dart';
import 'package:telyser_app/domain/models/enums.dart';
import 'package:telyser_app/domain/models/models.dart';
import 'package:telyser_app/domain/models/outgoing.dart';
import 'package:telyser_app/providers/actions_provider.dart';
import 'package:telyser_app/providers/infra_providers.dart';
import 'package:telyser_app/providers/route_providers.dart';
import 'package:telyser_app/providers/session_provider.dart';
import 'package:telyser_app/providers/settings_provider.dart';
import 'package:telyser_app/providers/storage_providers.dart';
import 'package:telyser_app/providers/sync_providers.dart';

import 'api_contract_test.dart' show serverVisit;

class _Net implements NetworkInfo {
  final changesController = StreamController<void>.broadcast();
  @override
  Stream<void> get changes => changesController.stream;
  @override
  Future<bool> onWifi() async => true;
}

/// El servidor: guarda lo que recibe y Mi día ya lo trae aplicado.
class _Server implements SyncRepository, VisitRepository {
  bool online = true;
  String? rejectWith;
  int days = 0;
  final received = <String>[];

  @override
  Future<EventsReply> sendEvents(List<OutgoingEvent> events) async {
    if (!online) throw const NoConnectionException();
    if (rejectWith != null) {
      return EventsReply(received: const {}, rejected: [for (final e in events) (uuid: e.uuid, code: 'x', message: rejectWith!)]);
    }
    received.addAll([for (final e in events) e.type]);
    return EventsReply(received: {for (final e in events) e.uuid}, rejected: const []);
  }

  @override
  Future<void> uploadMedia(OutgoingMedia media) async {}

  @override
  Future<Map<String, dynamic>> fetchMyDay(DateTime date) async {
    if (!online) throw const NoConnectionException();
    days++;
    return {
      'date': date.toIso8601String().substring(0, 10),
      'visits': [
        {...serverVisit(), 'status': received.contains('departure_confirmed') ? 'en_route' : 'pending'},
      ],
    };
  }
}

void main() {
  late _Server server;
  late _Net net;
  late ProviderContainer c;

  setUp(() {
    server = _Server();
    net = _Net();
    c = ProviderContainer(overrides: [
      appConfigProvider.overrideWithValue(AppConfig.parse('https://crm.example.test')),
      initialSessionProvider.overrideWithValue(
          const Session(token: 'T', user: AppUser(id: 7, name: 'Pedro', phone: '', role: 'tecnico', permissions: []))),
      databaseFactoryProvider.overrideWithValue((_) => AppDatabase.forTesting(NativeDatabase.memory())),
      syncRepositoryProvider.overrideWithValue(server),
      visitRepositoryProvider.overrideWithValue(server),
      networkInfoProvider.overrideWithValue(net),
    ]);
    addTearDown(c.dispose);
    c.listen(syncProvider, (previous, next) {});
    c.listen(myDayProvider, (previous, next) {});
    c.listen(syncSummaryProvider, (previous, next) {});
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));
  Future<void> act(String type, {int grace = 0}) =>
      c.read(outboxRepositoryProvider).enqueue(type: type, graceSeconds: grace, visitId: 7);
  VisitStatus? status() => c.read(visitByIdProvider(7))?.status;

  test('una acción se manda sola y Mi día se vuelve a pedir', () async {
    await settle();
    final before = server.days;
    await act(EventTypes.departureConfirmed);
    await settle();
    expect(server.received, ['departure_confirmed']);
    expect(server.days, greaterThan(before));
    expect(status(), VisitStatus.enRoute);
    expect(c.read(syncSummaryProvider).isEmpty, isTrue);
  });

  test('si los ajustes todavía no bajan, salir y llegar no se quedan esperando', () async {
    final never = Completer<AppSettings>();
    final waiting = ProviderContainer(overrides: [
      initialSessionProvider.overrideWithValue(
          const Session(token: 'T', user: AppUser(id: 7, name: 'Pedro', phone: '', role: 'tecnico', permissions: []))),
      databaseFactoryProvider.overrideWithValue((_) => AppDatabase.forTesting(NativeDatabase.memory())),
      settingsProvider.overrideWith((ref) => never.future),
    ]);
    addTearDown(waiting.dispose);
    addTearDown(() => never.completeError(StateError('fin')));
    waiting.listen(settingsProvider, (previous, next) {}, onError: (_, __) {});
    final visit = Visit.fromJson(serverVisit());
    await waiting.read(visitActionsProvider).departure.goTo(visit).timeout(const Duration(seconds: 1));
    final row = (await waiting.read(outboxRepositoryProvider).watchAll().first).single;
    expect(row.graceUntilUtc!.difference(row.occurredAtUtc).inSeconds, 10);
  });

  test('sin señal se ve en la pantalla y queda por enviar; al volver, se manda', () async {
    await settle();
    server.online = false;
    await act(EventTypes.departureConfirmed);
    await settle();
    expect(status(), VisitStatus.enRoute);
    expect(c.read(syncProvider), SyncStatus.offline);
    expect(c.read(syncSummaryProvider).actions, hasLength(1));
    expect(c.read(syncSummaryProvider).actions.single.label, 'Saliste a la visita');

    server.online = true;
    net.changesController.add(null);
    await settle();
    expect(server.received, ['departure_confirmed']);
    expect(c.read(syncSummaryProvider).isEmpty, isTrue);
  });

  test('una rechazada deja de contar en la pantalla y dice por qué', () async {
    await settle();
    server.rejectWith = 'Esta visita ya no es tuya.';
    await act(EventTypes.departureConfirmed);
    await settle();
    expect(status(), VisitStatus.pending); // el servidor no la registró
    final s = c.read(syncSummaryProvider);
    expect(s.rejected.single.message, 'Esta visita ya no es tuya.');
    await c.read(syncProvider.notifier).markRejectedSeen();
    await settle();
    expect(c.read(syncSummaryProvider).rejected, isEmpty);
  });

  test('en la demostración no se manda nada', () async {
    final demo = ProviderContainer(overrides: [
      appConfigProvider.overrideWithValue(AppConfig.parse('')),
      initialSessionProvider.overrideWithValue(c.read(sessionProvider)),
    ]);
    addTearDown(demo.dispose);
    expect(demo.read(syncProvider), SyncStatus.off);
  });
}
