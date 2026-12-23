import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telyser_app/data/repositories.dart';
import 'package:telyser_app/data/session_store.dart';
import 'package:telyser_app/domain/models/models.dart';
import 'package:telyser_app/domain/models/password_reset.dart';
import 'package:telyser_app/providers/infra_providers.dart';
import 'package:telyser_app/providers/session_provider.dart';

const _pedro = Session(token: '1|abc', user: AppUser(id: 7, name: 'Pedro', phone: '', role: 'tecnico', permissions: []));

class _Auth implements AuthRepository {
  @override
  Future<Session> login(String username, String password, {String? code}) async => _pedro;
  @override
  Future<void> logout() async {}
  @override
  Future<void> changePassword(String current, String next) async {}
  @override
  Future<PasswordResetInfo> requestPasswordReset(String login) => throw UnimplementedError();
  @override
  Future<void> resetPassword({required String login, required String code, required String newPassword}) => throw UnimplementedError();
}

/// Un almacén que falla, como un teléfono con el llavero dañado.
class _Broken implements KeyValueVault {
  @override
  Future<String?> read(String key) => throw Exception('dañado');
  @override
  Future<void> write(String key, String value) => throw Exception('dañado');
  @override
  Future<void> delete(String key) => throw Exception('dañado');
}

void main() {
  late MemoryVault vault;
  ProviderContainer container({Session? initial, KeyValueVault? storage}) {
    final c = ProviderContainer(overrides: [
      authRepositoryProvider.overrideWithValue(_Auth()),
      sessionStoreProvider.overrideWithValue(SessionStore(storage ?? vault)),
      initialSessionProvider.overrideWithValue(initial),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  setUp(() => vault = MemoryVault());

  test('al entrar, la sesión se guarda y se puede leer al abrir la app otra vez', () async {
    await container().read(sessionProvider.notifier).login('a@b.c', 'x');
    final saved = await SessionStore(vault).load();
    expect(saved!.token, '1|abc');
    expect(container(initial: saved).read(sessionProvider)!.user.name, 'Pedro');
  });

  test('al salir o al vencer se borra', () async {
    final c = container();
    await c.read(sessionProvider.notifier).login('a@b.c', 'x');
    await c.read(sessionProvider.notifier).logout();
    expect(await SessionStore(vault).load(), isNull);
    await c.read(sessionProvider.notifier).login('a@b.c', 'x');
    c.read(sessionProvider.notifier).expire();
    await Future<void>.delayed(Duration.zero);
    expect(await SessionStore(vault).load(), isNull);
  });

  test('un dato dañado no impide abrir la app', () async {
    await vault.write('session', '{no es json');
    expect(await SessionStore(vault).load(), isNull);
  });

  test('si el teléfono no puede guardar, igual se entra', () async {
    final c = container(storage: _Broken());
    await c.read(sessionProvider.notifier).login('a@b.c', 'x');
    expect(c.read(sessionProvider), isNotNull);
    expect(await SessionStore(_Broken()).load(), isNull);
  });

  test('un 401 de un acceso anterior no saca a quien acaba de entrar', () async {
    final c = container();
    final s = c.read(sessionProvider.notifier);
    await s.login('a@b.c', 'x');
    s.expireToken('0|viejo');
    expect(c.read(sessionProvider), isNotNull);
    s.expireToken('1|abc');
    expect(c.read(sessionProvider), isNull);
  });
}
