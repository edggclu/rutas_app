import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Un recuadro para firmar con el dedo. Avisa con [onChanged] cuando hay (o ya no hay) una firma;
/// un toque suelto no cuenta. Quien lo usa pide la imagen con [SignaturePadState.toPng].
class SignaturePad extends StatefulWidget {
  const SignaturePad({super.key, required this.onChanged});

  final ValueChanged<bool> onChanged;

  @override
  State<SignaturePad> createState() => SignaturePadState();
}

class SignaturePadState extends State<SignaturePad> {
  static const _minLength = 40.0; // trazo mínimo para que cuente como firma
  final List<List<Offset>> _strokes = [];
  bool _signed = false;

  double get _length {
    var total = 0.0;
    for (final s in _strokes) {
      for (var i = 1; i < s.length; i++) {
        total += (s[i] - s[i - 1]).distance;
      }
    }
    return total;
  }

  void _update(VoidCallback change) {
    setState(change);
    final signed = _length >= _minLength;
    if (signed != _signed) widget.onChanged(_signed = signed);
  }

  void clear() => _update(_strokes.clear);

  /// La firma como imagen PNG con fondo blanco, del tamaño del recuadro.
  Future<Uint8List> toPng() async {
    final size = context.size!;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
    _StrokesPainter(_strokes).paint(canvas, size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(size.width.round(), size.height.round());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    return bytes!.buffer.asUint8List();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onPanStart: (d) => _update(() => _strokes.add([d.localPosition])),
        onPanUpdate: (d) => _update(() => _strokes.last.add(d.localPosition)),
        child: ClipRect(child: CustomPaint(painter: _StrokesPainter(_strokes), size: Size.infinite)),
      );
}

class _StrokesPainter extends CustomPainter {
  const _StrokesPainter(this.strokes);

  final List<List<Offset>> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = AppColors.navy900
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final s in strokes) {
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (final p in s.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, pen);
    }
  }

  @override
  bool shouldRepaint(_StrokesPainter oldDelegate) => true; // la lista de trazos es la misma y va creciendo
}
