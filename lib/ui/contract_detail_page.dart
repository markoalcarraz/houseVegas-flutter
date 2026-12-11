import 'package:flutter/material.dart';

import '../data/local/contracts_ops.dart';
import '../data/local/db.dart';
import '../data/local/ledger_ops.dart';
import '../domain/enums.dart';
import '../domain/labels.dart';
import '../domain/money.dart';
import '../domain/rules.dart';
import '../session.dart';
import 'contract_form_page.dart';
import 'widgets.dart';

const _stateColor = {
  ChargeState.paid: Colors.green,
  ChargeState.partial: Colors.orange,
  ChargeState.pending: Colors.blueGrey,
  ChargeState.overdue: Colors.red,
};

class ContractDetailPage extends StatelessWidget {
  const ContractDetailPage({super.key, required this.contractId});
  final String contractId;

  @override
  Widget build(BuildContext context) {
    final session = Session.of(context);
    final db = session.db;
    return StreamBuilder<ContractDetail?>(
      stream: db.watchContractDetail(contractId),
      builder: (context, s) {
        final d = s.data;
        if (d == null) return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator()));
        final c = d.view.contract;
        final ledger = d.view.ledger;
        final open = c.status == ContractStatus.active || c.status == ContractStatus.reserved;
        final voidedPayments = {for (final x in d.payments) if (x.voidsPaymentId != null) x.voidsPaymentId};
        final chargeById = {for (final x in d.charges) x.id: x};
        return Scaffold(
          appBar: AppBar(title: Text('${d.view.room.code} · ${d.view.occupant.fullName}')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              Wrap(spacing: 8, children: [
                Chip(label: Text(contractStatusLabel[c.status]!)),
                Chip(label: Text(billingCycleLabel[c.billingCycle]!)),
                Chip(label: Text(syncStatusLabel[c.syncStatus]!)),
              ]),
              Text('Del ${formatDateTime(c.startAt)} al ${c.endAt == null ? 'indefinido' : formatDateTime(c.endAt!)}'),
              Text('Tarifa ${formatSoles(c.rateCents)}'),
              if (c.billingCycle == BillingCycle.monthly)
                Row(children: [
                  Text('Día de pago: ${c.dueDay ?? c.startAt.day}'),
                  if (open)
                    IconButton(
                      tooltip: 'Cambiar día de pago',
                      icon: const Icon(Icons.edit_calendar, size: 20),
                      onPressed: () => _editDueDay(context, c),
                    ),
                ]),
              if (c.checkedInAt != null) Text('Ingreso: ${formatDateTime(c.checkedInAt!)}'),
              if (c.checkedOutAt != null) Text('Salida: ${formatDateTime(c.checkedOutAt!)}'),
              const SizedBox(height: 12),
              _Summary(contract: c, ledger: ledger),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (c.status == ContractStatus.reserved) ...[
                  FilledButton.icon(
                    icon: const Icon(Icons.login),
                    label: const Text('Check-in'),
                    onPressed: () => _checkIn(context, c),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.cancel),
                    label: const Text('Cancelar reserva'),
                    onPressed: () async {
                      if (await confirm(context, '¿Cancelar la reserva?', ok: 'Cancelar reserva') && context.mounted) {
                        await guarded(context, () => db.cancelContract(c.id));
                      }
                    },
                  ),
                ],
                if (c.status == ContractStatus.active)
                  FilledButton.icon(
                    icon: const Icon(Icons.logout),
                    label: const Text('Check-out'),
                    onPressed: () async {
                      final body = ledger.balanceCents > 0 ? 'Saldo pendiente: ${formatSoles(ledger.balanceCents)}' : null;
                      if (await confirm(context, '¿Registrar salida?', body: body, ok: 'Check-out') && context.mounted) {
                        await guarded(context, () => db.checkOut(c.id), success: 'Salida registrada; habitación en limpieza');
                      }
                    },
                  ),
                if (open)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.more_time),
                    label: Text(c.billingCycle == BillingCycle.monthly ? 'Extender contrato' : 'Extender estadía'),
                    onPressed: () => _extend(context, c),
                  ),
                if (c.status != ContractStatus.cancelled) ...[
                  OutlinedButton.icon(
                    icon: const Icon(Icons.payments),
                    label: const Text('Registrar pago'),
                    onPressed: () => _addPayment(context, c, ledger),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.receipt_long),
                    label: const Text('Agregar cargo'),
                    onPressed: () => _addCharge(context, c),
                  ),
                ],
              ]),
              const SectionTitle('Cargos'),
              if (d.charges.isEmpty) const Text('Sin cargos'),
              for (final x in d.charges)
                _ChargeTile(charge: x, info: ledger.info(x.id), isAdmin: session.isAdmin, ledger: ledger),
              const SectionTitle('Pagos'),
              if (d.payments.isEmpty) const Text('Sin pagos'),
              for (final p in d.payments)
                _PaymentTile(
                  payment: p,
                  appliedTo: p.chargeId == null ? null : chargeById[p.chargeId],
                  voided: voidedPayments.contains(p.id),
                  onVoid: session.isAdmin ? () => db.voidPayment(p) : null,
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _checkIn(BuildContext context, Contract c) async {
    final db = Session.of(context).db;
    var plan = noDepositPayment;
    if (c.depositCents > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Garantía de ${formatSoles(c.depositCents)}'),
          content: SingleChildScrollView(child: DepositPlanEditor(onChanged: (p) => plan = p)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Registrar ingreso')),
          ],
        ),
      );
      if (ok != true || !context.mounted) return;
    }
    await guarded(context, () => db.checkIn(c.id, deposit: plan), success: 'Ingreso registrado');
  }

  Future<void> _extend(BuildContext context, Contract c) async {
    var end = c.endAt ?? DateTime.now().add(const Duration(days: 30));
    end = switch (c.billingCycle) {
      BillingCycle.nightly => end.add(const Duration(days: 1)),
      BillingCycle.hourly => end.add(const Duration(hours: 1)),
      BillingCycle.monthly => addMonths(end, 1),
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Nueva fecha de fin'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DateTimeTile(label: 'Termina', value: end, onChanged: (v) => set(() => end = v!)),
            if (c.status == ContractStatus.active && c.billingCycle != BillingCycle.monthly && c.endAt != null)
              Text('Se cargarán ${stayUnits(c.billingCycle, c.startAt, end) - stayUnits(c.billingCycle, c.startAt, c.endAt!)} '
                  '${c.billingCycle == BillingCycle.nightly ? 'noche(s)' : 'hora(s)'} adicionales'),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Extender')),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    await guarded(context, () => Session.of(context).db.extendContract(c.id, end), success: 'Fecha actualizada');
  }

  Future<void> _editDueDay(BuildContext context, Contract c) async {
    final ctrl = TextEditingController(text: '${c.dueDay ?? c.startAt.day}');
    final day = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Día de pago mensual'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Día (1-31)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text.trim())), child: const Text('Guardar')),
        ],
      ),
    );
    if (day == null || !context.mounted) return;
    await guarded(context, () => Session.of(context).db.setDueDay(c.id, day),
        success: 'Se aplica a los próximos alquileres');
  }

  Future<void> _addPayment(BuildContext context, Contract c, LedgerSummary ledger, {ChargeInfo? target}) async {
    final openCharges = ledger.charges.where((x) => x.remainingCents > 0).toList();
    final amount = moneyController(
        target?.remainingCents ?? (ledger.balanceCents > 0 ? ledger.balanceCents : null));
    final reference = TextEditingController();
    var method = PaymentMethod.cash;
    var paidAt = DateTime.now();
    String? chargeId = target?.charge.id;
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Registrar pago'),
          content: Form(
            key: form,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                MoneyField(controller: amount, label: 'Monto', required: true),
                DropdownButtonFormField<PaymentMethod>(
                  initialValue: method,
                  decoration: const InputDecoration(labelText: 'Medio de pago'),
                  items: [
                    for (final m in PaymentMethod.values) DropdownMenuItem(value: m, child: Text(paymentMethodLabel[m]!)),
                  ],
                  onChanged: (v) => set(() => method = v!),
                ),
                DropdownButtonFormField<String?>(
                  initialValue: chargeId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Aplicar a',
                    helperText: 'Automático: paga primero lo más antiguo',
                  ),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Automático')),
                    for (final x in openCharges)
                      DropdownMenuItem(
                        value: x.charge.id,
                        child: Text('${_chargeTitle(x.charge)} · falta ${formatSoles(x.remainingCents)}',
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => set(() {
                    chargeId = v;
                    final x = openCharges.where((o) => o.charge.id == v).firstOrNull;
                    if (x != null) amount.text = moneyController(x.remainingCents).text;
                  }),
                ),
                DateTimeTile(label: 'Fecha de pago', value: paidAt, onChanged: (v) => set(() => paidAt = v!)),
                TextFormField(controller: reference, decoration: const InputDecoration(labelText: 'N° de operación / nota')),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(
                onPressed: () => form.currentState!.validate() ? Navigator.pop(ctx, true) : null,
                child: const Text('Registrar')),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    await guarded(
      context,
      () => Session.of(context).db.addPayment(
            contractId: c.id,
            amountCents: parseSoles(amount.text)!,
            method: method,
            reference: reference.text,
            paidAt: paidAt,
            chargeId: chargeId,
          ),
      success: 'Pago registrado',
    );
  }

  Future<void> _addCharge(BuildContext context, Contract c) async {
    final amount = TextEditingController();
    final description = TextEditingController();
    var type = ChargeType.other;
    DateTime? due = DateTime.now();
    var count = 1;
    var every = InstallmentInterval.monthly;
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Agregar cargo'),
          content: Form(
            key: form,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                DropdownButtonFormField<ChargeType>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: 'Tipo'),
                  items: [for (final t in ChargeType.values) DropdownMenuItem(value: t, child: Text(chargeTypeLabel[t]!))],
                  onChanged: (v) => set(() => type = v!),
                ),
                MoneyField(controller: amount, label: count == 1 ? 'Monto' : 'Monto total', required: true),
                TextFormField(controller: description, decoration: const InputDecoration(labelText: 'Descripción')),
                DateTimeTile(
                  label: count == 1 ? 'Vencimiento' : 'Vence la primera cuota',
                  value: due,
                  withTime: false,
                  clearable: count == 1,
                  onChanged: (v) => set(() => due = v),
                ),
                _InstallmentFields(
                  count: count,
                  every: every,
                  onChanged: (n, e) => set(() {
                    count = n;
                    every = e;
                    due ??= DateTime.now();
                  }),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(
                onPressed: () => form.currentState!.validate() ? Navigator.pop(ctx, true) : null,
                child: const Text('Agregar')),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    final db = Session.of(context).db;
    await guarded(
      context,
      () async {
        final cents = parseSoles(amount.text)!;
        if (count == 1) {
          await db.addCharge(
              contractId: c.id, type: type, amountCents: cents, description: description.text, dueDate: due);
        } else {
          await db.addInstallments(
            contractId: c.id,
            type: type,
            totalCents: cents,
            count: count,
            firstDue: due!,
            every: every,
            description: description.text.isEmpty ? chargeTypeLabel[type]! : description.text,
          );
        }
      },
      success: count == 1 ? 'Cargo agregado' : '$count cuotas creadas',
    );
  }
}

String _chargeTitle(Charge x) => x.description.isEmpty ? chargeTypeLabel[x.type]! : x.description;

class _Summary extends StatelessWidget {
  const _Summary({required this.contract, required this.ledger});
  final Contract contract;
  final LedgerSummary ledger;

  @override
  Widget build(BuildContext context) {
    final next = ledger.nextDue;
    final depositDue = ledger.depositCents;
    final depositPaid = ledger.depositPaidCents;
    final String deposit;
    if (contract.depositCents == 0 && depositDue == 0) {
      deposit = 'Sin garantía';
    } else if (depositDue == 0) {
      deposit = 'Pendiente al ingreso (${formatSoles(contract.depositCents)})';
    } else if (depositPaid >= depositDue) {
      deposit = 'Recibida ${formatSoles(depositPaid)}';
    } else if (depositPaid > 0) {
      deposit = 'Parcial: ${formatSoles(depositPaid)} de ${formatSoles(depositDue)}';
    } else {
      deposit = 'No entregada (${formatSoles(depositDue)})';
    }
    final balance = ledger.balanceCents;
    return Card(
      color: ledger.overdueCents > 0 ? Colors.red.shade50 : (balance > 0 ? Colors.orange.shade50 : Colors.green.shade50),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(balance < 0 ? 'Saldo a favor' : 'Saldo pendiente')),
            Text(formatSoles(balance.abs()), style: Theme.of(context).textTheme.titleLarge),
          ]),
          if (ledger.overdueCents > 0)
            Text('Vencido: ${formatSoles(ledger.overdueCents)}',
                style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
          if (next != null)
            Text('Próximo vencimiento: ${_chargeTitle(next.charge)} · ${formatSoles(next.remainingCents)} '
                'el ${formatDate(next.charge.dueDate!)}'),
          Text('Garantía: $deposit'),
        ]),
      ),
    );
  }
}

class _ChargeTile extends StatelessWidget {
  const _ChargeTile({required this.charge, required this.info, required this.isAdmin, required this.ledger});
  final Charge charge;
  final ChargeInfo? info; // null = void row or voided charge
  final bool isAdmin;
  final LedgerSummary ledger;

  @override
  Widget build(BuildContext context) {
    final db = Session.of(context).db;
    final i = info;
    final isVoid = charge.voidsChargeId != null;
    final strike = i == null ? const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey) : null;
    final due = charge.dueDate == null ? '' : ' · vence ${formatDate(charge.dueDate!)}';
    final status = i == null
        ? (isVoid ? 'Anulación' : 'Anulado')
        : i.state == ChargeState.partial || (i.state == ChargeState.overdue && i.paidCents > 0)
            ? '${chargeStateLabel[i.state]} · pagó ${formatSoles(i.paidCents)}, falta ${formatSoles(i.remainingCents)}'
            : chargeStateLabel[i.state]!;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: i == null
          ? const Icon(Icons.block, color: Colors.grey)
          : Icon(i.state == ChargeState.paid ? Icons.check_circle : Icons.schedule, color: _stateColor[i.state]),
      title: Text(_chargeTitle(charge), style: strike),
      subtitle: Text('$status$due', style: TextStyle(color: i == null ? null : _stateColor[i.state])),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(formatSoles(charge.amountCents), style: strike),
        if (i != null)
          PopupMenuButton<String>(
            tooltip: 'Acciones',
            onSelected: (a) async {
              final page = context.findAncestorWidgetOfExactType<ContractDetailPage>()!;
              switch (a) {
                case 'pay':
                  final contract = (await db.watchContractDetail(charge.contractId).first)!.view.contract;
                  if (context.mounted) await page._addPayment(context, contract, ledger, target: i);
                case 'due':
                  await _changeDue(context);
                case 'split':
                  await _split(context);
                case 'void':
                  if (await confirm(context, '¿Anular "${_chargeTitle(charge)}"?',
                          body: 'Se registra una anulación; el original no se borra.', ok: 'Anular') &&
                      context.mounted) {
                    await guarded(context, () => db.voidCharge(charge));
                  }
              }
            },
            itemBuilder: (_) => [
              if (i.remainingCents > 0) const PopupMenuItem(value: 'pay', child: Text('Pagar este cargo')),
              if (i.remainingCents > 0) const PopupMenuItem(value: 'due', child: Text('Cambiar vencimiento (prórroga)')),
              if (isAdmin && i.paidCents == 0) const PopupMenuItem(value: 'split', child: Text('Dividir en cuotas')),
              if (isAdmin) const PopupMenuItem(value: 'void', child: Text('Anular')),
            ],
          ),
      ]),
    );
  }

  Future<void> _changeDue(BuildContext context) async {
    final d = await showDatePicker(
      context: context,
      initialDate: charge.dueDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      helpText: 'Nuevo vencimiento',
    );
    if (d == null || !context.mounted) return;
    await guarded(context, () => Session.of(context).db.setChargeDueDate(charge, d), success: 'Vencimiento actualizado');
  }

  Future<void> _split(BuildContext context) async {
    var count = 2;
    var every = InstallmentInterval.monthly;
    var first = charge.dueDate ?? DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final plan = installments(charge.amountCents, count, first, every);
          return AlertDialog(
            title: Text('Dividir ${formatSoles(charge.amountCents)} en cuotas'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _InstallmentFields(count: count, every: every, min: 2, onChanged: (n, e) => set(() {
                      count = n;
                      every = e;
                    })),
                DateTimeTile(
                    label: 'Primera cuota', value: first, withTime: false, onChanged: (v) => set(() => first = v!)),
                for (final (i, q) in plan.indexed)
                  Text('Cuota ${i + 1}: ${formatSoles(q.amountCents)} · ${formatDate(q.dueDate)}'),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Dividir')),
            ],
          );
        },
      ),
    );
    if (ok != true || !context.mounted) return;
    await guarded(context, () => Session.of(context).db.splitCharge(charge, count, first, every),
        success: '$count cuotas creadas');
  }
}

class _InstallmentFields extends StatelessWidget {
  const _InstallmentFields({required this.count, required this.every, required this.onChanged, this.min = 1});
  final int count, min;
  final InstallmentInterval every;
  final void Function(int count, InstallmentInterval every) onChanged;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: DropdownButtonFormField<int>(
            initialValue: count,
            decoration: const InputDecoration(labelText: 'Cuotas'),
            items: [
              for (var n = min; n <= 12; n++) DropdownMenuItem(value: n, child: Text(n == 1 ? 'Un solo pago' : '$n cuotas')),
            ],
            onChanged: (v) => onChanged(v!, every),
          ),
        ),
        if (count > 1) ...[
          const SizedBox(width: 12),
          Expanded(
            child: DropdownButtonFormField<InstallmentInterval>(
              initialValue: every,
              decoration: const InputDecoration(labelText: 'Frecuencia'),
              items: [
                for (final i in InstallmentInterval.values)
                  DropdownMenuItem(value: i, child: Text(installmentIntervalLabel[i]!)),
              ],
              onChanged: (v) => onChanged(count, v!),
            ),
          ),
        ],
      ]);
}

class _PaymentTile extends StatelessWidget {
  const _PaymentTile({required this.payment, required this.appliedTo, required this.voided, this.onVoid});
  final Payment payment;
  final Charge? appliedTo;
  final bool voided;
  final Future<void> Function()? onVoid;

  @override
  Widget build(BuildContext context) {
    final p = payment;
    final isVoid = p.voidsPaymentId != null;
    final strike = isVoid || voided ? const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey) : null;
    final target = appliedTo == null ? '' : ' · a ${_chargeTitle(appliedTo!)}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(paymentMethodLabel[p.method]! + (p.reference.isEmpty ? '' : ' · ${p.reference}'), style: strike),
      subtitle: Text('${isVoid ? 'Anulación · ' : (voided ? 'Anulado · ' : '')}Pagado el ${formatDateTime(p.paidAt)}$target'),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(formatSoles(p.amountCents), style: strike),
        if (onVoid != null && !isVoid && !voided)
          IconButton(
            tooltip: 'Anular',
            icon: const Icon(Icons.block),
            onPressed: () async {
              if (await confirm(context, '¿Anular este pago?',
                      body: 'Se registra una anulación; el original no se borra.', ok: 'Anular') &&
                  context.mounted) {
                await guarded(context, onVoid!);
              }
            },
          ),
      ]),
    );
  }
}
