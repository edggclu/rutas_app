import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:telyser_app/domain/models/enums.dart';
import 'package:telyser_app/domain/rules/closing.dart';
import 'package:telyser_app/domain/rules/extras.dart';
import 'package:telyser_app/domain/rules/visit_state.dart';
import 'package:telyser_app/providers/route_providers.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/slide_to_confirm.dart';
import '../../closing/blocked_screen.dart';
import '../../closing/continue_screen.dart';
import '../../closing/finish_screen.dart';
import '../../closing/not_finished_sheet.dart';
import '../../shared/run_undoable.dart';

/// Barra de abajo de En sitio: "Terminé el trabajo" y "No lo terminé".
/// Decide sola si el técnico puede terminar (en garantía, solo si ya la documentó).
class CloseBar extends ConsumerStatefulWidget { // con estado: guarda las llaves de los deslizables
  const CloseBar({super.key, required this.visitId}); // recibe solo el id

  final int visitId; // id de la visita

  @override
  ConsumerState<CloseBar> createState() => _CloseBarState(); // crea el estado
}

class _CloseBarState extends ConsumerState<CloseBar> { // el estado de la barra
  final _finishKey = GlobalKey<SlideToConfirmState>(); // para regresar "Terminé" si se cancela
  final _notKey = GlobalKey<SlideToConfirmState>(); // para regresar "No lo terminé" si se cancela

  int get _id => widget.visitId; // atajo al id de la visita

  /// Desliza "Terminé el trabajo": si hay algo que confirmar (extras, material, foto o quién recibe)
  /// abre su pantalla; si no, cierra directo.
  Future<void> _finish() async { // se ejecuta al completar el deslizamiento
    final visit = ref.read(visitByIdProvider(_id)); // la visita actual
    if (visit == null) return; // sin visita no hay nada que hacer
    final events = ref.read(visitEventsProvider).value ?? const <VisitEvent>[]; // las acciones de la cola
    final needsForm = finishNeedsForm( // ¿hay algo que preguntar?
      conformity: visit.job.conformity, // firma, nombre o nada
      requiresFinalPhoto: visit.job.requiresFinalPhoto, // foto de cómo quedó
      hasExtras: extrasOf(events, _id).isNotEmpty, // extras por confirmar
      hasMaterials: visit.checklist.materials.isNotEmpty, // material de la lista
    );
    if (!needsForm) {
      await runUndoable( // guarda, cierra y muestra la barra
        context, ref, // dónde mostrar los avisos
        action: (a) => a.closing.finish(visitId: _id), // el área de cierre
        message: 'Marcaste Terminé el trabajo', // texto de la barra
        after: AfterSave.popToRoot, // vuelve a Mi día
        onError: () => _finishKey.currentState?.reset(), // regresa el deslizable
      );
      return; // termina
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FinishScreen(visit: visit))); // y espera a que se cierre
    if (mounted) _finishKey.currentState?.reset(); // si regresó sin terminar, regresa el deslizable
  }

  /// Desliza "No lo terminé": pregunta cuál de las dos opciones y abre su pantalla.
  Future<void> _notFinished() async { // se ejecuta al completar el deslizamiento
    final choice = await showNotFinishedSheet(context); // muestra la hoja con las dos opciones
    if (!mounted) return; // si ya cerró la pantalla, termina
    if (choice == null) { // volvió a la visita
      _notKey.currentState?.reset(); // regresa el deslizable
      return; // termina
    }
    final visit = ref.read(visitByIdProvider(_id)); // la visita actual
    if (visit == null) return; // sin visita no hay nada que hacer
    await Navigator.of(context).push( // abre la pantalla elegida y espera a que se cierre
      MaterialPageRoute<void>(
        builder: (_) => choice == NotFinishedChoice.continueTomorrow // según la opción
            ? ContinueScreen(visit: visit) // Sigo otro día
            : BlockedScreen(visit: visit), // No pude seguir
      ),
    );
    if (mounted) _notKey.currentState?.reset(); // si regresó sin enviar, regresa el deslizable
  }

  @override
  Widget build(BuildContext context) { // dibuja la barra
    final visit = ref.watch(visitByIdProvider(_id)); // la visita con su estado actual
    final events = ref.watch(visitEventsProvider).value ?? const <VisitEvent>[]; // las acciones de la cola
    final isWarranty = visit?.job.coverage == Coverage.warranty; // ¿es una visita de garantía?
    final canFinish = !isWarranty || warrantyDocumented(events, _id); // en garantía, solo si ya la documentó
    final bottom = MediaQuery.of(context).padding.bottom; // alto de la barra de gestos
    return Container( // franja blanca de abajo
      color: Colors.white, // fondo blanco
      padding: EdgeInsets.fromLTRB(16, 12, 16, 8 + bottom), // margen interno
      child: Column( // elementos uno debajo de otro
        mainAxisSize: MainAxisSize.min, // solo ocupa lo necesario
        children: [
          if (!canFinish) // en garantía sin documentar
            const Padding( // aviso con margen abajo
              padding: EdgeInsets.only(bottom: 8), // 8 de margen inferior
              child: Text( // texto del aviso
                'Documenta la garantía para poder terminar.', // mensaje
                textAlign: TextAlign.center, // centrado
                style: TextStyle(color: AppColors.alerta, fontSize: 12), // ámbar y pequeño
              ),
            ),
          SlideToConfirm( // el deslizable grande
            key: _finishKey, // para poder regresarlo
            enabled: canFinish, // deshabilitado si falta la garantía
            color: AppColors.ok, // verde
            label: 'Desliza: Terminé el trabajo', // texto
            onConfirmed: _finish, // al completarlo, cierra (o pregunta lo que falte)
          ),
          const SizedBox(height: 8), // espacio vertical
          SlideToConfirm( // el deslizable chico
            key: _notKey, // para poder regresarlo
            height: 48, // más bajo que el principal
            color: AppColors.navy500, // gris azulado
            label: 'Desliza: No lo terminé', // texto
            onConfirmed: _notFinished, // al completarlo, pregunta qué pasó
          ),
        ],
      ),
    );
  }
}