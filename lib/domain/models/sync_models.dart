/// Una acción o un archivo que sigue en el teléfono, como lo ve el técnico.
class SyncEntry {
  const SyncEntry({required this.label, required this.at, this.visitId, this.message});

  final String label; // 'Llegaste', 'Foto'...
  final DateTime at; // UTC
  final int? visitId;
  final String? message; // por qué el sistema no lo aceptó
}

/// Lo que falta por enviar y lo que el sistema no aceptó.
class SyncSummary {
  const SyncSummary({this.actions = const [], this.photos = const [], this.videos = const [], this.rejected = const []});

  static const empty = SyncSummary();

  final List<SyncEntry> actions;
  final List<SyncEntry> photos; // y firmas
  final List<SyncEntry> videos; // esperan Wi-Fi
  final List<SyncEntry> rejected; // el técnico todavía no ve el motivo

  int get pending => actions.length + photos.length + videos.length;
  bool get isEmpty => pending == 0 && rejected.isEmpty;

  /// '2 acciones, 1 foto y 1 video'. Vacío si no falta nada.
  String get pendingLabel {
    String part(int n, String one, String many) => n == 1 ? '1 $one' : '$n $many';
    final parts = [
      if (actions.isNotEmpty) part(actions.length, 'acción', 'acciones'),
      if (photos.isNotEmpty) part(photos.length, 'foto', 'fotos'),
      if (videos.isNotEmpty) part(videos.length, 'video', 'videos'),
    ];
    if (parts.length < 2) return parts.join();
    return '${parts.sublist(0, parts.length - 1).join(', ')} y ${parts.last}';
  }
}
