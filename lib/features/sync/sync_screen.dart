import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/time/time_utils.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_header.dart';
import '../../domain/models/sync_models.dart';
import '../../providers/route_providers.dart';
import '../../providers/sync_providers.dart';

/// Lo que sigue en el teléfono: lo que el sistema no aceptó (con el motivo), lo que falta por enviar y
/// los videos que esperan Wi-Fi. No hace falta entrar aquí para que se envíe.
class SyncScreen extends ConsumerWidget {
  const SyncScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(syncSummaryProvider);
    final sync = ref.read(syncProvider.notifier);
    final waiting = [...s.actions, ...s.photos];
    return Scaffold(
      body: Column(
        children: [
          AppHeader(
            title: 'Por enviar',
            subtitle: s.pending == 0 ? 'Todo se envió' : 'Se manda solo cuando hay señal',
            onBack: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (s.isEmpty)
                  const Text('No falta nada por enviar.', style: TextStyle(color: AppColors.gris600)),
                if (s.rejected.isNotEmpty) ...[
                  _Group(
                    title: 'No se aceptó',
                    note: 'El sistema no guardó esto. Si hace falta, avisa a la oficina.',
                    entries: s.rejected,
                    color: AppColors.rojoOscuro,
                  ),
                  OutlinedButton(onPressed: sync.markRejectedSeen, child: const Text('Ya lo vi')),
                  const SizedBox(height: 20),
                ],
                if (waiting.isNotEmpty) ...[
                  _Group(title: 'Falta por enviar', note: 'Está guardado en tu teléfono. Se manda en cuanto haya señal.', entries: waiting),
                  const SizedBox(height: 20),
                ],
                if (s.videos.isNotEmpty) ...[
                  _Group(title: 'Videos', note: 'Esperan Wi-Fi para no gastar tus datos.', entries: s.videos),
                  OutlinedButton(onPressed: sync.sendVideosNow, child: const Text('Enviar con mis datos')),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.title, required this.note, required this.entries, this.color = AppColors.gris900});

  final String title;
  final String note;
  final List<SyncEntry> entries;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: color)),
          const SizedBox(height: 2),
          Text(note, style: const TextStyle(fontSize: 12, color: AppColors.gris600)),
          const SizedBox(height: 8),
          AppCard(child: Column(children: [for (final e in entries) _Row(entry: e)])),
          const SizedBox(height: 8),
        ],
      );
}

class _Row extends ConsumerWidget {
  const _Row({required this.entry});

  final SyncEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = entry.visitId;
    final place = id == null ? null : ref.watch(visitByIdProvider(id))?.place.name;
    final message = entry.message;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                if (place != null) Text(place, style: const TextStyle(fontSize: 12, color: AppColors.gris600)),
                if (message != null) Text(message, style: const TextStyle(fontSize: 13, color: AppColors.rojoOscuro)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(formatClock(entry.at), style: const TextStyle(fontSize: 12, color: AppColors.gris600)),
        ],
      ),
    );
  }
}
