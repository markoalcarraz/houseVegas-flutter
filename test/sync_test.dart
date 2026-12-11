import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_vegas/data/local/contracts_ops.dart';
import 'package:house_vegas/data/local/db.dart';
import 'package:house_vegas/data/remote/api.dart';
import 'package:house_vegas/domain/enums.dart';
import 'package:house_vegas/sync/sync_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Minimal fake of the .NET sync API.
class FakeServer {
  int version = 100;
  List<Map<String, dynamic>> pullChanges = [];
  String Function(Map<String, dynamic> mutation)? statusFor;
  Map<String, dynamic>? conflictRow;
  final pushed = <Map<String, dynamic>>[];

  http.Client get client => MockClient((req) async {
        if (req.url.path == '/api/sync/push') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final results = [
            for (final m in (body['mutations'] as List).cast<Map<String, dynamic>>())
              () {
                pushed.add(m);
                final status = statusFor?.call(m) ?? 'applied';
                return {
                  'idempotencyKey': m['idempotencyKey'],
                  'status': status,
                  'version': status == 'applied' ? ++version : null,
                  'error': status == 'applied' ? null : 'motivo',
                  'serverRow': status == 'conflict' ? conflictRow : null,
                };
              }(),
          ];
          return http.Response(jsonEncode({'results': results}), 200);
        }
        if (req.url.path == '/api/sync/pull') {
          final since = int.parse(req.url.queryParameters['since']!);
          final page = pullChanges.where((c) => (c['data']['version'] as int) > since).toList();
          return http.Response(
              jsonEncode({
                'changes': page,
                'cursor': page.isEmpty ? since : page.last['data']['version'],
                'hasMore': false,
              }),
              200);
        }
        return http.Response('not found', 404);
      });
}

Map<String, dynamic> roomJson(String id, int version, {String code = '201', String notes = ''}) => {
      'id': id, 'version': version, 'createdAt': 1765000000000, 'updatedAt': 1765000000000, 'deletedAt': null,
      'floor': 2, 'code': code, 'type': '', 'monthlyRateCents': null, 'nightlyRateCents': null,
      'hourlyRateCents': null, 'blockStatus': null, 'notes': notes,
    };

void main() {
  late AppDb db;
  late FakeServer server;
  late SyncService sync;
  setUp(() {
    db = AppDb(NativeDatabase.memory());
    server = FakeServer();
    sync = SyncService(db, Api('http://x', token: 't', client: server.client), 'dev1');
  });
  tearDown(() => db.close());

  Future<Room> room(String id) => (db.select(db.rooms)..where((r) => r.id.equals(id))).getSingle();

  test('push empties the queue and stores server versions; same-row edits are rebased', () async {
    final id = await db.saveRoom(floor: 1, code: '101');
    await db.saveRoom(id: id, floor: 1, code: '101', notes: 'editada');
    final r = await sync.run();

    expect(r.applied, 2);
    expect(await db.select(db.syncQueue).get(), isEmpty);
    expect((await room(id)).syncStatus, SyncStatus.synced);
    expect((await room(id)).version, 102);
    expect(server.pushed.map((m) => m['baseVersion']), [0, 0]);
    expect(await db.getMeta('last_sync_at'), isNotNull);
  });

  test('pull applies children before parents (deferred FKs) and advances cursor', () async {
    const roomId = '00000000-0000-4000-8000-000000000001';
    const occId = '00000000-0000-4000-8000-000000000002';
    const contractId = '00000000-0000-4000-8000-000000000003';
    server.pullChanges = [
      {'entity': 'occupants', 'data': {'id': occId, 'version': 2, 'createdAt': 0, 'updatedAt': 0, 'deletedAt': null,
          'fullName': 'Luis', 'docType': 'DNI', 'docNumber': '1', 'phone': '', 'email': ''}},
      {'entity': 'contracts', 'data': {'id': contractId, 'version': 3, 'createdAt': 0, 'updatedAt': 0, 'deletedAt': null,
          'roomId': roomId, 'occupantId': occId, 'status': 'active', 'billingCycle': 'monthly', 'startAt': 0,
          'endAt': null, 'rateCents': 50000, 'depositCents': 0, 'checkedInAt': 0, 'checkedOutAt': null}},
      {'entity': 'rooms', 'data': roomJson(roomId, 4)}, // edited after the contract -> arrives later
    ];
    final r = await sync.run();
    expect(r.pulled, 3);
    expect(await db.getMeta('last_cursor'), '4');
    expect((await db.watchRoomViews().first).single.status, RoomStatus.occupied);
    expect((await db.watchContractViews().first).single.occupant.fullName, 'Luis');
  });

  test('pull never overwrites unsent local edits', () async {
    final id = await db.saveRoom(floor: 2, code: '201', notes: 'local');
    server.statusFor = (_) => 'rejected';
    server.pullChanges = [{'entity': 'rooms', 'data': roomJson(id, 5, notes: 'servidor')}];
    final r = await sync.run();
    expect(r.rejected, 1);
    expect((await room(id)).notes, 'local');
    expect((await room(id)).syncStatus, SyncStatus.error);
    expect((await db.select(db.syncQueue).getSingle()).lastError, 'motivo');
  });

  test('conflict: keep mine rebases, use server replaces', () async {
    final id = await db.saveRoom(floor: 2, code: '201', notes: 'mía');
    server.statusFor = (_) => 'conflict';
    server.conflictRow = roomJson(id, 7, notes: 'del servidor');
    await sync.run();
    expect((await room(id)).syncStatus, SyncStatus.conflict);

    var q = await db.select(db.syncQueue).getSingle();
    await keepMyVersion(db, q);
    q = await db.select(db.syncQueue).getSingle();
    expect(q.baseVersion, 7);
    expect(q.conflictJson, isNull);

    server.statusFor = (_) => 'conflict';
    await sync.run();
    await useServerVersion(db, await db.select(db.syncQueue).getSingle());
    expect((await room(id)).notes, 'del servidor');
    expect((await room(id)).syncStatus, SyncStatus.synced);
    expect(await db.select(db.syncQueue).get(), isEmpty);
  });

  test('discard of a never-synced row removes it locally', () async {
    final id = await db.saveRoom(floor: 3, code: '301');
    server.statusFor = (_) => 'rejected';
    await sync.run();
    await discardChange(db, await db.select(db.syncQueue).getSingle());
    expect(await (db.select(db.rooms)..where((r) => r.id.equals(id))).get(), isEmpty);
  });

  test('401 surfaces as unauthorized ApiException', () async {
    final s = SyncService(db, Api('http://x', client: MockClient((_) async => http.Response('', 401))), 'dev1');
    await db.saveRoom(floor: 1, code: '101');
    await expectLater(s.run(), throwsA(isA<ApiException>().having((e) => e.unauthorized, 'unauthorized', true)));
  });
}
