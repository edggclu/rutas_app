import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../domain/models/sync_models.dart';
import '../../providers/route_providers.dart';
import '../../providers/sync_providers.dart';
import 'sync_screen.dart';

/// Una línea en Mi día con lo que todavía no llega al sistema. Si todo está al día, no ocupa lugar.
class SyncBanner extends ConsumerWidget {
  const SyncBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(syncSummaryProvider);
    final status = ref.watch(syncProvider);
    final saved = ref.watch(myDayBaseProvider).value?.savedCopy ?? false;
    final text = _text(status, summary, saved);
    if (text == null) return const SizedBox.shrink();
    final rejected = summary.rejected.isNotEmpty;
    final (icon, color, soft) = rejected
        ? (Icons.error_outline, AppColors.rojoOscuro, AppColors.rojoSuave)
        : status == SyncStatus.sending
            ? (Icons.cloud_upload_outlined, AppColors.info, AppColors.infoSuave)
            : (Icons.cloud_off_outlined, AppColors.alerta, AppColors.alertaSuave);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      constraints: const BoxConstraints(minHeight: 48),
      decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13, color: AppColors.gris900))),
          if (!summary.isEmpty)
            TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SyncScreen())),
              child: const Text('Ver'),
            ),
        ],
      ),
    );
  }

  static String? _text(SyncStatus status, SyncSummary s, bool savedCopy) {
    if (s.rejected.isNotEmpty) {
      return s.rejected.length == 1 ? '1 registro no se aceptó' : '${s.rejected.length} registros no se aceptaron';
    }
    if (s.pending == 0) return savedCopy ? 'Sin conexión. Ves lo último que se guardó.' : null;
    if (status == SyncStatus.offline) return 'Sin señal · Por enviar: ${s.pendingLabel}';
    if (status == SyncStatus.waiting) return 'El sistema no responde, se reintenta solo · Por enviar: ${s.pendingLabel}';
    if (status == SyncStatus.sending) return 'Enviando ${s.pendingLabel}';
    if (s.pending == s.videos.length) return s.videos.length == 1 ? '1 video espera Wi-Fi' : '${s.videos.length} videos esperan Wi-Fi';
    return 'Por enviar: ${s.pendingLabel}';
  }
}
