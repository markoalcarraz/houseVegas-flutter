import 'package:flutter/material.dart';

import '../data/local/db.dart';
import '../domain/money.dart';
import '../domain/rules.dart';

class RoomFormPage extends StatefulWidget {
  const RoomFormPage({super.key, required this.db, this.room});
  final AppDb db;
  final Room? room;

  @override
  State<RoomFormPage> createState() => _RoomFormPageState();
}

class _RoomFormPageState extends State<RoomFormPage> {
  final _form = GlobalKey<FormState>();
  late int _floor = widget.room?.floor ?? 1;
  late final _code = TextEditingController(text: widget.room?.code);
  late final _type = TextEditingController(text: widget.room?.type);
  late final _monthly = _money(widget.room?.monthlyRateCents);
  late final _nightly = _money(widget.room?.nightlyRateCents);
  late final _hourly = _money(widget.room?.hourlyRateCents);
  late final _notes = TextEditingController(text: widget.room?.notes);

  static TextEditingController _money(int? c) =>
      TextEditingController(text: c == null ? '' : (c / 100).toStringAsFixed(2));

  static String? _validMoney(String? v) {
    try {
      parseSoles(v ?? '');
      return null;
    } on FormatException {
      return 'Monto inválido';
    }
  }

  @override
  void dispose() {
    for (final c in [_code, _type, _monthly, _nightly, _hourly, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    try {
      await widget.db.saveRoom(
        id: widget.room?.id,
        floor: _floor,
        code: _code.text,
        type: _type.text,
        monthlyRateCents: parseSoles(_monthly.text),
        nightlyRateCents: parseSoles(_nightly.text),
        hourlyRateCents: parseSoles(_hourly.text),
        notes: _notes.text,
      );
      if (mounted) Navigator.pop(context);
    } on DomainException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget money(TextEditingController c, String label) => TextFormField(
          controller: c,
          decoration: InputDecoration(labelText: label, prefixText: 'S/ '),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: _validMoney,
        );
    return Scaffold(
      appBar: AppBar(title: Text(widget.room == null ? 'Nueva habitación' : 'Editar ${widget.room!.code}')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<int>(
              initialValue: _floor,
              decoration: const InputDecoration(labelText: 'Piso'),
              items: [
                for (var f = 1; f <= floorCount; f++)
                  DropdownMenuItem(value: f, child: Text('Piso $f')),
              ],
              onChanged: (v) => setState(() => _floor = v!),
            ),
            TextFormField(
              controller: _code,
              decoration: const InputDecoration(labelText: 'Código (ej. 301)'),
              textCapitalization: TextCapitalization.characters,
              validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null,
            ),
            TextFormField(
              controller: _type,
              decoration: const InputDecoration(labelText: 'Tipo (simple, doble, suite…)'),
            ),
            money(_monthly, 'Tarifa mensual'),
            money(_nightly, 'Tarifa por noche'),
            money(_hourly, 'Tarifa por hora'),
            TextFormField(
              controller: _notes,
              decoration: const InputDecoration(labelText: 'Notas'),
              maxLines: 3,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save),
              label: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
  }
}
