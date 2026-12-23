import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:telyser_app/features/dispatch/dispatch_screen.dart';
import 'package:telyser_app/features/my_jobs/my_jobs_screen.dart';
import 'package:telyser_app/features/notifications/notifications_screen.dart';
import 'package:telyser_app/features/review/review_list_screen.dart';
import 'package:telyser_app/providers/infra_providers.dart';
import 'package:telyser_app/providers/notifications_providers.dart';
import 'package:telyser_app/providers/session_provider.dart';
import 'package:telyser_app/providers/sync_providers.dart';

import '../my_day/my_day_screen.dart';
import 'app_tab_bar.dart';

/// Una sola app: las pestañas dependen del rol y los permisos.
///  - Técnico: Mi día · Mis trabajos · Avisos
///  - + Ingeniero: agrega Por validar
///  - + Coordina rutas (jefe de ruta): agrega Rutas
///
/// Con el servidor del piloto solo hay Mi día y Avisos: lo demás todavía vive en la demostración.
/// Mientras esta pantalla exista, lo que se hace se manda solo.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 0;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// La app volvió a primer plano: manda lo pendiente y pide lo que pudo cambiar en la oficina.
  void _refresh() {
    ref.read(syncProvider.notifier)
      ..wake()
      ..refreshDay();
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionProvider)!.user;
    final unread = ref.watch(unreadNoticesProvider);
    final demo = ref.watch(isDemoProvider);
    ref.watch(syncProvider); // mantiene vivo el envío

    final tabs = <({AppTabItem item, Widget page})>[
      (item: const AppTabItem('Mi día'), page: const MyDayScreen()),
      if (demo) (item: const AppTabItem('Mis trabajos'), page: const MyJobsScreen()),
      if (demo && user.isDispatcher)
        (
          item: const AppTabItem('Rutas'),
          page: const DispatchScreen(),
        ),
      if (demo && user.isEngineer)
        (
          item: const AppTabItem('Por validar'),
          page: const ReviewListScreen()
        ),
      (
        item: AppTabItem('Avisos', badge: unread > 0), // punto rojo si hay avisos sin leer
        page: const NotificationsScreen(),
      ),
    ];

    if (_index >= tabs.length) _index = 0;

    return Scaffold(
      body: IndexedStack(index: _index, children: [for (final t in tabs) t.page]),
      bottomNavigationBar: AppTabBar(
        items: [for (final t in tabs) t.item],
        index: _index,
        onTap: (i) => setState(() => _index = i),
      ),
    );
  }
}
