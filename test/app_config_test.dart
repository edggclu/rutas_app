import 'package:flutter_test/flutter_test.dart';
import 'package:telyser_app/domain/models/app_config.dart';

void main() {
  test('sin dirección del servidor, la app corre como demostración', () {
    final c = AppConfig.parse('');
    expect(c.isDemo, isTrue);
    expect(c.api('my-day'), isNull);
  });

  test('con dirección, arma las rutas de la API y de la web', () {
    final c = AppConfig.parse('https://crm.example.test/');
    expect(c.isDemo, isFalse);
    expect(c.api('my-day', {'date': '2026-12-23'}).toString(), 'https://crm.example.test/api/v1/my-day?date=2026-12-23');
    expect(c.web('forgot-password').toString(), 'https://crm.example.test/forgot-password');
  });

  test('sin https solo se acepta una computadora de la red local (para probar)', () {
    expect(AppConfig.parse('http://10.0.2.2:8000').isDemo, isFalse);
    expect(AppConfig.parse('http://192.168.1.20:8000').isDemo, isFalse);
    expect(AppConfig.parse('http://localhost:8000').isDemo, isFalse);
    expect(() => AppConfig.parse('http://crm.example.test'), throwsArgumentError);
    expect(() => AppConfig.parse('crm.example.test'), throwsArgumentError);
  });
}
