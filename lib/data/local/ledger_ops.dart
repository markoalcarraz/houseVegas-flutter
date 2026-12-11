import 'package:drift/drift.dart';

import '../../domain/enums.dart';
import '../../domain/rules.dart';
import 'db.dart';

/// Charges and payments are append-only: corrections are void rows (admin only on the server).
extension LedgerOps on AppDb {
  Future<Charge> addCharge({
    required String contractId,
    required ChargeType type,
    required int amountCents,
    String period = '',
    DateTime? dueDate,
    String description = '',
  }) {
    if (amountCents <= 0) throw DomainException('El monto debe ser mayor a cero');
    return insertSynced(
      charges,
      ChargesCompanion.insert(
        contractId: contractId,
        type: type,
        amountCents: amountCents,
        period: Value(period),
        dueDate: Value(dueDate),
        description: Value(description.trim()),
      ),
    );
  }

  Future<Payment> addPayment({
    required String contractId,
    required int amountCents,
    required PaymentMethod method,
    String reference = '',
    DateTime? paidAt,
  }) {
    if (amountCents <= 0) throw DomainException('El monto debe ser mayor a cero');
    return insertSynced(
      payments,
      PaymentsCompanion.insert(
        contractId: contractId,
        amountCents: amountCents,
        method: method,
        paidAt: paidAt ?? DateTime.now(),
        reference: Value(reference.trim()),
      ),
    );
  }

  Future<void> voidCharge(Charge c) => transaction(() async {
        if (c.voidsChargeId != null) throw DomainException('No se puede anular una anulación');
        final already = await (select(charges)..where((x) => x.voidsChargeId.equals(c.id))).get();
        if (already.isNotEmpty) throw DomainException('Este cargo ya fue anulado');
        await insertSynced(
          charges,
          ChargesCompanion.insert(
            contractId: c.contractId,
            type: c.type,
            amountCents: c.amountCents,
            period: Value(c.period),
            description: Value('Anulación: ${c.description}'),
            voidsChargeId: Value(c.id),
          ),
        );
      });

  Future<void> voidPayment(Payment p) => transaction(() async {
        if (p.voidsPaymentId != null) throw DomainException('No se puede anular una anulación');
        final already = await (select(payments)..where((x) => x.voidsPaymentId.equals(p.id))).get();
        if (already.isNotEmpty) throw DomainException('Este pago ya fue anulado');
        await insertSynced(
          payments,
          PaymentsCompanion.insert(
            contractId: p.contractId,
            amountCents: p.amountCents,
            method: p.method,
            paidAt: DateTime.now(),
            reference: Value('Anulación ${p.reference}'.trim()),
            voidsPaymentId: Value(p.id),
          ),
        );
      });

  /// contractId -> balance (positive = owes).
  Future<Map<String, int>> contractBalances(List<String> contractIds) async {
    if (contractIds.isEmpty) return {};
    final cs = await (select(charges)..where((c) => c.contractId.isIn(contractIds) & c.deletedAt.isNull())).get();
    final ps = await (select(payments)..where((p) => p.contractId.isIn(contractIds) & p.deletedAt.isNull())).get();
    return {
      for (final id in contractIds)
        id: balanceCents(
          cs.where((c) => c.contractId == id).map((c) => (id: c.id, amountCents: c.amountCents, voidsId: c.voidsChargeId)),
          ps.where((p) => p.contractId == id).map((p) => (id: p.id, amountCents: p.amountCents, voidsId: p.voidsPaymentId)),
        ),
    };
  }

  /// Creates this month's rent for every active monthly lease that doesn't have it yet.
  /// ponytail: no pro-rating of partial months; add when leases start mid-month often.
  Future<int> generateMonthlyRent(DateTime now) => transaction(() async {
        final period = periodOf(now);
        final leases = await (select(contracts)
              ..where((c) =>
                  c.deletedAt.isNull() &
                  c.status.equalsValue(ContractStatus.active) &
                  c.billingCycle.equalsValue(BillingCycle.monthly)))
            .get();
        var created = 0;
        for (final c in leases) {
          if (periodOf(c.startAt).compareTo(period) > 0) continue;
          final rents = await (select(charges)
                ..where((x) =>
                    x.contractId.equals(c.id) &
                    x.type.equalsValue(ChargeType.rent) &
                    x.period.equals(period) &
                    x.deletedAt.isNull()))
              .get();
          final live = ledgerTotal(rents.map((r) => (id: r.id, amountCents: r.amountCents, voidsId: r.voidsChargeId)));
          if (live > 0) continue;
          await addCharge(
            contractId: c.id,
            type: ChargeType.rent,
            amountCents: c.rateCents,
            period: period,
            dueDate: monthlyDueDate(c.startAt, period),
            description: 'Alquiler $period',
          );
          created++;
        }
        return created;
      });
}
