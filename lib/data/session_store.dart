import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../domain/models/models.dart';

/// Dónde se guardan datos delicados del teléfono, por clave.
abstract class KeyValueVault {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// El almacén cifrado del teléfono (Keystore de Android).
class SecureVault implements KeyValueVault {
  const SecureVault();

  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Solo en memoria: la demostración y las pruebas. Al cerrar la app se olvida.
class MemoryVault implements KeyValueVault {
  final _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> delete(String key) async => _values.remove(key);
}

/// La sesión guardada en el teléfono, para no pedir la contraseña cada vez que se abre la app.
/// Nunca lanza: si el almacén falla, solo se pierde esa comodidad y hay que volver a entrar.
class SessionStore {
  const SessionStore(this._vault);

  static const _key = 'session';

  final KeyValueVault _vault;

  Future<Session?> load() async {
    try {
      final raw = await _vault.read(_key);
      return raw == null ? null : Session.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) { // dañado o de otra versión de la app: como si no hubiera
      return null;
    }
  }

  Future<void> save(Session session) => _quietly(() => _vault.write(_key, jsonEncode(session.toJson())));

  Future<void> clear() => _quietly(() => _vault.delete(_key));

  Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      return;
    }
  }
}
