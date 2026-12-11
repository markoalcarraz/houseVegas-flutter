import 'package:flutter/material.dart';

import '../data/local/contracts_ops.dart';
import '../data/local/ledger_ops.dart';
import '../domain/labels.dart';
import '../domain/money.dart';
import '../domain/rules.dart';
import '../session.dart';
import 'contract_detail_page.dart';
import 'widgets.dart';

/// Active contracts with their balance; debtors first.
class CollectionsView extends StatelessWidget {
  const CollectionsView({super.key});

  @override
  Widget build(BuildContext context) {
    final db = Session.of(context).db;
    return StreamBuilder<List<ContractView>>(
      stream: db.watchContractViews(onlyActive: true),
      builder: (context, s) {
        final list = [...?s.data]..sort((a, b) => b.balanceCents.compareTo(a.balanceCents));
        final owed = list.fold(0, (t, v) => t + (v.balanceCents > 0 ? v.balanceCents : 0));
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Card(
              child: ListTile(
                title: const Text('Por cobrar'),
                subtitle: Text('${list.where((v) => v.balanceCents > 0).length} de ${list.length} contratos activos'),
                trailing: Text(formatSoles(owed), style: Theme.of(context).textTheme.titleLarge),
              ),
            ),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.event_repeat),
              label: Text('Generar alquileres de ${periodOf(DateTime.now())}'),
              onPressed: () async {
                final period = periodOf(DateTime.now());
                if (!await confirm(context, '¿Generar alquileres de $period?',
                    body: 'Crea el cargo mensual de cada contrato mensual activo que aún no lo tenga.', ok: 'Generar')) {
                  return;
                }
                if (!context.mounted) return;
                var n = 0;
                await guarded(context, () async => n = await db.generateMonthlyRent(DateTime.now()));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cargos creados: $n')));
                }
              },
            ),
            const SizedBox(height: 8),
            if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Sin contratos activos'))),
            for (final v in list)
              ListTile(
                leading: CircleAvatar(child: Text(v.room.code, style: const TextStyle(fontSize: 12))),
                title: Text(v.occupant.fullName),
                subtitle: Text(billingCycleLabel[v.contract.billingCycle]!),
                trailing: Text(
                  formatSoles(v.balanceCents),
                  style: TextStyle(
                    color: v.balanceCents > 0 ? Colors.red : Colors.green.shade700,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onTap: () => Navigator.push(
                    context, MaterialPageRoute(builder: (_) => ContractDetailPage(contractId: v.contract.id))),
              ),
          ],
        );
      },
    );
  }
}
