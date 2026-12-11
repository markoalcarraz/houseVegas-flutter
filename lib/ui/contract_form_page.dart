import 'package:flutter/material.dart';

import '../data/local/contracts_ops.dart';
import '../data/local/db.dart';
import '../domain/enums.dart';
import '../domain/labels.dart';
import '../domain/money.dart';
import '../domain/rules.dart';
import '../session.dart';
import 'occupants_page.dart';
import 'widgets.dart';

/// New lease (monthly) or stay (nightly / hourly) for a room.
class ContractFormPage extends StatefulWidget {
  const ContractFormPage({super.key, required this.room});
  final Room room;

  @override
  State<ContractFormPage> createState() => _ContractFormPageState();
}

class _ContractFormPageState extends State<ContractFormPage> {
  final _form = GlobalKey<FormState>();
  String? _occupantId;
  late BillingCycle _cycle = widget.room.monthlyRateCents != null || widget.room.nightlyRateCents == null
      ? BillingCycle.monthly
      : BillingCycle.nightly;
  DateTime _start = DateTime.now();
  DateTime? _end;
  bool _checkInNow = true;
  late final _rate = moneyController(_roomRate(_cycle));
  final _deposit = TextEditingController();

  int? _roomRate(BillingCycle c) => switch (c) {
        BillingCycle.monthly => widget.room.monthlyRateCents,
        BillingCycle.nightly => widget.room.nightlyRateCents,
        BillingCycle.hourly => widget.room.hourlyRateCents,
      };

  void _setCycle(BillingCycle c) => setState(() {
        _cycle = c;
        _rate.text = moneyController(_roomRate(c)).text;
        _end = switch (c) {
          BillingCycle.monthly => null,
          BillingCycle.nightly => DateTime(_start.year, _start.month, _start.day + 1, 12),
          BillingCycle.hourly => _start.add(const Duration(hours: 3)),
        };
      });

  @override
  void initState() {
    super.initState();
    _rate.addListener(() => setState(() {})); // live stay total
    if (_cycle != BillingCycle.monthly) _end = DateTime(_start.year, _start.month, _start.day + 1, 12);
  }

  @override
  void dispose() {
    _rate.dispose();
    _deposit.dispose();
    super.dispose();
  }

  int? get _total {
    final rate = parseSolesOrNull(_rate.text);
    if (rate == null || _end == null || !_end!.isAfter(_start) || _cycle == BillingCycle.monthly) return null;
    return rate * stayUnits(_cycle, _start, _end!);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_occupantId == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Elige un ocupante')));
      return;
    }
    final ok = await guarded(
      context,
      () => Session.of(context).db.createContract(
            roomId: widget.room.id,
            occupantId: _occupantId!,
            cycle: _cycle,
            start: _start,
            end: _end,
            rateCents: parseSoles(_rate.text)!,
            depositCents: parseSoles(_deposit.text) ?? 0,
            checkInNow: _checkInNow,
          ),
      success: _checkInNow ? 'Ingreso registrado' : 'Reserva registrada',
    );
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final db = Session.of(context).db;
    final total = _total;
    return Scaffold(
      appBar: AppBar(title: Text('Habitación ${widget.room.code}')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            StreamBuilder<List<Occupant>>(
              stream: db.watchOccupants(),
              builder: (context, s) {
                final list = s.data ?? [];
                return Row(children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: list.any((o) => o.id == _occupantId) ? _occupantId : null,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Titular'),
                      items: [
                        for (final o in list)
                          DropdownMenuItem(value: o.id, child: Text('${o.fullName} (${o.docNumber})')),
                      ],
                      onChanged: (v) => setState(() => _occupantId = v),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Nuevo ocupante',
                    icon: const Icon(Icons.person_add),
                    onPressed: () async {
                      final id = await showOccupantDialog(context);
                      if (id != null) setState(() => _occupantId = id);
                    },
                  ),
                ]);
              },
            ),
            const SizedBox(height: 16),
            SegmentedButton<BillingCycle>(
              segments: [
                for (final c in BillingCycle.values) ButtonSegment(value: c, label: Text(billingCycleLabel[c]!)),
              ],
              selected: {_cycle},
              onSelectionChanged: (s) => _setCycle(s.first),
            ),
            DateTimeTile(label: 'Inicio', value: _start, onChanged: (v) => setState(() => _start = v!)),
            DateTimeTile(
              label: _cycle == BillingCycle.monthly ? 'Fin (opcional)' : 'Fin',
              value: _end,
              clearable: _cycle == BillingCycle.monthly,
              onChanged: (v) => setState(() => _end = v),
            ),
            MoneyField(
              controller: _rate,
              label: 'Tarifa ${billingCycleLabel[_cycle]!.toLowerCase()}',
              required: true,
            ),
            MoneyField(controller: _deposit, label: 'Garantía'),
            if (total != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('Total de la estadía: ${formatSoles(total)}',
                    style: Theme.of(context).textTheme.titleMedium),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Ingresar ahora (check-in)'),
              subtitle: Text(_checkInNow
                  ? 'Se marca ocupada y se generan los cargos'
                  : 'Queda como reserva; el ingreso se registra después'),
              value: _checkInNow,
              onChanged: (v) => setState(() => _checkInNow = v),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: const Text('Guardar')),
          ],
        ),
      ),
    );
  }
}

int? parseSolesOrNull(String s) {
  try {
    return parseSoles(s);
  } on FormatException {
    return null;
  }
}
