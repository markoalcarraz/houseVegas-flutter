import 'package:drift/drift.dart';

import '../../domain/enums.dart';
import '../../domain/rules.dart';
import 'db.dart';

extension MaintenanceOps on AppDb {
  // ---------- meter readings ----------

  Stream<List<MeterReading>> watchReadings(String roomId) => (select(meterReadings)
        ..where((m) => m.roomId.equals(roomId) & m.deletedAt.isNull())
        ..orderBy([(m) => OrderingTerm.desc(m.readAt)])
        ..limit(20))
      .watch();

  Future<MeterReading?> previousReading(String roomId, MeterType meter, DateTime before) =>
      (select(meterReadings)
            ..where((m) =>
                m.roomId.equals(roomId) &
                m.meter.equalsValue(meter) &
                m.deletedAt.isNull() &
                m.readAt.isSmallerThanValue(before))
            ..orderBy([(m) => OrderingTerm.desc(m.readAt)])
            ..limit(1))
          .getSingleOrNull();

  /// Returns the new reading and the previous one (for the utility charge).
  Future<(MeterReading, MeterReading?)> addReading({
    required String roomId,
    required MeterType meter,
    required int valueMilli,
    DateTime? readAt,
  }) =>
      transaction(() async {
        final at = readAt ?? DateTime.now();
        final prev = await previousReading(roomId, meter, at);
        if (valueMilli < 0 || (prev != null && valueMilli < prev.valueMilli)) {
          throw DomainException('La lectura no puede ser menor que la anterior');
        }
        final row = await insertSynced(
          meterReadings,
          MeterReadingsCompanion.insert(roomId: roomId, meter: meter, valueMilli: valueMilli, readAt: at),
        );
        return (row, prev);
      });

  /// Tariff in céntimos per kWh / m³, stored locally (Ajustes).
  Future<int?> tariffCents(MeterType meter) async => int.tryParse(await getMeta('tariff_${meter.name}') ?? '');

  Future<void> setTariffCents(MeterType meter, int? cents) => setMeta('tariff_${meter.name}', cents?.toString());

  // ---------- maintenance tickets ----------

  Stream<List<MaintenanceTicket>> watchTickets({String? roomId, bool onlyOpen = false}) =>
      (select(maintenanceTickets)
            ..where((t) =>
                t.deletedAt.isNull() &
                (roomId == null ? const Constant(true) : t.roomId.equals(roomId)) &
                (onlyOpen
                    ? t.status.isInValues([TicketStatus.open, TicketStatus.inProgress])
                    : const Constant(true)))
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
          .watch();

  Future<void> saveTicket({
    String? id,
    required String roomId,
    required String title,
    String description = '',
    TicketPriority priority = TicketPriority.medium,
    bool blocksRoom = false,
  }) async {
    if (title.trim().isEmpty) throw DomainException('El título es obligatorio');
    final data = MaintenanceTicketsCompanion(
      roomId: Value(roomId),
      title: Value(title.trim()),
      description: Value(description.trim()),
      priority: Value(priority),
      blocksRoom: Value(blocksRoom),
    );
    if (id == null) {
      await insertSynced(maintenanceTickets, data.copyWith(status: const Value(TicketStatus.open)));
    } else {
      await updateSynced(maintenanceTickets, id, data);
    }
  }

  Future<void> setTicketStatus(String id, TicketStatus status) => updateSynced<MaintenanceTicket>(
        maintenanceTickets,
        id,
        MaintenanceTicketsCompanion(
          status: Value(status),
          resolvedAt: Value(status == TicketStatus.resolved ? DateTime.now() : null),
        ),
      );
}
