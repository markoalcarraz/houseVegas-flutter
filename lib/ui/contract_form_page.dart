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
  final _dueDay = TextEditingController();
  DepositPlan _depositPlan = noDepositPayment;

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
    _deposit.addListener(() => setState(() {})); // show deposit options
    if (_cycle != BillingCycle.monthly) _end = DateTime(_start.year, _start.month, _start.day + 1, 12);
  }

  @override
  void dispose() {
    _rate.dispose();
    _deposit.dispose();
    _dueDay.dispose();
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
            dueDay: int.tryParse(_dueDay.text),
            deposit: _depositPlan,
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
            if (_cycle == BillingCycle.monthly)
              TextFormField(
                controller: _dueDay,
                decoration: InputDecoration(
                  labelText: 'Día de pago mensual (1-31)',
                  hintText: 'Por defecto: día ${_start.day}',
                  helperText: 'Si el mes es más corto se cobra el último día',
                ),
                keyboardType: TextInputType.number,
                validator: (v) {
                  if ((v ?? '').trim().isEmpty) return null;
                  final d = int.tryParse(v!.trim());
                  return d == null || d < 1 || d > 31 ? 'Entre 1 y 31' : null;
                },
              ),
            MoneyField(controller: _deposit, label: 'Garantía (vacío = sin garantía)'),
            if (_checkInNow && (parseSolesOrNull(_deposit.text) ?? 0) > 0)
              DepositPlanEditor(onChanged: (p) => _depositPlan = p),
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


/// "¿Dio la garantía?" — received now (method) or pending, optionally in installments.
class DepositPlanEditor extends StatefulWidget {
  const DepositPlanEditor({super.key, required this.onChanged});
  final ValueChanged<DepositPlan> onChanged;

  @override
  State<DepositPlanEditor> createState() => _DepositPlanEditorState();
}

class _DepositPlanEditorState extends State<DepositPlanEditor> {
  bool _received = true;
  PaymentMethod _method = PaymentMethod.cash;
  int _count = 1;
  InstallmentInterval _every = InstallmentInterval.monthly;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _emit());
  }

  void _emit() => widget.onChanged((paidWith: _received ? _method : null, installments: _count, every: _every));

  void _set(VoidCallback f) {
    setState(f);
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_count == 1 ? '¿Entregó la garantía ahora?' : '¿Pagó la primera cuota ahora?'),
            value: _received,
            onChanged: (v) => _set(() => _received = v),
          ),
          if (_received)
            DropdownButtonFormField<PaymentMethod>(
              initialValue: _method,
              decoration: const InputDecoration(labelText: 'Medio de pago'),
              items: [for (final m in PaymentMethod.values) DropdownMenuItem(value: m, child: Text(paymentMethodLabel[m]!))],
              onChanged: (v) => _set(() => _method = v!),
            ),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                initialValue: _count,
                decoration: const InputDecoration(labelText: 'Garantía en cuotas'),
                items: [
                  for (final n in [1, 2, 3, 4, 6]) DropdownMenuItem(value: n, child: Text(n == 1 ? 'Un solo pago' : '$n cuotas')),
                ],
                onChanged: (v) => _set(() => _count = v!),
              ),
            ),
            if (_count > 1) ...[
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<InstallmentInterval>(
                  initialValue: _every,
                  decoration: const InputDecoration(labelText: 'Frecuencia'),
                  items: [
                    for (final i in InstallmentInterval.values)
                      DropdownMenuItem(value: i, child: Text(installmentIntervalLabel[i]!)),
                  ],
                  onChanged: (v) => _set(() => _every = v!),
                ),
              ),
            ],
          ]),
        ]),
      ),
    );
  }
}
