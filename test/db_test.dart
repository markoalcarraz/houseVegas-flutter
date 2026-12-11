import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_vegas/data/local/db.dart';
import 'package:house_vegas/domain/enums.dart';
import 'package:house_vegas/domain/rules.dart';

void main() {
  late AppDb db;
  setUp(() => db = AppDb(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<List<SyncQueueData>> queue() =>
      (db.select(db.syncQueue)..orderBy([(q) => OrderingTerm(expression: q.seq)])).get();

  test('every room write enqueues in causal order', () async {
    final id = await db.saveRoom(floor: 3, code: ' 301 ', monthlyRateCents: 50000);
    await db.setRoomBlock(id, RoomBlock.maintenance);
    await db.deleteRoom(id);

    final q = await queue();
    expect(q.map((e) => e.op), ['upsert', 'upsert', 'delete']);
    expect(q.every((e) => e.entityId == id && e.entity == 'rooms'), isTrue);
    expect(q.map((e) => e.idempotencyKey).toSet().length, 3);
    expect(jsonDecode(q.first.payloadJson)['code'], '301');

    final row = await (db.select(db.rooms)..where((r) => r.id.equals(id))).getSingle();
    expect(row.deletedAt, isNotNull); // soft delete
    expect(row.syncStatus, SyncStatus.pending);
    expect(await db.watchRoomViews().first, isEmpty);
    expect(await db.watchPendingCount().first, 3);
  });

  test('duplicate code rejected, reusable after soft delete', () async {
    final id = await db.saveRoom(floor: 1, code: '101');
    await expectLater(() => db.saveRoom(floor: 2, code: '101'), throwsA(isA<DomainException>()));
    await db.saveRoom(id: id, floor: 1, code: '101', notes: 'self-update ok');
    await db.deleteRoom(id);
    await db.saveRoom(floor: 1, code: '101');
  });

  test('cannot delete room with open contract; status derives from it', () async {
    final roomId = await db.saveRoom(floor: 2, code: '201');
    final occ = await db.into(db.occupants).insertReturning(
        OccupantsCompanion.insert(fullName: 'Ana', docNumber: '12345678'));
    await db.into(db.contracts).insert(ContractsCompanion.insert(
          roomId: roomId,
          occupantId: occ.id,
          status: ContractStatus.active,
          billingCycle: BillingCycle.monthly,
          startAt: DateTime(2026, 12, 1),
          rateCents: 50000,
        ));
    expect((await db.watchRoomViews().first).single.status, RoomStatus.occupied);
    await expectLater(() => db.deleteRoom(roomId), throwsA(isA<DomainException>()));
  });
}
