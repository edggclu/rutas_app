import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api/api_client.dart';
import '../data/api/api_repositories.dart';
import '../data/location_service.dart';
import '../data/mock/mock_repositories.dart';
import '../data/repositories.dart';
import '../data/session_store.dart';
import '../domain/models/app_config.dart';
import 'session_provider.dart';

/// A qué servidor se conecta la app (`--dart-define=API_URL=...`). Sin servidor es la demostración.
final appConfigProvider = Provider<AppConfig>((ref) => AppConfig.fromEnvironment());

/// ¿Corre con datos de prueba? Lo que el piloto todavía no tiene (Mis trabajos, Por validar, Rutas,
/// editar el plan) y las opciones para presentar la app solo se ven aquí.
final isDemoProvider = Provider<bool>((ref) => ref.watch(appConfigProvider).isDemo);

/// La sesión que se queda guardada en el teléfono (en la demostración, solo en memoria).
final sessionStoreProvider = Provider<SessionStore>(
    (ref) => SessionStore(ref.watch(isDemoProvider) ? MemoryVault() : const SecureVault()));

/// La conexión con la API. Lee el token en cada petición y avisa cuando ya no sirve.
final apiClientProvider = Provider<ApiClient>((ref) {
  final api = ApiClient(
    ref.watch(appConfigProvider),
    token: () => ref.read(sessionProvider)?.token,
    onUnauthorized: (token) => ref.read(sessionProvider.notifier).expireToken(token),
  );
  ref.onDispose(api.close);
  return api;
});

/// El de verdad si hay servidor; si no, el de prueba.
Provider<T> _remote<T>({required T Function(ApiClient api) api, required T Function(Ref ref) demo}) =>
    Provider<T>((ref) => ref.watch(isDemoProvider) ? demo(ref) : api(ref.watch(apiClientProvider)));

// ---- Repositorios remotos ----
final authRepositoryProvider = _remote<AuthRepository>( // inicio de sesión
    api: (api) => ApiAuthRepository(api, deviceName: 'App de técnicos'), demo: (_) => MockAuthRepository());
final visitRepositoryProvider = _remote<VisitRepository>( // ruta del día
    api: ApiVisitRepository.new, demo: (ref) => MockVisitRepository(ref.watch(mockPlanStoreProvider)));
final settingsRepositoryProvider = _remote<SettingsRepository>( // parámetros del servidor
    api: ApiSettingsRepository.new, demo: (_) => MockSettingsRepository());
final productRepositoryProvider = _remote<ProductRepository>( // catálogo de productos
    api: ApiProductRepository.new, demo: (_) => MockProductRepository());
final notificationsRepositoryProvider = _remote<NotificationsRepository>( // avisos
    api: ApiNotificationsRepository.new, demo: (_) => MockNotificationsRepository());

final syncRepositoryProvider = Provider<SyncRepository>( // envío de acciones y archivos (la demostración no envía)
    (ref) => ApiSyncRepository(ref.watch(apiClientProvider)));

// ---- Dispositivo ----
final locationServiceProvider = Provider<LocationService>( // el GPS
    (ref) => DeviceLocationService()); // la versión real; en tests se sustituye

// ---- Solo en la demostración: el piloto todavía no los tiene en el servidor ----
final reviewRepositoryProvider = // trabajos por validar
    Provider<ReviewRepository>((ref) => MockReviewRepository()); // hoy, el de prueba

final myJobsRepositoryProvider = // mis trabajos terminados
    Provider<MyJobsRepository>((ref) => MockMyJobsRepository()); // hoy, el de prueba


final mockPlanStoreProvider = Provider<MockPlanStore>((ref) => MockPlanStore()); // planes editados en la demo (solo prueba)
final planRepositoryProvider = // guardar el plan del trabajo
    Provider<PlanRepository>((ref) => MockPlanRepository(ref.watch(mockPlanStoreProvider))); // hoy, el de prueba


final dispatchRepositoryProvider = // el tablero del jefe de ruta
    Provider<DispatchRepository>((ref) => MockDispatchRepository()); // hoy, el de prueba
