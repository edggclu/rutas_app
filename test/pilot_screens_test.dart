import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:telyser_app/app.dart';
import 'package:telyser_app/application/visit_actions.dart';
import 'package:telyser_app/core/widgets/signature_pad.dart';
import 'package:telyser_app/core/widgets/slide_to_confirm.dart';
import 'package:telyser_app/data/local/app_database.dart';
import 'package:telyser_app/data/local/media/media_repository.dart';
import 'package:telyser_app/data/local/outbox_repository.dart';
import 'package:telyser_app/data/location_service.dart';
import 'package:telyser_app/data/repositories.dart';
import 'package:telyser_app/data/session_store.dart';
import 'package:telyser_app/domain/api_errors.dart';
import 'package:telyser_app/domain/events/event_data.dart';
import 'package:telyser_app/domain/models/app_config.dart';
import 'package:telyser_app/domain/models/app_settings.dart';
import 'package:telyser_app/domain/models/extra_models.dart';
import 'package:telyser_app/domain/models/location_access.dart';
import 'package:telyser_app/domain/models/media_item.dart';
import 'package:telyser_app/domain/models/models.dart';
import 'package:telyser_app/domain/models/payload.dart';
import 'package:telyser_app/domain/models/sync_models.dart';
import 'package:telyser_app/domain/rules/visit_state.dart';
import 'package:telyser_app/domain/session_errors.dart';
import 'package:telyser_app/features/closing/finish_screen.dart';
import 'package:telyser_app/features/no_answer/no_answer_screen.dart';
import 'package:telyser_app/providers/actions_provider.dart';
import 'package:telyser_app/providers/infra_providers.dart';
import 'package:telyser_app/providers/location_providers.dart';
import 'package:telyser_app/providers/notifications_providers.dart';
import 'package:telyser_app/providers/route_providers.dart';
import 'package:telyser_app/providers/session_provider.dart';
import 'package:telyser_app/providers/settings_provider.dart';
import 'package:telyser_app/providers/sync_providers.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import 'api_contract_test.dart' show serverVisit;

const _session = Session(token: 'T', user: AppUser(id: 7, name: 'Pedro', phone: '', role: 'tecnico', permissions: ['engineer', 'dispatch']));

AppSettings _settings({String officePhone = ''}) => AppSettings(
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
      officePhone: officePhone,
      passwordMinLength: 8,
    );

/// El envío, quieto en un estado, que anota lo que le piden.
class _Sync extends SyncController {
  _Sync(this.status);
  final SyncStatus status;
  final calls = <String>[];
  @override
  SyncStatus build() => status;
  @override
  void wake() => calls.add('wake');
  @override
  void refreshDay() => calls.add('refresh');
  @override
  Future<void> sendVideosNow() async => calls.add('videos');
  @override
  Future<void> markRejectedSeen() async => calls.add('seen');
}

class _Auth implements AuthRepository {
  Object? error;
  String? lastCode;
  @override
  Future<Session> login(String username, String password, {String? code}) async {
    lastCode = code;
    final e = error;
    if (e != null) throw e;
    return _session;
  }

  @override
  Future<void> logout() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Guarda la firma en memoria (en una prueba de pantalla no se puede escribir en el disco).
class _Media implements MediaRepository {
  final signatures = <List<int>>[];
  @override
  Future<String> addSignature({required int visitId, required List<int> png}) async {
    signatures.add(png);
    return 'FIRMA-1';
  }

  @override
  Future<void> linkToEvent(Iterable<String> ids, String eventUuid) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Location implements LocationService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await initializeDateFormatting('es_MX');
  });

  late _Sync sync;
  late _Auth auth;
  late _Media media;
  late AppDatabase db;

  setUp(() {
    sync = _Sync(SyncStatus.idle);
    auth = _Auth();
    media = _Media();
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });
  tearDown(() => db.close());

  Widget app({
    Widget? home,
    String url = 'https://crm.example.test',
    Session? session = _session,
    List<Map<String, dynamic>>? visits,
    List<VisitEvent> events = const [],
    List<MediaItem> files = const [],
    SyncSummary summary = SyncSummary.empty,
    AppSettings? settings,
    bool savedCopy = false,
  }) =>
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(AppConfig.parse(url)),
          initialSessionProvider.overrideWithValue(session),
          sessionStoreProvider.overrideWithValue(SessionStore(MemoryVault())),
          authRepositoryProvider.overrideWithValue(auth),
          syncProvider.overrideWith(() => sync),
          syncSummaryProvider.overrideWithValue(summary),
          settingsProvider.overrideWith((ref) async => settings ?? _settings()),
          notificationsProvider.overrideWith((ref) async => []),
          locationAccessProvider.overrideWith((ref) async => LocationAccess.granted),
          myDayBaseProvider.overrideWith((ref) async =>
              DayRoute.fromJson({'date': '2026-12-23', 'visits': visits ?? [serverVisit()]}, savedCopy: savedCopy)),
          visitEventsProvider.overrideWith((ref) => Stream.value(events)),
          mediaForVisitProvider.overrideWith((ref, id) => Stream.value(files)),
          visitActionsProvider.overrideWithValue(VisitActions(OutboxRepository(db), () async => 0, _Location(), media: media)),
        ],
        child: home == null ? const TelyserApp() : MaterialApp(home: home),
      );

  Future<void> open(WidgetTester tester, Widget widget) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(widget);
    await tester.pumpAndSettle();
  }

  Future<FinishedEvent> closed() async {
    final row = (await db.select(db.outboxEvents).get()).single;
    return EventData.parse(row.type, decodePayload(row.payloadJson)) as FinishedEvent;
  }

  SyncEntry entry(String label, {String? message}) => SyncEntry(label: label, at: DateTime.utc(2026, 12, 23, 15), message: message);

  group('las pestañas', () {
    testWidgets('con servidor solo están las del piloto', (tester) async {
      await open(tester, app());
      expect(find.text('Mi día'), findsOneWidget);
      expect(find.text('Avisos'), findsOneWidget);
      for (final hidden in ['Mis trabajos', 'Rutas', 'Por validar']) {
        expect(find.text(hidden), findsNothing);
      }
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      expect(find.text('Cambiar contraseña'), findsOneWidget);
      expect(find.text('Reiniciar datos de demo'), findsNothing);
      expect(find.text('Simular sesión expirada'), findsNothing);
    });

    testWidgets('al volver a la app se manda lo pendiente y se actualiza el día', (tester) async {
      await open(tester, app());
      sync.calls.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(sync.calls, ['wake', 'refresh']);
    });

    testWidgets('jalar Mi día hacia abajo también', (tester) async {
      await open(tester, app(visits: []));
      sync.calls.clear();
      await tester.fling(find.text('Hoy no tienes visitas'), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(sync.calls, ['wake', 'refresh']);
    });
  });

  group('lo que falta por enviar', () {
    testWidgets('sin nada pendiente no estorba', (tester) async {
      await open(tester, app());
      expect(find.textContaining('Por enviar'), findsNothing);
      expect(find.text('Ver'), findsNothing);
    });

    testWidgets('sin señal dice qué falta y que se manda solo', (tester) async {
      sync = _Sync(SyncStatus.offline);
      await open(tester, app(summary: SyncSummary(actions: [entry('Llegaste'), entry('Terminaste el trabajo')], photos: [entry('Foto')])));
      expect(find.text('Sin señal · Por enviar: 2 acciones y 1 foto'), findsOneWidget);
      await tester.tap(find.text('Ver'));
      await tester.pumpAndSettle();
      expect(find.text('Llegaste'), findsOneWidget);
      expect(find.text('Terminaste el trabajo'), findsOneWidget);
    });

    testWidgets('los videos se pueden mandar con los datos del teléfono', (tester) async {
      await open(tester, app(summary: SyncSummary(videos: [entry('Video del cableado')])));
      expect(find.text('1 video espera Wi-Fi'), findsOneWidget);
      await tester.tap(find.text('Ver'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enviar con mis datos'));
      await tester.pumpAndSettle();
      expect(sync.calls, contains('videos'));
    });

    testWidgets('lo que el sistema no aceptó va primero, con el motivo', (tester) async {
      await open(tester, app(summary: SyncSummary(rejected: [entry('Llegaste', message: 'Esta visita ya no es tuya.')])));
      expect(find.text('1 registro no se aceptó'), findsOneWidget);
      await tester.tap(find.text('Ver'));
      await tester.pumpAndSettle();
      expect(find.text('Esta visita ya no es tuya.'), findsOneWidget);
      await tester.tap(find.text('Ya lo vi'));
      await tester.pumpAndSettle();
      expect(sync.calls, contains('seen'));
    });

    testWidgets('si no se pudo actualizar, avisa que ve lo último guardado', (tester) async {
      await open(tester, app(savedCopy: true));
      expect(find.text('Sin conexión. Ves lo último que se guardó.'), findsOneWidget);
    });

    testWidgets('cerrar sesión con pendientes avisa que se quedan en el teléfono', (tester) async {
      await open(tester, app(summary: SyncSummary(actions: [entry('Llegaste')])));
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cerrar sesión'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Falta enviar 1 acción'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.text('Hola, Pedro'), findsOneWidget);
    });
  });

  group('entrar', () {
    Future<void> login(WidgetTester tester, {String? code}) async {
      await tester.enterText(find.byType(TextField).at(0), 'pedro@example.test');
      await tester.enterText(find.byType(TextField).at(1), 'clave');
      if (code != null) await tester.enterText(find.byType(TextField).at(2), code);
      await tester.pump();
      await tester.tap(find.text('Iniciar sesión'));
      await tester.pumpAndSettle();
    }

    testWidgets('pide el correo y dice lo que contestó el sistema', (tester) async {
      auth.error = const InvalidLoginException('Tu cuenta está desactivada.');
      await open(tester, app(session: null));
      expect(find.text('Correo'), findsOneWidget);
      await login(tester);
      expect(find.text('Tu cuenta está desactivada.'), findsOneWidget);
    });

    testWidgets('sin señal no dice que la contraseña está mal', (tester) async {
      auth.error = const NoConnectionException();
      await open(tester, app(session: null));
      await login(tester);
      expect(find.text('Sin señal. Revisa tu conexión e intenta de nuevo.'), findsOneWidget);
      expect(find.textContaining('incorrect'), findsNothing);
    });

    testWidgets('con verificación en dos pasos pide el código', (tester) async {
      auth.error = const LoginCodeRequiredException('Escribe el código de tu aplicación de verificación.');
      await open(tester, app(session: null));
      expect(find.text('Código de verificación'), findsNothing);
      await login(tester);
      expect(find.text('Código de verificación'), findsOneWidget);
      auth.error = null;
      await login(tester, code: '123456');
      expect(auth.lastCode, '123456');
      expect(find.text('Hola, Pedro'), findsOneWidget);
    });
  });

  group('acompañante', () {
    testWidgets('ve la visita, sube fotos y solo puede retirarse', (tester) async {
      await open(tester, app(visits: [serverVisit(responsible: false)]));
      expect(find.text('Acompañante'), findsOneWidget);
      expect(find.text('Preparar Salida'), findsNothing);
      await tester.tap(find.text('Torre 2'));
      await tester.pumpAndSettle();
      expect(find.text('Tomar foto'), findsOneWidget);
      expect(find.text('Desliza: Llegué'), findsNothing);
      expect(find.text('+ Extra'), findsNothing);
      await tester.drag(find.byType(SlideToConfirm), const Offset(400, 0));
      await tester.pumpAndSettle();
      expect((await db.select(db.outboxEvents).get()).single.type, 'left_site');
    });
  });

  group('durante el día', () {
    testWidgets('una visita sin hora lo dice', (tester) async {
      await open(tester, app(visits: [serverVisit(scheduledAt: null)]));
      expect(find.textContaining('Durante el día'), findsOneWidget);
    });
  });

  group('terminar', () {
    Visit visit({String conformity = 'name', bool photo = false, List<Map<String, dynamic>>? items}) =>
        Visit.fromJson(serverVisit(conformity: conformity, requiresFinalPhoto: photo, items: items ?? const []));
    Finder button() => find.widgetWithText(FilledButton, 'Confirmar cierre');
    bool enabled(WidgetTester tester) => tester.widget<FilledButton>(button()).onPressed != null;

    testWidgets('con nombre: quién recibe, su cargo y el material usado', (tester) async {
      await open(
          tester,
          app(home: FinishScreen(visit: visit(items: [
            {'id': 20, 'kind': 'material', 'text': 'Cámara IP', 'quantity': 8, 'product_id': 301},
          ]))));
      expect(find.text('Falta el nombre de quien recibe.'), findsOneWidget);
      expect(enabled(tester), isFalse);
      await tester.tap(find.byIcon(Icons.remove_circle_outline));
      await tester.enterText(find.widgetWithText(TextField, 'Nombre de quien recibe'), 'Laura Pérez');
      await tester.enterText(find.widgetWithText(TextField, 'Cargo (opcional)'), 'Gerente');
      await tester.pumpAndSettle();
      expect(enabled(tester), isTrue);
      await tester.tap(button());
      await tester.pumpAndSettle();
      final e = await closed();
      expect((e.receivedBy, e.receivedRole, e.signatureUuid), ('Laura Pérez', 'Gerente', null));
      expect((e.materials.single.productId, e.materials.single.used), (301, 7));
    });

    testWidgets('con firma: se dibuja en su pantalla y se guarda como imagen', (tester) async {
      await open(tester, app(home: FinishScreen(visit: visit(conformity: 'signature'))));
      await tester.enterText(find.widgetWithText(TextField, 'Nombre de quien recibe'), 'Laura');
      await tester.pumpAndSettle();
      expect(find.text('Falta la firma de quien recibe.'), findsOneWidget);
      await tester.tap(find.text('Firmar'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Listo')).onPressed, isNull); // sin firma no hay listo
      await tester.drag(find.byType(SignaturePad), const Offset(120, 40));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Listo'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(enabled(tester), isTrue);
      await tester.tap(button());
      await tester.pumpAndSettle();
      expect((await closed()).signatureUuid, 'FIRMA-1');
      expect(media.signatures.single.take(4), [0x89, 0x50, 0x4E, 0x47]); // PNG
    });

    testWidgets('si no hay quien reciba se puede cerrar, sin nombre ni firma', (tester) async {
      await open(tester, app(home: FinishScreen(visit: visit(conformity: 'signature'))));
      await tester.tap(find.text('No hay quien reciba'));
      await tester.pumpAndSettle();
      expect(find.text('Firmar'), findsNothing);
      await tester.tap(button());
      await tester.pumpAndSettle();
      final e = await closed();
      expect((e.receivedBy, e.signatureUuid), (null, null));
    });

    testWidgets('los extras los confirma alguien, y puede ser quien recibe', (tester) async {
      final extra = VisitEvent.of(
        const ExtraAddedEvent(ExtraItem(
          name: 'Cámara extra',
          quantity: 1,
          source: ExtraSource.jobReserved,
          reason: ExtraReason.clientAsked,
          requestedByAuthorized: true,
          notInstalled: false,
        )),
        visitId: 7,
        occurredAt: DateTime.utc(2026, 12, 23, 15),
      );
      await open(tester, app(events: [extra], home: FinishScreen(visit: visit())));
      expect(find.text('1 x Cámara extra'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Confirmó (nombre)'), 'Laura');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recibe la misma persona'));
      await tester.pumpAndSettle();
      await tester.tap(button());
      await tester.pumpAndSettle();
      final e = await closed();
      expect((e.confirmedBy, e.receivedBy), ('Laura', 'Laura'));
    });

    testWidgets('la foto de cómo quedó es obligatoria si el servicio la pide', (tester) async {
      await open(tester, app(home: FinishScreen(visit: visit(conformity: 'none', photo: true))));
      expect(find.text('Falta la foto de cómo quedó.'), findsOneWidget);
      expect(enabled(tester), isFalse);
    });
  });

  group('no me abren', () {
    testWidgets('sin teléfono de la oficina no se exige llamarla', (tester) async {
      await open(
          tester,
          app(
            visits: [
              {...serverVisit(), 'status': 'on_site', 'arrived_at': '2026-12-23T14:00:00Z'},
            ],
            home: const NoAnswerScreen(visitId: 7),
          ));
      expect(find.text('Esperar el tiempo'), findsOneWidget);
      expect(find.text('Contactar al cliente'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Llamar a la oficina'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Llamar a la oficina')).onPressed, isNull);
      await tester.pumpWidget(const SizedBox()); // detiene el reloj de la cuenta regresiva
    });
  });
}
