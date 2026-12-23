import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:telyser_app/providers/infra_providers.dart';
import 'package:telyser_app/providers/session_provider.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_card.dart';
import '../../../domain/models/models.dart';
import '../../plan/plan_screen.dart';

/// "Qué hay que hacer": descripción del trabajo y resumen del plan.
class TaskCard extends ConsumerWidget { // lee la sesión para saber si es ingeniero
  const TaskCard({super.key, required this.job}); // recibe el trabajo

  final Job job; // el trabajo

  @override
  Widget build(BuildContext context, WidgetRef ref) { // dibuja la tarjeta
    final summary = job.planSummary; // resumen del plan (null si no hay)
    final isEngineer = ref.watch(isDemoProvider) && (ref.watch(sessionProvider)?.user.isEngineer ?? false); // el plan todavía no se edita en el piloto
    final plan = job.plan; // el plan (null si no hay)
    final hasPlan = plan != null && (plan.notes != null || plan.sketch != null || plan.items.isNotEmpty); // ¿hay algo que ver?
    final onlyList = hasPlan && plan.notes == null && plan.sketch == null; // solo trae la lista de material
    return AppCard( // la caja compartida
      child: Column( // elementos uno debajo de otro
        crossAxisAlignment: CrossAxisAlignment.start, // alineados a la izquierda
        children: [
          const Text( // título
            'Qué hay que hacer', // texto
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.gris600), // pequeño y gris
          ),
          const SizedBox(height: 4), // espacio vertical
          Text(job.description), // descripción del trabajo
          if (summary != null) ...[ // si hay resumen del plan
            const SizedBox(height: 4), // espacio vertical
            Text(summary), // el resumen
          ],
          if (hasPlan || isEngineer) ...[ // hay plan, o el ingeniero puede crearlo
            const SizedBox(height: 6), // espacio vertical
            GestureDetector( // enlace tocable
              onTap: () => Navigator.of(context).push( // abre la pantalla del plan
                MaterialPageRoute<void>(
                  builder: (_) => PlanScreen(job: job), // con este trabajo
                ),
              ),
              child: Text( // texto del enlace
                !hasPlan ? 'Crear plan ›' : onlyList ? 'Ver lista de material ›' : 'Ver plan completo ›', // texto
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.rojo), // rojo
              ),
            ),
          ],
        ],
      ),
    );
  }
}