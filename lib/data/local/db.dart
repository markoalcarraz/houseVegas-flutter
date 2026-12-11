import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums.dart';
import '../../domain/rules.dart';

part 'db.g.dart';

const _uuid = Uuid();

/// Columns every synced table carries. `id` is a client UUID and is also the
/// MySQL primary key, so no separate server_id is needed.
/// `version` is assigned by the server (0 = never synced) and used as base_version.
mixin SyncColumns on Table {
  TextColumn get id => text().clientDefault(() => _uuid.v4())();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().clientDefault(DateTime.now)();
  DateTimeColumn get updatedAt => dateTime().clientDefault(DateTime.now)();
  DateTimeColumn get deletedAt => dateTime().nullable()();
  TextColumn get syncStatus => textEnum<SyncStatus>()
      .withDefault(Constant(SyncStatus.pending.name))();

  @override
  Set<Column> get primaryKey => {id};
}

class Rooms extends Table with SyncColumns {
  // ignore: recursive_getters
  IntColumn get floor => integer().check(floor.isBetweenValues(1, floorCount))();
  TextColumn get code => text()();
  TextColumn get type => text().withDefault(const Constant(''))();
  IntColumn get monthlyRateCents => integer().nullable()();
  IntColumn get nightlyRateCents => integer().nullable()();
  IntColumn get hourlyRateCents => integer().nullable()();
  TextColumn get blockStatus => textEnum<RoomBlock>().nullable()();
  TextColumn get notes => text().withDefault(const Constant(''))();
}

class Occupants extends Table with SyncColumns {
  TextColumn get fullName => text()();
  TextColumn get docType => text().withDefault(const Constant('DNI'))();
  TextColumn get docNumber => text()();
  TextColumn get phone => text().withDefault(const Constant(''))();
  TextColumn get email => text().withDefault(const Constant(''))();
}

class Contracts extends Table with SyncColumns {
  TextColumn get roomId => text().references(Rooms, #id)();
  TextColumn get occupantId => text().references(Occupants, #id)();
  TextColumn get status => textEnum<ContractStatus>()();
  TextColumn get billingCycle => textEnum<BillingCycle>()();
  DateTimeColumn get startAt => dateTime()();
  DateTimeColumn get endAt => dateTime().nullable()(); // null = open-ended lease
  IntColumn get rateCents => integer()();
  IntColumn get depositCents => integer().withDefault(const Constant(0))();
  DateTimeColumn get checkedInAt => dateTime().nullable()();
  DateTimeColumn get checkedOutAt => dateTime().nullable()();
}

// Ledger tables are append-only: corrections insert a row pointing at voids*Id.
class Charges extends Table with SyncColumns {
  TextColumn get contractId => text().references(Contracts, #id)();
  TextColumn get type => textEnum<ChargeType>()();
  TextColumn get period => text().withDefault(const Constant(''))(); // YYYY-MM
  IntColumn get amountCents => integer()();
  DateTimeColumn get dueDate => dateTime().nullable()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get voidsChargeId => text().nullable()();
}

class Payments extends Table with SyncColumns {
  TextColumn get contractId => text().references(Contracts, #id)();
  IntColumn get amountCents => integer()();
  TextColumn get method => textEnum<PaymentMethod>()();
  DateTimeColumn get paidAt => dateTime()();
  TextColumn get reference => text().withDefault(const Constant(''))();
  TextColumn get voidsPaymentId => text().nullable()();
}

class MeterReadings extends Table with SyncColumns {
  TextColumn get roomId => text().references(Rooms, #id)();
  TextColumn get meter => textEnum<MeterType>()();
  IntColumn get valueMilli => integer()(); // kWh or m³ × 1000
  DateTimeColumn get readAt => dateTime()();
}

class MaintenanceTickets extends Table with SyncColumns {
  TextColumn get roomId => text().references(Rooms, #id)();
  TextColumn get title => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get priority => textEnum<TicketPriority>()();
  TextColumn get status => textEnum<TicketStatus>()();
  BoolColumn get blocksRoom => boolean().withDefault(const Constant(false))();
  DateTimeColumn get resolvedAt => dateTime().nullable()();
}

/// Outbox. Pushed in `seq` order on "Sincronizar" (causal order).
class SyncQueue extends Table {
  IntColumn get seq => integer().autoIncrement()();
  TextColumn get entity => text()();
  TextColumn get entityId => text()();
  TextColumn get op => text()(); // upsert | delete
  TextColumn get payloadJson => text()();
  IntColumn get baseVersion => integer()();
  TextColumn get idempotencyKey => text().unique()();
  IntColumn get attemptCount => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get createdAt => dateTime().clientDefault(DateTime.now)();
}

/// Key/value: last_cursor, last_sync_at.
class SyncMeta extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  @override
  Set<Column> get primaryKey => {key};
}

class RoomView {
  RoomView(this.room, this.status);
  final Room room;
  final RoomStatus status;
}

@DriftDatabase(tables: [
  Rooms,
  Occupants,
  Contracts,
  Charges,
  Payments,
  MeterReadings,
  MaintenanceTickets,
  SyncQueue,
  SyncMeta,
])
class AppDb extends _$AppDb {
  AppDb([QueryExecutor? e])
      : super(e ??
            driftDatabase(
              name: 'house_vegas',
              web: DriftWebOptions(
                sqlite3Wasm: Uri.parse('sqlite3.wasm'),
                driftWorker: Uri.parse('drift_worker.js'),
              ),
            ));

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
      );

  // ---------- outbox ----------

  /// Must be called inside the same transaction as the write it records.
  Future<void> _enqueue(String entity, String id, int baseVersion,
      Map<String, dynamic> payload,
      {bool delete = false}) {
    return into(syncQueue).insert(SyncQueueCompanion.insert(
      entity: entity,
      entityId: id,
      op: delete ? 'delete' : 'upsert',
      payloadJson: jsonEncode(payload),
      baseVersion: baseVersion,
      idempotencyKey: _uuid.v4(),
    ));
    // ponytail: no coalescing of repeated edits to the same row; compact the
    // queue if pending counts grow large between syncs.
  }

  Stream<int> watchPendingCount() {
    final c = syncQueue.seq.count();
    return (selectOnly(syncQueue)..addColumns([c]))
        .map((r) => r.read(c)!)
        .watchSingle();
  }

  // ---------- rooms ----------

  /// Re-emits whenever rooms, contracts or tickets change.
  Stream<List<RoomView>> watchRoomViews() => customSelect('SELECT 1',
          readsFrom: {rooms, contracts, maintenanceTickets})
      .watch()
      .asyncMap((_) => _loadRoomViews());

  Future<List<RoomView>> _loadRoomViews() async {
    final rs = await (select(rooms)
          ..where((r) => r.deletedAt.isNull())
          ..orderBy([(r) => OrderingTerm(expression: r.floor), (r) => OrderingTerm(expression: r.code)]))
        .get();
    final cs = await (select(contracts)
          ..where((c) =>
              c.deletedAt.isNull() &
              c.status.isInValues([ContractStatus.reserved, ContractStatus.active])))
        .get();
    final ts = await (select(maintenanceTickets)
          ..where((t) =>
              t.deletedAt.isNull() &
              t.blocksRoom.equals(true) &
              t.status.isInValues([TicketStatus.open, TicketStatus.inProgress])))
        .get();
    return [
      for (final r in rs)
        RoomView(
          r,
          effectiveStatus(
            block: r.blockStatus,
            openContracts: cs.where((c) => c.roomId == r.id).map((c) => c.status),
            hasBlockingTicket: ts.any((t) => t.roomId == r.id),
          ),
        ),
    ];
  }

  Stream<RoomView?> watchRoomView(String id) => watchRoomViews()
      .map((l) => l.where((v) => v.room.id == id).firstOrNull);

  /// Creates (id == null) or updates a room. Returns its id.
  Future<String> saveRoom({
    String? id,
    required int floor,
    required String code,
    String type = '',
    int? monthlyRateCents,
    int? nightlyRateCents,
    int? hourlyRateCents,
    String notes = '',
  }) {
    code = code.trim().toUpperCase();
    validateRoom(
      floor: floor,
      code: code,
      ratesCents: [monthlyRateCents, nightlyRateCents, hourlyRateCents],
    );
    return transaction(() async {
      final dup = await (select(rooms)
            ..where((r) =>
                r.code.equals(code) &
                r.deletedAt.isNull() &
                (id == null ? const Constant(true) : r.id.equals(id).not())))
          .get();
      if (dup.isNotEmpty) {
        throw DomainException('Ya existe la habitación $code');
      }
      final data = RoomsCompanion(
        floor: Value(floor),
        code: Value(code),
        type: Value(type.trim()),
        monthlyRateCents: Value(monthlyRateCents),
        nightlyRateCents: Value(nightlyRateCents),
        hourlyRateCents: Value(hourlyRateCents),
        notes: Value(notes.trim()),
      );
      final Room row = id == null
          ? await into(rooms).insertReturning(data)
          : await _updateRoom(id, data);
      await _enqueue('rooms', row.id, row.version, row.toJson());
      return row.id;
    });
  }

  Future<void> setRoomBlock(String id, RoomBlock? block) => transaction(() async {
        final row = await _updateRoom(id, RoomsCompanion(blockStatus: Value(block)));
        await _enqueue('rooms', row.id, row.version, row.toJson());
      });

  Future<void> deleteRoom(String id) => transaction(() async {
        final open = await (select(contracts)
              ..where((c) =>
                  c.roomId.equals(id) &
                  c.deletedAt.isNull() &
                  c.status.isInValues([ContractStatus.reserved, ContractStatus.active])))
            .get();
        if (open.isNotEmpty) {
          throw DomainException('La habitación tiene un contrato o reserva vigente');
        }
        final row = await _updateRoom(id, RoomsCompanion(deletedAt: Value(DateTime.now())));
        await _enqueue('rooms', row.id, row.version, row.toJson(), delete: true);
      });

  Future<Room> _updateRoom(String id, RoomsCompanion data) async {
    final rows = await (update(rooms)..where((r) => r.id.equals(id))).writeReturning(
      data.copyWith(
        updatedAt: Value(DateTime.now()),
        syncStatus: const Value(SyncStatus.pending),
      ),
    );
    if (rows.isEmpty) throw DomainException('Habitación no encontrada');
    return rows.single;
  }
}
