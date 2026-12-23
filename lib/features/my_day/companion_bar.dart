import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/slide_to_confirm.dart';
import '../shared/run_undoable.dart';

/// Barra de abajo de la visita para quien solo acompaña: lo único que marca es que se retira.
class CompanionBar extends ConsumerStatefulWidget {
  const CompanionBar({super.key, required this.visitId});

  final int visitId;

  @override
  ConsumerState<CompanionBar> createState() => _CompanionBarState();
}

class _CompanionBarState extends ConsumerState<CompanionBar> {
  final _slideKey = GlobalKey<SlideToConfirmState>();

  Future<void> _leave() => runUndoable(
        context,
        ref,
        action: (a) => a.closing.leaveSite(visitId: widget.visitId),
        message: 'Marcaste que te retiras',
        after: AfterSave.popToRoot,
        onError: () => _slideKey.currentState?.reset(),
      );

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Container(
      color: Colors.white,
      padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Vas como acompañante: la llegada y el cierre los marca el responsable.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.gris600, fontSize: 12),
          ),
          const SizedBox(height: 8),
          SlideToConfirm(
            key: _slideKey,
            color: AppColors.navy500,
            label: 'Desliza: Me retiro',
            onConfirmed: _leave,
          ),
        ],
      ),
    );
  }
}
