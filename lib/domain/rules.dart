import 'enums.dart';

const floorCount = 6;

class DomainException implements Exception {
  DomainException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Single source of truth for what a room "is" right now. Mirrored in the API.
/// Priority: out of service > maintenance > occupied > reserved > cleaning > available.
RoomStatus effectiveStatus({
  required RoomBlock? block,
  required Iterable<ContractStatus> openContracts,
  bool hasBlockingTicket = false,
}) {
  if (block == RoomBlock.outOfService) return RoomStatus.outOfService;
  if (block == RoomBlock.maintenance || hasBlockingTicket) {
    return RoomStatus.maintenance;
  }
  // ACTIVE = checked in and not checked out (overstay still counts as occupied).
  if (openContracts.contains(ContractStatus.active)) return RoomStatus.occupied;
  if (openContracts.contains(ContractStatus.reserved)) return RoomStatus.reserved;
  if (block == RoomBlock.cleaningOrTurnover) {
    return RoomStatus.cleaningOrTurnover;
  }
  return RoomStatus.available;
}

void validateRoom({
  required int floor,
  required String code,
  required Iterable<int?> ratesCents,
}) {
  if (floor < 1 || floor > floorCount) {
    throw DomainException('El piso debe estar entre 1 y $floorCount');
  }
  if (code.trim().isEmpty) throw DomainException('El código es obligatorio');
  if (ratesCents.any((r) => r != null && r < 0)) {
    throw DomainException('Las tarifas no pueden ser negativas');
  }
}

// ---------------- contracts ----------------

/// Half-open intervals [start, end); null end = open-ended. Same SQL rule in the API.
bool overlaps(DateTime aStart, DateTime? aEnd, DateTime bStart, DateTime? bEnd) =>
    (bEnd == null || aStart.isBefore(bEnd)) && (aEnd == null || bStart.isBefore(aEnd));

void validateContract({
  required BillingCycle cycle,
  required DateTime start,
  required DateTime? end,
  required int rateCents,
  required int depositCents,
}) {
  if (end != null && !end.isAfter(start)) {
    throw DomainException('La fecha de fin debe ser posterior al inicio');
  }
  if (cycle != BillingCycle.monthly && end == null) {
    throw DomainException('Las estadías por noche u hora requieren fecha de fin');
  }
  if (rateCents < 0 || depositCents < 0) {
    throw DomainException('Los montos no pueden ser negativos');
  }
}

/// Nights or hours billed for a stay (any started unit counts). Monthly -> 1 period.
int stayUnits(BillingCycle cycle, DateTime start, DateTime end) {
  final minutes = end.difference(start).inMinutes;
  return switch (cycle) {
    BillingCycle.monthly => 1,
    BillingCycle.nightly => ((minutes + 24 * 60 - 1) ~/ (24 * 60)).clamp(1, 1 << 30),
    BillingCycle.hourly => ((minutes + 59) ~/ 60).clamp(1, 1 << 30),
  };
}

/// "2026-12"
String periodOf(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

/// Rent due on the lease's start day within [period], clamped to the month's last day.
DateTime monthlyDueDate(DateTime leaseStart, String period) {
  final y = int.parse(period.substring(0, 4));
  final m = int.parse(period.substring(5, 7));
  final lastDay = DateTime(y, m + 1, 0).day;
  return DateTime(y, m, leaseStart.day > lastDay ? lastDay : leaseStart.day);
}

// ---------------- ledger ----------------

typedef LedgerLine = ({String id, int amountCents, String? voidsId});

/// Sum of lines that are neither voided nor void entries themselves.
int ledgerTotal(Iterable<LedgerLine> lines) {
  final voided = {for (final l in lines) if (l.voidsId != null) l.voidsId};
  return lines
      .where((l) => l.voidsId == null && !voided.contains(l.id))
      .fold(0, (s, l) => s + l.amountCents);
}

/// Positive = the occupant owes money.
int balanceCents(Iterable<LedgerLine> charges, Iterable<LedgerLine> payments) =>
    ledgerTotal(charges) - ledgerTotal(payments);

// ---------------- meters ----------------

/// Consumption (milli-units) × tariff (céntimos per unit), rounded half up.
int utilityChargeCents(int previousMilli, int currentMilli, int tariffCentsPerUnit) {
  if (currentMilli < previousMilli) {
    throw DomainException('La lectura no puede ser menor que la anterior');
  }
  return ((currentMilli - previousMilli) * tariffCentsPerUnit + 500) ~/ 1000;
}
