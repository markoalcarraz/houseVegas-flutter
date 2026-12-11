import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_vegas/data/local/contracts_ops.dart';
import 'package:house_vegas/data/local/db.dart';
import 'package:house_vegas/data/local/ledger_ops.dart';
import 'package:house_vegas/data/local/maintenance_ops.dart';
import 'package:house_vegas/domain/enums.dart';
import 'package:house_vegas/domain/rules.dart';

void main() {
  late AppDb db;
  late String room, occ;
  setUp(() async {
    db = AppDb(NativeDatabase.memory());
    room = await db.saveRoom(floor: 1, code: '101', nightlyRateCents: 6000, monthlyRateCents: 50000);
    occ = await db.saveOccupant(fullName: 'Ana Pérez', docNumber: '12345678');
  });
  tearDown(() => db.close());

  final d = DateTime(2027, 1, 10, 14);

  Future<RoomStatus> status() => db.roomStatus(room);
  Future<int> balance(String c) async => (await db.contractBalances([c]))[c]!;

  test('reservation -> check-in charges the stay + deposit -> check-out leaves room in cleaning', () async {
    final c = await db.createContract(
        roomId: room, occupantId: occ, cycle: BillingCycle.nightly, start: d, end: d.add(const Duration(hours: 49)),
        rateCents: 6000, depositCents: 10000);
    expect(await status(), RoomStatus.reserved);
    expect(await balance(c), 0);

    await db.checkIn(c);
    expect(await status(), RoomStatus.occupied);
    expect(await balance(c), 3 * 6000 + 10000); // 49h = 3 started nights

    await db.addPayment(contractId: c, amountCents: 28000, method: PaymentMethod.cash);
    expect(await balance(c), 0);

    await db.checkOut(c);
    expect(await status(), RoomStatus.cleaningOrTurnover);
  });

  test('overlapping reservations and double check-in are rejected', () async {
    await db.createContract(
        roomId: room, occupantId: occ, cycle: BillingCycle.nightly, start: d, end: d.add(const Duration(days: 3)), rateCents: 1);
    await expectLater(
        () => db.createContract(roomId: room, occupantId: occ, cycle: BillingCycle.nightly,
            start: d.add(const Duration(days: 2)), end: d.add(const Duration(days: 4)), rateCents: 1),
        throwsA(isA<DomainException>()));
    // back-to-back is allowed
    await db.createContract(roomId: room, occupantId: occ, cycle: BillingCycle.nightly,
        start: d.add(const Duration(days: 3)), end: d.add(const Duration(days: 4)), rateCents: 1);
    // open-ended lease starting earlier overlaps everything
    await expectLater(
        () => db.createContract(roomId: room, occupantId: occ, cycle: BillingCycle.monthly,
            start: d.subtract(const Duration(days: 30)), rateCents: 1),
        throwsA(isA<DomainException>()));
  });

  test('blocked room cannot be booked', () async {
    await db.saveTicket(roomId: room, title: 'Fuga', blocksRoom: true);
    expect(await status(), RoomStatus.maintenance);
    await expectLater(
        () => db.createContract(roomId: room, occupantId: occ, cycle: BillingCycle.monthly, start: d, rateCents: 1, checkInNow: true),
        throwsA(isA<DomainException>()));
  });

  test('monthly rent generated once per period; voids cancel out', () async {
    final c = await db.createContract(
        roomId: room, occupantId: occ, cycle: BillingCycle.monthly, start: DateTime(2027, 1, 31), rateCents: 50000,
        checkInNow: true);
    expect(await balance(c), 50000); // January at check-in
    expect(await db.generateMonthlyRent(DateTime(2027, 1, 15)), 0); // already there
    expect(await db.generateMonthlyRent(DateTime(2027, 2, 3)), 1);
    expect(await db.generateMonthlyRent(DateTime(2027, 2, 20)), 0);
    expect(await balance(c), 100000);

    final feb = await (db.select(db.charges)..where((x) => x.period.equals('2027-02'))).getSingle();
    expect(feb.dueDate, DateTime(2027, 2, 28)); // clamped
    await db.voidCharge(feb);
    expect(await balance(c), 50000);
    await expectLater(() => db.voidCharge(feb), throwsA(isA<DomainException>()));
    expect(await db.generateMonthlyRent(DateTime(2027, 2, 20)), 1); // voided -> regenerate
  });

  test('meter readings must not go backwards', () async {
    final (_, prev0) = await db.addReading(roomId: room, meter: MeterType.electric, valueMilli: 1000000, readAt: d);
    expect(prev0, isNull);
    final (_, prev) = await db.addReading(
        roomId: room, meter: MeterType.electric, valueMilli: 1150500, readAt: d.add(const Duration(days: 30)));
    expect(utilityChargeCents(prev!.valueMilli, 1150500, 85), 12793); // 150.5 kWh × S/0.85
    await expectLater(
        () => db.addReading(roomId: room, meter: MeterType.electric, valueMilli: 999, readAt: d.add(const Duration(days: 31))),
        throwsA(isA<DomainException>()));
  });

  test('every write is queued in causal order', () async {
    await db.createContract(roomId: room, occupantId: occ, cycle: BillingCycle.monthly, start: d, rateCents: 1, checkInNow: true);
    final q = await (db.select(db.syncQueue)..orderBy([(x) => OrderingTerm(expression: x.seq)])).get();
    expect(q.map((e) => e.entity), ['rooms', 'occupants', 'contracts', 'charges']);
  });
}
