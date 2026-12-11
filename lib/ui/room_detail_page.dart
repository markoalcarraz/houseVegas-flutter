import 'package:flutter/material.dart';

import '../data/local/contracts_ops.dart';
import '../data/local/db.dart';
import '../data/local/ledger_ops.dart';
import '../data/local/maintenance_ops.dart';
import '../domain/enums.dart';
import '../domain/labels.dart';
import '../domain/money.dart';
import '../domain/rules.dart';
import '../session.dart';
import 'contract_detail_page.dart';
import 'contract_form_page.dart';
import 'room_form_page.dart';
import 'status_colors.dart';
import 'tickets_page.dart';
import 'widgets.dart';

class RoomDetailPage extends StatelessWidget {
  const RoomDetailPage({super.key, required this.roomId});
  final String roomId;

  @override
  Widget build(BuildContext context) {
    final session = Session.of(context);
    final db = session.db;
    return StreamBuilder<RoomView?>(
      stream: db.watchRoomView(roomId),
      builder: (context, s) {
        final v = s.data;
        if (v == null) {
          return Scaffold(
            appBar: AppBar(),
            body: Center(
              child: s.connectionState == ConnectionState.waiting
                  ? const CircularProgressIndicator()
                  : const Text('Habitación eliminada'),
            ),
          );
        }
        final r = v.room;
        String rate(int? c) => c == null ? '—' : formatSoles(c);
        return Scaffold(
          appBar: AppBar(
            title: Text('Habitación ${r.code}'),
            actions: [
              if (session.isAdmin) ...[
                IconButton(
                  tooltip: 'Editar',
                  icon: const Icon(Icons.edit),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => RoomFormPage(room: r))),
                ),
                IconButton(
                  tooltip: 'Eliminar',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    if (!await confirm(context, '¿Eliminar habitación ${r.code}?', ok: 'Eliminar')) return;
                    if (!context.mounted) return;
                    if (await guarded(context, () => db.deleteRoom(r.id)) && context.mounted) Navigator.pop(context);
                  },
                ),
              ],
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            icon: const Icon(Icons.add),
            label: const Text('Contrato / estadía'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ContractFormPage(room: r))),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            children: [
              Wrap(spacing: 8, children: [
                Chip(
                  label: Text(roomStatusLabel[v.status]!, style: const TextStyle(color: Colors.white)),
                  backgroundColor: roomStatusColor[v.status],
                ),
                Chip(label: Text('Piso ${r.floor}')),
                if (r.type.isNotEmpty) Chip(label: Text(r.type)),
                Chip(label: Text(syncStatusLabel[r.syncStatus]!)),
              ]),
              Text('Mensual ${rate(r.monthlyRateCents)} · Noche ${rate(r.nightlyRateCents)} · Hora ${rate(r.hourlyRateCents)}'),
              if (r.notes.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(r.notes)),
              const SectionTitle('Bloqueo manual'),
              Wrap(spacing: 8, children: [
                ChoiceChip(
                  label: const Text('Lista'),
                  selected: r.blockStatus == null,
                  onSelected: (_) => guarded(context, () => db.setRoomBlock(r.id, null)),
                ),
                for (final b in RoomBlock.values)
                  ChoiceChip(
                    label: Text(roomBlockLabel[b]!),
                    selected: r.blockStatus == b,
                    onSelected: (_) => guarded(context, () => db.setRoomBlock(r.id, b)),
                  ),
              ]),
              _Contracts(roomId: r.id),
              _Readings(room: r),
              SectionTitle('Incidencias',
                  trailing: TextButton.icon(
                    icon: const Icon(Icons.add),
                    label: const Text('Nueva'),
                    onPressed: () => showTicketDialog(context, roomId: r.id),
                  )),
              TicketList(roomId: r.id),
            ],
          ),
        );
      },
    );
  }
}

class _Contracts extends StatelessWidget {
  const _Contracts({required this.roomId});
  final String roomId;

  @override
  Widget build(BuildContext context) {
    final db = Session.of(context).db;
    return StreamBuilder<List<ContractView>>(
      stream: db.watchContractViews(roomId: roomId),
      builder: (context, s) {
        final list = s.data ?? [];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionTitle('Contratos y estadías'),
          if (list.isEmpty) const Text('Sin contratos'),
          for (final v in list.take(10))
            Card(
              child: ListTile(
                title: Text(v.occupant.fullName),
                subtitle: Text('${contractStatusLabel[v.contract.status]} · ${billingCycleLabel[v.contract.billingCycle]}\n'
                    '${formatDateTime(v.contract.startAt)} → ${v.contract.endAt == null ? 'indefinido' : formatDateTime(v.contract.endAt!)}'),
                isThreeLine: true,
                trailing: v.balanceCents > 0
                    ? Text(formatSoles(v.balanceCents), style: const TextStyle(color: Colors.red))
                    : null,
                onTap: () => Navigator.push(
                    context, MaterialPageRoute(builder: (_) => ContractDetailPage(contractId: v.contract.id))),
              ),
            ),
        ]);
      },
    );
  }
}

class _Readings extends StatelessWidget {
  const _Readings({required this.room});
  final Room room;

  @override
  Widget build(BuildContext context) {
    final db = Session.of(context).db;
    return StreamBuilder<List<MeterReading>>(
      stream: db.watchReadings(room.id),
      builder: (context, s) {
        final list = s.data ?? [];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionTitle('Medidores',
              trailing: TextButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('Lectura'),
                onPressed: () => _addReading(context),
              )),
          if (list.isEmpty) const Text('Sin lecturas'),
          for (final m in list.take(6))
            ListTile(
              dense: true,
              leading: Icon(m.meter == MeterType.electric ? Icons.bolt : Icons.water_drop),
              title: Text('${formatMilli(m.valueMilli)} ${m.meter == MeterType.electric ? 'kWh' : 'm³'}'),
              subtitle: Text(formatDateTime(m.readAt)),
            ),
        ]);
      },
    );
  }

  Future<void> _addReading(BuildContext context) async {
    final db = Session.of(context).db;
    var meter = MeterType.electric;
    final value = TextEditingController();
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Nueva lectura'),
          content: Form(
            key: form,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SegmentedButton<MeterType>(
                segments: [
                  for (final t in MeterType.values) ButtonSegment(value: t, label: Text(meterTypeLabel[t]!)),
                ],
                selected: {meter},
                onSelectionChanged: (s) => set(() => meter = s.first),
              ),
              TextFormField(
                controller: value,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Lectura del medidor'),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: (v) {
                  try {
                    return parseMilli(v ?? '') == null ? 'Obligatorio' : null;
                  } on FormatException {
                    return 'Valor inválido (hasta 3 decimales)';
                  }
                },
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            FilledButton(
                onPressed: () => form.currentState!.validate() ? Navigator.pop(c, true) : null,
                child: const Text('Guardar')),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    late (MeterReading, MeterReading?) saved;
    if (!await guarded(context, () async {
      saved = await db.addReading(roomId: room.id, meter: meter, valueMilli: parseMilli(value.text)!);
    })) {
      return;
    }

    // Offer the utility charge to the active contract.
    final (reading, prev) = saved;
    final tariff = await db.tariffCents(meter);
    final active = (await db.watchContractViews(roomId: room.id, onlyActive: true).first).firstOrNull;
    if (prev == null || tariff == null || active == null || !context.mounted) return;
    final amount = utilityChargeCents(prev.valueMilli, reading.valueMilli, tariff);
    if (amount <= 0) return;
    final consumption = formatMilli(reading.valueMilli - prev.valueMilli);
    if (!await confirm(context, '¿Cargar ${formatSoles(amount)} a ${active.occupant.fullName}?',
        body: 'Consumo de ${meterTypeLabel[meter]}: $consumption', ok: 'Cargar')) {
      return;
    }
    if (!context.mounted) return;
    await guarded(
      context,
      () => db.addCharge(
        contractId: active.contract.id,
        type: ChargeType.utility,
        amountCents: amount,
        period: periodOf(reading.readAt),
        dueDate: DateTime.now(),
        description: '${meterTypeLabel[meter]}: $consumption',
      ),
      success: 'Cargo registrado',
    );
  }
}
