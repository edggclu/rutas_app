import 'package:intl/intl.dart';

import '../../domain/api_errors.dart';
import '../../domain/models/app_settings.dart';
import '../../domain/models/models.dart';
import '../../domain/models/notification_models.dart';
import '../../domain/models/outgoing.dart';
import '../../domain/models/password_reset.dart';
import '../../domain/models/payload.dart';
import '../../domain/models/product.dart';
import '../../domain/session_errors.dart';
import '../repositories.dart';
import 'api_client.dart';

/// Las implementaciones de verdad: cada una es una ruta de `docs/contrato_api.md`.

class ApiAuthRepository implements AuthRepository {
  ApiAuthRepository(this._api, {required this.deviceName});

  final ApiClient _api;
  final String deviceName; // con este nombre aparece el acceso en el servidor

  @override
  Future<Session> login(String username, String password, {String? code}) async {
    try {
      return Session.fromJson(await _api.post('auth/token', {
        'email': username.trim(),
        'password': password,
        'device_name': deviceName,
        if (code != null && code.trim().isNotEmpty) 'code': code.trim(),
      }));
    } on ApiValidationException catch (e) {
      if (e.status != 422) rethrow;
      if (e.errors.containsKey('code')) throw LoginCodeRequiredException(e.message);
      throw InvalidLoginException(e.message);
    }
  }

  /// Cierra el acceso de este teléfono. Sin señal también se sale: el acceso guardado se borra del
  /// teléfono y el del servidor caduca solo por falta de uso.
  @override
  Future<void> logout() async {
    try {
      await _api.delete('auth/token');
    } on Exception {
      return;
    }
  }

  @override
  Future<void> changePassword(String current, String next) async {
    try {
      await _api.post('password', {'current_password': current, 'new_password': next});
    } on ApiException catch (e) {
      if (e.code == 'wrong_password') throw const WrongPasswordException();
      if (e.code == 'weak_password') throw WeakPasswordException(e.message);
      rethrow;
    }
  }

  // En el piloto la contraseña olvidada se recupera en la página web: la app solo la abre.
  @override
  Future<PasswordResetInfo> requestPasswordReset(String login) =>
      throw UnsupportedError('Se recupera en la página web');

  @override
  Future<void> resetPassword({required String login, required String code, required String newPassword}) =>
      throw UnsupportedError('Se recupera en la página web');
}

class ApiVisitRepository implements VisitRepository {
  ApiVisitRepository(this._api);

  final ApiClient _api;

  @override
  Future<Map<String, dynamic>> fetchMyDay(DateTime date) =>
      _api.get('my-day', query: {'date': DateFormat('yyyy-MM-dd').format(date)}, timeout: const Duration(seconds: 12));
}

class ApiSettingsRepository implements SettingsRepository {
  ApiSettingsRepository(this._api);

  final ApiClient _api;

  @override
  Future<AppSettings> fetch() async =>
      AppSettings.fromMap(await _api.get('settings', timeout: const Duration(seconds: 12)));
}

class ApiProductRepository implements ProductRepository {
  ApiProductRepository(this._api);

  final ApiClient _api;

  /// Sin señal no hay sugerencias: el técnico escribe el nombre y Administración le pone el producto.
  @override
  Future<List<Product>> search(String query) async {
    try {
      final data = await _api.get('products/search', query: {'q': query.trim()}, timeout: const Duration(seconds: 6));
      return [for (final m in readMaps(data, 'products')) Product.fromJson(m)];
    } on NoConnectionException {
      return const [];
    } on ApiException {
      return const [];
    }
  }
}

class ApiNotificationsRepository implements NotificationsRepository {
  ApiNotificationsRepository(this._api);

  final ApiClient _api;

  @override
  Future<List<AppNotification>> fetch() async =>
      [for (final m in readMaps(await _api.get('notifications'), 'notifications')) AppNotification.fromJson(m)];

  @override
  Future<void> markRead(List<String> ids) => _api.post('notifications/read', {'ids': ids});
}

class ApiSyncRepository implements SyncRepository {
  ApiSyncRepository(this._api);

  final ApiClient _api;

  @override
  Future<EventsReply> sendEvents(List<OutgoingEvent> events) async {
    final data = await _api.post('events', {'events': [for (final e in events) e.toJson()]});
    Iterable<String> uuids(String key) => (data[key] as List? ?? const []).whereType<String>();
    return EventsReply(
      received: {...uuids('accepted'), ...uuids('duplicates')},
      rejected: [
        for (final r in readMaps(data, 'rejected'))
          (
            uuid: readString(r, 'uuid') ?? '',
            code: readString(r, 'code') ?? '',
            message: readString(r, 'message') ?? 'El sistema no la aceptó.',
          ),
      ],
    );
  }

  @override
  Future<void> uploadMedia(OutgoingMedia media) => _api.upload(
        'visits/${media.visitId}/media',
        {
          'uuid': media.uuid,
          'kind': media.kind,
          'taken_at': media.takenAt.toUtc().toIso8601String(),
          if (media.eventUuid != null) 'event_uuid': media.eventUuid!,
        },
        media.path,
      );
}
