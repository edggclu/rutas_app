import 'dart:io';
import 'dart:isolate';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// Reduce una foto que el servidor rechazó por pesada: 1280 px de ancho y menos calidad. Devuelve la
/// ruta del archivo nuevo, o null si no se pudo leer la imagen. No toca el original.
Future<String?> shrinkPhoto(String path) => Isolate.run(() async { // en otro hilo: la pantalla no se traba
      final img.Image? photo;
      try {
        photo = img.decodeImage(await File(path).readAsBytes());
      } on Exception {
        return null;
      }
      if (photo == null) return null;
      final small = photo.width > 1280 ? img.copyResize(photo, width: 1280) : photo;
      final target = '${p.withoutExtension(path)}_s.jpg';
      await File(target).writeAsBytes(img.encodeJpg(small, quality: 55), flush: true);
      return target;
    });
