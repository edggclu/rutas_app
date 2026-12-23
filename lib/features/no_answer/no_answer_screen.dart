import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:telyser_app/core/contact_launcher.dart';
import 'package:telyser_app/core/theme/app_colors.dart';
import 'package:telyser_app/core/widgets/app_card.dart';
import 'package:telyser_app/core/widgets/app_header.dart';
import 'package:telyser_app/core/widgets/slide_to_confirm.dart';
import 'package:telyser_app/core/widgets/toast.dart';
import 'package:telyser_app/domain/format.dart';
import 'package:telyser_app/domain/models/event_models.dart';
import 'package:telyser_app/domain/models/models.dart';
import 'package:telyser_app/domain/rules/no_answer.dart';
import 'package:telyser_app/domain/rules/visit_state.dart';
import 'package:telyser_app/features/shared/run_undoable.dart';
import 'package:telyser_app/providers/actions_provider.dart';
import 'package:telyser_app/providers/route_providers.dart';
import 'package:telyser_app/providers/settings_provider.dart';

/// Muestra los kilómetros sin ".0" cuando son enteros (5.0 -> "5", 12.4 -> "12.4").
String _kmLabel(double? km) => km == null ? '0' : formatNumber(km, decimals: 1); // sin dato: se muestra 0

/// No me abren / Cuenta regresiva / intentos de contacto y salida
class NoAnswerScreen extends ConsumerWidget {

  final int visitId;

  const NoAnswerScreen({super.key, required this.visitId});

  /// Formatea una duración como mm:ss
  String _clock(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0'); // minutos totales, con dos dígitos
    final s = (d.inSeconds % 60).toString().padLeft(2, '0'); // segundos
    return '$m:$s';
  }

  /// Llamar o whatsapp registra intento si se abrio la app
  /// Se ejecuta al tocar los botones
    Future<void> _contactClient( // se ejecuta al tocar uno de los dos botones del cliente
    // channel: llamada o WhatsApp // channel: 'call' o 'whatsapp'
    BuildContext context, WidgetRef ref, Visit visit, ContactChannel channel) async { 
    final phone = visit.place.contact?.phone; // teléfono del contacto del lugar
    if (phone == null || phone.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context); // se guarda antes del await
    final actions = ref.read(visitActionsProvider); // las acciones del técnico
    final ok = channel == ContactChannel.call // según el canal elegido
      ? await callPhone(phone) // abre el marcador
      : await openWhatsApp(phone); // o abre WhatsApp
    if (!ok) { 
      messenger.toast( 'No se pudo abrir la aplicación.');
      return; // no se registra un intento que no ocurrió
    }
    await actions.noAnswer.registerClientContact(visitId: visit.id, channel: channel); // guarda el intento en la cola  
  }

  /// Llamar a la oficina, registra el intento si se abrió el marcador.
  /// se ejecuta al tocar "Llamar a la oficina"
  Future<void> _callOffice( 
      BuildContext context, WidgetRef ref, Visit visit, String officePhone) async { 
    final messenger = ScaffoldMessenger.of(context);
    final actions = ref.read(visitActionsProvider);
    final ok = await callPhone(officePhone); // abre el marcador con el número de la oficina
    if (!ok) { // no se pudo abrir
      messenger.toast('No se pudo abrir el teléfono.');

      return; // no se registra
    }
    await actions.noAnswer.registerOfficeCall(visitId: visit.id); // guarda el intento en la cola
  }

    /// Desliza "No me atendieron": cierra la visita y regresa a Mi día.
  Future<void> _confirm(BuildContext context, WidgetRef ref) async { // se ejecuta al completar el deslizamiento
    await runUndoable( // guarda, cierra y muestra la barra
      context, ref, // dónde mostrar los avisos
      action: (a) => a.noAnswer.confirmNoAnswer(visitId: visitId), // el área de "No me abren"
      message: 'Marcaste No me atendieron', // texto de la barra
      after: AfterSave.popToRoot, // cierra C4 y la tarjeta: vuelve a Mi día
    );
  }
  // dibuja la pantalla
  @override
  Widget build(BuildContext context, WidgetRef ref) { 
    final visit = ref.watch(visitByIdProvider(visitId));
    final settings = ref.watch(settingsProvider).value; // los parámetros , politicas 
    final events = ref.watch(visitEventsProvider).value ?? const <VisitEvent>[]; // las acciones de la cola
    final now = ref.watch(tickProvider).value ?? DateTime.now().toUtc(); // la hora, cambia cada segundo
    if (visit == null || settings == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator())); // círculo de carga
    }

    // calcula si le falta al técnico
    final status = computeNoAnswerStatus(
        visit: visit, events: events, settings: settings, now: now,
        kmFromPreviousStop: ref.watch(kmFromPreviousProvider(visitId)));
    final phone = visit.place.contact?.phone; // teléfono del cliente
    final hasPhone = phone != null && phone.isNotEmpty; 
    final bottom = MediaQuery.of(context).padding.bottom; 

    return Scaffold( 
      body: Column(
        children: [
          AppHeader( // encabezado navy
            subtitle: visit.job.folio, 
            title: 'No me abren',
            onBack: () => Navigator.of(context).pop(), // flecha para regresar a la tarjeta
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _CountdownCard( // la cuenta regresiva grande, esta clase esta abajo
                  status: status,
                  baseMin: settings.waitBaseMin, // minutos base
                  perKm: settings.waitPerKmMin, // minutos por km
                  clock: _clock(status.remaining), // el tiempo que falta ya formateado
                ),
                const SizedBox(height: 12),
                _RequirementsCard(status: status), // tambien esta abajo esta clase
                const SizedBox(height: 12), 
                // boton de llamar al cliente
                OutlinedButton( 
                  onPressed: hasPhone 
                      ? () => _contactClient(context, ref, visit, ContactChannel.call) // llama y registra 
                      : null,
                  child: const Text('Llamar al cliente'), 
                ),
                const SizedBox(height: 8), 
                // boton de whatsapp al cliente
                OutlinedButton( 
                  onPressed: hasPhone // solo si hay teléfono
                      ? () => _contactClient(context, ref, visit, ContactChannel.whatsapp) // abre WhatsApp y registra
                      : null, 
                  child: const Text('WhatsApp al cliente'), 
                ),
                const SizedBox(height: 8), 
                // boton de llamar a la oficina
                OutlinedButton( 
                  onPressed: settings.officePhone.isEmpty ? null : () => _callOffice(context, ref, visit, settings.officePhone), 
                  child: const Text('Llamar a la oficina'), 
                ),
                // si el lugar no tiene teléfono de contacto
                if (!hasPhone) 
                  const Padding( 
                    padding: EdgeInsets.only(top: 8), 
                    child: Text( 
                      'Este lugar no tiene teléfono de contacto.', 
                      style: TextStyle(color: AppColors.gris600, fontSize: 12), 
                    ),
                  ),
              ],
            ),
          ),
          // franja blanca de abajo 
          Container( 
            color: Colors.white, 
            padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottom), 
            child: SlideToConfirm( 
              enabled: status.canLeave, // se activa solo cuando se cumplen las tres condiciones
              label: 'Desliza: No me atendieron', 
              onConfirmed: () => _confirm(context, ref), // al completarlo, cierra la visita
            ),
          ),
        ],
      ),
    );
  }
}

/// Tarjeta con la cuenta regresiva grande.
class _CountdownCard extends StatelessWidget { 
  const _CountdownCard({ 
    required this.status, 
    required this.baseMin,
    required this.perKm, // minutos por km
    required this.clock, // el tiempo que falta mm:ss
  });

  final NoAnswerStatus status; 
  final int baseMin; 
  final int perKm; 
  final String clock; 

    // ---- _CountdownCard ----
  @override
  Widget build(BuildContext context) { // dibuja la tarjeta
    return AppCard( // la caja compartida
      padding: const EdgeInsets.all(20), // margen interno más grande
      child: Column( // textos uno debajo de otro
        children: [
          Text( // título pequeño
            status.timeDone ? 'Tiempo cumplido' : 'Tiempo de espera', // cambia al terminar
            style: const TextStyle(color: AppColors.gris600, fontWeight: FontWeight.w600), // gris
          ),
          const SizedBox(height: 4), // espacio vertical
          Text( // la cuenta regresiva
            clock, // mm:ss
            style: TextStyle( // estilo grande
              fontSize: 56, // tamaño
              fontWeight: FontWeight.w700, // negritas
              color: status.timeDone ? AppColors.ok : AppColors.navy900, // verde al terminar, navy mientras corre
            ),
          ),
          const SizedBox(height: 4), // espacio vertical
          Text( // cómo se calculó la espera
            '$baseMin min base + ${_kmLabel(status.km)} km x $perKm min = ${status.wait.inMinutes} min', // ej. "10 min base + 5 km × 1 min = 15 min"
            textAlign: TextAlign.center, // centrado
            style: const TextStyle(color: AppColors.gris600, fontSize: 12), // gris y pequeño
          ),
        ],
      ),
    );
  }
}

/// Tarjeta con los tres requisitos para poder irse.
class _RequirementsCard extends StatelessWidget { 
  const _RequirementsCard({required this.status}); 

  // el estado calculado
  final NoAnswerStatus status; 

    // ---- _RequirementsCard ----
  @override
  Widget build(BuildContext context) { // dibuja la tarjeta
    return AppCard( // la caja compartida
      child: Column( // filas una debajo de otra
        crossAxisAlignment: CrossAxisAlignment.start, // alineadas a la izquierda
        children: [
          const Text( // título de la tarjeta
            'Para poder irte necesitas', // texto
            style: TextStyle(fontWeight: FontWeight.w700), // negritas
          ),
          const SizedBox(height: 8), // espacio vertical
          if (status.clientContactsNeeded > 0) _RequirementRow( // primer requisito (si hay a quién llamar)
            label: 'Contactar al cliente', // texto
            detail: '${status.clientContacts}/${status.clientContactsNeeded}', // ej. "0/1"
            done: status.clientOk, // ¿cumplido?
          ),
          if (status.officeCallsNeeded > 0) _RequirementRow( // segundo requisito (si hay teléfono de la oficina)
            label: 'Llamar a la oficina', // texto
            detail: '${status.officeCalls}/${status.officeCallsNeeded}', // ej. "1/1"
            done: status.officeOk, // ¿cumplido?
          ),
          _RequirementRow( // tercer requisito
            label: 'Esperar el tiempo', // texto
            detail: status.timeDone ? 'Listo' : 'En curso', // estado en palabras
            done: status.timeDone, // ¿cumplido?
          ),
        ],
      ),
    );
  }
}

/// Una fila, palomita verde si está cumplido, gris si no, texto y detalle.
class _RequirementRow extends StatelessWidget { 
  const _RequirementRow({ 
    required this.label, 
    required this.detail, 
    required this.done, 
  });

  final String label; 
  final String detail; 
  final bool done; // true = cumplido

  @override
  Widget build(BuildContext context) { 
    return Padding( 
      padding: const EdgeInsets.symmetric(vertical: 6), 
      child: Row( 
        children: [
          Icon( 
            done ? Icons.check_circle : Icons.radio_button_unchecked, 
            size: 20, 
            color: done ? AppColors.ok : AppColors.gris400, 
          ),
          const SizedBox(width: 10), 
          Expanded(child: Text(label)), 
          Text( 
            detail, 
            style: const TextStyle( 
              fontSize: 13, 
              fontWeight: FontWeight.w600, // seminegritas 
              color: AppColors.gris600, 
            ),
          ),
        ],
      ),
    );
  }
}
