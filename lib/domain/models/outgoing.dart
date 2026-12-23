/// Una acción de la cola, lista para mandarse (POST /events).
class OutgoingEvent {
  const OutgoingEvent({
    required this.uuid,
    required this.type,
    required this.occurredAt,
    this.visitId,
    this.payload = const {},
  });

  final String uuid; // el servidor lo usa para no registrar dos veces lo mismo
  final String type;
  final int? visitId;
  final DateTime occurredAt; // UTC: la hora en que pasó, no la del envío
  final Map<String, dynamic> payload;

  Map<String, dynamic> toJson() => {
        'uuid': uuid,
        'type': type,
        'visit_id': visitId,
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        'payload': payload,
      };
}

/// Una foto, video o firma por subir (POST /visits/{id}/media).
class OutgoingMedia {
  const OutgoingMedia({
    required this.uuid,
    required this.visitId,
    required this.kind,
    required this.path,
    required this.takenAt,
    this.eventUuid,
    this.wifiOnly = false,
  });

  final String uuid;
  final int visitId;
  final String kind; // el código del tipo de archivo (`MediaKind.code`)
  final String path; // dónde está en el teléfono
  final DateTime takenAt; // UTC
  final String? eventUuid; // la acción a la que pertenece (la solicitud, el reporte de daño...)
  final bool wifiOnly; // los videos esperan Wi-Fi

  OutgoingMedia withPath(String newPath) => OutgoingMedia(
      uuid: uuid, visitId: visitId, kind: kind, path: newPath, takenAt: takenAt, eventUuid: eventUuid, wifiOnly: wifiOnly);
}

/// Una acción que el servidor no quiso registrar, con el motivo ya en español.
typedef RejectedEvent = ({String uuid, String code, String message});

/// Lo que respondió el servidor a un lote de acciones.
class EventsReply {
  const EventsReply({required this.received, required this.rejected});

  final Set<String> received; // registradas ahora o en un envío anterior
  final List<RejectedEvent> rejected;
}
