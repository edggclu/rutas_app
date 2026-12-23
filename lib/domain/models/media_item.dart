import 'payload.dart';

/// Tipo de foto o video.
enum MediaKind { // los tipos que existen
  progress('progress'), // avance del trabajo
  finalPhoto('final'), // «Así quedó»: el trabajo terminado
  signature('signature'), // firma de quien recibió
  warranty('warranty'), // foto de la falla en una garantía
  warrantySerial('warranty_serial'), // foto de la etiqueta con el número de serie
  damage('damage'), // daño a la propiedad o incidente
  request('request'), // foto de una solicitud para después
  cablingVideo('cabling_video'); // video del cableado antes de cerrar el plafón

  const MediaKind(this.code); // constructor de cada opción
  final String code; // texto que se guarda en la base y viaja al servidor
  /// Cómo se lee en la pantalla de lo que falta por enviar.
  String get label => switch (this) {
        progress => 'Foto de avance',
        finalPhoto => 'Foto de cómo quedó',
        signature => 'Firma',
        warranty || warrantySerial => 'Foto de la garantía',
        damage => 'Foto del daño',
        request => 'Foto de una solicitud',
        cablingVideo => 'Video del cableado',
      };

  static MediaKind? tryFromCode(String? c) => lookup(values, c, (v) => v.code); // null si no existe
  bool get isVideo => this == MediaKind.cablingVideo; // los demás tipos son fotos
}

/// Una foto o video de una visita, tal como lo necesitan las pantallas.
class MediaItem { // sin nada de Drift
  const MediaItem({ // constructor
    required this.id, // identificador único
    required this.kind, // tipo
    required this.localPath, // dónde está guardado en el teléfono
    required this.sent, // ¿ya se subió al servidor?
    this.error, // por qué el sistema no lo aceptó (null = no hubo problema)
  });

  final String id; // identificador único
  final MediaKind kind; // tipo
  final String localPath; // ruta del archivo en el teléfono
  final bool sent; // true = ya se subió
  final String? error; // lo que respondió el sistema al rechazarlo
}