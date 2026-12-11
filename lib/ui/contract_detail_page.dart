import 'package:flutter/material.dart';

import '../data/local/contracts_ops.dart';
import '../data/local/db.dart';
import '../data/local/ledger_ops.dart';
import '../domain/enums.dart';
import '../domain/labels.dart';
import '../domain/money.dart';
import '../session.dart';
import 'widgets.dart';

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
        final voidedCharges = {for (final x in d.charges) if (x.voidsChargeId != null) x.voidsChargeId};
        final voidedPayments = {for (final x in d.payments) if (x.voidsPaymentId != null) x.voidsPaymentId};
        return Scaffold(
          appBar: AppBar(title: Text('${d.view.room.code} · ${d.view.occupant.fullName}')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Wrap(spacing: 8, children: [
                Chip(label: Text(contractStatusLabel[c.status]!)),
                Chip(label: Text(billingCycleLabel[c.billingCycle]!)),
                Chip(label: Text(syncStatusLabel[c.syncStatus]!)),
              ]),
              Text('Del ${formatDateTime(c.startAt)} al ${c.endAt == null ? 'indefinido' : formatDateTime(c.endAt!)}'),
              Text('Tarifa ${formatSoles(c.rateCents)} · Garantía ${formatSoles(c.depositCents)}'),
              if (c.checkedInAt != null) Text('Ingreso: ${formatDateTime(c.checkedInAt!)}'),
              if (c.checkedOutAt != null) Text('Salida: ${formatDateTime(c.checkedOutAt!)}'),
              const SizedBox(height: 12),
              Card(
                color: d.view.balanceCents > 0 ? Colors.red.shade50 : Colors.green.shade50,
                child: ListTile(
                  title: const Text('Saldo'),
                  trailing: Text(formatSoles(d.view.balanceCents), style: Theme.of(context).textTheme.titleLarge),
                ),
              ),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (c.status == ContractStatus.reserved) ...[
                  FilledButton.icon(
                    icon: const Icon(Icons.login),
                    label: const Text('Check-in'),
                    onPressed: () => guarded(context, () => db.checkIn(c.id), success: 'Ingreso registrado'),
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
                      final body = d.view.balanceCents > 0 ? 'Saldo pendiente: ${formatSoles(d.view.balanceCents)}' : null;
                      if (await confirm(context, '¿Registrar salida?', body: body, ok: 'Check-out') && context.mounted) {
                        await guarded(context, () => db.checkOut(c.id), success: 'Salida registrada; habitación en limpieza');
                      }
                    },
                  ),
                if (c.status != ContractStatus.cancelled) ...[
                  OutlinedButton.icon(
                    icon: const Icon(Icons.payments),
                    label: const Text('Registrar pago'),
                    onPressed: () => _addPayment(context, c, d.view.balanceCents),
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
                _LedgerTile(
                  title: x.description.isEmpty ? chargeTypeLabel[x.type]! : x.description,
                  subtitle: '${chargeTypeLabel[x.type]}${x.dueDate == null ? '' : ' · vence ${formatDate(x.dueDate!)}'}',
                  amountCents: x.amountCents,
                  isVoid: x.voidsChargeId != null,
                  voided: voidedCharges.contains(x.id),
                  onVoid: session.isAdmin ? () => db.voidCharge(x) : null,
                ),
              const SectionTitle('Pagos'),
              if (d.payments.isEmpty) const Text('Sin pagos'),
              for (final p in d.payments)
                _LedgerTile(
                  title: paymentMethodLabel[p.method]! + (p.reference.isEmpty ? '' : ' · ${p.reference}'),
                  subtitle: formatDateTime(p.paidAt),
                  amountCents: p.amountCents,
                  isVoid: p.voidsPaymentId != null,
                  voided: voidedPayments.contains(p.id),
                  onVoid: session.isAdmin ? () => db.voidPayment(p) : null,
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _addPayment(BuildContext context, Contract c, int balance) async {
    final amount = moneyController(balance > 0 ? balance : null);
    final reference = TextEditingController();
    var method = PaymentMethod.cash;
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Registrar pago'),
          content: Form(
            key: form,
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
              TextFormField(controller: reference, decoration: const InputDecoration(labelText: 'N° de operación / nota')),
            ]),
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
          contractId: c.id, amountCents: parseSoles(amount.text)!, method: method, reference: reference.text),
      success: 'Pago registrado',
    );
  }

  Future<void> _addCharge(BuildContext context, Contract c) async {
    final amount = TextEditingController();
    final description = TextEditingController();
    var type = ChargeType.other;
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Agregar cargo'),
          content: Form(
            key: form,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<ChargeType>(
                initialValue: type,
                decoration: const InputDecoration(labelText: 'Tipo'),
                items: [for (final t in ChargeType.values) DropdownMenuItem(value: t, child: Text(chargeTypeLabel[t]!))],
                onChanged: (v) => set(() => type = v!),
              ),
              MoneyField(controller: amount, label: 'Monto', required: true),
              TextFormField(controller: description, decoration: const InputDecoration(labelText: 'Descripción')),
            ]),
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
    await guarded(
      context,
      () => Session.of(context).db.addCharge(
          contractId: c.id,
          type: type,
          amountCents: parseSoles(amount.text)!,
          description: description.text,
          dueDate: DateTime.now()),
      success: 'Cargo agregado',
    );
  }
}

class _LedgerTile extends StatelessWidget {
  const _LedgerTile({
    required this.title,
    required this.subtitle,
    required this.amountCents,
    required this.isVoid,
    required this.voided,
    this.onVoid,
  });
  final String title, subtitle;
  final int amountCents;
  final bool isVoid, voided;
  final Future<void> Function()? onVoid;

  @override
  Widget build(BuildContext context) {
    final strike = isVoid || voided ? const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey) : null;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, style: strike),
      subtitle: Text(isVoid ? 'Anulación · $subtitle' : (voided ? 'Anulado · $subtitle' : subtitle)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(formatSoles(amountCents), style: strike),
        if (onVoid != null && !isVoid && !voided)
          IconButton(
            tooltip: 'Anular',
            icon: const Icon(Icons.block),
            onPressed: () async {
              if (await confirm(context, '¿Anular "$title"?',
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
