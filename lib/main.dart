import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import 'app.dart';
import 'providers/infra_providers.dart';
import 'providers/session_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones(); // horas en UTC, se muestran en America/Mexico_City
  await initializeDateFormatting('es_MX');
  final boot = ProviderContainer(); // solo para leer la sesión antes de dibujar: así no parpadea el login
  final session = await boot.read(sessionStoreProvider).load();
  boot.dispose();
  runApp(ProviderScope(
    overrides: [initialSessionProvider.overrideWithValue(session)],
    child: const TelyserApp(),
  ));
}
