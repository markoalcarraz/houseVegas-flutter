import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_vegas/data/local/contracts_ops.dart';
import 'package:house_vegas/data/local/db.dart';
import 'package:house_vegas/data/local/ledger_ops.dart';
import 'package:house_vegas/domain/enums.dart';
import 'package:house_vegas/domain/rules.dart';

void main() {
  group('pure rules', () {
    final t0 = DateTime(2027, 1, 1);
    ChargeLine ch(String id, int amount, DateTime? due, {String? voids}) =>
        (id: id, amountCents: amount, dueDate: due, createdAt: t0, voidsId: voids);
    PaymentLine pay(String id, int amount, {String? charge, String? voids}) =>
        (id: id, amountCents: amount, chargeId: charge, voidsId: voids);

    test('allocation: targeted first, then oldest due; overflow and credit', () {
      final charges = [
        ch('dep', 1000, DateTime(2027, 1, 1)),
        ch('jan', 5000, DateTime(2027, 1, 5)),
        ch('feb', 5000, DateTime(2027, 2, 5)),
      ];
      // Pays February explicitly (6000: 1000 overflows), then 1500 unassigned.
      final a = allocatePayments(charges, [pay('p1', 6000, charge: 'feb'), pay('p2', 1500)]);
      expect(a.paid, {'dep': 1000, 'jan': 1500, 'feb': 5000});
      expect(a.creditCents, 0);

      final over = allocatePayments(charges, [pay('p', 12000)]);
      expect(over.paid.values.reduce((x, y) => x + y), 11000);
      expect(over.creditCents, 1000);

      // Voided charge and voided payment are ignored.
      final v = allocatePayments(
        [...charges, ch('x', 1000, null, voids: 'jan')],
        [pay('p', 1000), pay('pv', 1000, voids: 'p')],
      );
      expect(v.paid.keys, ['dep', 'feb']);
      expect(v.paid['dep'], 0);
    });

    test('installments add up exactly', () {
      final q = installments(10000, 3, DateTime(2027, 1, 31), InstallmentInterval.monthly);
      expect(q.map((e) => e.amountCents), [3334, 3333, 3333]);
      expect(q.map((e) => e.dueDate), [DateTime(2027, 1, 31), DateTime(2027, 2, 28), DateTime(2027, 3, 31)]);
      expect(installments(100, 2, DateTime(2027, 1, 1), InstallmentInterval.biweekly)[1].dueDate, DateTime(2027, 1, 16));
      expect(() => installments(1, 2, t0, InstallmentInterval.weekly), throwsA(isA<DomainException>()));
    });

    test('next monthly due honours pay day and short months', () {
      final start = DateTime(2027, 1, 10);
      expect(nextMonthlyDue(start, DateTime(2027, 1, 5)), DateTime(2027, 1, 10)); // before start
      expect(nextMonthlyDue(start, DateTime(2027, 2, 10, 15)), DateTime(2027, 2, 10)); // today
      expect(nextMonthlyDue(start, DateTime(2027, 2, 11)), DateTime(2027, 3, 10));
      expect(nextMonthlyDue(start, DateTime(2027, 2, 1), dueDay: 31), DateTime(2027, 2, 28));
      expect(chargeState(100, 0, DateTime(2027, 2, 1), DateTime(2027, 2, 1, 20)), ChargeState.pending);
      expect(chargeState(100, 40, DateTime(2027, 2, 1), DateTime(2027, 2, 2)), ChargeState.overdue);
      expect(chargeState(100, 100, DateTime(2027, 2, 1), DateTime(2027, 3, 1)), ChargeState.paid);
    });

    test('reminders: days before + due day, overdue next morning, no duplicate rent, stay end', () {
      final now = DateTime(2027, 2, 6, 10);
      final lease = ReminderInput(
        roomId: 'r1', roomCode: '101', occupant: 'Ana', cycle: BillingCycle.monthly,
        startAt: DateTime(2027, 1, 10), endAt: null, dueDay: null, rateCents: 50000,
        openCharges: [
          (label: 'Alquiler 2027-01', remainingCents: 20000, dueDate: DateTime(2027, 1, 10)), // overdue
          (label: 'Garantía (cuota 2/2)', remainingCents: 5000, dueDate: DateTime(2027, 2, 20)),
        ],
        chargeDueDays: {DateTime(2027, 1, 10)},
      );
      final stay = ReminderInput(
        roomId: 'r2', roomCode: '201', occupant: 'Luis', cycle: BillingCycle.nightly,
        startAt: DateTime(2027, 2, 5, 14), endAt: DateTime(2027, 2, 7, 12), dueDay: null, rateCents: 6000,
        openCharges: const [], chargeDueDays: const {},
      );
      final r = buildReminders([lease, stay], now);
      String fmt(Reminder x) => '${x.at.month}/${x.at.day} ${x.at.hour}h ${x.roomId}: ${x.title}';
      expect(r.map(fmt), [
        '2/7 9h r1: Pago vencido: S/ 200.00',
        '2/7 9h r1: Vence en 3 días: alquiler S/ 500.00', // Feb 10 rent, not generated yet
        '2/7 11h r2: Estadía termina a las 12:00',
        '2/10 9h r1: Vence hoy: alquiler S/ 500.00',
        '2/17 9h r1: Vence en 3 días: Garantía (cuota 2/2) S/ 50.00',
        '2/20 9h r1: Vence hoy: Garantía (cuota 2/2) S/ 50.00',
      ]);
      // Rent already charged for Feb 10 -> no extra rent reminder.
      final charged = ReminderInput(
        roomId: 'r1', roomCode: '101', occupant: 'Ana', cycle: BillingCycle.monthly,
        startAt: DateTime(2027, 1, 10), endAt: null, dueDay: null, rateCents: 50000,
        openCharges: const [], chargeDueDays: {DateTime(2027, 2, 10)},
      );
      expect(buildReminders([charged], now), isEmpty);
    });
  });

  group('ledger ops', () {
    late AppDb db;
    late String room, occ;
    setUp(() async {
      db = AppDb(NativeDatabase.memory());
      room = await db.saveRoom(floor: 1, code: '101', monthlyRateCents: 50000);
      occ = await db.saveOccupant(fullName: 'Ana', docNumber: '1');
    });
    tearDown(() => db.close());

    Future<LedgerSummary> ledger(String c) async => (await db.ledgerSummaries([c], DateTime.now()))[c]!;

    test('deposit in installments with first one paid at check-in; pay day drives monthly rent', () async {
      final start = DateTime.now().subtract(const Duration(days: 40));
      final c = await db.createContract(
        roomId: room, occupantId: occ, cycle: BillingCycle.monthly, start: start, rateCents: 50000,
        depositCents: 30000, checkInNow: true, dueDay: 31,
        deposit: (paidWith: PaymentMethod.yapePlin, installments: 3, every: InstallmentInterval.monthly),
      );
      var l = await ledger(c);
      expect(l.depositCents, 30000);
      expect(l.depositPaidCents, 10000); // first cuota paid
      expect(l.charges.where((x) => x.charge.type == ChargeType.deposit).map((x) => x.charge.description),
          ['Garantía (cuota 1/3)', 'Garantía (cuota 2/3)', 'Garantía (cuota 3/3)']);
      expect(l.balanceCents, 20000 + 50000);

      expect(await db.generateMonthlyRent(DateTime.now()), 1);
      final rent = (await (db.select(db.charges)..where((x) => x.period.equals(periodOf(DateTime.now())))).get()).single;
      expect(rent.dueDate!.day, DateTime(rent.dueDate!.year, rent.dueDate!.month + 1, 0).day); // clamped 31

      // A payment aimed at the new rent doesn't touch the deposit.
      await db.addPayment(contractId: c, amountCents: 50000, method: PaymentMethod.cash, chargeId: rent.id);
      l = await ledger(c);
      expect(l.info(rent.id)!.state, ChargeState.paid);
      expect(l.depositPaidCents, 10000);
    });

    test('prórroga, split and stay extension', () async {
      final start = DateTime(2027, 3, 1, 14);
      final c = await db.createContract(
          roomId: room, occupantId: occ, cycle: BillingCycle.nightly, start: start,
          end: DateTime(2027, 3, 3, 12), rateCents: 6000, checkInNow: true);
      var l = await ledger(c);
      expect(l.balanceCents, 12000); // 2 nights

      await db.extendContract(c, DateTime(2027, 3, 5, 12));
      l = await ledger(c);
      expect(l.balanceCents, 24000);
      expect(l.charges.last.charge.description, 'Extensión: 2 noches');

      final charge = l.charges.first.charge;
      await db.setChargeDueDate(charge, DateTime(2027, 4, 1));
      expect((await ledger(c)).info(charge.id)!.charge.dueDate, DateTime(2027, 4, 1));

      await db.splitCharge(charge, 3, DateTime(2027, 4, 1), InstallmentInterval.weekly);
      l = await ledger(c);
      expect(l.balanceCents, 24000); // same total, now in cuotas
      expect(l.charges.where((x) => x.charge.description.contains('cuota')).length, 3);

      await db.addPayment(contractId: c, amountCents: 100, method: PaymentMethod.cash, chargeId: l.charges.first.charge.id);
      await expectLater(
          () => db.splitCharge(l.charges.first.charge, 2, DateTime(2027, 5, 1), InstallmentInterval.monthly),
          throwsA(isA<DomainException>()));
      await expectLater(() => db.extendContract(c, DateTime(2027, 3, 4)), throwsA(isA<DomainException>()));
    });
  });
}
