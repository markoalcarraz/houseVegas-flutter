import 'package:drift/drift.dart';

import '../../domain/enums.dart';
import '../../domain/labels.dart';
import '../../domain/rules.dart';
import 'db.dart';
import 'ledger_ops.dart';

class ContractView {
  ContractView(this.contract, this.room, this.occupant, this.balanceCents);
  final Contract contract;
  final Room room;
  final Occupant occupant;
  final int balanceCents;
}

class ContractDetail {
  ContractDetail(this.view, this.charges, this.payments);
  final ContractView view;
  final List<Charge> charges;
  final List<Payment> payments;
}

const _open = [ContractStatus.reserved, ContractStatus.active];

extension ContractOps on AppDb {
  // ---------- occupants ----------

  Stream<List<Occupant>> watchOccupants() => (select(occupants)
        ..where((o) => o.deletedAt.isNull())
        ..orderBy([(o) => OrderingTerm(expression: o.fullName)]))
      .watch();

  Future<String> saveOccupant({
    String? id,
    required String fullName,
    String docType = 'DNI',
    required String docNumber,
    String phone = '',
    String email = '',
  }) {
    fullName = fullName.trim();
    docNumber = docNumber.trim();
    if (fullName.isEmpty || docNumber.isEmpty) {
      throw DomainException('Nombre y documento son obligatorios');
    }
    return transaction(() async {
      final dup = await (select(occupants)
            ..where((o) =>
                o.docType.equals(docType) &
                o.docNumber.equals(docNumber) &
                o.deletedAt.isNull() &
                (id == null ? const Constant(true) : o.id.equals(id).not())))
          .get();
      if (dup.isNotEmpty) throw DomainException('Ya existe un ocupante con $docType $docNumber');
      final data = OccupantsCompanion(
        fullName: Value(fullName),
        docType: Value(docType),
        docNumber: Value(docNumber),
        phone: Value(phone.trim()),
        email: Value(email.trim()),
      );
      final row = id == null ? await insertSynced(occupants, data) : await updateSynced(occupants, id, data);
      return row.id;
    });
  }

  // ---------- contracts ----------

  /// Creates a reservation, or checks in immediately when [checkInNow].
  Future<String> createContract({
    required String roomId,
    required String occupantId,
    required BillingCycle cycle,
    required DateTime start,
    DateTime? end,
    required int rateCents,
    int depositCents = 0,
    bool checkInNow = false,
  }) {
    validateContract(cycle: cycle, start: start, end: end, rateCents: rateCents, depositCents: depositCents);
    return transaction(() async {
      await _assertRoomAvailable(roomId, start, end, active: checkInNow);
      final now = DateTime.now();
      final c = await insertSynced(
        contracts,
        ContractsCompanion.insert(
          roomId: roomId,
          occupantId: occupantId,
          status: checkInNow ? ContractStatus.active : ContractStatus.reserved,
          billingCycle: cycle,
          startAt: start,
          endAt: Value(end),
          rateCents: rateCents,
          depositCents: Value(depositCents),
          checkedInAt: Value(checkInNow ? now : null),
        ),
      );
      if (checkInNow) await _chargeOnCheckIn(c);
      return c.id;
    });
  }

  Future<void> checkIn(String id) => transaction(() async {
        final c = await _contract(id);
        if (c.status != ContractStatus.reserved) throw DomainException('Solo se puede ingresar una reserva');
        await _assertRoomAvailable(c.roomId, c.startAt, c.endAt, active: true, excludeId: id);
        final row = await updateSynced(contracts, id, ContractsCompanion(
          status: const Value(ContractStatus.active),
          checkedInAt: Value(DateTime.now()),
        ));
        await _chargeOnCheckIn(row);
      });

  Future<void> checkOut(String id) => transaction(() async {
        final c = await _contract(id);
        if (c.status != ContractStatus.active) throw DomainException('El contrato no está activo');
        final now = DateTime.now();
        final shortened = (c.endAt == null || c.endAt!.isAfter(now)) && now.isAfter(c.startAt);
        await updateSynced(contracts, id, ContractsCompanion(
          status: const Value(ContractStatus.ended),
          checkedOutAt: Value(now),
          endAt: shortened ? Value(now) : const Value.absent(),
        ));
        await setRoomBlock(c.roomId, RoomBlock.cleaningOrTurnover);
      });

  Future<void> cancelContract(String id) => transaction(() async {
        final c = await _contract(id);
        if (c.status != ContractStatus.reserved) throw DomainException('Solo se puede cancelar una reserva');
        await updateSynced(contracts, id, const ContractsCompanion(status: Value(ContractStatus.cancelled)));
      });

  Future<Contract> _contract(String id) async =>
      await (select(contracts)..where((c) => c.id.equals(id))).getSingleOrNull() ??
      (throw DomainException('Contrato no encontrado'));

  /// Mirror of the API's contract rule (the server re-checks under a row lock).
  Future<void> _assertRoomAvailable(String roomId, DateTime start, DateTime? end,
      {required bool active, String? excludeId}) async {
    final status = await roomStatus(roomId);
    if (status == RoomStatus.maintenance || status == RoomStatus.outOfService) {
      throw DomainException('La habitación está en ${roomStatusLabel[status]!.toLowerCase()}');
    }
    final open = await (select(contracts)
          ..where((c) =>
              c.roomId.equals(roomId) &
              c.deletedAt.isNull() &
              c.status.isInValues(_open) &
              (excludeId == null ? const Constant(true) : c.id.equals(excludeId).not())))
        .get();
    if (active && open.any((c) => c.status == ContractStatus.active)) {
      throw DomainException('La habitación ya está ocupada');
    }
    if (open.any((c) => overlaps(start, end, c.startAt, c.endAt))) {
      throw DomainException('Se superpone con otro contrato o reserva de la habitación');
    }
  }

  /// Deposit + first rent (whole stay for nightly/hourly, first month for monthly).
  Future<void> _chargeOnCheckIn(Contract c) async {
    if (c.depositCents > 0) {
      await addCharge(contractId: c.id, type: ChargeType.deposit, amountCents: c.depositCents, description: 'Garantía');
    }
    if (c.billingCycle == BillingCycle.monthly) {
      final period = periodOf(c.startAt);
      await addCharge(
        contractId: c.id,
        type: ChargeType.rent,
        amountCents: c.rateCents,
        period: period,
        dueDate: monthlyDueDate(c.startAt, period),
        description: 'Alquiler $period',
      );
    } else {
      final units = stayUnits(c.billingCycle, c.startAt, c.endAt!);
      final unit = c.billingCycle == BillingCycle.nightly ? 'noche' : 'hora';
      await addCharge(
        contractId: c.id,
        type: ChargeType.rent,
        amountCents: c.rateCents * units,
        dueDate: DateTime.now(),
        description: '$units $unit${units == 1 ? '' : 's'}',
      );
    }
  }

  // ---------- views ----------

  /// Re-emits on any change to contracts, rooms, occupants or the ledger.
  Stream<List<ContractView>> watchContractViews({String? roomId, bool onlyActive = false}) =>
      customSelect('SELECT 1', readsFrom: {contracts, rooms, occupants, charges, payments})
          .watch()
          .asyncMap((_) => _loadViews(roomId: roomId, onlyActive: onlyActive));

  Future<List<ContractView>> _loadViews({String? roomId, String? id, bool onlyActive = false}) async {
    final q = select(contracts).join([
      innerJoin(rooms, rooms.id.equalsExp(contracts.roomId)),
      innerJoin(occupants, occupants.id.equalsExp(contracts.occupantId)),
    ])
      ..where(contracts.deletedAt.isNull() &
          (roomId == null ? const Constant(true) : contracts.roomId.equals(roomId)) &
          (id == null ? const Constant(true) : contracts.id.equals(id)) &
          (onlyActive ? contracts.status.equalsValue(ContractStatus.active) : const Constant(true)))
      ..orderBy([OrderingTerm.desc(contracts.startAt)]);
    final rows = await q.get();
    final balances = await contractBalances(rows.map((r) => r.readTable(contracts).id).toList());
    return [
      for (final r in rows)
        ContractView(r.readTable(contracts), r.readTable(rooms), r.readTable(occupants),
            balances[r.readTable(contracts).id] ?? 0),
    ];
  }

  Stream<ContractDetail?> watchContractDetail(String id) =>
      customSelect('SELECT 1', readsFrom: {contracts, rooms, occupants, charges, payments})
          .watch()
          .asyncMap((_) async {
        final v = (await _loadViews(id: id)).firstOrNull;
        if (v == null) return null;
        final cs = await (select(charges)
              ..where((c) => c.contractId.equals(id) & c.deletedAt.isNull())
              ..orderBy([(c) => OrderingTerm(expression: c.createdAt)]))
            .get();
        final ps = await (select(payments)
              ..where((p) => p.contractId.equals(id) & p.deletedAt.isNull())
              ..orderBy([(p) => OrderingTerm(expression: p.paidAt)]))
            .get();
        return ContractDetail(v, cs, ps);
      });
}
