import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/sync_scheduler.dart';
import '../application/sync_service.dart';
import '../data/local/media/photo_shrinker.dart';
import '../data/network_info.dart';
import '../domain/event_labels.dart';
import '../domain/events/event_data.dart';
import '../domain/models/media_item.dart';
import '../domain/models/payload.dart';
import '../domain/models/sync_models.dart';
import 'infra_providers.dart';
import 'notifications_providers.dart';
import 'route_providers.dart';
import 'session_provider.dart';
import 'storage_providers.dart';

export '../application/sync_scheduler.dart' show SyncStatus;

final networkInfoProvider = Provider<NetworkInfo>((ref) => DeviceNetworkInfo()); // en tests se sustituye

final syncServiceProvider = Provider<SyncService>((ref) => SyncService(
      outbox: ref.watch(outboxRepositoryProvider),
      media: ref.watch(mediaRepositoryProvider),
      remote: ref.watch(syncRepositoryProvider),
      onWifi: ref.watch(networkInfoProvider).onWifi,
      shrinkPhoto: shrinkPhoto,
    ));

/// El envío automático de quien tiene la sesión abierta. Vive mientras alguien lo observe (las
/// pestañas de la app) y su valor es cómo va.
class SyncController extends Notifier<SyncStatus> {
  SyncScheduler? _scheduler;

  @override
  SyncStatus build() {
    final hasSession = ref.watch(sessionProvider.select((s) => s != null));
    if (!hasSession || ref.watch(isDemoProvider)) {
      _scheduler = null;
      return SyncStatus.off;
    }
    final service = ref.watch(syncServiceProvider);
    final outbox = ref.watch(outboxRepositoryProvider);
    final media = ref.watch(mediaRepositoryProvider);
    final scheduler = SyncScheduler(
      run: service.run,
      nextGraceEnd: outbox.nextGraceEnd,
      onStatus: (s) => state = s,
      onChanged: refreshDay,
    );
    _scheduler = scheduler;

    // Solo despierta con algo nuevo: los cambios de estado que hace el propio envío no cuentan.
    var lastSeq = 0;
    final actions = outbox.watchAll().listen((rows) {
      final seq = rows.isEmpty ? 0 : rows.last.seq;
      if (seq > lastSeq) scheduler.poke();
      lastSeq = seq;
    });
    final known = <String>{};
    final files = media.watchOpen().listen((rows) {
      final fresh = [for (final r in rows) if (known.add(r.uuid)) r];
      if (fresh.isNotEmpty) scheduler.poke();
    });
    final network = ref.watch(networkInfoProvider).changes.listen((_) {
      scheduler.wake();
      if (ref.read(myDayBaseProvider).value?.savedCopy ?? false) refreshDay(); // lo que se ve es de antes
    });
    ref.onDispose(() {
      scheduler.dispose();
      actions.cancel();
      files.cancel();
      network.cancel();
    });
    Future.microtask(scheduler.wake); // lo que quedó de la última vez
    return SyncStatus.idle;
  }

  /// Intenta enviar ya (la app volvió a primer plano, o jalaron para actualizar).
  void wake() => _scheduler?.wake();

  /// El técnico decidió no esperar Wi-Fi para los videos.
  Future<void> sendVideosNow() async {
    if (_scheduler == null) return;
    final service = ref.read(syncServiceProvider);
    await service.run(); // si ya había un envío en curso, primero termina ese
    await service.run(videosWithMobileData: true);
    wake(); // deja el estado y el siguiente intento como corresponde
  }

  /// Ya vio lo que el sistema no aceptó: deja de avisar.
  Future<void> markRejectedSeen() async {
    await ref.read(outboxRepositoryProvider).markRejectedSeen();
    await ref.read(mediaRepositoryProvider).markRejectedSeen();
  }

  /// Vuelve a pedir lo que pudo cambiar en la oficina.
  void refreshDay() {
    ref.invalidate(myDayBaseProvider);
    ref.invalidate(notificationsProvider);
  }
}

final syncProvider = NotifierProvider<SyncController, SyncStatus>(SyncController.new);

final _openActionsProvider = StreamProvider<List<({String state, SyncEntry entry})>>((ref) =>
    ref.watch(outboxRepositoryProvider).watchAll().map((rows) => [
          for (final r in rows)
            if (r.state != 'sent' && r.state != 'rejected_seen')
              (
                state: r.state,
                entry: SyncEntry(
                  label: eventLabel(EventData.parse(r.type, decodePayload(r.payloadJson))),
                  at: r.occurredAtUtc.toUtc(),
                  visitId: r.visitId,
                  message: r.state == 'rejected' ? r.lastError : null,
                ),
              ),
        ]));

final _openMediaProvider = StreamProvider<List<({bool rejected, bool video, SyncEntry entry})>>((ref) =>
    ref.watch(mediaRepositoryProvider).watchOpen().map((rows) => [
          for (final r in rows)
            if (r.state != 'rejected_seen')
              (
                rejected: r.state == 'rejected',
                video: MediaKind.tryFromCode(r.kind)?.isVideo ?? false,
                entry: SyncEntry(
                  label: (MediaKind.tryFromCode(r.kind) ?? MediaKind.progress).label,
                  at: r.createdAtUtc.toUtc(),
                  visitId: r.visitId,
                  message: r.state == 'rejected' ? r.lastError : null,
                ),
              ),
        ]));

/// Lo que sigue en el teléfono sin llegar al sistema. En la demostración siempre está vacío.
final syncSummaryProvider = Provider<SyncSummary>((ref) {
  if (ref.watch(isDemoProvider) || ref.watch(sessionProvider) == null) return SyncSummary.empty;
  final actions = ref.watch(_openActionsProvider).value ?? const [];
  final media = ref.watch(_openMediaProvider).value ?? const [];
  return SyncSummary(
    actions: [for (final a in actions) if (a.state != 'rejected') a.entry],
    photos: [for (final m in media) if (!m.rejected && !m.video) m.entry],
    videos: [for (final m in media) if (!m.rejected && m.video) m.entry],
    rejected: [
      for (final a in actions) if (a.state == 'rejected') a.entry,
      for (final m in media) if (m.rejected) m.entry,
    ],
  );
});
