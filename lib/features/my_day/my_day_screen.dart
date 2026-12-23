import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:telyser_app/features/my_day/widgets/account_menu.dart';
import 'package:telyser_app/providers/route_providers.dart';
import 'package:telyser_app/providers/session_provider.dart';
import 'package:telyser_app/providers/sync_providers.dart';

import '../../core/theme/app_colors.dart';
import '../../core/time/time_utils.dart';
import '../../core/widgets/app_header.dart';
import '../../core/widgets/tag_chip.dart';
import '../../domain/api_errors.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/models.dart';
import '../../domain/rules/technician_state.dart';
import 'visit_card.dart';
import 'widgets/location_banner.dart';
import 'open_visit.dart';
import 'widgets/next_stop_bar.dart';
import '../route/route_map_screen.dart';
import '../sync/sync_banner.dart';

/// C1 · Mi día: la ruta del día en orden y el estado del técnico.
class MyDayScreen extends ConsumerWidget {
  const MyDayScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider)!.user;
    final day = ref.watch(myDayProvider);

    return day.when(
      loading: () => Column(
        children: [
          AppHeader(title: 'Hola, ${user.name}'),
          const Expanded(child: Center(child: CircularProgressIndicator())),
        ],
      ),
      error: (e, _) => Column(
        children: [
          AppHeader(title: 'Hola, ${user.name}'),
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(errorText(e, fallback: 'No se pudo cargar tu ruta.'), textAlign: TextAlign.center),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(minimumSize: const Size(160, 44)),
                    onPressed: () => ref.invalidate(myDayBaseProvider),
                    child: const Text('Reintentar'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      data: (route) => _Content(user: user, route: route),
    );
  }
}

class _Content extends ConsumerWidget {
  const _Content({required this.user, required this.route});

  final AppUser user;
  final DayRoute route;

  /// Jalar hacia abajo: manda lo pendiente y vuelve a pedir el día.
  Future<void> _refresh(WidgetRef ref) async {
    ref.read(syncProvider.notifier)
      ..wake()
      ..refreshDay();
    try {
      await ref.read(myDayBaseProvider.future);
    } catch (_) {
      // el aviso de Mi día ya dice que se ve lo último guardado
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = computeTechnicianState(route.visits);

    // Las visitas Hechas se atenúan y bajan al final.
    final visits = [
      ...route.visits.where((v) => v.status != VisitStatus.done),
      ...route.visits.where((v) => v.status == VisitStatus.done),
    ];

    return Column(
      children: [
        AppHeader(
          subtitle: formatLongDate(route.date),
          title: 'Hola, ${user.name}',
          trailing: const AccountMenu(), // menú: cerrar sesión y reiniciar la demo
          bottom: Align(
            alignment: Alignment.centerLeft,
            child: _StateChip(state),
          ),
        ),
        const LocationBanner(), // solo se ve si falta el permiso o el GPS está apagado
        const SyncBanner(), // solo se ve si falta algo por enviar
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _refresh(ref),
            child: visits.isEmpty
              ? const _EmptyDay()
              : ListView(
                  physics: const AlwaysScrollableScrollPhysics(), // para poder jalar aunque quepa todo
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded( // con letra grande, baja de renglón en vez de salirse
                          child: Text(
                            'Tu ruta de hoy',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                          ),
                        ),
                        Text(
                          '${visits.length} ${visits.length == 1 ? 'visita' : 'visitas'}',
                          style: const TextStyle(
                              color: AppColors.gris600, fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon( // el mapa con la ruta: sugerida por el algoritmo o con la visita que elija
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RouteMapScreen())),
                      icon: const Icon(Icons.map_outlined),
                      label: const Text('Ver mapa y ruta'),
                    ),
                    const SizedBox(height: 24),
                    for (final (i, v) in visits.indexed) ...[
                      VisitCard(
                        number: i + 1,
                        visit: v,
                        onTap: () => openVisit(context, v), // el resumen, el trabajo o la tarjeta, según su estado
                      ),
                      const SizedBox(height: 12),
                    ],
                  ],
                ),
          ),
        ),
        NextStopBar(route: route), // a dónde sigue: la Salida del día o la siguiente visita
      ],
    );
  }
}

class _StateChip extends StatelessWidget {
  const _StateChip(this.state);
  final TechnicianState state;

  @override
  Widget build(BuildContext context) {
    switch (state.kind) {
      case TechStateKind.enRoute:
        return TagChip(
            label: state.label,
            background: AppColors.infoSuave,
            foreground: AppColors.info);
      case TechStateKind.onSite:
        return TagChip(
            label: state.label,
            background: AppColors.okSuave,
            foreground: AppColors.ok);
      case TechStateKind.free:
        return TagChip(
            label: state.label,
            background: AppColors.gris200,
            foreground: AppColors.gris900);
    }
  }
}

/// V1 · Estado vacío. Ocupa todo el alto para poder jalar hacia abajo y actualizar.
class _EmptyDay extends StatelessWidget {
  const _EmptyDay();

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 88,
                  height: 88,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.gris100,
                    borderRadius: BorderRadius.circular(26),
                  ),
                  child: const Text(
                    '0',
                    style: TextStyle(fontSize: 40, fontWeight: FontWeight.w700, color: AppColors.gris400),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Hoy no tienes visitas',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Si te asignan una, aparece aquí y en Avisos.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.gris600),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
