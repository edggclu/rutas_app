import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_header.dart';
import '../../core/widgets/input_formatters.dart';
import '../../core/widgets/toast.dart';
import '../../core/widgets/unsaved_guard.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/media_item.dart';
import '../../domain/models/models.dart';
import '../../domain/rules/closing.dart';
import '../../domain/rules/extras.dart';
import '../../domain/rules/visit_state.dart';
import '../../providers/route_providers.dart';
import '../media/media_strip.dart';
import '../shared/run_undoable.dart';
import '../site/capture_photo.dart';
import 'signature_screen.dart';
import 'widgets/used_material_row.dart';

/// C6 · Terminé el trabajo: solo pide lo que este trabajo necesita. Los extras los confirma alguien
/// del lugar, el material dice cuánto se usó, y el tipo de servicio decide si hace falta la foto de
/// cómo quedó y el nombre o la firma de quien recibe.
class FinishScreen extends ConsumerStatefulWidget {
  const FinishScreen({super.key, required this.visit});

  final Visit visit;

  @override
  ConsumerState<FinishScreen> createState() => _FinishScreenState();
}

class _FinishScreenState extends ConsumerState<FinishScreen> {
  final _extrasName = TextEditingController();
  final _extrasRole = TextEditingController();
  final _name = TextEditingController();
  final _role = TextEditingController();
  late final List<ChecklistItem> _materials = widget.visit.checklist.materials;
  late final Map<int, num> _used = {for (final i in _materials) i.id: i.quantity ?? 0}; // empieza igual a lo planeado
  Uint8List? _signature;
  bool _nobody = false; // no hay quien reciba
  bool _saving = false;

  Job get _job => widget.visit.job;

  @override
  void dispose() {
    for (final c in [_extrasName, _extrasRole, _name, _role]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _dirty =>
      [_extrasName, _extrasRole, _name, _role].any((c) => c.text.trim().isNotEmpty) ||
      _signature != null ||
      _nobody ||
      _materials.any((i) => _used[i.id] != (i.quantity ?? 0));

  Future<void> _photo() async {
    final messenger = ScaffoldMessenger.of(context); // se guarda antes del await
    try {
      await capturePhoto(ref, visitId: widget.visit.id, kind: MediaKind.finalPhoto);
    } catch (_) {
      messenger.toast('No se pudo guardar la foto. Intenta de nuevo.');
    }
  }

  Future<void> _sign() async {
    final png = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(builder: (_) => SignatureScreen(folio: _job.folio, name: _name.text.trim())),
    );
    if (png != null && mounted) setState(() => _signature = png);
  }

  void _samePerson() => setState(() {
        _name.text = _extrasName.text;
        _role.text = _extrasRole.text;
      });

  String? _textOf(TextEditingController c) {
    final text = c.text.trim();
    return text.isEmpty || _nobody ? null : text;
  }

  Future<void> _finish(bool hasExtras) async {
    setState(() => _saving = true);
    final receives = _job.conformity != Conformity.none;
    await runUndoable(
      context,
      ref,
      action: (a) => a.closing.finish(
        visitId: widget.visit.id,
        confirmedBy: hasExtras ? _textOf(_extrasName) : null,
        confirmedRole: hasExtras ? _textOf(_extrasRole) : null,
        receivedBy: receives ? _textOf(_name) : null,
        receivedRole: receives ? _textOf(_role) : null,
        signaturePng: _job.conformity == Conformity.signature && !_nobody ? _signature : null,
        materials: [
          for (final i in _materials)
            MaterialUsed(id: i.id, text: i.text, planned: i.quantity ?? 0, used: _used[i.id] ?? 0, productId: i.productId),
        ],
      ),
      message: 'Marcaste Terminé el trabajo',
      after: AfterSave.popToRoot, // vuelve a Mi día
      onError: () {
        if (mounted) setState(() => _saving = false);
      },
    );
  }

  @override
  Widget build(BuildContext context) => UnsavedGuard(dirty: _dirty && !_saving, child: _form(context));

  Widget _form(BuildContext context) {
    final events = ref.watch(visitEventsProvider).value ?? const <VisitEvent>[];
    final extras = extrasOf(events, widget.visit.id);
    final media = ref.watch(mediaForVisitProvider(widget.visit.id)).value ?? const <MediaItem>[];
    final photos = [for (final m in media) if (m.kind == MediaKind.finalPhoto) m];
    final contact = widget.visit.place.contact?.name;
    final missing = FinishForm(
      conformity: _job.conformity,
      requiresFinalPhoto: _job.requiresFinalPhoto,
      hasExtras: extras.isNotEmpty,
      finalPhotos: photos.length,
      receivedBy: _name.text,
      signed: _signature != null,
      nobodyReceives: _nobody,
      extrasConfirmedBy: _extrasName.text,
    ).missing;
    final bottom = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      body: Column(
        children: [
          AppHeader(
            subtitle: _job.folio,
            title: 'Terminé el trabajo',
            onBack: () => Navigator.of(context).maybePop(), // pregunta si hay cambios
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (extras.isNotEmpty) ..._extrasSection(extras, contact),
                if (_materials.isNotEmpty) ...[
                  const _Title('Material usado hoy'),
                  for (final i in _materials)
                    UsedMaterialRow(item: i, onChanged: (v) => setState(() => _used[i.id] = v)),
                  const SizedBox(height: 20),
                ],
                if (_job.requiresFinalPhoto) ...[
                  const _Title('Cómo quedó'),
                  OutlinedButton.icon(
                    onPressed: _photo,
                    icon: const Icon(Icons.photo_camera),
                    label: Text(photos.isEmpty ? 'Tomar foto de cómo quedó' : 'Tomar otra foto (${photos.length})'),
                  ),
                  if (photos.isNotEmpty) ...[const SizedBox(height: 10), MediaStrip(items: photos)],
                  const SizedBox(height: 20),
                ],
                if (_job.conformity != Conformity.none) ..._receiverSection(extras.isNotEmpty, contact),
              ],
            ),
          ),
          Container(
            color: Colors.white,
            padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (missing != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(missing.message, style: const TextStyle(color: AppColors.alerta, fontSize: 12)),
                  ),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: missing == null && !_saving ? () => _finish(extras.isNotEmpty) : null,
                    child: const Text('Confirmar cierre'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _extrasSection(List<ExtraEntry> extras, String? contact) => [
        const _Title('Extras'),
        for (final x in extras)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Expanded(child: Text(x.label)), // ej. "1 x Cámara IP 4 MP"
                if (x.notInstalled)
                  const Text('No se instaló',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.alerta)),
              ],
            ),
          ),
        if (!_nobody) ...[
          const SizedBox(height: 10),
          _field(_extrasName, 'Confirmó (nombre)', max: 80, helper: contact == null ? null : 'Contacto autorizado: $contact'),
          const SizedBox(height: 10),
          _field(_extrasRole, 'Cargo de quien confirma (opcional)', max: 60),
        ],
        const SizedBox(height: 20),
      ];

  List<Widget> _receiverSection(bool hasExtras, String? contact) => [
        const _Title('Quién recibe el trabajo'),
        CheckboxListTile(
          value: _nobody,
          onChanged: (v) => setState(() => _nobody = v ?? false),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('No hay quien reciba'),
          subtitle: const Text('La visita se cierra y Administración lo revisa.',
              style: TextStyle(fontSize: 12, color: AppColors.gris600)),
        ),
        if (!_nobody) ...[
          if (hasExtras && _extrasName.text.trim().isNotEmpty && _name.text != _extrasName.text)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: _samePerson, child: const Text('Recibe la misma persona')),
            ),
          const SizedBox(height: 6),
          _field(_name, 'Nombre de quien recibe', max: 80, helper: contact == null ? null : 'Contacto del lugar: $contact'),
          const SizedBox(height: 10),
          _field(_role, 'Cargo (opcional)', max: 60),
          if (_job.conformity == Conformity.signature) ...[
            const SizedBox(height: 12),
            if (_signature != null)
              Container(
                height: 120,
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.gris200),
                ),
                child: Image.memory(_signature!, fit: BoxFit.contain, semanticLabel: 'Firma de quien recibe'),
              ),
            OutlinedButton.icon(
              onPressed: _sign,
              icon: const Icon(Icons.draw_outlined),
              label: Text(_signature == null ? 'Firmar' : 'Firmar otra vez'),
            ),
          ],
        ],
      ];

  Widget _field(TextEditingController c, String label, {required int max, String? helper}) => TextField(
        controller: c,
        onChanged: (_) => setState(() {}), // revisa si ya se puede cerrar
        inputFormatters: shortText(max),
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(labelText: label, helperText: helper),
      );
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      );
}
