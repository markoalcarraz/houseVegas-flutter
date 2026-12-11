import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums.dart';
import '../../domain/rules.dart';

part 'db.g.dart';

const uuid = Uuid();

/// Columns every synced table carries. `id` is a client UUID and is also the
/// MySQL primary key, so no separate server_id is needed.
/// `version` is assigned by the server (0 = never synced) and used as base_version.
mixin SyncColumns on Table {
  TextColumn get id => text().clientDefault(() => uuid.v4())();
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
  IntColumn get dueDay => integer().nullable()(); // monthly pay day 1..31 (null = start day)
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
  TextColumn get chargeId => text().nullable().references(Charges, #id)(); // null = oldest due first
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
  TextColumn get conflictJson => text().nullable()(); // server row on conflict
  DateTimeColumn get createdAt => dateTime().clientDefault(DateTime.now)();
}

/// Key/value: session, last_cursor, last_sync_at, tariffs, device_id.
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
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) async {
          if (from < 2) await m.addColumn(syncQueue, syncQueue.conflictJson);
          if (from < 3) {
            await m.addColumn(contracts, contracts.dueDay);
            await m.addColumn(payments, payments.chargeId);
          }
        },
        beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
      );

  /// Entity name == SQLite table == MySQL table.
  late final Map<String, TableInfo<Table, DataClass>> syncTables = {
    for (final t in <TableInfo<Table, DataClass>>[
      rooms, occupants, contracts, charges, payments, meterReadings, maintenanceTickets,
    ])
      t.actualTableName: t,
  };

  /// Server JSON -> local row, per entity.
  static final Map<String, Insertable<DataClass> Function(Map<String, dynamic>)> fromJsonByEntity = {
    'rooms': Room.fromJson,
    'occupants': Occupant.fromJson,
    'contracts': Contract.fromJson,
    'charges': Charge.fromJson,
    'payments': Payment.fromJson,
    'meter_readings': MeterReading.fromJson,
    'maintenance_tickets': MaintenanceTicket.fromJson,
  };

  // ---------- meta ----------

  Future<String?> getMeta(String key) async =>
      (await (select(syncMeta)..where((m) => m.key.equals(key))).getSingleOrNull())?.value;

  Future<void> setMeta(String key, String? value) => value == null
      ? (delete(syncMeta)..where((m) => m.key.equals(key))).go()
      : into(syncMeta).insertOnConflictUpdate(SyncMetaData(key: key, value: value));

  Stream<String?> watchMeta(String key) => (select(syncMeta)..where((m) => m.key.equals(key)))
      .watchSingleOrNull()
      .map((m) => m?.value);

  // ---------- synced writes (row + outbox in one transaction) ----------

  Future<T> insertSynced<T extends DataClass>(TableInfo<Table, T> t, Insertable<T> data) =>
      transaction(() async {
        final row = await into(t).insertReturning(data);
        await _enqueue(t.actualTableName, row);
        return row;
      });

  Future<T> updateSynced<T extends DataClass>(TableInfo<Table, T> t, String id, Insertable<T> data,
          {bool delete = false}) =>
      transaction(() async {
        final idCol = t.columnsByName['id']! as GeneratedColumn<String>;
        final rows = await (update(t)..where((_) => idCol.equals(id))).writeReturning(RawValuesInsertable<T>({
          ...data.toColumns(true),
          'updated_at': Variable(DateTime.now()),
          'sync_status': Variable(SyncStatus.pending.name),
        }));
        if (rows.isEmpty) throw DomainException('Registro no encontrado');
        await _enqueue(t.actualTableName, rows.single, delete: delete);
        return rows.single;
      });

  Future<T> softDeleteSynced<T extends DataClass>(TableInfo<Table, T> t, String id) =>
      updateSynced(t, id, RawValuesInsertable<T>({'deleted_at': Variable(DateTime.now())}), delete: true);

  Future<void> _enqueue(String entity, DataClass row, {bool delete = false}) {
    final json = row.toJson();
    return into(syncQueue).insert(SyncQueueCompanion.insert(
      entity: entity,
      entityId: json['id'] as String,
      op: delete ? 'delete' : 'upsert',
      payloadJson: jsonEncode(json),
      baseVersion: json['version'] as int,
      idempotencyKey: uuid.v4(),
    ));
    // ponytail: no coalescing of repeated edits to the same row; compact the
    // queue if pending counts grow large between syncs.
  }

  Stream<int> watchPendingCount() {
    final c = syncQueue.seq.count();
    return (selectOnly(syncQueue)..addColumns([c])).map((r) => r.read(c)!).watchSingle();
  }

  // ---------- rooms ----------

  /// Re-emits whenever rooms, contracts or tickets change.
  Stream<List<RoomView>> watchRoomViews() =>
      customSelect('SELECT 1', readsFrom: {rooms, contracts, maintenanceTickets})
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

  Stream<RoomView?> watchRoomView(String id) =>
      watchRoomViews().map((l) => l.where((v) => v.room.id == id).firstOrNull);

  Future<RoomStatus> roomStatus(String id) async =>
      (await _loadRoomViews()).firstWhere((v) => v.room.id == id,
          orElse: () => throw DomainException('Habitación no encontrada')).status;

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
      if (dup.isNotEmpty) throw DomainException('Ya existe la habitación $code');
      final data = RoomsCompanion(
        floor: Value(floor),
        code: Value(code),
        type: Value(type.trim()),
        monthlyRateCents: Value(monthlyRateCents),
        nightlyRateCents: Value(nightlyRateCents),
        hourlyRateCents: Value(hourlyRateCents),
        notes: Value(notes.trim()),
      );
      final row = id == null ? await insertSynced(rooms, data) : await updateSynced(rooms, id, data);
      return row.id;
    });
  }

  Future<void> setRoomBlock(String id, RoomBlock? block) =>
      updateSynced<Room>(rooms, id, RoomsCompanion(blockStatus: Value(block)));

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
        await softDeleteSynced(rooms, id);
      });
}
