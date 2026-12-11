import 'package:flutter/material.dart';

import '../data/remote/api.dart';
import '../domain/money.dart';
import '../domain/rules.dart';

/// Runs [action], showing domain/API errors as a snackbar. Returns true on success.
Future<bool> guarded(BuildContext context, Future<void> Function() action, {String? success}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
    if (success != null) messenger.showSnackBar(SnackBar(content: Text(success)));
    return true;
  } on DomainException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
  return false;
}

Future<bool> confirm(BuildContext context, String title, {String ok = 'Aceptar', String? body}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: body == null ? null : Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
        ],
      ),
    ) ==
    true;

class MoneyField extends StatelessWidget {
  const MoneyField({super.key, required this.controller, required this.label, this.required = false});
  final TextEditingController controller;
  final String label;
  final bool required;

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: controller,
        decoration: InputDecoration(labelText: label, prefixText: 'S/ '),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        validator: (v) {
          try {
            final c = parseSoles(v ?? '');
            if (required && (c == null || c <= 0)) return 'Ingresa un monto';
            return null;
          } on FormatException {
            return 'Monto inválido';
          }
        },
      );
}

TextEditingController moneyController(int? cents) =>
    TextEditingController(text: cents == null ? '' : (cents / 100).toStringAsFixed(2));

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 4),
        child: Row(children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
          ?trailing,
        ]),
      );
}

/// Date (+ optional time) picker as a list tile.
class DateTimeTile extends StatelessWidget {
  const DateTimeTile({super.key, required this.label, required this.value, required this.onChanged,
      this.withTime = true, this.clearable = false});
  final String label;
  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  final bool withTime;
  final bool clearable;

  @override
  Widget build(BuildContext context) {
    final v = value;
    String two(int n) => n.toString().padLeft(2, '0');
    final text = v == null
        ? 'Sin fecha'
        : '${two(v.day)}/${two(v.month)}/${v.year}${withTime ? ' ${two(v.hour)}:${two(v.minute)}' : ''}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(text),
      trailing: clearable && v != null
          ? IconButton(tooltip: 'Quitar', icon: const Icon(Icons.clear), onPressed: () => onChanged(null))
          : const Icon(Icons.calendar_today),
      onTap: () async {
        final base = v ?? DateTime.now();
        final d = await showDatePicker(
            context: context, initialDate: base, firstDate: DateTime(2020), lastDate: DateTime(2100));
        if (d == null || !context.mounted) return;
        if (!withTime) return onChanged(DateTime(d.year, d.month, d.day));
        final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(base));
        onChanged(DateTime(d.year, d.month, d.day, t?.hour ?? base.hour, t?.minute ?? base.minute));
      },
    );
  }
}
