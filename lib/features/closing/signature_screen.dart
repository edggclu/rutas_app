import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_header.dart';
import '../../core/widgets/signature_pad.dart';
import '../../core/widgets/toast.dart';

/// Donde firma quien recibe el trabajo. Va aparte para que tenga espacio y no se mueva la lista al
/// dibujar. Devuelve la imagen de la firma, o null si se regresa sin firmar.
class SignatureScreen extends StatefulWidget {
  const SignatureScreen({super.key, required this.folio, required this.name});

  final String folio;
  final String name; // quien recibe ('' si todavía no se escribe)

  @override
  State<SignatureScreen> createState() => _SignatureScreenState();
}

class _SignatureScreenState extends State<SignatureScreen> {
  final _pad = GlobalKey<SignaturePadState>();
  bool _signed = false;

  Future<void> _done() async {
    final navigator = Navigator.of(context); // se guardan antes del await
    final messenger = ScaffoldMessenger.of(context);
    try {
      navigator.pop<Uint8List>(await _pad.currentState!.toPng());
    } catch (_) {
      messenger.toast('No se pudo guardar la firma. Intenta de nuevo.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      body: Column(
        children: [
          AppHeader(subtitle: widget.folio, title: 'Firma de quien recibe', onBack: () => Navigator.of(context).pop()),
          Expanded(
            child: Container(
              margin: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.gris400),
              ),
              child: Stack(
                children: [
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: 32,
                    child: Column(
                      children: [
                        Container(height: 1, color: AppColors.gris400),
                        const SizedBox(height: 6),
                        Text(
                          widget.name.isEmpty ? 'Recibí el trabajo' : '${widget.name} · Recibí el trabajo',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 13, color: AppColors.gris600),
                        ),
                      ],
                    ),
                  ),
                  Positioned.fill(child: SignaturePad(key: _pad, onChanged: (v) => setState(() => _signed = v))),
                ],
              ),
            ),
          ),
          Container(
            color: Colors.white,
            padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottom),
            child: Row(
              children: [
                Expanded(child: OutlinedButton(onPressed: () => _pad.currentState?.clear(), child: const Text('Borrar'))),
                const SizedBox(width: 12),
                Expanded(child: FilledButton(onPressed: _signed ? _done : null, child: const Text('Listo'))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
