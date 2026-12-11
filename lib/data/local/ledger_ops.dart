import 'package:drift/drift.dart';

import '../../domain/enums.dart';
import '../../domain/rules.dart';
import 'db.dart';

class ChargeInfo {
  ChargeInfo(this.charge, this.paidCents, this.state);
  final Charge charge;
  final int paidCents;
  final ChargeState state;
  int get remainingCents => charge.amountCents - paidCents;
}

/// Per-contract ledger after allocating payments to charges.
class LedgerSummary {
  LedgerSummary(this.charges, this.creditCents);

  /// Live charges (not voided, not void rows), oldest due first.
  final List<ChargeInfo> charges;

  /// Paid beyond every charge (saldo a favor).
  final int creditCents;

  static final empty = LedgerSummary(const [], 0);

  int get balanceCents => charges.fold(0, (s, c) => s + c.remainingCents) - creditCents;
  int get overdueCents =>
      charges.where((c) => c.state == ChargeState.overdue).fold(0, (s, c) => s + c.remainingCents);
  ChargeInfo? get nextDue => charges
      .where((c) => c.remainingCents > 0 && c.state != ChargeState.overdue && c.charge.dueDate != null)
      .firstOrNull;
  int get depositCents =>
      charges.where((c) => c.charge.type == ChargeType.deposit).fold(0, (s, c) => s + c.charge.amountCents);
  int get depositPaidCents =>
      charges.where((c) => c.charge.type == ChargeType.deposit).fold(0, (s, c) => s + c.paidCents);
  ChargeInfo? info(String chargeId) => charges.where((c) => c.charge.id == chargeId).firstOrNull;
}

/// Charges and payments are append-only: corrections are void rows (admin only on the server).
/// The only editable field is a charge's due date (prórroga).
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

  /// One charge per installment; amounts add up exactly to [totalCents].
  Future<List<Charge>> addInstallments({
    required String contractId,
    required ChargeType type,
    required int totalCents,
    required int count,
    required DateTime firstDue,
    InstallmentInterval every = InstallmentInterval.monthly,
    String description = '',
    String period = '',
  }) =>
      transaction(() async {
        final plan = installments(totalCents, count, firstDue, every);
        return [
          for (final (i, q) in plan.indexed)
            await addCharge(
              contractId: contractId,
              type: type,
              amountCents: q.amountCents,
              period: period,
              dueDate: q.dueDate,
              description: count == 1 ? description : '$description (cuota ${i + 1}/$count)'.trim(),
            ),
        ];
      });

  Future<Payment> addPayment({
    required String contractId,
    required int amountCents,
    required PaymentMethod method,
    String reference = '',
    DateTime? paidAt,
    String? chargeId,
  }) =>
      transaction(() async {
        if (amountCents <= 0) throw DomainException('El monto debe ser mayor a cero');
        if (chargeId != null) {
          final c = await (select(charges)..where((x) => x.id.equals(chargeId))).getSingleOrNull();
          if (c == null || c.contractId != contractId || c.voidsChargeId != null) {
            throw DomainException('El cargo elegido no pertenece a este contrato');
          }
        }
        return insertSynced(
          payments,
          PaymentsCompanion.insert(
            contractId: contractId,
            amountCents: amountCents,
            method: method,
            paidAt: paidAt ?? DateTime.now(),
            reference: Value(reference.trim()),
            chargeId: Value(chargeId),
          ),
        );
      });

  /// Prórroga: move a charge's due date.
  Future<void> setChargeDueDate(Charge c, DateTime? due) =>
      updateSynced<Charge>(charges, c.id, ChargesCompanion(dueDate: Value(due)));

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

  /// Replaces an unpaid charge with [count] installments (void + new charges; admin only on the server).
  Future<void> splitCharge(Charge c, int count, DateTime firstDue, InstallmentInterval every) =>
      transaction(() async {
        final summary = (await ledgerSummaries([c.contractId], DateTime.now()))[c.contractId]!;
        if ((summary.info(c.id)?.paidCents ?? 0) > 0) {
          throw DomainException('El cargo ya tiene pagos; registra el saldo como cuotas nuevas');
        }
        await voidCharge(c);
        await addInstallments(
          contractId: c.contractId,
          type: c.type,
          totalCents: c.amountCents,
          count: count,
          firstDue: firstDue,
          every: every,
          description: c.description,
          period: c.period,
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
            chargeId: Value(p.chargeId),
          ),
        );
      });

  Future<Map<String, LedgerSummary>> ledgerSummaries(List<String> contractIds, DateTime now) async {
    if (contractIds.isEmpty) return {};
    final cs = await (select(charges)..where((c) => c.contractId.isIn(contractIds) & c.deletedAt.isNull())).get();
    final ps = await (select(payments)
          ..where((p) => p.contractId.isIn(contractIds) & p.deletedAt.isNull())
          ..orderBy([(p) => OrderingTerm(expression: p.paidAt)]))
        .get();
    final out = <String, LedgerSummary>{};
    for (final id in contractIds) {
      final mine = cs.where((c) => c.contractId == id).toList();
      final alloc = allocatePayments(
        [for (final c in mine) (id: c.id, amountCents: c.amountCents, dueDate: c.dueDate, createdAt: c.createdAt, voidsId: c.voidsChargeId)],
        [
          for (final p in ps.where((p) => p.contractId == id))
            (id: p.id, amountCents: p.amountCents, chargeId: p.chargeId, voidsId: p.voidsPaymentId),
        ],
      );
      final byId = {for (final c in mine) c.id: c};
      final infos = [
        for (final e in alloc.paid.entries)
          ChargeInfo(byId[e.key]!, e.value, chargeState(byId[e.key]!.amountCents, e.value, byId[e.key]!.dueDate, now)),
      ]..sort((a, b) {
          final x = (a.charge.dueDate ?? a.charge.createdAt).compareTo(b.charge.dueDate ?? b.charge.createdAt);
          return x != 0 ? x : a.charge.createdAt.compareTo(b.charge.createdAt);
        });
      out[id] = LedgerSummary(infos, alloc.creditCents);
    }
    return out;
  }

  /// contractId -> balance (positive = owes).
  Future<Map<String, int>> contractBalances(List<String> contractIds) async => {
        for (final e in (await ledgerSummaries(contractIds, DateTime.now())).entries) e.key: e.value.balanceCents,
      };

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
          if (c.endAt != null && periodOf(c.endAt!).compareTo(period) < 0) continue;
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
            dueDate: monthlyDueDate(c.startAt, period, dueDay: c.dueDay),
            description: 'Alquiler $period',
          );
          created++;
        }
        return created;
      });
}
