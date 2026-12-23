import 'package:flutter/material.dart';

import '../../../core/widgets/input_formatters.dart';
import '../../../domain/format.dart';
import '../../../domain/models/models.dart';

/// Fila de material: nombre, botón −, cantidad editable y botón +.
class UsedMaterialRow extends StatefulWidget { // con estado: la cantidad cambia
  const UsedMaterialRow({super.key, required this.item, required this.onChanged}); // constructor

  final ChecklistItem item; // el renglón de material
  final ValueChanged<num> onChanged; // avisa la nueva cantidad usada

  @override
  State<UsedMaterialRow> createState() => _UsedMaterialRowState(); // crea el estado
}

class _UsedMaterialRowState extends State<UsedMaterialRow> { // el estado de la fila
  late final TextEditingController _ctrl = TextEditingController( // controla el campo de cantidad
      text: formatNumber(widget.item.quantity ?? 0)); // empieza igual a lo planeado

  @override
  void dispose() { // al cerrar
    _ctrl.dispose(); // libera el controlador
    super.dispose(); // termina de limpiar
  }

  num get _current => num.tryParse(_ctrl.text.trim().replaceAll(',', '.')) ?? 0; // cantidad escrita (0 si no es número)

  void _set(num v) { // cambia la cantidad con los botones
    final value = v < 0 ? 0 : v; // nunca baja de cero
    _ctrl.text = formatNumber(value); // actualiza el campo
    widget.onChanged(value); // avisa a la pantalla
  }

  @override
  Widget build(BuildContext context) { // dibuja la fila
    return Padding( // margen vertical
      padding: const EdgeInsets.symmetric(vertical: 4), // 4 arriba y abajo
      child: Row( // elementos en horizontal
        children: [
          Expanded(child: Text(widget.item.text)), // nombre del material
          IconButton( // botón −
            onPressed: () => _set(_current - 1), // resta uno
            icon: const Icon(Icons.remove_circle_outline), // ícono
          ),
          SizedBox( // ancho fijo para el campo
            width: 64, // ancho
            child: TextField( // cantidad editable
              controller: _ctrl, // su controlador
              textAlign: TextAlign.center, // centrado
              keyboardType: const TextInputType.numberWithOptions(decimal: true), // teclado numérico
              inputFormatters: decimalInput, // no deja escribir letras
              onChanged: (_) => widget.onChanged(_current), // avisa lo escrito
            ),
          ),
          IconButton( // botón +
            onPressed: () => _set(_current + 1), // suma uno
            icon: const Icon(Icons.add_circle_outline), // ícono
          ),
        ],
      ),
    );
  }
}
